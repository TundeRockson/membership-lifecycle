-- Every current member with today's renewal chance next to its official October 1 score.
-- This is the list the membership team works from.
-- Grain: one row per member account.

with

-- imports

renewal_scores as (

    select * from {{ ref('renewal_scores') }}

),

renewal_features as (

    select * from {{ ref('renewal_features') }}

),

renewal_score_reasons as (

    select * from {{ ref('renewal_score_reasons') }}

),

accounts as (

    select * from {{ ref('stg_crm__accounts') }}

),

contacts as (

    select * from {{ ref('stg_crm__contacts') }}

),

today as (

    select * from renewal_scores where is_current

),

official as (

    select *
    from renewal_scores
    where is_official
      and score_date = (select max(score_date) from renewal_scores where is_official)

),

reasons as (

    select
        score_row_id,
        max(case when reason_rank = 1 then reason end) as reason_1,
        max(case when reason_rank = 2 then reason end) as reason_2,
        max(case when reason_rank = 3 then reason end) as reason_3
    from renewal_score_reasons
    where reason_rank <= 3
      and risk_push > 0
    group by 1

),

contact_counts as (

    select account_id, count(*) as contacts
    from contacts
    group by 1

),

final as (

    select
        today.account_id,
        accounts.account_name,
        today.segment,
        accounts.dues_tier,
        accounts.region,
        renewal_features.tenure_years,
        coalesce(contact_counts.contacts, 0) as contacts,

        -- scores
        today.score_date,
        1 - today.lapse_probability as renewal_chance,
        today.risk_band,
        official.score_date as official_score_date,
        1 - official.lapse_probability as official_renewal_chance,
        official.risk_band as official_risk_band,
        official.lapse_probability - today.lapse_probability as change_since_official,

        -- reasons
        reasons.reason_1,
        reasons.reason_2,
        reasons.reason_3,

        -- what the model saw today
        round(exp(renewal_features.conference_attendees_log) - 1)::int as conference_attendees_12m,
        round(exp(renewal_features.program_attendees_log) - 1)::int as program_attendees_12m,
        round(exp(renewal_features.engaged_people_log) - 1)::int as engaged_people_12m,
        renewal_features.has_login_6m = 1 as has_login_6m,
        renewal_features.has_email_click_6m = 1 as has_email_click_6m,
        renewal_features.has_council_role = 1 or renewal_features.has_committee_role = 1 as has_volunteer_role,
        renewal_features.rep_changed_12m = 1 as rep_changed_12m,
        renewal_features.paid_late = 1 as paid_late
    from today
    inner join accounts
        on accounts.account_id = today.account_id
    inner join renewal_features
        on renewal_features.score_row_id = today.score_row_id
    left join official
        on official.account_id = today.account_id
    left join reasons
        on reasons.score_row_id = today.score_row_id
    left join contact_counts
        on contact_counts.account_id = today.account_id

)

select * from final
