#!/usr/bin/env Rscript
# =============================================================================
# 08-colonizaciones_previas.R: repeating form "colonizaciones_previas"
#   -> OBSERVATION, SPECIMEN, MEASUREMENT and FACT_RELATIONSHIP (rule L2)
# -----------------------------------------------------------------------------
# As for previous infections (07), on the colonisation date (empty -> admission - 365 days) and without a visit, but:
#   - instead of a condition, a carrier OBSERVATION (portador_agente_infeccioso), with
#     value_source_value = "portador_agente_infeccioso" (the variable name);
#   - the two FACT_RELATIONSHIP rows link two observations (carrier <-> organism).
# An instance is skipped if all its values are empty or "0".
# Block 8.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R")); source(ruta("lib", "semantica.R")); source(ruta("lib", "motor.R"))
cfg <- etl_inicio("08 previous colonisations")
CAMPO <- CAMPO_ENLACE
sch <- cfg$destino$schema; TIPO <- cfg$tipo_registro
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
ros <- roseta(cfg)
ORGANISMO <- "4259632"

x <- origen_formulario(cfg, "colonizaciones_previas")
campos <- setdiff(names(x), c("record_id", "instancia"))
salta <- filas_vacias(x, campos, ceros = TRUE)
log_msg("Source: ", nrow(x), " instances; skipping ", sum(salta), " empty or all-zero")
x <- con_contexto(x[!salta], contexto(con, sch, ros))
moo <- maps_to_unico(con, sch, "SNOMED", x$microorganismo_colonizador)
fr <- conceptos_relacion(con, sch)
FENO <- campos[startsWith(campos, "feno")]
FUENTE <- fuente_cultivo(con, sch, cfg, c(unname(moo), ORGANISMO))
PRUEBA <- prueba_cultivo(con, sch, cfg, c(unname(moo), ORGANISMO))

filas <- procesar(x, function(f, pon) {
  if (is.na(f$fecha_colonizacion) && is.na(f$ingreso)) stop("no admission date", call. = FALSE)
  fecha <- if (is.na(f$fecha_colonizacion)) f$ingreso - 365 else f$fecha_colonizacion
  ref_p <- pon("observation", person_id = f$person_id, observation_concept_id = ros$id("portador_agente_infeccioso", "semantic_link"),
               observation_date = fecha, observation_type_concept_id = TIPO, value_as_number = NA, value_as_concept_id = NA,
               value_source_value = "portador_agente_infeccioso", observation_event_id = NA, obs_event_field_concept_id = NA,
               visit_occurrence_id = NA, observation_source_value = NA)
  ref_s <- pon("specimen", person_id = f$person_id, specimen_concept_id = ros$id("especimen_coloniza_previas", "semantic_link"),
               specimen_date = fecha, specimen_type_concept_id = TIPO)
  moo_c <- if (is.na(f$microorganismo_colonizador)) ORGANISMO else moo[[f$microorganismo_colonizador]]
  prueba <- ros$id("cultivo_colonizaciones_previas", "semantic_link")
  ref_m <- pon("measurement", person_id = f$person_id, measurement_concept_id = PRUEBA(prueba, moo_c), measurement_source_concept_id = FUENTE(prueba, moo_c),
               measurement_date = fecha, measurement_type_concept_id = TIPO, operator_concept_id = NA, value_as_number = NA,
               value_as_concept_id = ros$id("cultivo_colonizaciones_previas", "value_link"), unit_concept_id = NA,
               measurement_event_id = ref_s, meas_event_field_concept_id = CAMPO[["specimen"]], visit_occurrence_id = NA,
               measurement_source_value = "cultivo_colonizaciones_previas", value_source_value = f$cultivo_colonizaciones_previas)
  ref_o <- pon("observation", person_id = f$person_id, observation_concept_id = moo_c, observation_date = fecha,
               observation_type_concept_id = TIPO, value_as_number = NA, value_as_concept_id = NA,
               value_source_value = f$microorganismo_colonizador, observation_event_id = ref_m, obs_event_field_concept_id = CAMPO[["measurement"]],
               visit_occurrence_id = NA, observation_source_value = NA)
  # Multidrug resistance (rule M3): Yes or No, with its value; phenotypes only with Yes (rule M4)
  if (f$bmr_colonizador %in% c("0", "1")) {
    ref_b <- pon("observation", person_id = f$person_id, observation_concept_id = ros$id("bmr_colonizador", "semantic_link", f$bmr_colonizador),
                 observation_date = fecha, observation_type_concept_id = TIPO, value_as_number = NA,
                 value_as_concept_id = ros$id("bmr_colonizador", "value_link", f$bmr_colonizador), value_source_value = f$bmr_colonizador,
                 observation_event_id = ref_o, obs_event_field_concept_id = CAMPO[["observation"]],
                 visit_occurrence_id = NA, observation_source_value = NA)
  }
  if (f$bmr_colonizador %in% "1") {
    for (n in FENO) if (!is.na(f[[n]]) && f[[n]] == "1") {
      cod <- sub("^.*___([0-9]+)$", "\\1", n)
      pon("measurement", person_id = f$person_id, measurement_concept_id = ros$id("fenotipo_resist_colo", "semantic_link", cod),
          measurement_date = fecha, measurement_type_concept_id = TIPO, operator_concept_id = NA, value_as_number = NA,
          value_as_concept_id = ros$id("fenotipo_resist_colo", "value_link", cod), unit_concept_id = NA,
          measurement_event_id = ref_o, meas_event_field_concept_id = CAMPO[["observation"]], visit_occurrence_id = NA,
          measurement_source_value = "fenotipo_resist_colo", value_source_value = cod)
    }
  }
  pon("fact_relationship", domain_concept_id_1 = fr$Observation, fact_id_1 = ref_p, domain_concept_id_2 = fr$Observation,
      fact_id_2 = ref_o, relationship_concept_id = fr$tiene_agente)
  pon("fact_relationship", domain_concept_id_1 = fr$Observation, fact_id_1 = ref_o, domain_concept_id_2 = fr$Observation,
      fact_id_2 = ref_p, relationship_concept_id = fr$agente_de)
})

transaccion(con, sch, filas, 8, "08 previous colonisations")
