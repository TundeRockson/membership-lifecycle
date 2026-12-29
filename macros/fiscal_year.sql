{# Fiscal year runs July 1 to June 30 and is labeled by its start year. #}
{% macro fiscal_year(date_column) %}
    (case when extract(month from {{ date_column }}) >= 7
          then extract(year from {{ date_column }})
          else extract(year from {{ date_column }}) - 1 end)::int
{% endmacro %}
