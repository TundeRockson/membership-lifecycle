-- Every membership cycle with its status in the member's history.
-- New: the account's earliest cycle on record. Reinstated: follows a Terminated cycle.
-- Renewing: any other paid cycle, even after a gap, as long as nothing was terminated between.
-- Terminated: the cycle's invoice was cancelled.
-- A record that ends before it starts is a migration leftover: kept, but never live.
-- Grain: one row per membership record.

with

-- imports

memberships as (

    select * from {{ ref('stg_crm__memberships') }}

),

flagged as (

    select
        *,
        cycle_end_date < cycle_start_date as is_migration_leftover,
        invoice_status = 'cancelled' as is_terminated
    from memberships

),

-- order the real records per account; leftovers sit outside the sequence
sequenced as (

    select
        *,
        row_number() over (
            partition by account_id order by cycle_start_date, src_created_at
        ) as cycle_number,
        lag(is_terminated) over (
            partition by account_id order by cycle_start_date, src_created_at
        ) as previous_is_terminated
    from flagged
    where not is_migration_leftover

),

statused as (

    select
        *,
        case
            when is_terminated then 'Terminated'
            when cycle_number = 1 then 'New'
            when previous_is_terminated then 'Reinstated'
            else 'Renewing'
        end as membership_status
    from sequenced

),

leftovers as (

    select
        *,
        null::bigint as cycle_number,
        null::boolean as previous_is_terminated,
        null as membership_status
    from flagged
    where is_migration_leftover

),

final as (

    select
        membership_id,
        account_id,
        plan_name,
        membership_status,
        cycle_number,
        {{ fiscal_year('cycle_start_date') }} as fiscal_year,
        cycle_start_date,
        cycle_end_date,
        invoice_status,
        amount_due,
        paid_at,
        cancelled_at,
        is_terminated,
        is_migration_leftover,
        membership_status in ('New', 'Renewing', 'Reinstated') as is_live,
        -- dues count as late once the cycle has started unpaid
        coalesce(paid_at::date > cycle_start_date, false) as is_paid_late
    from statused

    union all

    select
        membership_id,
        account_id,
        plan_name,
        membership_status,
        cycle_number,
        {{ fiscal_year('cycle_start_date') }} as fiscal_year,
        cycle_start_date,
        cycle_end_date,
        invoice_status,
        amount_due,
        paid_at,
        cancelled_at,
        is_terminated,
        is_migration_leftover,
        false as is_live,
        false as is_paid_late
    from leftovers

)

select * from final
