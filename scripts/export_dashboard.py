"""Export the marts the dashboard reads to docs/data.json.

Run after `dbt build`: python scripts/export_dashboard.py
The dashboard itself is docs/index.html, served by GitHub Pages.
"""

import json
from datetime import date, datetime
from decimal import Decimal
from pathlib import Path

import duckdb

ROOT = Path(__file__).resolve().parents[1]
con = duckdb.connect(str(ROOT / "membership_lifecycle.duckdb"), read_only=True)


def rows(sql, *params):
    cur = con.execute(sql, params)
    cols = [d[0] for d in cur.description]
    return [dict(zip(cols, r)) for r in cur.fetchall()]


def clean(value):
    if isinstance(value, (date, datetime)):
        return value.isoformat()[:10]
    if isinstance(value, Decimal):
        return float(value)
    if isinstance(value, float):
        return round(value, 3)
    return value


def tidy(obj):
    if isinstance(obj, list):
        return [tidy(v) for v in obj]
    if isinstance(obj, dict):
        return {k: tidy(v) for k, v in obj.items()}
    return clean(obj)


official_dates = [r["score_date"] for r in rows(
    "select distinct score_date from main.renewal_scores where is_official order by 1")]

# each member's renewal chance on every October 1 it was scored, in date order
history = {}
for r in rows("""
    select account_id, score_date, 1 - lapse_probability as chance
    from main.renewal_scores
    where is_official
      and account_id in (select account_id from main.member_risk_today)
    order by account_id, score_date
"""):
    history.setdefault(r["account_id"], {})[r["score_date"]] = r["chance"]

members = rows("select * from main.member_risk_today order by renewal_chance, account_id")
for m in members:
    m["history"] = [history.get(m["account_id"], {}).get(d) for d in official_dates]
    m["reasons"] = [r for r in (m.pop("reason_1"), m.pop("reason_2"), m.pop("reason_3")) if r]

member_columns = [c for c in members[0] if c not in ("score_date", "official_score_date")]

# the band cutoffs on today's scores, so the simulator places a made-up member the same way
cutoffs = rows("""
    select
        min(case when risk_band = 'High' then lapse_probability end) as high_from,
        min(case when risk_band in ('High', 'Elevated') then lapse_probability end) as elevated_from
    from main.renewal_scores
    where is_current
""")[0]

latest_year = rows("select max(trained_through_year) as y from main.renewal_model_coefficients")[0]["y"]
inputs = [r["feature"] for r in rows("select feature from main_seeds.renewal_model_inputs order by input_order")]
averages = rows(f"""
    select segment, {", ".join(f"avg({i}) as {i}" for i in inputs)}
    from main.renewal_features
    where score_date = (select max(score_date) from main.renewal_scores where is_current)
    group by 1
""")

# prospects, columns once like the members
prospects = rows("select * from main.prospect_pipeline_today order by pipeline_rank")
prospect_columns = list(prospects[0])

# join rates by each lookalike signal, from the settled October 1 lists the current scores learned from
window = rows("""
    select trained_from, trained_through from main.prospect_scores
    where score_date = (select max(score_date) from main.prospect_scores) limit 1
""")[0]
signals = rows("""
    with settled as (
        select * from main.prospect_snapshots
        where is_official and is_settled and score_date between ? and ?
    )
    select 'People engaged' as signal, people_engaged_band as value, member_type as segment,
           count(*) as prospects, sum(joined_within_year) as joins
    from settled group by all
    union all
    select 'Events', case when has_event_registration then 'Registered for an event' else 'No events' end,
           member_type, count(*), sum(joined_within_year)
    from settled group by all
    union all
    select 'Last active', case when is_active_last_90_days then 'In the last 90 days' else 'Quiet for 90 days' end,
           member_type, count(*), sum(joined_within_year)
    from settled group by all
    order by 1, 2, 3
""", window["trained_from"], window["trained_through"])

newest_class = rows("""
    select join_date, count(*) as joined from main.onboarding_milestones
    where join_date = (select max(join_date) from main.onboarding_milestones) group by 1
""")[0]

data = {
    "as_of": rows("select max(score_date) as d from main.renewal_scores")[0]["d"],
    "official_date": official_dates[-1],
    "official_dates": official_dates,
    # columns once, then one list per member, to keep the file small
    "member_columns": member_columns,
    "members": [[m[c] for c in member_columns] for m in members],
    "expected": rows("select * from main.expected_lapses order by score_date, segment"),
    "band_outcomes": rows("select * from main.risk_band_outcomes order by score_date, segment, risk_band"),
    "survival": rows("""
        select join_fiscal_year, score_date, october_number, joined, still_members, share_still_members
        from main.membership_survival_by_cohort
        order by join_fiscal_year, score_date
    """),
    "backtest": rows("select * from main.renewal_model_backtest order by holdout_year, segment, risk_decile"),
    "prospect_columns": prospect_columns,
    "prospects": [[p[c] for c in prospect_columns] for p in prospects],
    "prospect_backtest": rows("select * from main.prospect_backtest order by score_year, join_decile"),
    "prospect_signals": signals,
    "prospect_window": window,
    "newest_class": newest_class,
    "onboarding": rows("select * from main.onboarding_today order by steps_behind desc, join_date, account_name"),
    "onboarding_steps": rows("select * from main.onboarding_step_impact order by segment, step"),
    "onboarding_steps_taken": rows("select * from main.onboarding_steps_taken order by segment, steps_taken"),
    "onboarding_by_year": rows("""
        select join_fiscal_year, coalesce(segment, 'all') as segment, count(*) as new_members, sum(renewed_first_time) as renewed,
               avg(renewed_first_time) as renewal_rate
        from main.onboarding_milestones where is_settled group by grouping sets ((join_fiscal_year, segment), (join_fiscal_year))
        order by 1, 2
    """),
    "model": {
        "trained_through_year": latest_year,
        "cutoffs": cutoffs,
        "inputs": rows("""
            select feature, input_order, description, reason_when_high, reason_when_low
            from main_seeds.renewal_model_inputs order by input_order
        """),
        "weights": rows("""
            select segment, input_name, weight, odds_ratio
            from main.renewal_model_coefficients
            where fold = 'final' and trained_through_year = ?
            order by segment, input_order
        """, latest_year),
        "averages": averages,
    },
}

out = ROOT / "docs" / "data.json"
out.parent.mkdir(exist_ok=True)
out.write_text(json.dumps(tidy(data), separators=(",", ":"), sort_keys=True))
print(f"wrote {out.relative_to(ROOT)} ({out.stat().st_size // 1024} KB), "
      f"{len(members)} members, {len(prospects)} prospects")
