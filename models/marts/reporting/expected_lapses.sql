-- Expected lapses on each score date, with a likely range and, once known, what happened.
-- Expected lapses is the sum of every member's lapse chance. The range is where the total
-- lands 95 times in 100 if each chance is right (normal approximation).
-- Grain: one row per score date per segment, with 'all' for both segments together.

with

-- imports

renewal_scores as (

    select * from {{ ref('renewal_scores') }}

),

renewal_training as (

    select * from {{ ref('renewal_training') }}

),

scored as (

    select
        renewal_scores.score_date,
        renewal_scores.is_official,
        renewal_scores.renewal_date,
        renewal_scores.segment,
        renewal_scores.lapse_probability,
        renewal_training.lapsed
    from renewal_scores
    left join renewal_training
        on renewal_training.score_row_id = renewal_scores.score_row_id

),

by_segment as (

    select
        score_date,
        is_official,
        renewal_date,
        coalesce(segment, 'all') as segment,
        count(*) as members,
        sum(lapse_probability) as expected_lapses,
        sqrt(sum(lapse_probability * (1 - lapse_probability))) as expected_lapses_sd,
        -- outcomes are known for all rows or none on a given date
        count(lapsed) = count(*) as is_settled,
        sum(lapsed) as actual_lapses
    from scored
    group by grouping sets ((score_date, is_official, renewal_date, segment),
                            (score_date, is_official, renewal_date))

),

final as (

    select
        score_date,
        is_official,
        renewal_date,
        segment,
        members,
        expected_lapses,
        greatest(0, expected_lapses - 1.96 * expected_lapses_sd) as expected_lapses_low,
        expected_lapses + 1.96 * expected_lapses_sd as expected_lapses_high,
        is_settled,
        case when is_settled then actual_lapses end as actual_lapses,
        case when is_settled then actual_lapses / members end as actual_lapse_rate
    from by_segment

)

select * from final
