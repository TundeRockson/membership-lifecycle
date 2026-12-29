with

source as (

    select * from {{ source('crm', 'email_events') }}

),

model_fields as (

    select
        -- ids
        email_event_id,
        contact_id,
        campaign_id,

        -- strings
        event_type as email_event_type,

        -- timestamps
        occurred_at::timestamp as occurred_at

    from source

)

select * from model_fields
