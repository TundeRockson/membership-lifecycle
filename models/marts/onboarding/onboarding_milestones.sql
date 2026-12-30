-- What each new member did in its first months, and whether it renewed at its first renewal.
-- Only joins from July 2016 on, when activity tracking began.
-- Grain: one row per new membership (an account's first cycle).

with

-- imports

membership_cycles as (

    select * from {{ ref('membership_cycles') }}

),

activity_log as (

    select * from {{ ref('int_activity_log') }}

),

contacts as (

    select * from {{ ref('stg_crm__contacts') }}

),

volunteer_roles as (

    select * from {{ ref('stg_crm__volunteer_roles') }}

),

accounts as (

    select * from {{ ref('stg_crm__accounts') }}

),

joins as (

    select
        membership_id,
        account_id,
        cycle_start_date as join_date,
        cycle_start_date + interval 1 year as first_renewal_date
    from membership_cycles
    where membership_status = 'New'
      and cycle_start_date >= date '2016-07-01'

),

-- activity on or after the join date only; what a prospect did before joining isn't onboarding
first_steps as (

    select
        joins.membership_id,
        min(case when activity_log.activity_type = 'portal_login' then activity_log.activity_date end) as first_login_date,
        min(case when activity_log.activity_type in ('conference', 'program') then activity_log.activity_date end) as first_event_date,
        min(case when activity_log.activity_type = 'email_click' then activity_log.activity_date end) as first_email_click_date
    from joins
    inner join activity_log
        on activity_log.account_id = joins.account_id
       and activity_log.activity_date >= joins.join_date
       and activity_log.activity_date < joins.first_renewal_date
    group by 1

),

-- the day a second person at the organization first did anything
people_first_seen as (

    select
        joins.membership_id,
        activity_log.contact_id,
        min(activity_log.activity_date) as first_seen_date
    from joins
    inner join activity_log
        on activity_log.account_id = joins.account_id
       and activity_log.activity_date >= joins.join_date
       and activity_log.activity_date < joins.first_renewal_date
    group by 1, 2

),

second_person as (

    select
        membership_id,
        first_seen_date as second_person_date
    from (
        select
            *,
            row_number() over (partition by membership_id order by first_seen_date, contact_id) as person_number
        from people_first_seen
    )
    where person_number = 2

),

first_seat as (

    select
        joins.membership_id,
        min(volunteer_roles.role_start_date) as first_volunteer_seat_date
    from joins
    inner join contacts
        on contacts.account_id = joins.account_id
    inner join volunteer_roles
        on volunteer_roles.contact_id = contacts.contact_id
       and volunteer_roles.role_start_date >= joins.join_date
       and volunteer_roles.role_start_date < joins.first_renewal_date
    group by 1

),

-- same rule as the renewal model: lapsed when no live cycle starts in the renewal year and a Terminated one does
first_renewal as (

    select
        joins.membership_id,
        bool_or(membership_cycles.is_live) as has_live_cycle,
        bool_or(membership_cycles.is_terminated) as has_terminated_cycle
    from joins
    inner join membership_cycles
        on membership_cycles.account_id = joins.account_id
       and not membership_cycles.is_migration_leftover
       and membership_cycles.cycle_start_date >= joins.first_renewal_date
       and membership_cycles.cycle_start_date < joins.first_renewal_date + interval 1 year
    group by 1

),

final as (

    select
        joins.membership_id,
        joins.account_id,
        accounts.account_name,
        accounts.member_type as segment,
        accounts.dues_tier,
        joins.join_date,
        {{ fiscal_year('joins.join_date') }} as join_fiscal_year,
        joins.first_renewal_date,

        first_steps.first_login_date,
        first_steps.first_event_date,
        first_steps.first_email_click_date,
        second_person.second_person_date,
        first_seat.first_volunteer_seat_date,

        date_diff('day', joins.join_date, first_steps.first_login_date) as days_to_login,
        date_diff('day', joins.join_date, first_steps.first_event_date) as days_to_event,
        date_diff('day', joins.join_date, first_steps.first_email_click_date) as days_to_email_click,
        date_diff('day', joins.join_date, second_person.second_person_date) as days_to_second_person,
        date_diff('day', joins.join_date, first_seat.first_volunteer_seat_date) as days_to_volunteer_seat,

        joins.first_renewal_date + interval ({{ var('outcome_settle_months') }}) month <= {{ as_of_date() }}
            and (first_renewal.has_live_cycle or first_renewal.has_terminated_cycle) as is_settled,
        case
            when joins.first_renewal_date + interval ({{ var('outcome_settle_months') }}) month <= {{ as_of_date() }}
             and (first_renewal.has_live_cycle or first_renewal.has_terminated_cycle)
            then first_renewal.has_live_cycle::int
        end as renewed_first_time
    from joins
    inner join accounts
        on accounts.account_id = joins.account_id
    left join first_steps
        on first_steps.membership_id = joins.membership_id
    left join second_person
        on second_person.membership_id = joins.membership_id
    left join first_seat
        on first_seat.membership_id = joins.membership_id
    left join first_renewal
        on first_renewal.membership_id = joins.membership_id

)

select * from final
