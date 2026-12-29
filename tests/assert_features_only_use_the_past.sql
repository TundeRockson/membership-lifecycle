-- Guards against leakage: no feature row may count activity dated after its score date.
-- Recounts attendees from the log, bounded by the score date, and compares.

with

renewal_features as (

    select * from {{ ref('renewal_features') }}

),

activity_log as (

    select * from {{ ref('int_activity_log') }}

),

recounted as (

    select
        renewal_features.score_row_id,
        any_value(renewal_features.engaged_people_log) as engaged_people_log,
        ln(1 + count(distinct activity_log.contact_id)) as engaged_people_log_recounted
    from renewal_features
    left join activity_log
        on activity_log.account_id = renewal_features.account_id
       and activity_log.activity_date > renewal_features.score_date - interval 12 month
       and activity_log.activity_date <= renewal_features.score_date
    group by 1

)

select *
from recounted
where abs(engaged_people_log - engaged_people_log_recounted) > 1e-9
