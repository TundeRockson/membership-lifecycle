-- Why each member scores the way it does on its latest two score dates.
-- A reason's push is its weight times how far the member sits from the segment average.
-- Positive pushes raise lapse risk; the largest are the member's reasons.
-- Grain: one row per score row per input.

with

-- imports

renewal_features as (

    select * from {{ ref('renewal_features') }}

),

renewal_model_coefficients as (

    select * from {{ ref('renewal_model_coefficients') }}

),

renewal_model_inputs as (

    select * from {{ ref('renewal_model_inputs') }}

),

-- today and the last official date
recent_dates as (

    select score_date
    from (select distinct score_date, is_official from renewal_features)
    qualify row_number() over (partition by is_official order by score_date desc) = 1

),

inputs_long as (

    unpivot (
        select
            renewal_features.score_row_id,
            renewal_features.score_date,
            renewal_features.segment,
            {% for input in renewal_model_inputs() %}renewal_features.{{ input }}{% if not loop.last %},
            {% endif %}{% endfor %}
        from renewal_features
        inner join recent_dates
            on recent_dates.score_date = renewal_features.score_date
    )
    on {% for input in renewal_model_inputs() %}{{ input }}{% if not loop.last %}, {% endif %}{% endfor %}
    into name input_name value input_value

),

latest_weights as (

    select segment, input_name, weight
    from renewal_model_coefficients
    where fold = 'final'
      and input_name != 'intercept'
      and trained_through_year = (select max(trained_through_year) from renewal_model_coefficients)

),

deviations as (

    select
        inputs_long.score_row_id,
        inputs_long.input_name,
        inputs_long.input_value,
        latest_weights.weight,
        inputs_long.input_value - avg(inputs_long.input_value) over (
            partition by inputs_long.score_date, inputs_long.segment, inputs_long.input_name
        ) as distance_from_average
    from inputs_long
    inner join latest_weights
        on latest_weights.segment = inputs_long.segment
       and latest_weights.input_name = inputs_long.input_name

),

final as (

    select
        deviations.score_row_id,
        deviations.input_name,
        deviations.input_value,
        deviations.weight * deviations.distance_from_average as risk_push,
        -- describe the side of average the member sits on
        case
            when deviations.distance_from_average > 0 then renewal_model_inputs.reason_when_high
            else renewal_model_inputs.reason_when_low
        end as reason,
        row_number() over (
            partition by deviations.score_row_id
            order by round(deviations.weight * deviations.distance_from_average, 10) desc, deviations.input_name
        ) as reason_rank
    from deviations
    inner join renewal_model_inputs
        on renewal_model_inputs.feature = deviations.input_name

)

select * from final
