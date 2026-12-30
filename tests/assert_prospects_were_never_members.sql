-- A prospect on a score date must not have had a membership start on or before that date.

with

prospect_snapshots as (

    select * from {{ ref('prospect_snapshots') }}

),

membership_cycles as (

    select * from {{ ref('membership_cycles') }}

)

select prospect_snapshots.snapshot_id
from prospect_snapshots
inner join membership_cycles
    on membership_cycles.account_id = prospect_snapshots.account_id
   and not membership_cycles.is_migration_leftover
   and membership_cycles.cycle_start_date <= prospect_snapshots.score_date
