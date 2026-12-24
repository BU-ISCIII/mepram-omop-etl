-- 08_antimicrobial_records.sql
-- One row per antimicrobial record of the eCRF and ingredient. The ETL writes one DRUG_EXPOSURE per standard
-- RxNorm ingredient of the ATC code, so a combination is several rows; they share person, dates and ATC code
-- (drug_source_value), and antimicrobial_record numbers those groups. The numbering uses only clinical fields,
-- never row ids or load order.
-- setting: 'Previous treatment' = no visit (previous antibiotic treatments, < 3 months); 'Empirical ED treatment'
-- = with the ED visit.
-- Columns: person_id, setting, antimicrobial_record, drug_exposure_id, ingredient_concept_id, atc_concept_id,
--   atc_code, drug_exposure_start_date, drug_exposure_end_date, n_ingredients
select d.person_id,
       case when d.visit_occurrence_id is null then 'Previous treatment' else 'Empirical ED treatment' end as setting,
       dense_rank() over (partition by d.person_id
                          order by d.drug_exposure_start_date, d.drug_exposure_end_date, d.drug_source_value,
                                   case when d.visit_occurrence_id is null then 0 else 1 end) as antimicrobial_record,
       d.drug_exposure_id, d.drug_concept_id as ingredient_concept_id,
       d.drug_source_concept_id as atc_concept_id, d.drug_source_value as atc_code,
       d.drug_exposure_start_date, d.drug_exposure_end_date,
       count(*) over (partition by d.person_id, d.drug_exposure_start_date, d.drug_exposure_end_date,
                                   d.drug_source_value, d.visit_occurrence_id) as n_ingredients
from @cdm.drug_exposure d
