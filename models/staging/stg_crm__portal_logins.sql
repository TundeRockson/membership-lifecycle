with

source as (

    select * from {{ source('crm', 'portal_logins') }}

),

model_fields as (

    select
        -- ids
        login_id,
        contact_id,

        -- timestamps
        logged_in_at::timestamp as logged_in_at

    from source

)

select * from model_fields
