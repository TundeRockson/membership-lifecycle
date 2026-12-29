-- An account can't hold two live memberships on the same day.

select
    a.account_id,
    a.membership_id,
    b.membership_id as overlapping_membership_id
from {{ ref('membership_cycles') }} as a
inner join {{ ref('membership_cycles') }} as b
    on b.account_id = a.account_id
   and b.membership_id > a.membership_id
   and b.cycle_start_date <= a.cycle_end_date
   and a.cycle_start_date <= b.cycle_end_date
where a.is_live
  and b.is_live
