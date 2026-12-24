-- 05_site_empirical_treatment.sql
-- One row per site of infection and empirical drug exposure: site CONDITION_OCCURRENCE -> DRUG_EXPOSURE through
-- FACT_RELATIONSHIP 44818832 (May be treated by; condition = domain 19, drug = domain 13); reverse 44818734 (May treat).
-- The drug row is the standard ingredient; drug_source_value keeps the ATC code, so the ingredients of one
-- combination share drug_source_value, person and date.
-- Columns: person_id, site_condition_occurrence_id, site_concept_id, condition_status_concept_id,
--   drug_exposure_id, ingredient_concept_id, atc_concept_id, atc_code, drug_exposure_start_date, visit_occurrence_id
select co.person_id,
       co.condition_occurrence_id as site_condition_occurrence_id, co.condition_concept_id as site_concept_id,
       co.condition_status_concept_id,
       d.drug_exposure_id, d.drug_concept_id as ingredient_concept_id,
       d.drug_source_concept_id as atc_concept_id, d.drug_source_value as atc_code,
       d.drug_exposure_start_date, d.visit_occurrence_id
from @cdm.fact_relationship f
join @cdm.condition_occurrence co on co.condition_occurrence_id = f.fact_id_1
join @cdm.drug_exposure d         on d.drug_exposure_id = f.fact_id_2
where f.relationship_concept_id = 44818832
  and f.domain_concept_id_1 = 19
  and f.domain_concept_id_2 = 13
