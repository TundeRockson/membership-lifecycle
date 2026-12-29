-- The dates members are scored on: October 1 each year, predicting the next July 1 renewal.
-- Grain: one row per score date.

with

dates as (

    select
        make_date(score_year::int, {{ var('official_score_month') }}, 1) as score_date
    from range(2017, extract(year from {{ as_of_date() }})::int + 1) as years (score_year)

),

final as (

    select
        score_date,
        -- the renewal this score predicts
        make_date(extract(year from score_date)::int + 1, 7, 1) as renewal_date
    from dates
    where score_date <= {{ as_of_date() }}

)

select * from final
