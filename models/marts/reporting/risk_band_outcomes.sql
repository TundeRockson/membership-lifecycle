-- How each October 1 risk band did at the next renewal. Settled renewals only.
-- Grain: one row per official score date, segment and band.

with

-- imports

renewal_scores as (

    select * from {{ ref('renewal_scores') }}

),

renewal_training as (

    select * from {{ ref('renewal_training') }}

),

final as (

    select
        renewal_scores.score_date,
        renewal_scores.renewal_date,
        renewal_scores.segment,
        renewal_scores.risk_band,
        count(*) as members,
        sum(renewal_training.lapsed) as lapsed_members,
        avg(renewal_training.lapsed) as actual_lapse_rate,
        avg(renewal_scores.lapse_probability) as predicted_lapse_rate
    from renewal_scores
    inner join renewal_training
        on renewal_training.score_row_id = renewal_scores.score_row_id
    where renewal_scores.is_official
    group by all

)

select * from final
