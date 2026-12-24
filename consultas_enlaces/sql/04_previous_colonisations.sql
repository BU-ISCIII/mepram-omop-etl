-- 04_previous_colonisations.sql
-- One row per previous colonisation: carrier-state OBSERVATION -> organism OBSERVATION through FACT_RELATIONSHIP
-- 44818768 (Has causative agent; both ends in OBSERVATION, domain 27). In MePRAM the carrier state is 4280828
-- (Carrier of infectious organism); the query does not filter on it, so it also lists other observation-to-organism
-- causative links if an instance has them (carrier_concept_id tells them apart).
-- Columns: person_id, carrier_observation_id, carrier_concept_id, colonisation_date, index_date, days_before_index,
--   organism_observation_id, organism_concept_id, culture_measurement_id
select c.person_id,
       c.observation_id as carrier_observation_id, c.observation_concept_id as carrier_concept_id,
       c.observation_date as colonisation_date,
       v.visit_start_date as index_date, v.visit_start_date - c.observation_date as days_before_index,
       o.observation_id as organism_observation_id, o.observation_concept_id as organism_concept_id,
       case when o.obs_event_field_concept_id = 1147138 then o.observation_event_id end as culture_measurement_id
from @cdm.fact_relationship f
join @cdm.observation c           on c.observation_id = f.fact_id_1
join @cdm.observation o           on o.observation_id = f.fact_id_2
left join @cdm.visit_occurrence v on v.person_id = c.person_id and v.visit_concept_id = 9203
where f.relationship_concept_id = 44818768
  and f.domain_concept_id_1 = 27
  and f.domain_concept_id_2 = 27
