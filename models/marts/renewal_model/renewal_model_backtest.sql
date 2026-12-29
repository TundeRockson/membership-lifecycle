-- How the backtest model did on the year it never saw: scored, ranked into deciles,
-- and compared with what actually happened.
-- Grain: one row per model version, segment ('all' included) and risk decile.

with

-- imports

renewal_model_coefficients as (

    select * from {{ ref('renewal_model_coefficients') }}

),

renewal_training as (

    select * from {{ ref('renewal_training') }}

),

backtest_weights as (

    select
        trained_through_year,
        segment,
        list(weight order by input_order) as weights
    from renewal_model_coefficients
    where fold = 'backtest'
    group by 1, 2

),

-- the held out year, scored by the model that never saw it
holdout_scores as (

    select
        backtest_weights.trained_through_year,
        renewal_training.segment,
        renewal_training.account_id,
        renewal_training.lapsed,
        1 / (1 + exp(-list_dot_product(
            backtest_weights.weights,
            {{ renewal_model_input_list('renewal_training') }}
        ))) as lapse_probability
    from renewal_training
    inner join backtest_weights
        on backtest_weights.segment = renewal_training.segment
       and backtest_weights.trained_through_year = renewal_training.renewal_cycle_start_year

),

segments as (

    select trained_through_year, segment, account_id, lapsed, lapse_probability
    from holdout_scores

    union all

    select trained_through_year, 'all' as segment, account_id, lapsed, lapse_probability
    from holdout_scores

),

ranked as (

    select
        *,
        -- decile 1 holds the members the model thought most likely to lapse;
        -- rounding and the account id keep ties in the same order on every build
        ntile(10) over (
            partition by trained_through_year, segment
            order by round(lapse_probability, 10) desc, account_id
        ) as risk_decile,
        rank() over (partition by trained_through_year, segment order by lapse_probability) as probability_rank
    from segments

),

-- area under the ROC curve from the rank sum of the members who lapsed
auc as (

    select
        trained_through_year,
        segment,
        (sum(case when lapsed = 1 then probability_rank end)
            - sum(lapsed) * (sum(lapsed) + 1) / 2)
            / (sum(lapsed) * (count(*) - sum(lapsed))) as auc
    from ranked
    group by 1, 2

),

deciles as (

    select
        trained_through_year,
        segment,
        risk_decile,
        count(*) as members,
        sum(lapsed) as lapsed_members,
        avg(lapse_probability) as predicted_lapse_rate,
        avg(lapsed) as actual_lapse_rate
    from ranked
    group by 1, 2, 3

),

final as (

    select
        deciles.trained_through_year,
        deciles.trained_through_year as holdout_year,
        deciles.segment,
        deciles.risk_decile,
        deciles.members,
        deciles.lapsed_members,
        deciles.predicted_lapse_rate,
        deciles.actual_lapse_rate,
        -- share of all lapses caught by this decile and the riskier ones above it
        sum(deciles.lapsed_members) over (
            partition by deciles.trained_through_year, deciles.segment order by deciles.risk_decile
        ) / sum(deciles.lapsed_members) over (
            partition by deciles.trained_through_year, deciles.segment
        ) as cumulative_lapse_capture,
        auc.auc
    from deciles
    inner join auc
        on auc.trained_through_year = deciles.trained_through_year
       and auc.segment = deciles.segment

)

select * from final
