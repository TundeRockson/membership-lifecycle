-- Fails when any fitted model stopped before its gradient flattened out.
-- If this fails, raise model_fit_steps in dbt_project.yml.

select
    model_id,
    max_gradient
from {{ ref('renewal_model_fit') }}
where max_gradient >= 0.0001
   or max_gradient is null
