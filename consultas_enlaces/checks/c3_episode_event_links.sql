-- c3_episode_event_links.sql (aggregated output only)
-- Integrity of EPISODE_EVENT: for each event field, links whose target row exists, is missing, or belongs to another
-- person than the episode. Uses the same supported fields as c1.
with target as (
  select 1147127 as field_concept_id, condition_occurrence_id as event_id, person_id from @cdm.condition_occurrence
  union all select 1147094, drug_exposure_id, person_id from @cdm.drug_exposure
  union all select 1147049, specimen_id, person_id from @cdm.specimen
  union all select 1147138, measurement_id, person_id from @cdm.measurement
  union all select 1147165, observation_id, person_id from @cdm.observation
  union all select 1147082, procedure_occurrence_id, person_id from @cdm.procedure_occurrence
  union all select 1147070, visit_occurrence_id, person_id from @cdm.visit_occurrence
  union all select 1147115, device_exposure_id, person_id from @cdm.device_exposure
)
select ee.episode_event_field_concept_id as field_concept_id, c.concept_name as field_name,
       count(*) as n_links,
       count(distinct ee.episode_id) as n_episodes,
       sum(case when t.event_id is not null then 1 else 0 end) as n_target_found,
       sum(case when t.event_id is null then 1 else 0 end) as n_target_missing,
       sum(case when t.event_id is not null and t.person_id <> e.person_id then 1 else 0 end) as n_other_person
from @cdm.episode_event ee
join @cdm.episode e on e.episode_id = ee.episode_id
left join target t on t.field_concept_id = ee.episode_event_field_concept_id and t.event_id = ee.event_id
left join @cdm.concept c on c.concept_id = ee.episode_event_field_concept_id
group by ee.episode_event_field_concept_id, c.concept_name
order by ee.episode_event_field_concept_id
