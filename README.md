# Membership lifecycle in dbt

A dbt project that follows a membership organization's members from first contact to renewal: which
prospects are likely to join, how new members are settling in, and which members are likely to lapse.
At its center is a renewal risk model built, versioned and backtested entirely in SQL. The logistic
regression is fitted inside the warehouse by gradient descent in a recursive CTE, and it matches
scikit-learn to within 0.0000003 on every coefficient.

[Open the dashboard](https://tunderockson.github.io/membership-lifecycle/) to see prospects ranked by their
chance of joining, the early steps that go with a first renewal, expected lapses at the coming renewal,
which members are at risk and why, and how both rankings did on years they never saw.

[![Membership lifecycle dashboard](docs/dashboard.png)](https://tunderockson.github.io/membership-lifecycle/)

The data is synthetic. Company A is a made-up professional association: 3,700 organizations (about 750 of
them members at any time, and 1,500 prospects that engage without ever joining), 11,000 contacts, 404,000
activity rows and membership history back to 2010, all written by a seeded script so every number below can
be rebuilt. There are 78 dbt tests, including one that fails the build if the fit hasn't converged and two
that prove no score uses data from after its score date. GitHub Actions rebuilds the whole thing on every
push and fails if the dashboard data is out of date.

If you only open three files, make it `models/marts/renewal_model/renewal_model_fit.sql` (the fit),
`models/marts/prospects/prospect_scores.sql` (the prospect ranking) and `docs/index.html` (the dashboard).

Built with dbt Core on DuckDB. The SQL leans on recursive CTEs, window functions, UNPIVOT and GROUPING SETS,
and the dbt side uses incremental models with `full_refresh: false`, Jinja macros, seeds, a custom generic
test and singular tests. Python (numpy, pandas, pyarrow) writes the synthetic data and scikit-learn checks
the SQL fit. The dashboard is plain HTML and JavaScript with Vega-Lite charts, hosted on GitHub Pages.

## Why fit a model in SQL

Membership teams want a short list of who might not renew, early enough to do something about it.
The usual answer is a notebook that someone runs once a year and nobody can rerun. Here the whole
thing lives in the dbt project the team already trusts:

* Features, training data, the fit, the backtest and the scores are all models with tests.
* Each year's fit is kept as its own version and never overwritten, so last year's scores can always be explained.
* A failed fit fails the build. There is no separate job to babysit.

## What it does

```mermaid
flowchart LR
  raw[(CRM and portal exports)] --> stg[staging]
  stg --> cycles[membership_cycles]
  stg --> log[int_activity_log]
  cycles --> pros[prospect_snapshots]
  log --> pros
  pros --> pscore[prospect_scores]
  pscore --> pback[prospect_backtest]
  cycles --> onb[onboarding_milestones]
  log --> onb
  onb --> impact[onboarding_step_impact]
  cycles --> feat[renewal_features]
  log --> feat
  feat --> train[renewal_training]
  train --> fit[renewal_model_fit]
  fit --> coef[renewal_model_coefficients]
  coef --> back[renewal_model_backtest]
  coef --> scores[renewal_scores]
  feat --> scores
```

**membership_cycles** puts every membership record in order and labels it New, Renewing, Reinstated or
Terminated with window functions. It also handles the mess real CRMs have, like records left over from a
system migration that end before they start.

**renewal_features** takes a snapshot of every member each October 1, nine months before the July 1 renewal.
It only uses what was known on that day: event attendance, portal logins, newsletter clicks, council and
committee seats, whether the primary contact changed, whether dues were paid late, tenure and dues tier.
A singular test recounts activity from the raw log to prove nothing from after the score date leaks in.

**renewal_training** labels each snapshot with what happened at the renewal, once the outcome has settled.

**renewal_model_fit** fits an L2 regularized logistic regression for each member segment:

* inputs are standardized, then fitted by gradient descent with momentum in a recursive CTE
* the loss and penalty match scikit-learn's `LogisticRegression(C=1)`, so the two can be compared directly
* the model is incremental with `full_refresh: false`, versioned by the last settled renewal year
* every version fits twice: a final fold on all settled years and a backtest fold that holds the latest year out
* a test fails the build if the gradient at the fitted weights is not close to zero

**renewal_model_coefficients** converts the weights back to each input's own scale and adds odds ratios.

**renewal_model_backtest** scores the held out year with the model that never saw it, then reports
predicted and actual lapse rates by risk decile, how many lapses each decile catches, and AUC.

**renewal_scores** scores every member with the latest model and bands them High, Elevated or Typical.
Members are scored each October 1 (the official score) and again on the as-of date, so the team can see
who has slipped since October.

### Prospects

**prospect_snapshots** takes every organization that has never been a member and had someone engage in the
12 months before each score date. It records how many people were engaging, whether anyone registered for
an event, newsletter clicks and how recently anyone was active, and, once a year has passed, whether the
organization joined.

**prospect_scores** puts each prospect in a lookalike group (firm or academic, people engaging, events,
active in the last 90 days) and gives it the share of that group that joined within a year. The rates only
learn from the last three October 1 lists whose year was already over on the score date, so a score never
sees its own outcome. Groups with few prospects are pulled toward the overall rate with a simple Bayesian
average, so a handful of lucky joins can't put a small group at the top. I chose this over a second
regression on purpose: the list is easy to explain to the people making the calls ("14 of 22 prospects like
this one joined"), and the backtest shows it ranks well enough.

**prospect_backtest** reports, for every settled October 1 list, the join rate in each tenth of the list and
the share of the year's joins reached working down from the top.

### Onboarding

**onboarding_milestones** follows each new member through its first year: the first portal sign-in, event
registration and newsletter click, the day a second person at the organization got involved, any council or
committee seat, and whether it renewed the first time. Anything a prospect did before joining is left out.

**onboarding_step_impact** compares first-renewal rates for new members who did and didn't take each step
inside the first 180 days. A step most renewers took gets a due day (when three quarters of them had taken
it), and new members past that day without it count as behind. These are differences between groups, not
proof that a step causes a renewal, and the dashboard says so.

### Reporting

The reporting marts feed the dashboard:

* **prospect_pipeline_today**: today's prospects ranked by join chance, with who is engaging, their latest
  event and the reasons now is a good time to call
* **onboarding_today**: members in their first two years, each step done, not yet due or behind, with their
  renewal chance
* **member_risk_today**: every current member with today's renewal chance, its October 1 score, its top three
  reasons and what the model saw
* **renewal_score_reasons**: each input's push on a member's risk, its weight times how far the member sits from
  its segment's average, labelled in plain words from the seed
* **expected_lapses**: the sum of members' lapse chances on each score date with a 95% range, next to the
  actual count once the renewal settles
* **risk_band_outcomes**: how each October 1 band fared at the next renewal
* **membership_survival_by_cohort**: the share of each joining class still a member on every October 1

`scripts/export_dashboard.py` writes those marts to `docs/data.json`, and `docs/index.html` draws them with
Vega-Lite. CI rebuilds everything and fails if the committed data differs from a fresh export.

## Results on the synthetic data

**Renewals.** Backtest on the 2025 renewal, which the backtest model never saw:

| Risk decile | Members | Predicted lapse rate | Actual lapse rate | Lapses caught so far |
|---|---|---|---|---|
| 1 | 74 | 37.0% | 37.8% | 24% |
| 2 | 74 | 25.2% | 31.1% | 44% |
| 3 | 74 | 20.0% | 24.3% | 59% |
| 10 | 73 | 4.2% | 5.5% | 100% |

The riskiest tenth of members lapsed at more than twice the overall rate of 16%, and the top three deciles held
59% of all lapses. AUC is 0.71, which is roughly what renewal models see on real data: most of what drives a
renewal never shows up in a CRM, and I built the synthetic data to behave the same way.

**Prospects.** On the October 2025 list, scored only from earlier years, 32% of the top tenth joined within a
year against 9% of all 619 prospects, and the top 30% of the list held 72% of the year's 53 joins.

**Onboarding.** New members who took all five early steps in their first 180 days renewed the first time 94%
of the time, against 53% for those who took none.

Agreement with scikit-learn, from `scripts/validate_against_sklearn.py`:

```
2024-backtest-academic     rows  1751  largest gap 2.71e-07
2024-backtest-firm         rows  3046  largest gap 2.64e-08
2024-final-academic        rows  2034  largest gap 1.46e-07
2024-final-firm            rows  3522  largest gap 1.39e-07
2025-backtest-academic     rows  2034  largest gap 1.46e-07
2025-backtest-firm         rows  3522  largest gap 1.39e-07
2025-final-academic        rows  2300  largest gap 1.47e-07
2025-final-firm            rows  3994  largest gap 3.64e-08
```

## Run it

Needs Python 3.10 or later. Everything runs locally on DuckDB, with no warehouse or credentials.

```bash
pip install -r requirements.txt
python scripts/generate_data.py           # writes data/raw/*.parquet
export DBT_PROFILES_DIR=.

dbt build --vars '{as_of_date: "2025-12-28"}'   # fits the 2024 version
dbt build                                         # fits the 2025 version alongside it
python scripts/validate_against_sklearn.py
python scripts/export_dashboard.py              # refreshes docs/data.json for the dashboard
```

The second build adds a version without touching the first. `analyses/current_watch_list.sql` lists the
members to call first this year.

The prospect and onboarding settings live in `dbt_project.yml`: how many settled years the join rates learn
from, how hard small groups lean on the overall rate, and how many days count as onboarding.

## Project layout

```
scripts/        synthetic data generator, the scikit-learn check and the dashboard export
docs/           the dashboard, served by GitHub Pages
models/
  staging/      one model per raw table: renaming, casting, removing deleted records
  intermediate/ the activity log and score dates
  marts/
    membership/     membership_cycles
    prospects/      snapshots, lookalike join rates, backtest
    onboarding/     first-year milestones and how each step relates to a first renewal
    renewal_model/  features, training, fit, coefficients, backtest, scores
    reporting/      the marts the dashboard reads
macros/         fiscal year, as of date, the model's input list
seeds/          plain language descriptions of each model input and how its reasons read
tests/          convergence, no leakage in either score, prospects were never members, no overlapping memberships
```

## About

Built by Tunde Rockson. I'm a data analyst/analytics engineer working in dbt, SQL and PostgreSQL.
[LinkedIn](https://www.linkedin.com/in/akintunderockson/) · [GitHub](https://github.com/TundeRockson)

© 2026 Akintunde Rockson. All rights reserved. You're welcome to read and run this code; please ask before reusing it.
