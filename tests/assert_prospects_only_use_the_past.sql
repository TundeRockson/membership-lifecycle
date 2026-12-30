-- Guards against leakage in the prospect list, two ways: a snapshot may not count activity after
-- its score date, and a join rate may not learn from a snapshot whose year wasn't over yet.

with

prospect_scores as (

    select * from {{ ref('prospect_scores') }}

),

activity_log as (

    select * from {{ ref('int_activity_log') }}

),

recounted as (

    select
        prospect_scores.snapshot_id,
        any_value(prospect_scores.engaged_people) as engaged_people,
        count(distinct activity_log.contact_id) as engaged_people_recounted
    from prospect_scores
    left join activity_log
        on activity_log.account_id = prospect_scores.account_id
       and activity_log.activity_date > prospect_scores.score_date - interval 12 month
       and activity_log.activity_date <= prospect_scores.score_date
    group by 1

)

select snapshot_id, 'counts activity after the score date' as problem
from recounted
where engaged_people <> engaged_people_recounted

union all

select snapshot_id, 'learned from an unsettled year' as problem
from prospect_scores
where trained_through + interval 12 month > score_date
