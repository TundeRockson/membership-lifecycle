-- Each prospect's chance of joining within a year: how often prospects in its lookalike group joined,
-- learned only from snapshots whose outcome was already known on the score date. Small groups are
-- pulled toward the overall rate so a handful of lucky joins can't top the list.
-- Grain: one row per prospect account per score date.

with

-- imports

prospect_snapshots as (

    select * from {{ ref('prospect_snapshots') }}

),

score_dates as (

    select distinct score_date from prospect_snapshots

),

-- settled October 1 snapshots from the last few years, as they were known on each score date
training as (

    select
        score_dates.score_date as scored_on,
        prospect_snapshots.lookalike_group,
        prospect_snapshots.joined_within_year,
        prospect_snapshots.score_date as trained_on
    from score_dates
    inner join prospect_snapshots
        on prospect_snapshots.is_official
       and prospect_snapshots.score_date + interval 12 month <= score_dates.score_date
       and prospect_snapshots.score_date > score_dates.score_date
           - interval ({{ var('prospect_training_years') }}) year - interval 12 month

),

overall as (

    select
        scored_on,
        avg(joined_within_year) as overall_join_rate,
        min(trained_on) as trained_from,
        max(trained_on) as trained_through
    from training
    group by 1

),

by_group as (

    select
        scored_on,
        lookalike_group,
        count(*) as similar_prospects,
        sum(joined_within_year) as similar_joins
    from training
    group by 1, 2

),

scored as (

    select
        prospect_snapshots.*,
        overall.overall_join_rate,
        overall.trained_from,
        overall.trained_through,
        coalesce(by_group.similar_prospects, 0) as similar_prospects,
        coalesce(by_group.similar_joins, 0) as similar_joins,
        (coalesce(by_group.similar_joins, 0) + {{ var('prospect_prior_weight') }} * overall.overall_join_rate)
            / (coalesce(by_group.similar_prospects, 0) + {{ var('prospect_prior_weight') }}) as join_chance
    from prospect_snapshots
    inner join overall
        on overall.scored_on = prospect_snapshots.score_date
    left join by_group
        on by_group.scored_on = prospect_snapshots.score_date
       and by_group.lookalike_group = prospect_snapshots.lookalike_group

),

final as (

    select
        *,
        row_number() over (
            partition by score_date
            order by join_chance desc, days_since_last_activity, engaged_people desc, account_id
        ) as pipeline_rank,
        ntile(10) over (
            partition by score_date
            order by join_chance desc, days_since_last_activity, engaged_people desc, account_id
        ) as join_decile
    from scored

)

select * from final
