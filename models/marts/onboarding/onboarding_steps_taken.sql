-- First-renewal rate by how many of the five early steps a new member took inside the onboarding window.
-- Grain: one row per segment ('all', 'firm', 'academic') per number of steps taken.

with

-- imports

onboarding_milestones as (

    select * from {{ ref('onboarding_milestones') }}

),

counted as (

    select
        segment,
        renewed_first_time,
        coalesce(days_to_login <= {{ var('onboarding_window_days') }}, false)::int
            + coalesce(days_to_event <= {{ var('onboarding_window_days') }}, false)::int
            + coalesce(days_to_email_click <= {{ var('onboarding_window_days') }}, false)::int
            + coalesce(days_to_second_person <= {{ var('onboarding_window_days') }}, false)::int
            + coalesce(days_to_volunteer_seat <= {{ var('onboarding_window_days') }}, false)::int as steps_taken
    from onboarding_milestones
    where is_settled

),

final as (

    select
        coalesce(segment, 'all') as segment,
        steps_taken,
        count(*) as new_members,
        sum(renewed_first_time) as renewed,
        avg(renewed_first_time) as renewal_rate
    from counted
    group by grouping sets ((segment, steps_taken), (steps_taken))

)

select * from final
