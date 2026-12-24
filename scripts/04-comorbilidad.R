#!/usr/bin/env Rscript
# =============================================================================
# 04-comorbilidad.R: form "comorbilidad" -> OBSERVATION and MEASUREMENT
# -----------------------------------------------------------------------------
# History items with rules H2 to H4, field by field in the order of the export (22 fields; situacion_funcional_basal
# is not loaded):
#   - escala_karnofsky and indice_de_charlson -> MEASUREMENT with the value and its unit (rule H6);
#   - tipo_hepatopatia -> OBSERVATION 'History of' with the type as value; only if hepatopatia is 1 or 3 (with any
#     other value the load stops);
#   - value "0" -> OBSERVATION 'no history of' with the condition as value (rule H3). Neoplasia "0" is not loaded
#     if linfoma, leucemia or tipo_cancer indicate a malignant neoplasm (exception to rule H3);
#   - tipo_cancer -> OBSERVATION 'History of' with the standard concept of the ICD-10-CM code: one row for each
#     valid 'Maps to', in concept_id order, all with the same source value (rule V2; C14 gives three);
#   - causa_inmunosupresion -> OBSERVATION 'History of' with the cause as value;
#   - diabetes "2" (with end-organ damage) -> two 'History of' rows, one with the value of diabetes "1" and the
#     other with its own, because the complication does not descend from diabetes in the vocabulary (rule H4);
#   - other fields -> OBSERVATION with the concept and the value from the mapping table for the value (rules H2
#     and H3).
# All with the ED visit and the index date (rules P5 and P6); observation_source_value = name of the variable.
# The form is skipped only if all 22 fields are empty.
# Block 4: MEASUREMENT in id_base(4, 2) and OBSERVATION in (4, 3).
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R")); source(ruta("lib", "semantica.R")); source(ruta("lib", "motor.R"))
cfg <- etl_inicio("04 comorbidity")
# Lymphoma, leukaemia or cancer type other than "0": there is a malignant neoplasm even if the solid one is "No"
con_neoplasia_maligna <- function(f) any(vapply(c("linfoma", "leucemia", "tipo_cancer"),
                                                function(k) { v <- f[[k]]; !is.na(v) && v != "0" }, logical(1)))
sch <- cfg$destino$schema; TIPO <- cfg$tipo_registro
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
ros <- roseta(cfg)

CAMPOS <- c("infarto", "insuficiencia_cardiaca", "evp", "e_cerebrovascular", "demencia", "e_pulmonar_cronica",
            "ulcera_peptica", "colagenopatia", "hemiplejia", "erc", "neoplasia", "tipo_cancer", "linfoma", "leucemia",
            "sida", "hepatopatia", "tipo_hepatopatia", "diabetes", "indice_de_charlson", "inmunosupresion",
            "causa_inmunosupresion", "escala_karnofsky")
x <- origen_formulario(cfg, "comorbilidad", CAMPOS)
campos <- setdiff(names(x), c("record_id", "instancia"))
salta <- filas_vacias(x, campos, ceros = FALSE)
log_msg("Source: ", nrow(x), " forms; skipping ", sum(salta), " empty")
x <- con_contexto(x[!salta], contexto(con, sch, ros))
log_msg("Neoplasia '0' not loaded (lymphoma, leukaemia or cancer type): ",
        sum(vapply(seq_len(nrow(x)), function(i) isTRUE(x$neoplasia[i] == "0") && con_neoplasia_maligna(x[i]), logical(1))))

# Cancer type: all valid 'Maps to' of each ICD-10-CM code (rule V2)
codigos <- setdiff(unique(na.omit(x$tipo_cancer)), "0")
icd <- maps_to_todos(con, sch, "ICD10CM", codigos)

filas <- procesar(x, function(f, pon) {
  obs <- function(concepto, valor_concepto, valor, nombre)
    pon("observation", person_id = f$person_id, observation_concept_id = concepto, observation_date = f$ingreso,
        observation_type_concept_id = TIPO, value_as_number = NA, value_as_concept_id = valor_concepto,
        value_source_value = valor, observation_event_id = NA, obs_event_field_concept_id = NA,
        visit_occurrence_id = f$visit_id, observation_source_value = nombre)
  gravedad <- NA_character_
  for (nombre in campos) {
    valor <- f[[nombre]]
    if (is.na(valor)) next
    if (nombre == "hepatopatia") gravedad <- valor
    if (nombre %in% c("escala_karnofsky", "indice_de_charlson")) {
      c1 <- ros$id(nombre, "semantic_link"); u <- ros$id(nombre, "units_link")
      pon("measurement", person_id = f$person_id, measurement_concept_id = c1, measurement_date = f$ingreso,
          measurement_type_concept_id = TIPO, operator_concept_id = NA, value_as_number = valor, value_as_concept_id = NA,
          unit_concept_id = u, measurement_event_id = NA, meas_event_field_concept_id = NA, visit_occurrence_id = f$visit_id,
          measurement_source_value = nombre, value_source_value = valor)
    } else if (nombre == "tipo_hepatopatia") {
      if (!(gravedad %in% c("1", "3"))) stop("tipo_hepatopatia with hepatopatia other than 1 and 3", call. = FALSE)
      obs(ros$id(nombre, "semantic_link"), ros$id(nombre, "value_link", valor), valor, nombre)
    } else if (nombre == "neoplasia" && valor == "0" && con_neoplasia_maligna(f)) {
      next
    } else if (valor == "0") {
      obs(ros$id(nombre, "semantic_link", valor), ros$id(nombre, "value_link", valor), valor, nombre)
    } else if (nombre == "tipo_cancer") {
      for (destino in icd[[valor]]) obs(ros$id(nombre, "semantic_link"), destino, valor, nombre)
    } else if (nombre == "causa_inmunosupresion") {
      obs(ros$id(nombre, "semantic_link"), ros$id(nombre, "value_link", valor), valor, nombre)
    } else if (nombre == "diabetes" && valor == "2") {
      obs(ros$id(nombre, "semantic_link", valor), ros$id(nombre, "value_link", "1"), valor, nombre)
      obs(ros$id(nombre, "semantic_link", valor), ros$id(nombre, "value_link", valor), valor, nombre)
    } else {
      obs(ros$id(nombre, "semantic_link", valor), ros$id(nombre, "value_link", valor), valor, nombre)
    }
  }
})

transaccion(con, sch, filas, 4, "04 comorbidity")
