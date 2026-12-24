#!/usr/bin/env Rscript
# =============================================================================
# 11-hemocultivo.R: repeating form "hemocultivo_de_urgencias"
#   -> SPECIMEN, MEASUREMENT, OBSERVATION and EPISODE_EVENT
# -----------------------------------------------------------------------------
# For each instance, on the blood culture date and with the ED visit (rules P5 and P6), the microbiology chain
# (rules M1 to M5):
#   - SPECIMEN (blood);
#   - MEASUREMENT of the blood culture with the result (positive or negative) and its event on the specimen;
#   - if positive: OBSERVATION of the organism ('Maps to' of its SNOMED CT code; empty -> 4259632 Organism) with
#     its event on the culture; if bmr_etiologia is "1" or "0", MDRO OBSERVATION (Yes 9191, No 9189) with
#     its event on the organism, and with "1", one MEASUREMENT per ticked phenotype, with its event on the organism.
# Each row has its EPISODE_EVENT with the patient's episode (rule P4).
# An instance is skipped if all its values are empty or "0".
# Block 11.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R")); source(ruta("lib", "semantica.R")); source(ruta("lib", "motor.R"))
cfg <- etl_inicio("11 blood culture")
CAMPO <- CAMPO_ENLACE
sch <- cfg$destino$schema; TIPO <- cfg$tipo_registro
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
ros <- roseta(cfg)
ORGANISMO <- "4259632"

x <- origen_formulario(cfg, "hemocultivo_de_urgencias")
campos <- setdiff(names(x), c("record_id", "instancia"))
salta <- filas_vacias(x, campos, ceros = TRUE)
log_msg("Source: ", nrow(x), " instances; skipping ", sum(salta), " empty or all-zero")
x <- con_contexto(x[!salta], contexto(con, sch, ros))
x[episodios(con, sch), on = "person_id", episode_id := i.episode_id]
moo <- maps_to_unico(con, sch, "SNOMED", x[hemo_positivo_si_no %in% "1", microorganismo])
FENO <- campos[startsWith(campos, "feno")]
FUENTE <- fuente_cultivo(con, sch, cfg, c(unname(moo), ORGANISMO))
PRUEBA <- prueba_cultivo(con, sch, cfg, c(unname(moo), ORGANISMO))

filas <- procesar(x, function(f, pon) {
  fecha <- f$fecha_hemocultivo
  evento <- function(ref, campo) pon("episode_event", episode_id = f$episode_id, event_id = ref, episode_event_field_concept_id = campo)
  ref_s <- pon("specimen", person_id = f$person_id, specimen_concept_id = ros$id("especimen_hemocultivo_urg", "semantic_link"),
               specimen_date = fecha, specimen_type_concept_id = TIPO)
  evento(ref_s, CAMPO[["specimen"]])
  moo_c <- if (!f$hemo_positivo_si_no %in% "1") NA_character_ else if (is.na(f$microorganismo)) ORGANISMO else moo[[f$microorganismo]]
  prueba <- ros$id("hemo_positivo_si_no", "semantic_link")
  ref_m <- pon("measurement", person_id = f$person_id, measurement_concept_id = PRUEBA(prueba, moo_c, negativo = f$hemo_positivo_si_no %in% "0"),
               measurement_source_concept_id = FUENTE(prueba, moo_c, negativo = f$hemo_positivo_si_no %in% "0"),
               measurement_date = fecha, measurement_type_concept_id = TIPO, operator_concept_id = NA, value_as_number = NA,
               value_as_concept_id = ros$id("hemo_positivo_si_no", "value_link", f$hemo_positivo_si_no), unit_concept_id = NA,
               measurement_event_id = ref_s, meas_event_field_concept_id = CAMPO[["specimen"]], visit_occurrence_id = f$visit_id,
               measurement_source_value = "hemo_positivo_si_no", value_source_value = f$hemo_positivo_si_no)
  evento(ref_m, CAMPO[["measurement"]])
  if (f$hemo_positivo_si_no %in% "1") {
    ref_o <- pon("observation", person_id = f$person_id, observation_concept_id = moo_c, observation_date = fecha,
                 observation_type_concept_id = TIPO, value_as_number = NA, value_as_concept_id = NA,
                 value_source_value = f$microorganismo, observation_event_id = ref_m, obs_event_field_concept_id = CAMPO[["measurement"]],
                 visit_occurrence_id = f$visit_id, observation_source_value = NA)
    evento(ref_o, CAMPO[["observation"]])
    # Multidrug resistance (rule M3): Yes or No, with its value; phenotypes only with Yes (rule M4)
    if (f$bmr_etiologia %in% c("0", "1")) {
      ref_b <- pon("observation", person_id = f$person_id, observation_concept_id = ros$id("bmr_etiologia", "semantic_link", f$bmr_etiologia),
                   observation_date = fecha, observation_type_concept_id = TIPO, value_as_number = NA,
                   value_as_concept_id = ros$id("bmr_etiologia", "value_link", f$bmr_etiologia), value_source_value = f$bmr_etiologia,
                   observation_event_id = ref_o, obs_event_field_concept_id = CAMPO[["observation"]],
                   visit_occurrence_id = f$visit_id, observation_source_value = NA)
      evento(ref_b, CAMPO[["observation"]])
    }
    if (f$bmr_etiologia %in% "1") {
      for (n in FENO) if (!is.na(f[[n]]) && f[[n]] == "1") {
        cod <- sub("^.*___([0-9]+)$", "\\1", n)
        ref_f <- pon("measurement", person_id = f$person_id, measurement_concept_id = ros$id("fenotipo_resistencia", "semantic_link", cod),
                     measurement_date = fecha, measurement_type_concept_id = TIPO, operator_concept_id = NA, value_as_number = NA,
                     value_as_concept_id = ros$id("fenotipo_resistencia", "value_link", cod), unit_concept_id = NA,
                     measurement_event_id = ref_o, meas_event_field_concept_id = CAMPO[["observation"]], visit_occurrence_id = f$visit_id,
                     measurement_source_value = "fenotipo_resistencia", value_source_value = cod)
        evento(ref_f, CAMPO[["measurement"]])
      }
    }
  }
})

transaccion(con, sch, filas, 11, "11 blood culture")
