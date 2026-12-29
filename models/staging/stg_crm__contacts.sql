with

source as (

    select * from {{ source('crm', 'contacts') }}

),

model_fields as (

    select
        -- ids
        contact_id,
        account_id,

        -- strings
        first_name,
        last_name,
        job_title,

        -- booleans
        is_deleted::boolean as crm_is_deleted,

        -- timestamps
        created_at::timestamp as src_created_at

    from source

),

filtered_out_deleted_records as (

    select *
    from model_fields
    where not crm_is_deleted

)

select * from filtered_out_deleted_records
