-- 09_previous_treatment_infection_window.sql
-- DERIVED, NOT RECORDED. The eCRF does not link a previous antibiotic treatment to a previous infection, and the
-- ETL creates no relationship between them. This query pairs each previous treatment row (one DRUG_EXPOSURE per
-- ingredient, without visit) with the previous infections (CONDITION_OCCURRENCE without visit or status) of the same
-- person dated from 7 days before the treatment start to the treatment end. Change the window in the join to suit the question.
-- A treatment with no infection in the window gets one row with NULL infection columns; with several, one row each.
-- Columns: person_id, drug_exposure_id, ingredient_concept_id, atc_code, treatment_start_date, treatment_end_date,
--   condition_occurrence_id, syndrome_concept_id, infection_date, days_infection_minus_start
select d.person_id, d.drug_exposure_id, d.drug_concept_id as ingredient_concept_id, d.drug_source_value as atc_code,
       d.drug_exposure_start_date as treatment_start_date, d.drug_exposure_end_date as treatment_end_date,
       co.condition_occurrence_id, co.condition_concept_id as syndrome_concept_id,
       co.condition_start_date as infection_date,
       co.condition_start_date - d.drug_exposure_start_date as days_infection_minus_start
from @cdm.drug_exposure d
left join @cdm.condition_occurrence co
  on co.person_id = d.person_id
 and co.visit_occurrence_id is null
 and co.condition_status_concept_id is null
 and co.condition_start_date between d.drug_exposure_start_date - 7 and d.drug_exposure_end_date
where d.visit_occurrence_id is null
