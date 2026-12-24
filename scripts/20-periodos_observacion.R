#!/usr/bin/env Rscript
# =============================================================================
# 20-periodos_observacion.R: OBSERVATION_PERIOD and visit end, at the end of the load (rules P2 and P3)
# -----------------------------------------------------------------------------
#   - period start = admission date (visit_start_date of the ED visit) - 365 days;
#   - period end = last episode event within the 7 days after admission; if there is none, the admission date.
#     Episode events are the rows with a visit in CONDITION_OCCURRENCE, DRUG_EXPOSURE, PROCEDURE_OCCURRENCE,
#     MEASUREMENT and OBSERVATION, and the specimens of the cultures with a visit. Previous history does not
#     extend the period. One period per person, type 32809;
#   - the ED visit ends on the same date as the period.
# Must run after all the forms. Identifiers: id_base(20) + n, ordered by person_id.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
cfg <- etl_inicio("20 observation periods")
source(ruta("lib", "semantica.R")); CAMPO <- CAMPO_ENLACE
sch <- cfg$destino$schema; TIPO <- as.integer(cfg$tipo_registro)
PREVIO <- 365L; VENTANA_FIN <- 7L
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)

pre <- consulta(con, sprintf("select (select count(*) from %1$s.person) as personas,
                                     (select count(*) from %1$s.visit_occurrence) as visitas,
                                     (select count(distinct person_id) from %1$s.visit_occurrence) as personas_con_visita", sch))
if (pre$visitas != pre$personas || pre$personas_con_visita != pre$personas) stop("Each person must have exactly one visit")

dbBegin(con)
tryCatch({
  cdm_borrar(con, sch, "observation_period", "true")
  n <- dbExecute(con, sprintf("
    insert into %1$s.observation_period (observation_period_id, person_id, observation_period_start_date,
                                          observation_period_end_date, period_type_concept_id)
    with adm as (select person_id, visit_start_date as adm from %1$s.visit_occurrence),
    episodio as (
      select person_id, condition_start_date as d from %1$s.condition_occurrence where visit_occurrence_id is not null
      union all select person_id, drug_exposure_start_date from %1$s.drug_exposure where visit_occurrence_id is not null
      union all select person_id, procedure_date from %1$s.procedure_occurrence where visit_occurrence_id is not null
      union all select person_id, measurement_date from %1$s.measurement where visit_occurrence_id is not null
      union all select person_id, observation_date from %1$s.observation where visit_occurrence_id is not null
      union all select s.person_id, s.specimen_date from %1$s.specimen s
        join %1$s.measurement m on m.measurement_event_id = s.specimen_id and m.meas_event_field_concept_id = %6$s
        where m.visit_occurrence_id is not null),
    nuevo as (
      select a.person_id, a.adm - %2$d as ini,
             coalesce(max(e.d) filter (where e.d > a.adm and e.d <= a.adm + %3$d), a.adm) as fin
      from adm a left join episodio e using (person_id) group by a.person_id, a.adm)
    select %4$d + row_number() over (order by person_id), person_id, ini, fin, %5$d from nuevo",
    sch, PREVIO, VENTANA_FIN, id_base(20), TIPO, CAMPO[["specimen"]]))
  log_msg("observation_period: inserted ", n, " rows")
  chk <- consulta(con, sprintf("
    select count(*) as periodos,
           count(*) filter (where op.observation_period_start_date = v.visit_start_date - %2$d) as inicio_correcto,
           count(*) filter (where op.observation_period_end_date between v.visit_start_date and v.visit_start_date + %3$d) as fin_en_ventana,
           count(*) filter (where op.observation_period_end_date > v.visit_start_date) as periodos_alargados
    from %1$s.observation_period op join %1$s.visit_occurrence v using (person_id)", sch, PREVIO, VENTANA_FIN))
  if (chk$periodos != pre$personas || chk$inicio_correcto != pre$personas || chk$fin_en_ventana != pre$personas)
    stop("The observation period checks fail")
  log_msg("Periods: ", chk$periodos, "; extended beyond admission: ", chk$periodos_alargados)
  nv <- dbExecute(con, sprintf("
    update %1$s.visit_occurrence v set visit_end_date = op.observation_period_end_date
    from %1$s.observation_period op where op.person_id = v.person_id", sch))
  if (nv != pre$visitas) stop("Not all visits were updated")
  log_msg("visit_occurrence: visit end = period end in ", nv, " visits")
  # Events with a visit dated outside that visit (for information only)
  fuera <- consulta(con, sprintf("
    with ev as (
      select 'condition_occurrence' as tabla, visit_occurrence_id, condition_start_date as d from %1$s.condition_occurrence where visit_occurrence_id is not null
      union all select 'drug_exposure', visit_occurrence_id, drug_exposure_start_date from %1$s.drug_exposure where visit_occurrence_id is not null
      union all select 'measurement', visit_occurrence_id, measurement_date from %1$s.measurement where visit_occurrence_id is not null
      union all select 'observation', visit_occurrence_id, observation_date from %1$s.observation where visit_occurrence_id is not null)
    select ev.tabla, count(*) filter (where ev.d < v.visit_start_date) as antes, count(*) filter (where ev.d > v.visit_end_date) as despues,
           count(*) as filas
    from ev join %1$s.visit_occurrence v using (visit_occurrence_id) group by ev.tabla order by ev.tabla", sch))
  for (i in seq_len(nrow(fuera)))
    log_msg("Outside their visit, ", fuera$tabla[i], ": ", fuera$antes[i], " before the start and ", fuera$despues[i], " after the end (of ", fuera$filas[i], ")")
  dur <- consulta(con, sprintf("select visit_end_date - visit_start_date + 1 as dias, count(*) as n from %1$s.visit_occurrence group by 1 order by 1", sch))
  log_msg("Visit length (days: visits): ",paste(sprintf("%s: %s", dur$dias, dur$n), collapse = "; "))
  dbCommit(con)
}, error = function(e) { dbRollback(con); stop("20 observation periods rolled back: ", conditionMessage(e)) })
log_msg("20 observation periods finished")
