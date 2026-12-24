-- 02_resistance_phenotypes.sql
-- One row per organism and resistance phenotype: organism OBSERVATION -> susceptibility MEASUREMENT.
-- Link: measurement.measurement_event_id = organism observation_id, meas_event_field_concept_id 1147165 (observation.observation_id).
-- The phenotype is the LOINC "<antibiotic> [Susceptibility]" test of the antibiotic that defines it, with value
-- 45878594 (Resistant). In MePRAM phenotypes are loaded only for organisms flagged as multidrug-resistant.
-- Columns: person_id, organism_observation_id, organism_concept_id, phenotype_measurement_id,
--   phenotype_test_concept_id, interpretation_concept_id, measurement_date
select o.person_id,
       o.observation_id as organism_observation_id, o.observation_concept_id as organism_concept_id,
       m.measurement_id as phenotype_measurement_id, m.measurement_concept_id as phenotype_test_concept_id,
       m.value_as_concept_id as interpretation_concept_id, m.measurement_date
from @cdm.measurement m
join @cdm.observation o on o.observation_id = m.measurement_event_id
where m.meas_event_field_concept_id = 1147165
