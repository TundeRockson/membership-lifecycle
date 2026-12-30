-- How the ranking did on October 1 lists whose outcome is now known. Every score already used
-- only earlier years, so each year is a test the ranking never saw.
-- Grain: one row per score year per tenth of the list, best first.

with

-- imports

prospect_scores as (

    select * from {{ ref('prospect_scores') }}

),

settled as (

    select *
    from prospect_scores
    where is_official
      and is_settled

),

by_decile as (

    select
        extract(year from score_date)::int as score_year,
        join_decile,
        count(*) as prospects,
        avg(join_chance) as predicted_join_rate,
        sum(joined_within_year) as joins,
        avg(joined_within_year) as actual_join_rate
    from settled
    group by 1, 2

),

final as (

    select
        *,
        sum(joins) over (partition by score_year) as joins_in_year,
        sum(prospects) over (partition by score_year) as prospects_in_year,
        sum(joins) over (partition by score_year) / sum(prospects) over (partition by score_year) as base_join_rate,
        sum(joins) over (partition by score_year order by join_decile)
            / nullif(sum(joins) over (partition by score_year), 0) as share_of_joins_reached
    from by_decile

)

select * from final
