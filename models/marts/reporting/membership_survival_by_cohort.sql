-- Share of each joining class still a member on every October 1 since it joined.
-- Once a member's membership lapses it stays out of the count, even if it rejoins later.
-- Grain: one row per join year per October 1.

with

-- imports

membership_cycles as (

    select * from {{ ref('membership_cycles') }}

),

accounts as (

    select * from {{ ref('stg_crm__accounts') }}

),

score_dates as (

    select * from {{ ref('int_score_dates') }}

),

-- join year by the fiscal year starting July 1
cohorts as (

    select
        account_id,
        original_join_date,
        extract(year from original_join_date)::int
            + (extract(month from original_join_date) >= 7)::int as join_fiscal_year
    from accounts

),

checks as (

    select
        cohorts.account_id,
        cohorts.join_fiscal_year,
        score_dates.score_date,
        exists (
            select 1
            from membership_cycles
            where membership_cycles.account_id = cohorts.account_id
              and membership_cycles.is_live
              and score_dates.score_date between membership_cycles.cycle_start_date
                                             and membership_cycles.cycle_end_date
        ) as is_member
    from cohorts
    inner join score_dates
        on score_dates.is_official
       and score_dates.score_date >= cohorts.original_join_date

),

unbroken as (

    select
        *,
        row_number() over (partition by account_id order by score_date) as october_number,
        bool_and(is_member) over (
            partition by account_id order by score_date
            rows between unbounded preceding and current row
        ) as still_in
    from checks

),

final as (

    select
        join_fiscal_year,
        score_date,
        -- 1 for the first October 1 after joining
        min(october_number) as october_number,
        count(*) as joined,
        count_if(still_in) as still_members,
        count_if(still_in) / count(*) as share_still_members
    from unbroken
    where join_fiscal_year >= 2018
    group by 1, 2

)

select * from final
