-- c1_event_field_links.sql (aggregated output only)
-- Integrity of the event fields of MEASUREMENT and OBSERVATION (measurement_event_id with meas_event_field_concept_id,
-- observation_event_id with obs_event_field_concept_id), which the OHDSI Data Quality Dashboard does not check.
-- For each source table and field concept: links, incomplete links (only one of the two fields filled), links
-- whose target row exists or is missing, and links that point to a row of another person or another day.
-- Supported target fields: specimen, measurement, observation, condition_occurrence, drug_exposure,
-- procedure_occurrence, visit_occurrence and device_exposure; any other field counts as missing.
with ev as (
  select 'measurement' as source_table, meas_event_field_concept_id as field_concept_id,
         measurement_event_id as event_id, person_id, measurement_date as source_day
  from @cdm.measurement
  where meas_event_field_concept_id is not null or measurement_event_id is not null
  union all
  select 'observation', obs_event_field_concept_id, observation_event_id, person_id, observation_date
  from @cdm.observation
  where obs_event_field_concept_id is not null or observation_event_id is not null
),
target as (
  select 1147049 as field_concept_id, specimen_id as event_id, person_id, specimen_date as event_day from @cdm.specimen
  union all select 1147138, measurement_id, person_id, measurement_date from @cdm.measurement
  union all select 1147165, observation_id, person_id, observation_date from @cdm.observation
  union all select 1147127, condition_occurrence_id, person_id, condition_start_date from @cdm.condition_occurrence
  union all select 1147094, drug_exposure_id, person_id, drug_exposure_start_date from @cdm.drug_exposure
  union all select 1147082, procedure_occurrence_id, person_id, procedure_date from @cdm.procedure_occurrence
  union all select 1147070, visit_occurrence_id, person_id, visit_start_date from @cdm.visit_occurrence
  union all select 1147115, device_exposure_id, person_id, device_exposure_start_date from @cdm.device_exposure
)
select ev.source_table, ev.field_concept_id, c.concept_name as field_name,
       count(*) as n_links,
       sum(case when ev.field_concept_id is null or ev.event_id is null then 1 else 0 end) as n_incomplete,
       sum(case when t.event_id is not null then 1 else 0 end) as n_target_found,
       sum(case when ev.field_concept_id is not null and ev.event_id is not null and t.event_id is null then 1 else 0 end) as n_target_missing,
       sum(case when t.event_id is not null and t.person_id <> ev.person_id then 1 else 0 end) as n_other_person,
       sum(case when t.event_id is not null and t.event_day <> ev.source_day then 1 else 0 end) as n_other_day
from ev
left join target t on t.field_concept_id = ev.field_concept_id and t.event_id = ev.event_id
left join @cdm.concept c on c.concept_id = ev.field_concept_id
group by ev.source_table, ev.field_concept_id, c.concept_name
order by ev.source_table, ev.field_concept_id
