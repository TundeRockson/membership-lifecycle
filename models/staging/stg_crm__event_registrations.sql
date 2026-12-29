with

source as (

    select * from {{ source('crm', 'event_registrations') }}

),

model_fields as (

    select
        -- ids
        registration_id,
        contact_id,
        event_id,

        -- strings
        registration_status,

        -- timestamps
        registered_at::timestamp as registered_at

    from source

),

filtered_out_cancelled_records as (

    select *
    from model_fields
    where registration_status = 'confirmed'

)

select * from filtered_out_cancelled_records
