#!/usr/bin/env Rscript
# =============================================================================
# 03-signos.R: form "signos" -> MEASUREMENT, CONDITION_OCCURRENCE and OBSERVATION (rule H5)
# -----------------------------------------------------------------------------
# The variables come in pairs, in the order of the export (numeric vital sign value, categorical sign):
# temperatura / hipotermia_hipertermia, frec_cardiaca / taquicardia, frec_respiratoria / taquipnea,
# tension_arterial / hipotension, saturacion_o2 / hipoxemia. For each pair with any value:
#   - the vital sign value, if present, goes to MEASUREMENT with its unit;
#   - the sign:
#       * without temperature and with hipotermia_hipertermia: temperature MEASUREMENT with the operator and the
#         threshold from the mapping table, plus the CONDITION of the sign;
#       * with a vital sign value and no sign: the sign is derived from the value with the fixed thresholds of
#         rule H5 (the value must be an integer); saturation > 94 gives hipoxemia "0", which goes to OBSERVATION
#         (rule H3);
#       * with a sign: CONDITION of the sign (hipoxemia "0" goes to OBSERVATION, rule H3).
#   All with the ED visit and the index date (rules P5 and P6). condition_source_value is the value of the sign;
#   measurement_source_value, the name of the variable.
# The form is skipped only if everything is empty.
# Block 3: CONDITION_OCCURRENCE in id_base(3, 1), MEASUREMENT in (3, 2), OBSERVATION in (3, 3).
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R")); source(ruta("lib", "semantica.R")); source(ruta("lib", "motor.R"))
cfg <- etl_inicio("03 vital signs")
sch <- cfg$destino$schema; TIPO <- cfg$tipo_registro
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
ros <- roseta(cfg)

x <- origen_formulario(cfg, "signos")
campos <- setdiff(names(x), c("record_id", "instancia"))
if (length(campos) %% 2) stop("signos must have an even number of fields")
salta <- filas_vacias(x, campos, ceros = FALSE)
log_msg("Source: ", nrow(x), " forms; skipping ", sum(salta), " empty")
x <- con_contexto(x[!salta], contexto(con, sch, ros))

CONSTANTES <- c("temperatura", "frec_cardiaca", "frec_respiratoria", "tension_arterial", "saturacion_o2")

filas <- procesar(x, function(f, pon) {
  medida <- function(concepto, operador, valor, unidad, fuente, valor_fuente)
    pon("measurement", person_id = f$person_id, measurement_concept_id = concepto, measurement_date = f$ingreso,
        measurement_type_concept_id = TIPO, operator_concept_id = operador, value_as_number = valor,
        value_as_concept_id = NA, unit_concept_id = unidad, measurement_event_id = NA, meas_event_field_concept_id = NA,
        visit_occurrence_id = f$visit_id, measurement_source_value = fuente, value_source_value = valor_fuente)
  condicion <- function(concepto, valor)
    pon("condition_occurrence", person_id = f$person_id, condition_concept_id = concepto, condition_start_date = f$ingreso,
        condition_type_concept_id = TIPO, visit_occurrence_id = f$visit_id, condition_source_value = valor)
  observacion <- function(concepto, valor_concepto, valor, nombre)
    pon("observation", person_id = f$person_id, observation_concept_id = concepto, observation_date = f$ingreso,
        observation_type_concept_id = TIPO, value_as_number = NA, value_as_concept_id = valor_concepto,
        value_source_value = valor, observation_event_id = NA, obs_event_field_concept_id = NA,
        visit_occurrence_id = f$visit_id, observation_source_value = nombre)

  trabajador <- function(nombre, valor, e1_hecho, e1_nombre = NA, e1_valor = NA) {
    if (nombre %in% CONSTANTES) {
      c1 <- ros$id(nombre, "semantic_link"); u <- ros$id(nombre, "units_link")
      medida(c1, NA, valor, u, nombre, valor)
    } else if (!e1_hecho && nombre == "hipotermia_hipertermia") {
      c1 <- ros$id(e1_nombre, "semantic_link"); op <- ros$id(nombre, "operator_link", valor)
      num <- ros$codigo(nombre, "value_link", valor); u <- ros$id(nombre, "units_link", valor)
      medida(c1, op, num, u, nombre, valor)
      condicion(ros$id(nombre, "semantic_link", valor), valor)
    } else if (e1_hecho && is.na(valor)) {
      v <- entero(e1_valor, e1_nombre)
      valor <- switch(e1_nombre,
                      temperatura = if (v < 36) "1" else if (v > 38) "2" else "0",
                      frec_cardiaca = if (v > 90) "1" else "0",
                      frec_respiratoria = if (v >= 22) "1" else "0",
                      tension_arterial = if (v <= 100) "1" else "0",
                      saturacion_o2 = if (v <= 94) "1" else "0")
      if (e1_nombre == "saturacion_o2" && valor == "0") {
        observacion(ros$id(nombre, "semantic_link", valor), ros$id(nombre, "value_link", valor), valor, nombre)
        return(invisible())
      }
      condicion(ros$id(nombre, "semantic_link", valor), valor)
    } else if (!is.na(valor)) {
      if (nombre == "hipoxemia" && valor == "0")
        observacion(ros$id(nombre, "semantic_link", valor), ros$id(nombre, "value_link", valor), valor, nombre)
      else condicion(ros$id(nombre, "semantic_link", valor), valor)
    }
  }

  for (i in seq(1, length(campos), by = 2)) {
    n1 <- campos[i]; val1 <- f[[n1]]; n2 <- campos[i + 1]; val2 <- f[[n2]]
    hecho <- FALSE
    if (!(is.na(val1) && is.na(val2))) {
      if (!is.na(val1)) { hecho <- TRUE; trabajador(n1, val1, TRUE) }
      trabajador(n2, val2, hecho, n1, val1)
    }
  }
})

transaccion(con, sch, filas, 3, "03 vital signs")
