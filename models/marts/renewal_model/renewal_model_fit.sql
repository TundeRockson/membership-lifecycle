-- Fits the renewal model in SQL: L2 logistic regression by gradient descent with momentum,
-- one model per segment, matching scikit-learn's LogisticRegression(C=1).
-- Inputs are standardized before fitting; renewal_model_coefficients converts back.
-- Each settled year gets one version, kept forever (full_refresh is off).
-- final fold: learns from every settled year. backtest fold: holds the latest year out.
-- Grain: one row per version, fold and segment.

{%- set inputs = renewal_model_inputs() %}
{%- set n_weights = inputs | length + 1 %}
{%- set steps = var('model_fit_steps') %}

with recursive

-- imports

renewal_training as (

    select * from {{ ref('renewal_training') }}

),

{% if is_incremental() %}
fitted_versions as (

    select distinct trained_through_year from {{ this }}

),
{% endif %}

version as (

    select max(renewal_cycle_start_year) as trained_through_year
    from renewal_training
    {% if is_incremental() %}
    having max(renewal_cycle_start_year) not in (select trained_through_year from fitted_versions)
    {% endif %}

),

fold_rows as (

    select 'final' as fold, version.trained_through_year, renewal_training.*
    from renewal_training
    cross join version

    union all

    select 'backtest' as fold, version.trained_through_year, renewal_training.*
    from renewal_training
    cross join version
    where renewal_training.renewal_cycle_start_year < version.trained_through_year

),

-- population mean and spread per input; a constant input keeps a spread of 1
scaling as (

    select
        trained_through_year,
        fold,
        segment,
        count(*) as rows_trained,
        avg(lapsed) as lapse_rate,
        [0.0::double{% for input in inputs %}, avg({{ input }}){% endfor %}] as means,
        [1.0::double{% for input in inputs %}, coalesce(nullif(stddev_pop({{ input }}), 0), 1){% endfor %}] as scales
    from fold_rows
    group by 1, 2, 3

),

standardized as (

    select
        fold_rows.fold,
        fold_rows.segment,
        fold_rows.lapsed::double as y,
        scaling.rows_trained,
        [1.0::double{% for input in inputs %},
         (fold_rows.{{ input }} - scaling.means[{{ loop.index + 1 }}]) / scaling.scales[{{ loop.index + 1 }}]{% endfor %}] as x
    from fold_rows
    inner join scaling
        on scaling.fold = fold_rows.fold
       and scaling.segment = fold_rows.segment

),

-- each step: error per row, gradient per weight, then the momentum update
descent as (

    select
        0 as step,
        fold,
        segment,
        [{% for i in range(n_weights) %}0.0::double{% if not loop.last %}, {% endif %}{% endfor %}] as weights,
        [{% for i in range(n_weights) %}0.0::double{% if not loop.last %}, {% endif %}{% endfor %}] as velocities
    from scaling

    union all

    select
        step + 1,
        fold,
        segment,
        list(weight + velocity order by k),
        list(velocity order by k)
    from (
        select
            step,
            fold,
            segment,
            k,
            weights[k] as weight,
            {{ var('model_fit_momentum') }} * velocities[k]
                - {{ var('model_fit_step_size') }} * (
                    avg(error * x[k])
                    -- L2 penalty with C = 1; the intercept is not penalized
                    + case when k > 1 then weights[k] / rows_trained else 0 end
                ) as velocity
        from (
            select
                descent.step,
                descent.fold,
                descent.segment,
                descent.weights,
                descent.velocities,
                standardized.rows_trained,
                standardized.x,
                1 / (1 + exp(-list_dot_product(descent.weights, standardized.x))) - standardized.y as error
            from descent
            inner join standardized
                on standardized.fold = descent.fold
               and standardized.segment = descent.segment
            where descent.step < {{ steps }}
        ) as row_errors
        cross join range(1, {{ n_weights + 1 }}) as weight_numbers (k)
        group by step, fold, segment, k, weights, velocities, rows_trained
    ) as updates
    group by step, fold, segment

),

fitted as (

    select * from descent where step = {{ steps }}

),

-- gradient and loss at the fitted weights, to prove the fit converged
fit_checks as (

    select
        fold,
        segment,
        max(abs(gradient)) as max_gradient,
        any_value(log_loss) as log_loss
    from (
        select
            fitted.fold,
            fitted.segment,
            k,
            avg(error * x[k]) + case when k > 1 then any_value(fitted.weights[k]) / any_value(rows_trained) else 0 end as gradient,
            avg(-(y * ln(probability) + (1 - y) * ln(1 - probability))) as log_loss
        from (
            select
                fitted.fold,
                fitted.segment,
                fitted.weights,
                standardized.rows_trained,
                standardized.x,
                standardized.y,
                1 / (1 + exp(-list_dot_product(fitted.weights, standardized.x))) as probability,
                1 / (1 + exp(-list_dot_product(fitted.weights, standardized.x))) - standardized.y as error
            from fitted
            inner join standardized
                on standardized.fold = fitted.fold
               and standardized.segment = fitted.segment
        ) as fitted
        cross join range(1, {{ n_weights + 1 }}) as weight_numbers (k)
        group by 1, 2, 3
    ) as gradients
    group by 1, 2

),

final as (

    select
        scaling.trained_through_year || '-' || scaling.fold || '-' || scaling.segment as model_id,
        scaling.trained_through_year,
        scaling.fold,
        scaling.segment,
        scaling.rows_trained,
        scaling.lapse_rate,
        fitted.step as steps,
        ['intercept'{% for input in inputs %}, '{{ input }}'{% endfor %}] as input_names,
        scaling.means,
        scaling.scales,
        fitted.weights as standardized_weights,
        fit_checks.max_gradient,
        fit_checks.log_loss,
        current_timestamp as fitted_at
    from scaling
    inner join fitted
        on fitted.fold = scaling.fold
       and fitted.segment = scaling.segment
    inner join fit_checks
        on fit_checks.fold = scaling.fold
       and fit_checks.segment = scaling.segment

)

select * from final
