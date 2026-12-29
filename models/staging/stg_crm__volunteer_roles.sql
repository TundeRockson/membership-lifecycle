with

source as (

    select * from {{ source('crm', 'volunteer_roles') }}

),

model_fields as (

    select
        -- ids
        contact_id,

        -- strings
        role_type,
        role_name,

        -- dates
        start_date::date as role_start_date,
        end_date::date as role_end_date

    from source

)

select * from model_fields
