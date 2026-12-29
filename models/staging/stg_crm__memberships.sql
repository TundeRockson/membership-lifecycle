with

source as (

    select * from {{ source('crm', 'memberships') }}

),

model_fields as (

    select
        -- ids
        membership_id,
        account_id,

        -- strings
        plan_name,
        invoice_status,

        -- numerics
        amount_due::decimal(12, 2) as amount_due,

        -- dates
        cycle_start_date::date as cycle_start_date,
        cycle_end_date::date as cycle_end_date,

        -- timestamps
        paid_at::timestamp as paid_at,
        cancelled_at::timestamp as cancelled_at,
        created_at::timestamp as src_created_at

    from source

)

select * from model_fields
