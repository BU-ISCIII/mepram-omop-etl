-- 07_history_items.sql
-- Decodes the history pattern of OBSERVATION: the qualifier concept in observation_concept_id and the event
-- (condition, procedure or healthcare contact) in value_as_concept_id. One row per history row.
--   assertion = 'present': qualifier in the 'History of event' family (OMOP Extension 1340204 and its descendants,
--               whose names carry the time window) or another qualifier listed in other_qualifier;
--   assertion = 'absent':  40481925 No history of clinical finding in subject, 4166732 No history of procedure,
--               4189457 Clinical finding absent, 4168192 Procedure not done. Negations carry no time window.
-- A query for a history item must read the event from value_as_concept_id and the assertion from
-- observation_concept_id; counting a row only because the event appears as value also counts the "No" answers.
-- other_qualifier is study-specific: in MePRAM, 4243984 (Immune status) holds the immunosuppression item.
-- Columns: person_id, observation_id, observation_date, visit_occurrence_id, assertion, qualifier_concept_id,
--   event_concept_id, observation_source_value
with history_family as (
  select descendant_concept_id as concept_id from @cdm.concept_ancestor where ancestor_concept_id = 1340204
),
other_qualifier as (
  select 4243984 as concept_id
)
select o.person_id, o.observation_id, o.observation_date, o.visit_occurrence_id,
       case when o.observation_concept_id in (40481925, 4166732, 4189457, 4168192) then 'absent' else 'present' end as assertion,
       o.observation_concept_id as qualifier_concept_id,
       o.value_as_concept_id as event_concept_id,
       o.observation_source_value
from @cdm.observation o
where o.value_as_concept_id is not null
  and (o.observation_concept_id in (select concept_id from history_family)
       or o.observation_concept_id in (select concept_id from other_qualifier)
       or o.observation_concept_id in (40481925, 4166732, 4189457, 4168192))
