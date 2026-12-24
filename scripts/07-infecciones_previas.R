#!/usr/bin/env Rscript
# =============================================================================
# 07-infecciones_previas.R: repeating form "infecciones_previas"
#   -> CONDITION_OCCURRENCE, SPECIMEN, MEASUREMENT, OBSERVATION and FACT_RELATIONSHIP (rule L1)
# -----------------------------------------------------------------------------
# Per instance, on the date of the infection (empty -> admission - 365 days) and without a visit (rules P5 and P6):
#   - CONDITION of the infectious syndrome (empty -> the concept of value "13", with condition_source_value NULL);
#   - the microbiological chain (rules M1 to M4): SPECIMEN; MEASUREMENT of the culture (positive) with the specimen
#     as event; OBSERVATION of the organism ('Maps to' of its SNOMED CT code; empty -> 4259632 Organism) with the
#     culture as event; if bmr_infec_previa is "1" or "0", multidrug resistance OBSERVATION (Yes 9191, No 9189)
#     with the organism as event, and with "1", one MEASUREMENT per ticked resistance phenotype, with the organism
#     as event;
#   - two FACT_RELATIONSHIP rows: condition -> organism (Has causative agent) and the reverse (Causative agent of).
# The instance is skipped if all its values are empty or "0".
# Block 7.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R")); source(ruta("lib", "semantica.R")); source(ruta("lib", "motor.R"))
cfg <- etl_inicio("07 previous infections")
CAMPO <- CAMPO_ENLACE
sch <- cfg$destino$schema; TIPO <- cfg$tipo_registro
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
ros <- roseta(cfg)
ORGANISMO <- "4259632"

x <- origen_formulario(cfg, "infecciones_previas")
campos <- setdiff(names(x), c("record_id", "instancia"))
salta <- filas_vacias(x, campos, ceros = TRUE)
log_msg("Source: ", nrow(x), " instances; skipping ", sum(salta), " empty or all-zero")
x <- con_contexto(x[!salta], contexto(con, sch, ros))
moo <- maps_to_unico(con, sch, "SNOMED", x$microorganism_infec_prev)
fr <- conceptos_relacion(con, sch)
FENO <- campos[startsWith(campos, "feno")]
FUENTE <- fuente_cultivo(con, sch, cfg, c(unname(moo), ORGANISMO))
PRUEBA <- prueba_cultivo(con, sch, cfg, c(unname(moo), ORGANISMO))

filas <- procesar(x, function(f, pon) {
  if (is.na(f$fecha_infeccion) && is.na(f$ingreso)) stop("no admission date", call. = FALSE)
  fecha <- if (is.na(f$fecha_infeccion)) f$ingreso - 365 else f$fecha_infeccion
  sind <- if (is.na(f$sindrome_infeccioso)) "13" else f$sindrome_infeccioso
  ref_c <- pon("condition_occurrence", person_id = f$person_id,
               condition_concept_id = ros$id("sindrome_infeccioso", "semantic_link", sind), condition_start_date = fecha,
               condition_type_concept_id = TIPO, visit_occurrence_id = NA, condition_source_value = f$sindrome_infeccioso)
  ref_s <- pon("specimen", person_id = f$person_id, specimen_concept_id = ros$id("especimen_infecciones_previas", "semantic_link"),
               specimen_date = fecha, specimen_type_concept_id = TIPO)
  moo_c <- if (is.na(f$microorganism_infec_prev)) ORGANISMO else moo[[f$microorganism_infec_prev]]
  prueba <- ros$id("cultivo_infecciones_previas", "semantic_link")
  ref_m <- pon("measurement", person_id = f$person_id, measurement_concept_id = PRUEBA(prueba, moo_c), measurement_source_concept_id = FUENTE(prueba, moo_c),
               measurement_date = fecha, measurement_type_concept_id = TIPO, operator_concept_id = NA, value_as_number = NA,
               value_as_concept_id = ros$id("cultivo_infecciones_previas", "value_link"), unit_concept_id = NA,
               measurement_event_id = ref_s, meas_event_field_concept_id = CAMPO[["specimen"]], visit_occurrence_id = NA,
               measurement_source_value = "cultivo_infecciones_previas", value_source_value = f$cultivo_infecciones_previas)
  ref_o <- pon("observation", person_id = f$person_id, observation_concept_id = moo_c, observation_date = fecha,
               observation_type_concept_id = TIPO, value_as_number = NA, value_as_concept_id = NA,
               value_source_value = f$microorganism_infec_prev, observation_event_id = ref_m, obs_event_field_concept_id = CAMPO[["measurement"]],
               visit_occurrence_id = NA, observation_source_value = NA)
  # Multidrug resistance (rule M3): Yes or No, with its value; the phenotypes, only with Yes (rule M4)
  if (f$bmr_infec_previa %in% c("0", "1")) {
    ref_b <- pon("observation", person_id = f$person_id, observation_concept_id = ros$id("bmr_infec_previa", "semantic_link", f$bmr_infec_previa),
                 observation_date = fecha, observation_type_concept_id = TIPO, value_as_number = NA,
                 value_as_concept_id = ros$id("bmr_infec_previa", "value_link", f$bmr_infec_previa), value_source_value = f$bmr_infec_previa,
                 observation_event_id = ref_o, obs_event_field_concept_id = CAMPO[["observation"]],
                 visit_occurrence_id = NA, observation_source_value = NA)
  }
  if (f$bmr_infec_previa %in% "1") {
    for (n in FENO) if (!is.na(f[[n]]) && f[[n]] == "1") {
      cod <- sub("^.*___([0-9]+)$", "\\1", n)
      pon("measurement", person_id = f$person_id, measurement_concept_id = ros$id("feno_resist_infec_prev", "semantic_link", cod),
          measurement_date = fecha, measurement_type_concept_id = TIPO, operator_concept_id = NA, value_as_number = NA,
          value_as_concept_id = ros$id("feno_resist_infec_prev", "value_link", cod), unit_concept_id = NA,
          measurement_event_id = ref_o, meas_event_field_concept_id = CAMPO[["observation"]], visit_occurrence_id = NA,
          measurement_source_value = "feno_resist_infec_prev", value_source_value = cod)
    }
  }
  pon("fact_relationship", domain_concept_id_1 = fr$Condition, fact_id_1 = ref_c, domain_concept_id_2 = fr$Observation,
      fact_id_2 = ref_o, relationship_concept_id = fr$tiene_agente)
  pon("fact_relationship", domain_concept_id_1 = fr$Observation, fact_id_1 = ref_o, domain_concept_id_2 = fr$Condition,
      fact_id_2 = ref_c, relationship_concept_id = fr$agente_de)
})

transaccion(con, sch, filas, 7, "07 previous infections")
