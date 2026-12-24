#!/usr/bin/env Rscript
# =============================================================================
# 14-fechas_episodio.R: EPISODE dates from its facts (rule P4)
# -----------------------------------------------------------------------------
#   - episode_start_date = the earliest date among the admission (visit_start_date of the ED visit) and the ED
#     cultures of the episode (SPECIMEN linked in EPISODE_EVENT) from the day before admission onwards. A culture
#     earlier than the day before admission does not move the start;
#   - episode_end_date = the latest date of the episode facts (SPECIMEN, MEASUREMENT, OBSERVATION,
#     CONDITION_OCCURRENCE and DRUG_EXPOSURE linked in EPISODE_EVENT; for each, the start or the end date, whichever
#     is later). History items are not in EPISODE_EVENT, so they do not count.
# The visit is not modified. Runs after 13, once all the episode facts are loaded; it recalculates the dates from
# the visit and the links, so it can be rerun and does not depend on the load order.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "semantica.R"))
cfg <- etl_inicio("14 episode dates")
CAMPO <- CAMPO_ENLACE
sch <- cfg$destino$schema
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)

FECHAS <- sprintf("
with ing as (
  select person_id, min(visit_start_date) as ingreso from %1$s.visit_occurrence where visit_concept_id = 9203 group by person_id
),
ev as (
  select ee.episode_id, sp.specimen_date as ini, sp.specimen_date as fin, true as cultivo
    from %1$s.episode_event ee join %1$s.specimen sp on sp.specimen_id = ee.event_id
   where ee.episode_event_field_concept_id = %2$s
  union all
  select ee.episode_id, m.measurement_date, m.measurement_date, false
    from %1$s.episode_event ee join %1$s.measurement m on m.measurement_id = ee.event_id
   where ee.episode_event_field_concept_id = %3$s
  union all
  select ee.episode_id, o.observation_date, o.observation_date, false
    from %1$s.episode_event ee join %1$s.observation o on o.observation_id = ee.event_id
   where ee.episode_event_field_concept_id = %4$s
  union all
  select ee.episode_id, c.condition_start_date, c.condition_end_date, false
    from %1$s.episode_event ee join %1$s.condition_occurrence c on c.condition_occurrence_id = ee.event_id
   where ee.episode_event_field_concept_id = %5$s
  union all
  select ee.episode_id, d.drug_exposure_start_date, d.drug_exposure_end_date, false
    from %1$s.episode_event ee join %1$s.drug_exposure d on d.drug_exposure_id = ee.event_id
   where ee.episode_event_field_concept_id = %6$s
),
f as (
  select e.episode_id, i.ingreso,
         least(i.ingreso, min(ev.ini) filter (where ev.cultivo and ev.ini >= i.ingreso - 1)) as inicio,
         max(greatest(ev.ini, ev.fin)) as fin, count(ev.episode_id) as n_hechos
    from %1$s.episode e join ing i on i.person_id = e.person_id
    left join ev on ev.episode_id = e.episode_id
   group by e.episode_id, i.ingreso
)", sch, CAMPO[["specimen"]], CAMPO[["measurement"]], CAMPO[["observation"]], CAMPO[["condition_occurrence"]],
  CAMPO[["drug_exposure"]])

n_epi <- cdm_contar(con, sch, "episode")
r <- consulta(con, paste(FECHAS, "select count(*) as n, count(*) filter (where inicio < ingreso) as antes,
  count(*) filter (where n_hechos = 0) as sin_hechos from f"))
if (r$n != n_epi) stop("There are ", n_epi - r$n, " episodes without an ED visit: their start cannot be set")
dbBegin(con)
tryCatch({
  n <- dbExecute(con, paste(FECHAS, sprintf("update %s.episode e set episode_start_date = f.inicio,
    episode_end_date = greatest(f.fin, f.inicio) from f where f.episode_id = e.episode_id", sch)))
  dbCommit(con)
}, error = function(e) { dbRollback(con); stop("14 episode dates rolled back: ", conditionMessage(e)) })
v <- consulta(con, sprintf("select count(*) filter (where e.episode_end_date = v.visit_end_date) as fin_igual_visita,
  count(*) filter (where e.episode_end_date > v.visit_end_date) as fin_despues, count(*) filter (where e.episode_end_date < v.visit_end_date) as fin_antes
  from %1$s.episode e join %1$s.visit_occurrence v on v.person_id = e.person_id and v.visit_concept_id = 9203", sch))
log_msg("Episodes updated: ", n, " of ", n_epi, "; start on the day before admission because of an ED culture: ", r$antes,
        "; without linked facts (end = start): ", r$sin_hechos)
log_msg("Episode end versus visit_end_date: equal ", v$fin_igual_visita, ", later ", v$fin_despues, ", earlier ", v$fin_antes)
log_msg("14 episode dates finished")
