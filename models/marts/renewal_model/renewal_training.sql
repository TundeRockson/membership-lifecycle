-- What the renewal model learns from: score rows whose renewal outcome is known.
-- lapsed = 1 when no live cycle starts in the renewal's fiscal year and a Terminated one does.
-- A year with neither has no known outcome and is left out.
-- An outcome counts as known outcome_settle_months after the renewal date.
-- Grain: one row per member account per score date.

with

-- imports

renewal_features as (

    select * from {{ ref('renewal_features') }}

),

membership_cycles as (

    select * from {{ ref('membership_cycles') }}

),

outcomes as (

    select
        renewal_features.score_row_id,
        bool_or(membership_cycles.is_live) as has_live_cycle,
        bool_or(membership_cycles.is_terminated) as has_terminated_cycle
    from renewal_features
    inner join membership_cycles
        on membership_cycles.account_id = renewal_features.account_id
       and not membership_cycles.is_migration_leftover
       and membership_cycles.cycle_start_date >= renewal_features.renewal_date
       and membership_cycles.cycle_start_date < renewal_features.renewal_date + interval 1 year
    group by 1

),

final as (

    select
        renewal_features.*,
        extract(year from renewal_features.renewal_date)::int as renewal_cycle_start_year,
        (not outcomes.has_live_cycle)::int as lapsed
    from renewal_features
    inner join outcomes
        on outcomes.score_row_id = renewal_features.score_row_id
    where renewal_features.is_official
      and (outcomes.has_live_cycle or outcomes.has_terminated_cycle)
      and renewal_features.renewal_date
        + interval ({{ var('outcome_settle_months') }}) month <= {{ as_of_date() }}

)

select * from final
