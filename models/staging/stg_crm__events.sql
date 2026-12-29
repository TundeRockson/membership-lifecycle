with

source as (

    select * from {{ source('crm', 'events') }}

),

model_fields as (

    select
        -- ids
        event_id,

        -- strings
        event_name,
        event_type,

        -- dates
        start_date::date as event_start_date

    from source

)

select * from model_fields
