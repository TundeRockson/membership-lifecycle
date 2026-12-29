with

source as (

    select * from {{ source('crm', 'account_rep_history') }}

),

model_fields as (

    select
        -- ids
        account_id,
        contact_id as rep_contact_id,

        -- timestamps
        valid_from::timestamp as valid_from

    from source

)

select * from model_fields
