-- The dates members are scored on: October 1 each year, predicting the next July 1 renewal,
-- plus the as-of date so today's score can be set against the official one.
-- Grain: one row per score date.

with

official_dates as (

    select
        make_date(score_year::int, {{ var('official_score_month') }}, 1) as score_date
    from range(2017, extract(year from {{ as_of_date() }})::int + 1) as years (score_year)

),

all_dates as (

    select score_date, true as is_official
    from official_dates
    where score_date <= {{ as_of_date() }}

    union all

    -- today, unless today is itself an official date
    select {{ as_of_date() }}::date, false
    where {{ as_of_date() }}::date not in (select score_date from official_dates)

),

final as (

    select
        score_date,
        is_official,
        -- the next July 1 after the score date is the renewal this score predicts
        make_date(
            extract(year from score_date)::int + (extract(month from score_date) >= 7)::int,
            7, 1
        ) as renewal_date
    from all_dates

)

select * from final
