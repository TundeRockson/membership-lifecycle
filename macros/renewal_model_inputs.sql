{# The renewal model's inputs, in the order its weights are stored. Kept in step with seeds/renewal_model_inputs.csv. #}
{% macro renewal_model_inputs() %}
    {{ return([
        'conference_attendees_log',
        'program_attendees_log',
        'engaged_people_log',
        'has_login_6m',
        'has_email_click_6m',
        'has_council_role',
        'has_committee_role',
        'rep_changed_12m',
        'paid_late',
        'tenure_under_2',
        'tenure_2_to_5',
        'tier_small_firm',
        'tier_nonprofit',
        'first_cycle',
    ]) }}
{% endmacro %}

{# A list of 1 (the intercept) followed by each input, read from the given relation alias. #}
{% macro renewal_model_input_list(alias) %}
    [1.0::double{% for input in renewal_model_inputs() %}, {{ alias }}.{{ input }}::double{% endfor %}]
{% endmacro %}
