-- Members in their first two years with the early steps they have taken, the expected ones they
-- are behind on compared with members who renewed, and today's renewal chance.
-- Grain: one row per current member that joined in the last two years.

with

-- imports

onboarding_milestones as (

    select * from {{ ref('onboarding_milestones') }}

),

onboarding_step_impact as (

    select * from {{ ref('onboarding_step_impact') }}

),

membership_cycles as (

    select * from {{ ref('membership_cycles') }}

),

member_risk_today as (

    select * from {{ ref('member_risk_today') }}

),

recent_joins as (

    select *
    from onboarding_milestones
    where join_date > {{ as_of_date() }} - interval 2 year
      and join_date <= {{ as_of_date() }}

),

still_members as (

    select distinct account_id
    from membership_cycles
    where is_live
      and {{ as_of_date() }} between cycle_start_date and cycle_end_date

),

due_days as (

    select
        segment,
        max(case when step = 'login' then due_by_day end) as login_due_day,
        max(case when step = 'event' then due_by_day end) as event_due_day,
        max(case when step = 'email_click' then due_by_day end) as email_click_due_day,
        max(case when step = 'second_person' then due_by_day end) as second_person_due_day,
        max(case when step = 'volunteer_seat' then due_by_day end) as volunteer_seat_due_day
    from onboarding_step_impact
    group by 1

),

statused as (

    select
        recent_joins.*,
        date_diff('day', recent_joins.join_date, {{ as_of_date() }}) as days_since_join,
        case when {{ as_of_date() }} >= recent_joins.first_renewal_date then 2 else 1 end as membership_year,

        -- behind: an expected step not done by the day most renewers had done it; other steps are never behind
        case
            when recent_joins.first_login_date is not null then 'done'
            when date_diff('day', recent_joins.join_date, {{ as_of_date() }}) > due_days.login_due_day then 'behind'
            else 'not yet'
        end as login_status,
        case
            when recent_joins.first_event_date is not null then 'done'
            when date_diff('day', recent_joins.join_date, {{ as_of_date() }}) > due_days.event_due_day then 'behind'
            else 'not yet'
        end as event_status,
        case
            when recent_joins.first_email_click_date is not null then 'done'
            when date_diff('day', recent_joins.join_date, {{ as_of_date() }}) > due_days.email_click_due_day then 'behind'
            else 'not yet'
        end as email_click_status,
        case
            when recent_joins.second_person_date is not null then 'done'
            when date_diff('day', recent_joins.join_date, {{ as_of_date() }}) > due_days.second_person_due_day then 'behind'
            else 'not yet'
        end as second_person_status,
        case
            when recent_joins.first_volunteer_seat_date is not null then 'done'
            when date_diff('day', recent_joins.join_date, {{ as_of_date() }}) > due_days.volunteer_seat_due_day then 'behind'
            else 'not yet'
        end as volunteer_seat_status
    from recent_joins
    inner join still_members
        on still_members.account_id = recent_joins.account_id
    inner join due_days
        on due_days.segment = recent_joins.segment

),

counted as (

    select
        *,
        (login_status = 'done')::int + (event_status = 'done')::int + (email_click_status = 'done')::int
            + (second_person_status = 'done')::int + (volunteer_seat_status = 'done')::int as steps_done,
        (login_status = 'behind')::int + (event_status = 'behind')::int + (email_click_status = 'behind')::int
            + (second_person_status = 'behind')::int + (volunteer_seat_status = 'behind')::int as steps_behind
    from statused

),

final as (

    select
        counted.account_id,
        counted.account_name,
        counted.segment,
        counted.dues_tier,
        counted.join_date,
        counted.first_renewal_date,
        counted.membership_year,
        counted.days_since_join,
        counted.login_status,
        counted.event_status,
        counted.email_click_status,
        counted.second_person_status,
        counted.volunteer_seat_status,
        counted.steps_done,
        counted.steps_behind,
        case
            when counted.steps_behind >= 2 then 'Falling behind'
            when counted.steps_behind = 1 then 'One step behind'
            else 'On track'
        end as onboarding_status,
        member_risk_today.renewal_chance,
        member_risk_today.risk_band
    from counted
    left join member_risk_today
        on member_risk_today.account_id = counted.account_id

)

select * from final
