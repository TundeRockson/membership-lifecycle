-- Lapse risk for every member on every score date, from the latest final model.
-- The newest score date is what the membership team works from.
-- Grain: one row per member account per score date.

with

-- imports

renewal_features as (

    select * from {{ ref('renewal_features') }}

),

renewal_model_coefficients as (

    select * from {{ ref('renewal_model_coefficients') }}

),

latest_weights as (

    select
        model_id,
        segment,
        list(weight order by input_order) as weights
    from renewal_model_coefficients
    where fold = 'final'
      and trained_through_year = (
          select max(trained_through_year) from renewal_model_coefficients
      )
    group by 1, 2

),

scored as (

    select
        renewal_features.score_row_id,
        renewal_features.account_id,
        renewal_features.segment,
        renewal_features.score_date,
        renewal_features.renewal_date,
        latest_weights.model_id,
        1 / (1 + exp(-list_dot_product(
            latest_weights.weights,
            {{ renewal_model_input_list('renewal_features') }}
        ))) as lapse_probability
    from renewal_features
    inner join latest_weights
        on latest_weights.segment = renewal_features.segment

),

final as (

    select
        score_row_id,
        account_id,
        segment,
        score_date,
        renewal_date,
        model_id,
        lapse_probability,
        ntile(10) over (partition by score_date order by lapse_probability desc) as risk_decile,
        case
            when ntile(10) over (partition by score_date order by lapse_probability desc) = 1 then 'High'
            when ntile(10) over (partition by score_date order by lapse_probability desc) <= 3 then 'Elevated'
            else 'Typical'
        end as risk_band,
        score_date = max(score_date) over () as is_current
    from scored

)

select * from final
