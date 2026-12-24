-- c2_fact_relationship_links.sql (aggregated output only)
-- Integrity of FACT_RELATIONSHIP, which the OHDSI Data Quality Dashboard does not check row by row. For each pair of
-- domains and relationship: rows, rows whose first or second fact does not exist, rows that join two persons, and
-- rows without their reverse row (the reverse relationship comes from the RELATIONSHIP table of the vocabulary).
-- Supported domains: 19 Condition, 27 Observation, 13 Drug, 21 Measurement, 36 Specimen, 10 Procedure, 8 Visit,
-- 17 Device; facts of any other domain count as missing.
with fact as (
  select 19 as domain_concept_id, condition_occurrence_id as fact_id, person_id from @cdm.condition_occurrence
  union all select 27, observation_id, person_id from @cdm.observation
  union all select 13, drug_exposure_id, person_id from @cdm.drug_exposure
  union all select 21, measurement_id, person_id from @cdm.measurement
  union all select 36, specimen_id, person_id from @cdm.specimen
  union all select 10, procedure_occurrence_id, person_id from @cdm.procedure_occurrence
  union all select 8, visit_occurrence_id, person_id from @cdm.visit_occurrence
  union all select 17, device_exposure_id, person_id from @cdm.device_exposure
),
reverse_rel as (
  select r1.relationship_concept_id, r2.relationship_concept_id as reverse_concept_id
  from @cdm.relationship r1
  join @cdm.relationship r2 on r2.relationship_id = r1.reverse_relationship_id
)
select f.domain_concept_id_1, f.domain_concept_id_2, f.relationship_concept_id, c.concept_name as relationship_name,
       count(*) as n_rows,
       sum(case when a.fact_id is null then 1 else 0 end) as n_fact1_missing,
       sum(case when b.fact_id is null then 1 else 0 end) as n_fact2_missing,
       sum(case when a.fact_id is not null and b.fact_id is not null and a.person_id <> b.person_id then 1 else 0 end) as n_other_person,
       sum(case when r.reverse_concept_id is null then 1 else 0 end) as n_no_reverse_in_vocabulary,
       sum(case when r.reverse_concept_id is not null and not exists (
             select 1 from @cdm.fact_relationship g
             where g.domain_concept_id_1 = f.domain_concept_id_2 and g.fact_id_1 = f.fact_id_2
               and g.domain_concept_id_2 = f.domain_concept_id_1 and g.fact_id_2 = f.fact_id_1
               and g.relationship_concept_id = r.reverse_concept_id) then 1 else 0 end) as n_reverse_row_missing
from @cdm.fact_relationship f
left join fact a on a.domain_concept_id = f.domain_concept_id_1 and a.fact_id = f.fact_id_1
left join fact b on b.domain_concept_id = f.domain_concept_id_2 and b.fact_id = f.fact_id_2
left join reverse_rel r on r.relationship_concept_id = f.relationship_concept_id
left join @cdm.concept c on c.concept_id = f.relationship_concept_id
group by f.domain_concept_id_1, f.domain_concept_id_2, f.relationship_concept_id, c.concept_name
order by f.relationship_concept_id, f.domain_concept_id_1, f.domain_concept_id_2
