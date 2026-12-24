#!/usr/bin/env Rscript
# =============================================================================
# 06-factores_riesgo.R: form "factores_de_riesgo_de_infeccion_por_bacteria_multi" -> OBSERVATION
# -----------------------------------------------------------------------------
# Each risk factor with a value is an OBSERVATION with the concept and the value from the mapping table for the
# value: 'History of' or its time window with the procedure or the contact as value if Yes, and 'no history of' if No
# (rules H2, H3 and H7). The 'No' of item 61 (hospitalisation in the last month) is not loaded if item 60 (last year)
# is Yes (exception to rule H3). With the index date and the ED visit (rules P5 and P6);
# observation_source_value = name of the variable.
# The form is skipped only if everything is empty.
# Block 6: OBSERVATION in id_base(6, 3).
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R")); source(ruta("lib", "semantica.R")); source(ruta("lib", "motor.R"))
cfg <- etl_inicio("06 risk factors")
sch <- cfg$destino$schema; TIPO <- cfg$tipo_registro
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
ros <- roseta(cfg)

x <- origen_formulario(cfg, "factores_de_riesgo_de_infeccion_por_bacteria_multi")
campos <- setdiff(names(x), c("record_id", "instancia"))
salta <- filas_vacias(x, campos, ceros = FALSE)
log_msg("Source: ", nrow(x), " forms; skipping ", sum(salta), " empty")
x <- con_contexto(x[!salta], contexto(con, sch, ros))
log_msg("'No' of item 61 not loaded because item 60 is Yes: ", x[hospit_mes_previo %in% "0" & hospit_ano_previo %in% "1", .N])

filas <- procesar(x, function(f, pon) {
  for (nombre in campos) {
    valor <- f[[nombre]]
    if (is.na(valor)) next
    if (nombre == "hospit_mes_previo" && valor == "0" && f$hospit_ano_previo %in% "1") next
    pon("observation", person_id = f$person_id, observation_concept_id = ros$id(nombre, "semantic_link", valor),
        observation_date = f$ingreso, observation_type_concept_id = TIPO, value_as_number = NA,
        value_as_concept_id = ros$id(nombre, "value_link", valor), value_source_value = valor, observation_event_id = NA,
        obs_event_field_concept_id = NA, visit_occurrence_id = f$visit_id, observation_source_value = nombre)
  }
})

transaccion(con, sch, filas, 6, "06 risk factors")
