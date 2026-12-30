-- For each early step: first-renewal rate for new members who took it inside the onboarding
-- window against those who didn't, and the day by which most renewers had taken it.
-- Settled joins only. These are differences between groups, not proof a step causes renewal.
-- A step most renewers took gets a due day; new members past it without the step are behind.
-- Grain: one row per segment ('all', 'firm', 'academic') per step.

with

-- imports

onboarding_milestones as (

    select * from {{ ref('onboarding_milestones') }}

),

settled as (

    select *
    from onboarding_milestones
    where is_settled

),

steps as (

    select membership_id, segment, renewed_first_time, 'login' as step, days_to_login as days from settled
    union all
    select membership_id, segment, renewed_first_time, 'event', days_to_event from settled
    union all
    select membership_id, segment, renewed_first_time, 'email_click', days_to_email_click from settled
    union all
    select membership_id, segment, renewed_first_time, 'second_person', days_to_second_person from settled
    union all
    select membership_id, segment, renewed_first_time, 'volunteer_seat', days_to_volunteer_seat from settled

),

flagged as (

    select
        *,
        coalesce(days <= {{ var('onboarding_window_days') }}, false) as took_step
    from steps

),

summarized as (

    select
        coalesce(segment, 'all') as segment,
        step,
        count(*) as new_members,
        count(case when took_step then 1 end) as took_step,
        avg(case when took_step then renewed_first_time end) as renewal_rate_took_step,
        avg(case when not took_step then renewed_first_time end) as renewal_rate_skipped_step,
        avg(case when renewed_first_time = 1 then took_step::int end) as share_of_renewers_took_step,
        -- by this many days, half of the renewers who took the step had taken it
        quantile_cont(case when took_step and renewed_first_time = 1 then days end, 0.5) as typical_day,
        quantile_cont(case when took_step and renewed_first_time = 1 then days end, 0.75) as most_by_day
    from flagged
    group by grouping sets ((segment, step), (step))

),

final as (

    select
        segment,
        step,
        case step
            when 'login' then 'Signed in to the member portal'
            when 'event' then 'Registered for an event'
            when 'email_click' then 'Clicked a newsletter link'
            when 'second_person' then 'A second person got involved'
            when 'volunteer_seat' then 'Took a council or committee seat'
        end as step_label,
        new_members,
        took_step,
        took_step / new_members as share_took_step,
        renewal_rate_took_step,
        renewal_rate_skipped_step,
        renewal_rate_took_step - renewal_rate_skipped_step as renewal_rate_gap,
        share_of_renewers_took_step,
        -- only steps most renewers took are expected of every new member; the rest are good signs, not gaps
        share_of_renewers_took_step >= 0.5 as is_expected,
        round(typical_day)::int as typical_day,
        -- an expected step is due once three quarters of the renewers who took it had done so,
        -- and never in the first month
        case when share_of_renewers_took_step >= 0.5 then greatest(round(most_by_day)::int, 30) end as due_by_day
    from summarized

)

select * from final
