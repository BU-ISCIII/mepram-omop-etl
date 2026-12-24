#!/usr/bin/env Rscript
# =============================================================================
# 02-sintomas.R: repeating form "sintomas" -> CONDITION_OCCURRENCE or OBSERVATION
# -----------------------------------------------------------------------------
#   - one symptom per instance, with the concept from the mapping table (sintoma, semantic_link, value). It goes to
#     the table of its domain (rule H1): CONDITION_OCCURRENCE, or OBSERVATION without a value if the concept is in
#     the Observation domain;
#   - start date = admission - duracion_sintoma days (0 if empty; rule P6);
#   - with the ED visit (rule P5); *_source_value = symptom code and *_source_concept_id = the source concept from
#     the mapping table, if there is one (rule V1).
# The instance is skipped if symptom and duration are empty or "0".
# Block 2: CONDITION_OCCURRENCE in id_base(2, 1) and OBSERVATION in (2, 3).
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R")); source(ruta("lib", "semantica.R")); source(ruta("lib", "motor.R"))
cfg <- etl_inicio("02 symptoms")
sch <- cfg$destino$schema; TIPO <- cfg$tipo_registro
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
ros <- roseta(cfg)

x <- origen_formulario(cfg, "sintomas")
campos <- setdiff(names(x), c("record_id", "instancia"))
salta <- filas_vacias(x, campos, ceros = TRUE)
log_msg("Source: ", nrow(x), " instances; skipping ", sum(salta), " empty or all-zero")
x <- con_contexto(x[!salta], contexto(con, sch, ros))

filas <- procesar(x, function(f, pon) {
  concepto <- ros$id("sintoma", "semantic_link", f$sintoma)
  if (is.na(f$ingreso)) stop("no admission date", call. = FALSE)
  dur <- if (!is.na(f$duracion_sintoma)) entero(f$duracion_sintoma, "duracion_sintoma") else 0
  if (ros$dominio("sintoma", "semantic_link", f$sintoma) == "Observation")
    pon("observation", person_id = f$person_id, observation_concept_id = concepto,
        observation_date = f$ingreso - dur, observation_type_concept_id = TIPO,
        visit_occurrence_id = f$visit_id, observation_source_value = f$sintoma,
        observation_source_concept_id = ros$fuente("sintoma", "semantic_link", f$sintoma))
  else
    pon("condition_occurrence", person_id = f$person_id, condition_concept_id = concepto,
        condition_start_date = f$ingreso - dur, condition_type_concept_id = TIPO,
        visit_occurrence_id = f$visit_id, condition_source_value = f$sintoma,
        condition_source_concept_id = ros$fuente("sintoma", "semantic_link", f$sintoma))
})

transaccion(con, sch, filas, 2, "02 symptoms")
