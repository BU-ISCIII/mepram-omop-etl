-- c4_mepram_chain_rules.sql (aggregated output only; MePRAM ETL rules M1 to M5 and L1 to L2)
-- A culture is any MEASUREMENT that points to a specimen (meas_event_field_concept_id 1147049), whatever its LOINC
-- test: the ETL chooses the test by specimen and kingdom of the organism (rule M1, referencia/pruebas_cultivo.csv),
-- and 3024461 (LOINC 11475-1, Microorganism identified in Specimen by Culture) marks only organisms without a kingdom.
-- One row per chain origin (as in sql/01_culture_chains.sql). Expected in MePRAM: positive cultures always have an
-- organism and negative ones never; every row of a chain is on the same day as its specimen; previous infections
-- and colonisations are always positive; phenotypes exist only for organisms flagged multidrug-resistant (9191);
-- ED chains carry the ED visit and an EPISODE_EVENT for the specimen.
with chain as (
  select s.person_id, s.specimen_id, s.specimen_concept_id, s.specimen_date,
         m.measurement_id, m.measurement_date, m.value_as_concept_id as result_concept_id, m.visit_occurrence_id
  from @cdm.specimen s
  join @cdm.measurement m on m.meas_event_field_concept_id = 1147049 and m.measurement_event_id = s.specimen_id
),
organism as (
  select o.observation_id, o.observation_event_id as measurement_id, o.observation_date
  from @cdm.observation o where o.obs_event_field_concept_id = 1147138
),
mdro as (
  select o.observation_event_id as organism_id, o.value_as_concept_id
  from @cdm.observation o where o.obs_event_field_concept_id = 1147165 and o.observation_concept_id = 37017134
),
phenotype as (
  select m.measurement_event_id as organism_id, count(*) as n
  from @cdm.measurement m where m.meas_event_field_concept_id = 1147165
  group by m.measurement_event_id
),
cause as (
  select f.fact_id_2 as organism_id, f.domain_concept_id_1
  from @cdm.fact_relationship f where f.relationship_concept_id = 44818768 and f.domain_concept_id_2 = 27
),
row_level as (
  select case when c.specimen_concept_id = 4001225 then 'ED blood culture'
              when c.visit_occurrence_id is not null then 'Other ED culture'
              when k.domain_concept_id_1 = 19 then 'Previous infection'
              when k.domain_concept_id_1 = 27 then 'Previous colonisation'
              else 'Unlinked' end as chain_origin,
         c.*, g.observation_id as organism_id, g.observation_date as organism_day,
         x.value_as_concept_id as mdro_value, coalesce(p.n, 0) as n_phenotypes,
         exists (select 1 from @cdm.episode_event ee where ee.episode_event_field_concept_id = 1147049
                 and ee.event_id = c.specimen_id) as in_episode
  from chain c
  left join organism g on g.measurement_id = c.measurement_id
  left join mdro x on x.organism_id = g.observation_id
  left join phenotype p on p.organism_id = g.observation_id
  left join cause k on k.organism_id = g.observation_id
)
select chain_origin,
       count(distinct measurement_id) as n_cultures,
       count(distinct person_id) as n_persons,
       count(organism_id) as n_organisms,
       sum(case when result_concept_id = 9191 and organism_id is null then 1 else 0 end) as n_positive_without_organism,
       sum(case when result_concept_id = 9189 and organism_id is not null then 1 else 0 end) as n_negative_with_organism,
       sum(case when result_concept_id not in (9191, 9189) or result_concept_id is null then 1 else 0 end) as n_result_other,
       sum(case when measurement_date <> specimen_date or organism_day <> specimen_date then 1 else 0 end) as n_other_day,
       sum(case when mdro_value = 9191 then 1 else 0 end) as n_mdro_yes,
       sum(case when mdro_value = 9189 then 1 else 0 end) as n_mdro_no,
       sum(case when organism_id is not null and mdro_value is null then 1 else 0 end) as n_mdro_empty,
       sum(n_phenotypes) as n_phenotypes,
       sum(case when n_phenotypes > 0 and (mdro_value is null or mdro_value <> 9191) then n_phenotypes else 0 end) as n_phenotypes_without_mdro_yes,
       sum(case when visit_occurrence_id is null then 0 else 1 end) as n_with_visit,
       sum(case when in_episode then 1 else 0 end) as n_specimen_in_episode
from row_level
group by chain_origin
order by chain_origin
