# Membership retention model in dbt

A membership renewal risk model built, versioned and backtested entirely in dbt and SQL.
The logistic regression is fitted inside the warehouse by gradient descent in a recursive CTE,
and it matches scikit-learn to within 0.0000002 on every coefficient.

[Open the dashboard](https://tunderockson.github.io/membership-retention/) to see expected lapses for the
coming renewal, which members are at risk and why, how risk has moved since the official October 1 score,
and how the model did on a year it never saw.

[![Membership retention dashboard](docs/dashboard.png)](https://tunderockson.github.io/membership-retention/)

The data is synthetic. Company A is a made-up professional association: 2,200 organizations (about 750 of
them members at any time), 8,600 contacts, 378,000 activity rows and membership history back to 2010, all
written by a seeded script so every number below can be rebuilt. There are 56 dbt tests, including one that
fails the build if the fit hasn't converged and one that proves no feature uses data from after its score
date. GitHub Actions rebuilds the whole thing on every push and fails if the dashboard data is out of date.

If you only open three files, make it `models/marts/renewal_model/renewal_model_fit.sql` (the fit),
`tests/assert_features_only_use_the_past.sql` (the leakage check) and `docs/index.html` (the dashboard).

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

The reporting marts feed the dashboard:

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

Backtest on the 2025 renewal, which the backtest model never saw:

| Risk decile | Members | Predicted lapse rate | Actual lapse rate | Lapses caught so far |
|---|---|---|---|---|
| 1 | 74 | 38.5% | 37.8% | 24% |
| 2 | 74 | 25.3% | 29.7% | 43% |
| 3 | 74 | 20.1% | 21.6% | 57% |
| 10 | 73 | 4.1% | 5.5% | 100% |

The riskiest tenth of members lapsed at more than twice the overall rate of 16%, and the top three deciles held
57% of all lapses. AUC is 0.70, which is roughly what renewal models see on real data: most of what drives a
renewal never shows up in a CRM, and I built the synthetic data to behave the same way.

Agreement with scikit-learn, from `scripts/validate_against_sklearn.py`:

```
2024-backtest-academic     rows  1751  largest gap 7.84e-08
2024-backtest-firm         rows  3046  largest gap 1.24e-07
2024-final-academic        rows  2034  largest gap 5.09e-08
2024-final-firm            rows  3522  largest gap 5.77e-08
2025-backtest-academic     rows  2034  largest gap 5.09e-08
2025-backtest-firm         rows  3522  largest gap 5.77e-08
2025-final-academic        rows  2300  largest gap 6.65e-08
2025-final-firm            rows  3994  largest gap 1.27e-07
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

## Project layout

```
scripts/        synthetic data generator, the scikit-learn check and the dashboard export
docs/           the dashboard, served by GitHub Pages
models/
  staging/      one model per raw table: renaming, casting, removing deleted records
  intermediate/ the activity log and score dates
  marts/
    membership/     membership_cycles
    renewal_model/  features, training, fit, coefficients, backtest, scores
    reporting/      the marts the dashboard reads
macros/         fiscal year, as of date, the model's input list
seeds/          plain language descriptions of each model input and how its reasons read
tests/          convergence, no leakage, no overlapping memberships
```

## About

Built by Tunde Rockson. I'm a data analyst/analytics engineer working in dbt, SQL and PostgreSQL.
[LinkedIn](https://www.linkedin.com/in/akintunderockson/) · [GitHub](https://github.com/TundeRockson)

© 2026 Akintunde Rockson. All rights reserved. You're welcome to read and run this code; please ask before reusing it.
