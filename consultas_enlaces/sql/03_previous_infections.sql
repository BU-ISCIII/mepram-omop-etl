-- 03_previous_infections.sql
-- One row per previous infection and organism: infection CONDITION_OCCURRENCE -> organism OBSERVATION
-- through FACT_RELATIONSHIP 44818768 (Has causative agent; condition = domain 19, observation = domain 27).
-- The reverse row (44818866, Causative agent of) is checked in checks/c2_fact_relationship_links.sql.
-- A previous infection with two organisms is two condition rows (the eCRF holds one organism per record).
-- days_before_index counts from the infection date to the start of the person's ED visit (9203, the index date).
-- Columns: person_id, condition_occurrence_id, syndrome_concept_id, syndrome_source_value, infection_date,
--   index_date, days_before_index, organism_observation_id, organism_concept_id, culture_measurement_id
select co.person_id, co.condition_occurrence_id,
       co.condition_concept_id as syndrome_concept_id, co.condition_source_value as syndrome_source_value,
       co.condition_start_date as infection_date,
       v.visit_start_date as index_date, v.visit_start_date - co.condition_start_date as days_before_index,
       o.observation_id as organism_observation_id, o.observation_concept_id as organism_concept_id,
       case when o.obs_event_field_concept_id = 1147138 then o.observation_event_id end as culture_measurement_id
from @cdm.fact_relationship f
join @cdm.condition_occurrence co on co.condition_occurrence_id = f.fact_id_1
join @cdm.observation o           on o.observation_id = f.fact_id_2
left join @cdm.visit_occurrence v on v.person_id = co.person_id and v.visit_concept_id = 9203
where f.relationship_concept_id = 44818768
  and f.domain_concept_id_1 = 19
  and f.domain_concept_id_2 = 27
