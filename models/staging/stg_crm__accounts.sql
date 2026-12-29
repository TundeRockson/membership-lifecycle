with

source as (

    select * from {{ source('crm', 'accounts') }}

),

model_fields as (

    select
        -- ids
        account_id,

        -- strings
        account_name,
        member_type,
        dues_tier,
        region,

        -- dates
        original_join_date::date as original_join_date,

        -- timestamps
        created_at::timestamp as src_created_at

    from source

)

select * from model_fields
