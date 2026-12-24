#!/usr/bin/env Rscript
# =============================================================================
# 05-sepsis.R: form "sepsis" -> CONDITION_OCCURRENCE (site of infection, sepsis, shock), EPISODE and EPISODE_EVENT,
#              MEASUREMENT, PROCEDURE_OCCURRENCE and OBSERVATION
# -----------------------------------------------------------------------------
# Field by field in the order of the export, with the index date and the ED visit (rules P5 and P6):
#   - foco (empty -> "12", unknown): CONDITION with status 32890 (rule S1); then the patient's EPISODE
#     (32533, object 432250; rule P4) and an EPISODE_EVENT linking episode and condition;
#   - sepsis and shock_septico: value other than "0" -> CONDITION; "0" is not loaded (rule S2);
#   - estado_mental_alterado -> OBSERVATION (rule H3);
#   - lactato_serico -> MEASUREMENT with the operator and the threshold from the mapping table;
#   - vasopresores: "0" -> OBSERVATION (rule H3); any other value -> PROCEDURE_OCCURRENCE;
#   - other fields (SOFA and qSOFA scores, CRP) -> MEASUREMENT with the value and its unit (rule H6).
# The form is skipped if all its values are empty or "0" (and then the default site of infection is not created).
# Block 5: CONDITION (5, 1), MEASUREMENT (5, 2), OBSERVATION (5, 3), EPISODE (5, 4), PROCEDURE_OCCURRENCE (5, 5).
# Script 14 later sets the EPISODE dates.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R")); source(ruta("lib", "semantica.R")); source(ruta("lib", "motor.R"))
cfg <- etl_inicio("05 sepsis")
CAMPO <- CAMPO_ENLACE
sch <- cfg$destino$schema; TIPO <- cfg$tipo_registro
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
ros <- roseta(cfg)

x <- origen_formulario(cfg, "sepsis")
campos <- setdiff(names(x), c("record_id", "instancia"))
salta <- filas_vacias(x, campos, ceros = TRUE)
log_msg("Source: ", nrow(x), " forms; skipping ", sum(salta), " empty or all-zero")
x <- con_contexto(x[!salta], contexto(con, sch, ros))
log_msg("'No' not loaded (rule S2): sepsis ", sum(x$sepsis %in% "0"), ", septic shock ", sum(x$shock_septico %in% "0"))

filas <- procesar(x, function(f, pon) {
  obs <- function(nombre, valor)
    pon("observation", person_id = f$person_id, observation_concept_id = ros$id(nombre, "semantic_link", valor),
        observation_date = f$ingreso, observation_type_concept_id = TIPO, value_as_number = NA,
        value_as_concept_id = ros$id(nombre, "value_link", valor), value_source_value = valor, observation_event_id = NA,
        obs_event_field_concept_id = NA, visit_occurrence_id = f$visit_id, observation_source_value = nombre)
  cond <- function(nombre, valor, estado = NA)
    pon("condition_occurrence", person_id = f$person_id, condition_concept_id = ros$id(nombre, "semantic_link", valor),
        condition_start_date = f$ingreso, condition_type_concept_id = TIPO, condition_status_concept_id = estado,
        visit_occurrence_id = f$visit_id, condition_source_value = valor)
  medida <- function(nombre, valor, concepto, operador, numero, unidad)
    pon("measurement", person_id = f$person_id, measurement_concept_id = concepto, measurement_date = f$ingreso,
        measurement_type_concept_id = TIPO, operator_concept_id = operador, value_as_number = numero,
        value_as_concept_id = NA, unit_concept_id = unidad, measurement_event_id = NA, meas_event_field_concept_id = NA,
        visit_occurrence_id = f$visit_id, measurement_source_value = nombre, value_source_value = valor)

  for (nombre in campos) {
    valor <- f[[nombre]]
    if (nombre == "foco" && is.na(valor)) valor <- "12"
    if (is.na(valor)) next
    if (nombre %in% c("sepsis", "shock_septico")) {
      if (valor != "0") cond(nombre, valor)
    } else if (nombre == "estado_mental_alterado") {
      obs(nombre, valor)
    } else if (nombre == "foco") {
      ref_cond <- cond(nombre, valor, estado = "32890")
      ref_epi <- pon("episode", person_id = f$person_id, episode_concept_id = "32533", episode_start_date = f$ingreso,
                     episode_type_concept_id = TIPO, episode_object_concept_id = "432250")
      pon("episode_event", episode_id = ref_epi, event_id = ref_cond, episode_event_field_concept_id = CAMPO[["condition_occurrence"]])
    } else if (nombre == "lactato_serico") {
      c1 <- ros$id(nombre, "semantic_link", valor); op <- ros$id(nombre, "operator_link", valor)
      num <- ros$codigo(nombre, "value_link", valor); u <- ros$id(nombre, "units_link", valor)
      medida(nombre, valor, c1, op, num, u)
    } else if (nombre == "vasopresores") {
      if (valor != "0")
        pon("procedure_occurrence", person_id = f$person_id, procedure_concept_id = ros$id(nombre, "semantic_link", valor),
            procedure_date = f$ingreso, procedure_type_concept_id = TIPO, visit_occurrence_id = f$visit_id,
            procedure_source_value = valor)
      else obs(nombre, valor)
    } else {
      c1 <- ros$id(nombre, "semantic_link"); u <- ros$id(nombre, "units_link")
      medida(nombre, valor, c1, NA, valor, u)
    }
  }
})

transaccion(con, sch, filas, 5, "05 sepsis")
