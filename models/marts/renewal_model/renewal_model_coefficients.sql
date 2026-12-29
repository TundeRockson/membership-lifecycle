-- The fitted weights on the inputs' own scale, one row per input, for reading and scoring.
-- Grain: one row per model and input (the intercept included).

with

-- imports

renewal_model_fit as (

    select * from {{ ref('renewal_model_fit') }}

),

renewal_model_inputs as (

    select * from {{ ref('renewal_model_inputs') }}

),

unpacked as (

    select
        renewal_model_fit.model_id,
        renewal_model_fit.trained_through_year,
        renewal_model_fit.fold,
        renewal_model_fit.segment,
        weight_numbers.k as input_order,
        renewal_model_fit.input_names[weight_numbers.k] as input_name,
        renewal_model_fit.means[weight_numbers.k] as input_mean,
        renewal_model_fit.scales[weight_numbers.k] as input_scale,
        renewal_model_fit.standardized_weights[weight_numbers.k] as standardized_weight
    from renewal_model_fit
    cross join range(1, len(renewal_model_fit.input_names) + 1) as weight_numbers (k)

),

-- undo the standardizing: each weight divides by its spread, and the intercept absorbs the means
rescaled as (

    select
        *,
        case
            when input_name = 'intercept'
                then standardized_weight - sum(
                    case when input_name != 'intercept' then standardized_weight * input_mean / input_scale else 0 end
                ) over (partition by model_id)
            else standardized_weight / input_scale
        end as weight
    from unpacked

),

final as (

    select
        rescaled.model_id,
        rescaled.trained_through_year,
        rescaled.fold,
        rescaled.segment,
        rescaled.input_order,
        rescaled.input_name,
        renewal_model_inputs.description as input_description,
        rescaled.weight,
        rescaled.standardized_weight,
        -- change in lapse odds for a one unit rise in the input
        case when rescaled.input_name != 'intercept' then exp(rescaled.weight) end as odds_ratio
    from rescaled
    left join renewal_model_inputs
        on renewal_model_inputs.feature = rescaled.input_name

)

select * from final
