-- 01_culture_chains.sql
-- A culture is any MEASUREMENT that points to a specimen (meas_event_field_concept_id 1147049), whatever its LOINC
-- test: the ETL chooses the test by specimen and kingdom of the organism (rule M1, referencia/pruebas_cultivo.csv),
-- and 3024461 (LOINC 11475-1, Microorganism identified in Specimen by Culture) marks only organisms without a kingdom.
-- One row per culture and organism: SPECIMEN -> culture MEASUREMENT -> organism OBSERVATION -> MDRO-flag OBSERVATION.
-- Links (OMOP CDM v5.4 event fields):
--   culture:   measurement.measurement_event_id = specimen.specimen_id,  meas_event_field_concept_id 1147049 (specimen.specimen_id)
--   organism:  observation.observation_event_id = measurement_id,         obs_event_field_concept_id 1147138 (measurement.measurement_id)
--   MDRO flag: observation.observation_event_id = organism observation_id, obs_event_field_concept_id 1147165 (observation.observation_id),
--              observation_concept_id 37017134 (Multidrug-resistant bacteria), value 9191 (Yes) or 9189 (No)
-- A negative culture has no organism (organism columns NULL). A polymicrobial culture arrives as several records.
-- chain_origin: specimen 4001225 (Blood specimen) = ED blood culture; any other culture with a visit = other ED culture;
-- cultures without a visit belong to a previous infection or colonisation, identified by the FACT_RELATIONSHIP
-- 'Has causative agent' (44818768) that points to the organism (cause in CONDITION_OCCURRENCE = 19, in OBSERVATION = 27).
-- Columns: person_id, chain_origin, specimen_id, specimen_concept_id, specimen_date, culture_measurement_id,
--   culture_result_concept_id, culture_source_concept_id, organism_observation_id, organism_concept_id,
--   mdro_observation_id, mdro_value_concept_id, cause_domain_concept_id, cause_event_id, visit_occurrence_id
with culture as (
  select s.person_id, s.specimen_id, s.specimen_concept_id, s.specimen_date,
         m.measurement_id, m.value_as_concept_id as culture_result_concept_id,
         m.measurement_source_concept_id, m.visit_occurrence_id
  from @cdm.specimen s
  join @cdm.measurement m
    on m.meas_event_field_concept_id = 1147049
   and m.measurement_event_id = s.specimen_id
),
organism as (
  select o.observation_id, o.observation_event_id as measurement_id, o.observation_concept_id
  from @cdm.observation o
  where o.obs_event_field_concept_id = 1147138
),
mdro as (
  select o.observation_event_id as organism_observation_id, o.observation_id as mdro_observation_id, o.value_as_concept_id
  from @cdm.observation o
  where o.obs_event_field_concept_id = 1147165
    and o.observation_concept_id = 37017134
),
cause as (
  select f.fact_id_2 as organism_observation_id, f.domain_concept_id_1, f.fact_id_1
  from @cdm.fact_relationship f
  where f.relationship_concept_id = 44818768
    and f.domain_concept_id_2 = 27
)
select c.person_id,
       case when c.specimen_concept_id = 4001225 then 'ED blood culture'
            when c.visit_occurrence_id is not null then 'Other ED culture'
            when k.domain_concept_id_1 = 19 then 'Previous infection'
            when k.domain_concept_id_1 = 27 then 'Previous colonisation'
            else 'Unlinked' end as chain_origin,
       c.specimen_id, c.specimen_concept_id, c.specimen_date,
       c.measurement_id as culture_measurement_id, c.culture_result_concept_id,
       c.measurement_source_concept_id as culture_source_concept_id,
       g.observation_id as organism_observation_id, g.observation_concept_id as organism_concept_id,
       x.mdro_observation_id, x.value_as_concept_id as mdro_value_concept_id,
       k.domain_concept_id_1 as cause_domain_concept_id, k.fact_id_1 as cause_event_id,
       c.visit_occurrence_id
from culture c
left join organism g on g.measurement_id = c.measurement_id
left join mdro x     on x.organism_observation_id = g.observation_id
left join cause k    on k.organism_observation_id = g.observation_id
