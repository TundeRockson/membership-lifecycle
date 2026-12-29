-- The members the team should call first this year, with the inputs driving their risk.

with

renewal_scores as (

    select * from {{ ref('renewal_scores') }}

),

renewal_features as (

    select * from {{ ref('renewal_features') }}

),

accounts as (

    select * from {{ ref('stg_crm__accounts') }}

),

final as (

    select
        accounts.account_name,
        renewal_scores.segment,
        round(renewal_scores.lapse_probability, 3) as lapse_probability,
        renewal_scores.risk_band,
        renewal_features.paid_late = 1 as paid_late,
        renewal_features.rep_changed_12m = 1 as rep_changed,
        renewal_features.has_login_6m = 0 as no_recent_logins,
        renewal_features.tenure_years
    from renewal_scores
    inner join renewal_features
        on renewal_features.score_row_id = renewal_scores.score_row_id
    inner join accounts
        on accounts.account_id = renewal_scores.account_id
    where renewal_scores.is_current
      and renewal_scores.risk_band = 'High'

)

select * from final
order by lapse_probability desc
