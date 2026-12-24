-- 06_episode_events.sql
-- One row per EPISODE and linked event: EPISODE -> EPISODE_EVENT -> the row named by episode_event_field_concept_id.
-- Supported fields: 1147127 condition_occurrence, 1147094 drug_exposure, 1147049 specimen, 1147138 measurement,
-- 1147165 observation, 1147082 procedure_occurrence. event_found = 0 marks a link whose target row does not exist.
-- Columns: person_id, episode_id, episode_concept_id, episode_object_concept_id, episode_start_date, event_table,
--   event_id, event_concept_id, event_date, event_found
with target as (
  select 1147127 as field_concept_id, 'condition_occurrence' as event_table, condition_occurrence_id as event_id,
         person_id, condition_concept_id as event_concept_id, condition_start_date as event_date from @cdm.condition_occurrence
  union all select 1147094, 'drug_exposure', drug_exposure_id, person_id, drug_concept_id, drug_exposure_start_date from @cdm.drug_exposure
  union all select 1147049, 'specimen', specimen_id, person_id, specimen_concept_id, specimen_date from @cdm.specimen
  union all select 1147138, 'measurement', measurement_id, person_id, measurement_concept_id, measurement_date from @cdm.measurement
  union all select 1147165, 'observation', observation_id, person_id, observation_concept_id, observation_date from @cdm.observation
  union all select 1147082, 'procedure_occurrence', procedure_occurrence_id, person_id, procedure_concept_id, procedure_date from @cdm.procedure_occurrence
)
select e.person_id, e.episode_id, e.episode_concept_id, e.episode_object_concept_id, e.episode_start_date,
       coalesce(t.event_table, 'field ' || ee.episode_event_field_concept_id) as event_table,
       ee.event_id, t.event_concept_id, t.event_date,
       case when t.event_id is null then 0 else 1 end as event_found
from @cdm.episode e
join @cdm.episode_event ee on ee.episode_id = e.episode_id
left join target t on t.field_concept_id = ee.episode_event_field_concept_id
                  and t.event_id = ee.event_id
