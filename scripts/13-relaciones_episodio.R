#!/usr/bin/env Rscript
# =============================================================================
# 13-relaciones_episodio.R: FACT_RELATIONSHIP of the infection episode, site of infection <-> empirical drug (rule L3)
# -----------------------------------------------------------------------------
# For each patient with an episode (object 432250), links the site of infection condition (its EPISODE_EVENT) to all
# the empirical drug rows of the episode (their EPISODE_EVENT) in both directions: Condition -> Drug 'May be treated by'
# and Drug -> Condition 'May treat' (Relationship vocabulary). Runs after 05 and 10.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "semantica.R")); source(ruta("lib", "motor.R"))
cfg <- etl_inicio("13 episode relationships")
CAMPO <- CAMPO_ENLACE
sch <- cfg$destino$schema
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
fr <- conceptos_relacion(con, sch)
p <- consulta(con, sprintf("select e.person_id,
    min(case when ee.episode_event_field_concept_id = %2$s then ee.event_id end) as condicion
  from %1$s.episode e join %1$s.episode_event ee on ee.episode_id = e.episode_id
  where e.episode_object_concept_id = 432250 group by e.person_id", sch, CAMPO[["condition_occurrence"]]))
d <- unique(consulta(con, sprintf("select e.person_id, ee.event_id as farmaco
  from %1$s.episode e join %1$s.episode_event ee on ee.episode_id = e.episode_id and ee.episode_event_field_concept_id = %2$s
  where e.episode_object_concept_id = 432250", sch, CAMPO[["drug_exposure"]])))
setorder(d, person_id, farmaco)
log_msg("Patients with an episode: ", nrow(p), "; with condition and drug: ", p[!is.na(condicion) & person_id %in% d$person_id, .N],
        "; empirical drug rows linked to the infection site: ", nrow(d[person_id %in% p[!is.na(condicion), person_id]]))
p <- merge(p[!is.na(condicion)], d, by = "person_id")
filas <- rbind(
  p[, .(domain_concept_id_1 = fr$Condition, fact_id_1 = condicion, domain_concept_id_2 = fr$Drug, fact_id_2 = farmaco,
        relationship_concept_id = fr$tratado_con)],
  p[, .(domain_concept_id_1 = fr$Drug, fact_id_1 = farmaco, domain_concept_id_2 = fr$Condition, fact_id_2 = condicion,
        relationship_concept_id = fr$trata)])
for (c in names(filas)) set(filas, j = c, value = as.integer(filas[[c]]))
dbBegin(con)
tryCatch({
  # all condition <-> drug rows (only this script creates them), whatever their relationship concepts
  cdm_borrar(con, sch, "fact_relationship", sprintf("(domain_concept_id_1 = %1$s and domain_concept_id_2 = %2$s) or
                                                   (domain_concept_id_1 = %2$s and domain_concept_id_2 = %1$s)", fr$Condition, fr$Drug))
  cdm_insertar(con, sch, filas, "fact_relationship")
  dbCommit(con)
}, error = function(e) { dbRollback(con); stop("13 episode relationships rolled back: ", conditionMessage(e)) })
log_msg("13 episode relationships finished")
