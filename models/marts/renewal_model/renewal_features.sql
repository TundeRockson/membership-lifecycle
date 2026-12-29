-- What each member looked like on each score date (each October 1, plus today): the inputs the renewal model reads.
-- Only what was known on the score date is used.
-- Grain: one row per member account per score date.

with

-- imports

score_dates as (

    select * from {{ ref('int_score_dates') }}

),

membership_cycles as (

    select * from {{ ref('membership_cycles') }}

),

accounts as (

    select * from {{ ref('stg_crm__accounts') }}

),

activity_log as (

    select * from {{ ref('int_activity_log') }}

),

rep_history as (

    select * from {{ ref('stg_crm__account_rep_history') }}

),

volunteer_roles as (

    select * from {{ ref('stg_crm__volunteer_roles') }}

),

contacts as (

    select * from {{ ref('stg_crm__contacts') }}

),

-- accounts holding a live membership on the score date
members_on_date as (

    select
        score_dates.score_date,
        score_dates.renewal_date,
        score_dates.is_official,
        membership_cycles.account_id,
        membership_cycles.membership_status as current_status,
        -- late if unpaid at cycle start, judged only from what was known on the score date
        membership_cycles.paid_at is null
            or membership_cycles.paid_at::date > membership_cycles.cycle_start_date
            or membership_cycles.paid_at::date > score_dates.score_date as is_paid_late
    from score_dates
    inner join membership_cycles
        on membership_cycles.is_live
       and score_dates.score_date between membership_cycles.cycle_start_date
                                      and membership_cycles.cycle_end_date

),

activity_12m as (

    select
        members_on_date.account_id,
        members_on_date.score_date,
        count(distinct case when activity_log.activity_type = 'conference'
                            then activity_log.contact_id end) as conference_attendees,
        count(distinct case when activity_log.activity_type = 'program'
                            then activity_log.contact_id end) as program_attendees,
        count(distinct activity_log.contact_id) as engaged_people,
        bool_or(activity_log.activity_type = 'portal_login'
                and activity_log.activity_date > members_on_date.score_date - interval 6 month) as has_login_6m,
        bool_or(activity_log.activity_type = 'email_click'
                and activity_log.activity_date > members_on_date.score_date - interval 6 month) as has_email_click_6m
    from members_on_date
    inner join activity_log
        on activity_log.account_id = members_on_date.account_id
       and activity_log.activity_date > members_on_date.score_date - interval 12 month
       and activity_log.activity_date <= members_on_date.score_date
    group by 1, 2

),

-- a new primary rep in the last year; an account's first rep is not a change
rep_changes as (

    select account_id, valid_from
    from (
        select
            *,
            row_number() over (partition by account_id order by valid_from) as rep_number
        from rep_history
    )
    where rep_number > 1

),

rep_changed as (

    select distinct
        members_on_date.account_id,
        members_on_date.score_date
    from members_on_date
    inner join rep_changes
        on rep_changes.account_id = members_on_date.account_id
       and rep_changes.valid_from::date > members_on_date.score_date - interval 12 month
       and rep_changes.valid_from::date <= members_on_date.score_date

),

roles_on_date as (

    select
        members_on_date.account_id,
        members_on_date.score_date,
        bool_or(volunteer_roles.role_type = 'board') as has_council_role,
        bool_or(volunteer_roles.role_type = 'committee') as has_committee_role
    from members_on_date
    inner join contacts
        on contacts.account_id = members_on_date.account_id
    inner join volunteer_roles
        on volunteer_roles.contact_id = contacts.contact_id
       and members_on_date.score_date between volunteer_roles.role_start_date
                                          and volunteer_roles.role_end_date
    group by 1, 2

),

final as (

    select
        members_on_date.account_id || '-' || strftime(members_on_date.score_date, '%Y%m%d') as score_row_id,
        members_on_date.account_id,
        members_on_date.score_date,
        members_on_date.renewal_date,
        members_on_date.is_official,
        accounts.member_type as segment,
        accounts.dues_tier,
        date_diff('year', accounts.original_join_date, members_on_date.renewal_date) as tenure_years,

        -- model inputs, all numeric
        ln(1 + coalesce(activity_12m.conference_attendees, 0))::double as conference_attendees_log,
        ln(1 + coalesce(activity_12m.program_attendees, 0))::double as program_attendees_log,
        ln(1 + coalesce(activity_12m.engaged_people, 0))::double as engaged_people_log,
        coalesce(activity_12m.has_login_6m, false)::int::double as has_login_6m,
        coalesce(activity_12m.has_email_click_6m, false)::int::double as has_email_click_6m,
        coalesce(roles_on_date.has_council_role, false)::int::double as has_council_role,
        coalesce(roles_on_date.has_committee_role, false)::int::double as has_committee_role,
        (rep_changed.account_id is not null)::int::double as rep_changed_12m,
        members_on_date.is_paid_late::int::double as paid_late,
        (date_diff('year', accounts.original_join_date, members_on_date.renewal_date) < 2)::int::double as tenure_under_2,
        (date_diff('year', accounts.original_join_date, members_on_date.renewal_date) between 2 and 4)::int::double as tenure_2_to_5,
        (accounts.dues_tier = 'small_firm')::int::double as tier_small_firm,
        (accounts.dues_tier = 'nonprofit')::int::double as tier_nonprofit,
        (members_on_date.current_status = 'New')::int::double as first_cycle
    from members_on_date
    inner join accounts
        on accounts.account_id = members_on_date.account_id
    left join activity_12m
        on activity_12m.account_id = members_on_date.account_id
       and activity_12m.score_date = members_on_date.score_date
    left join rep_changed
        on rep_changed.account_id = members_on_date.account_id
       and rep_changed.score_date = members_on_date.score_date
    left join roles_on_date
        on roles_on_date.account_id = members_on_date.account_id
       and roles_on_date.score_date = members_on_date.score_date

)

select * from final
