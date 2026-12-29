-- One row per tracked action a contact took, tied back to their account.
-- Grain: one row per contact action.

with

-- imports

contacts as (

    select * from {{ ref('stg_crm__contacts') }}

),

events as (

    select * from {{ ref('stg_crm__events') }}

),

event_registrations as (

    select * from {{ ref('stg_crm__event_registrations') }}

),

portal_logins as (

    select * from {{ ref('stg_crm__portal_logins') }}

),

email_events as (

    select * from {{ ref('stg_crm__email_events') }}

),

-- one shape for every kind of action

registrations as (

    select
        event_registrations.registration_id as activity_id,
        event_registrations.contact_id,
        events.event_type as activity_type,
        events.event_start_date as activity_date
    from event_registrations
    inner join events
        on events.event_id = event_registrations.event_id

),

logins as (

    select
        login_id as activity_id,
        contact_id,
        'portal_login' as activity_type,
        logged_in_at::date as activity_date
    from portal_logins

),

emails as (

    select
        email_event_id as activity_id,
        contact_id,
        'email_' || email_event_type as activity_type,
        occurred_at::date as activity_date
    from email_events

),

unioned as (

    select * from registrations
    union all
    select * from logins
    union all
    select * from emails

),

final as (

    select
        unioned.activity_id,
        unioned.contact_id,
        contacts.account_id,
        unioned.activity_type,
        unioned.activity_date
    from unioned
    inner join contacts
        on contacts.contact_id = unioned.contact_id

)

select * from final
