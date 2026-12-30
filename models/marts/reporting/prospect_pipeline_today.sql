-- Today's prospects, best chance of joining first, with who is engaging and why now is a good time.
-- Grain: one row per prospect account.

with

-- imports

prospect_scores as (

    select * from {{ ref('prospect_scores') }}

),

accounts as (

    select * from {{ ref('stg_crm__accounts') }}

),

contacts as (

    select * from {{ ref('stg_crm__contacts') }}

),

activity_log as (

    select * from {{ ref('int_activity_log') }}

),

event_registrations as (

    select * from {{ ref('stg_crm__event_registrations') }}

),

events as (

    select * from {{ ref('stg_crm__events') }}

),

today as (

    select *
    from prospect_scores
    where score_date = {{ as_of_date() }}

),

last_official as (

    select account_id, join_chance as official_join_chance
    from prospect_scores
    where score_date = (select max(score_date) from prospect_scores where is_official)

),

-- the people doing the engaging, busiest first
people as (

    select
        today.account_id,
        contacts.contact_id,
        contacts.job_title,
        count(*) as actions,
        max(activity_log.activity_date) as last_seen
    from today
    inner join activity_log
        on activity_log.account_id = today.account_id
       and activity_log.activity_date > today.score_date - interval 12 month
       and activity_log.activity_date <= today.score_date
    inner join contacts
        on contacts.contact_id = activity_log.contact_id
    group by today.account_id, contacts.contact_id, contacts.job_title

),

people_listed as (

    select
        account_id,
        string_agg(job_title, ', ' order by actions desc, last_seen desc, contact_id) as engaged_titles
    from people
    group by 1

),

latest_event as (

    select account_id, event_name, event_start_date
    from (
        select
            today.account_id,
            events.event_name,
            events.event_start_date,
            row_number() over (
                partition by today.account_id order by events.event_start_date desc, events.event_name
            ) as event_number
        from today
        inner join contacts
            on contacts.account_id = today.account_id
        inner join event_registrations
            on event_registrations.contact_id = contacts.contact_id
        inner join events
            on events.event_id = event_registrations.event_id
           and events.event_start_date > today.score_date - interval 12 month
           and events.event_start_date <= today.score_date
    )
    where event_number = 1

),

final as (

    select
        today.account_id,
        accounts.account_name,
        today.member_type as segment,
        today.region,
        today.pipeline_rank,
        today.join_chance,
        last_official.official_join_chance,
        today.lookalike_group,
        today.similar_prospects,
        today.similar_joins,
        today.engaged_people,
        today.event_registrations,
        today.email_clicks,
        today.last_activity_date,
        today.days_since_last_activity,
        people_listed.engaged_titles,
        latest_event.event_name as latest_event_name,
        latest_event.event_start_date as latest_event_date,

        -- why now, in plain words, strongest first
        list_filter([
            case when today.engaged_people >= 2
                 then today.engaged_people || ' people engaged in the last 12 months' end,
            case when latest_event.event_name is not null
                 then 'Registered for ' || latest_event.event_name end,
            case when today.days_since_last_activity <= 30 then 'Active in the last 30 days'
                 when today.days_since_last_activity <= 90 then 'Active in the last 90 days' end,
            case when today.email_clicks >= 3
                 then 'Clicked ' || today.email_clicks || ' newsletter links' end
        ], lambda reason: reason is not null) as reasons
    from today
    inner join accounts
        on accounts.account_id = today.account_id
    left join last_official
        on last_official.account_id = today.account_id
    left join people_listed
        on people_listed.account_id = today.account_id
    left join latest_event
        on latest_event.account_id = today.account_id

)

select * from final
