#!/usr/bin/env Rscript
# =============================================================================
# 12-otros_cultivos.R: repeating form "otros_cultivos_en_urgencias"
#   -> SPECIMEN, MEASUREMENT, OBSERVATION and EPISODE_EVENT
# -----------------------------------------------------------------------------
# As for the blood culture (11), on the culture date and with the ED visit, with these differences:
#   - the specimen and the culture test depend on tipo_cultivo (urine or unspecified specimen); the culture is
#     recorded as positive (value_link without a value);
#   - the organism OBSERVATION is always created (empty -> 4259632 Organism);
#   - multidrug resistance and phenotypes from bmr_etiologia_otros and fenotipo_resistencia_otros.
# Each row has its EPISODE_EVENT with the patient's episode (rule P4).
# An instance is skipped if all its values are empty or "0".
# Block 12.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R")); source(ruta("lib", "semantica.R")); source(ruta("lib", "motor.R"))
cfg <- etl_inicio("12 other cultures")
CAMPO <- CAMPO_ENLACE
sch <- cfg$destino$schema; TIPO <- cfg$tipo_registro
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
ros <- roseta(cfg)
ORGANISMO <- "4259632"

x <- origen_formulario(cfg, "otros_cultivos_en_urgencias")
campos <- setdiff(names(x), c("record_id", "instancia"))
salta <- filas_vacias(x, campos, ceros = TRUE)
log_msg("Source: ", nrow(x), " instances; skipping ", sum(salta), " empty or all-zero")
x <- con_contexto(x[!salta], contexto(con, sch, ros))
x[episodios(con, sch), on = "person_id", episode_id := i.episode_id]
moo <- maps_to_unico(con, sch, "SNOMED", x$microorganismo_otros_cult)
FENO <- campos[startsWith(campos, "feno")]
FUENTE <- fuente_cultivo(con, sch, cfg, c(unname(moo), ORGANISMO))
PRUEBA <- prueba_cultivo(con, sch, cfg, c(unname(moo), ORGANISMO))

filas <- procesar(x, function(f, pon) {
  fecha <- f$fecha_otros_cultivos
  evento <- function(ref, campo) pon("episode_event", episode_id = f$episode_id, event_id = ref, episode_event_field_concept_id = campo)
  ref_s <- pon("specimen", person_id = f$person_id,
               specimen_concept_id = ros$id("especimen_otros_cultivos_urg", "semantic_link", f$tipo_cultivo),
               specimen_date = fecha, specimen_type_concept_id = TIPO)
  evento(ref_s, CAMPO[["specimen"]])
  moo_c <- if (is.na(f$microorganismo_otros_cult)) ORGANISMO else moo[[f$microorganismo_otros_cult]]
  prueba <- ros$id("tipo_cultivo", "semantic_link", f$tipo_cultivo)
  ref_m <- pon("measurement", person_id = f$person_id, measurement_concept_id = PRUEBA(prueba, moo_c), measurement_source_concept_id = FUENTE(prueba, moo_c),
               measurement_date = fecha, measurement_type_concept_id = TIPO, operator_concept_id = NA, value_as_number = NA,
               value_as_concept_id = ros$id("tipo_cultivo", "value_link"), unit_concept_id = NA,
               measurement_event_id = ref_s, meas_event_field_concept_id = CAMPO[["specimen"]], visit_occurrence_id = f$visit_id,
               measurement_source_value = "tipo_cultivo", value_source_value = f$tipo_cultivo)
  evento(ref_m, CAMPO[["measurement"]])
  ref_o <- pon("observation", person_id = f$person_id, observation_concept_id = moo_c, observation_date = fecha,
               observation_type_concept_id = TIPO, value_as_number = NA, value_as_concept_id = NA,
               value_source_value = f$microorganismo_otros_cult, observation_event_id = ref_m, obs_event_field_concept_id = CAMPO[["measurement"]],
               visit_occurrence_id = f$visit_id, observation_source_value = NA)
  evento(ref_o, CAMPO[["observation"]])
  # Multidrug resistance (rule M3): Yes or No, with its value; phenotypes only with Yes (rule M4)
  if (f$bmr_etiologia_otros %in% c("0", "1")) {
    ref_b <- pon("observation", person_id = f$person_id, observation_concept_id = ros$id("bmr_etiologia_otros", "semantic_link", f$bmr_etiologia_otros),
                 observation_date = fecha, observation_type_concept_id = TIPO, value_as_number = NA,
                 value_as_concept_id = ros$id("bmr_etiologia_otros", "value_link", f$bmr_etiologia_otros), value_source_value = f$bmr_etiologia_otros,
                 observation_event_id = ref_o, obs_event_field_concept_id = CAMPO[["observation"]],
                 visit_occurrence_id = f$visit_id, observation_source_value = NA)
    evento(ref_b, CAMPO[["observation"]])
  }
  if (f$bmr_etiologia_otros %in% "1") {
    for (n in FENO) if (!is.na(f[[n]]) && f[[n]] == "1") {
      cod <- sub("^.*___([0-9]+)$", "\\1", n)
      ref_f <- pon("measurement", person_id = f$person_id, measurement_concept_id = ros$id("fenotipo_resistencia_otros", "semantic_link", cod),
                   measurement_date = fecha, measurement_type_concept_id = TIPO, operator_concept_id = NA, value_as_number = NA,
                   value_as_concept_id = ros$id("fenotipo_resistencia_otros", "value_link", cod), unit_concept_id = NA,
                   measurement_event_id = ref_o, meas_event_field_concept_id = CAMPO[["observation"]], visit_occurrence_id = f$visit_id,
                   measurement_source_value = "fenotipo_resistencia_otros", value_source_value = cod)
      evento(ref_f, CAMPO[["measurement"]])
    }
  }
})

transaccion(con, sch, filas, 12, "12 other cultures")
