-- Organizations that have never been members, engaging in the 12 months before each score date,
-- described by what they were doing then and labelled with whether they joined within a year.
-- Grain: one row per prospect account per score date.

with

-- imports

score_dates as (

    select * from {{ ref('int_score_dates') }}

),

accounts as (

    select * from {{ ref('stg_crm__accounts') }}

),

membership_cycles as (

    select * from {{ ref('membership_cycles') }}

),

activity_log as (

    select * from {{ ref('int_activity_log') }}

),

first_joins as (

    select
        account_id,
        min(cycle_start_date) as first_join_date
    from membership_cycles
    where not is_migration_leftover
    group by 1

),

-- never a member on or before the score date
prospects_on_date as (

    select
        score_dates.score_date,
        score_dates.is_official,
        accounts.account_id,
        accounts.member_type,
        accounts.region,
        first_joins.first_join_date
    from score_dates
    cross join accounts
    left join first_joins
        on first_joins.account_id = accounts.account_id
    where first_joins.first_join_date is null
       or first_joins.first_join_date > score_dates.score_date

),

activity_12m as (

    select
        prospects_on_date.account_id,
        prospects_on_date.score_date,
        count(distinct activity_log.contact_id) as engaged_people,
        count(case when activity_log.activity_type in ('conference', 'program') then 1 end) as event_registrations,
        count(case when activity_log.activity_type = 'email_click' then 1 end) as email_clicks,
        max(activity_log.activity_date) as last_activity_date
    from prospects_on_date
    inner join activity_log
        on activity_log.account_id = prospects_on_date.account_id
       and activity_log.activity_date > prospects_on_date.score_date - interval 12 month
       and activity_log.activity_date <= prospects_on_date.score_date
    group by 1, 2

),

described as (

    select
        prospects_on_date.*,
        activity_12m.engaged_people,
        activity_12m.event_registrations,
        activity_12m.email_clicks,
        activity_12m.last_activity_date,
        date_diff('day', activity_12m.last_activity_date, prospects_on_date.score_date) as days_since_last_activity,
        case
            when activity_12m.engaged_people >= 3 then '3 or more people'
            when activity_12m.engaged_people = 2 then '2 people'
            else '1 person'
        end as people_engaged_band,
        activity_12m.event_registrations > 0 as has_event_registration,
        date_diff('day', activity_12m.last_activity_date, prospects_on_date.score_date) <= 90 as is_active_last_90_days
    from prospects_on_date
    inner join activity_12m
        on activity_12m.account_id = prospects_on_date.account_id
       and activity_12m.score_date = prospects_on_date.score_date

),

final as (

    select
        account_id || '-' || strftime(score_date, '%Y%m%d') as snapshot_id,
        account_id,
        score_date,
        is_official,
        member_type,
        region,
        engaged_people,
        event_registrations,
        email_clicks,
        last_activity_date,
        days_since_last_activity,
        people_engaged_band,
        has_event_registration,
        is_active_last_90_days,
        -- prospects that look alike on these four things share a join rate
        concat_ws(' | ',
            member_type,
            people_engaged_band,
            case when has_event_registration then 'registered for an event' else 'no events' end,
            case when is_active_last_90_days then 'active in the last 90 days' else 'quiet for 90 days' end
        ) as lookalike_group,
        first_join_date,
        score_date + interval 12 month <= {{ as_of_date() }} as is_settled,
        case
            when score_date + interval 12 month <= {{ as_of_date() }}
            then coalesce(first_join_date <= score_date + interval 12 month, false)::int
        end as joined_within_year
    from described

)

select * from final
