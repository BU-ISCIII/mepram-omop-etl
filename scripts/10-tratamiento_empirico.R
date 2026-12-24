#!/usr/bin/env Rscript
# =============================================================================
# 10-tratamiento_empirico.R: repeating form "tratamiento_empirico" -> DRUG_EXPOSURE and EPISODE_EVENT (rule D2)
# -----------------------------------------------------------------------------
#   - one DRUG_EXPOSURE per standard RxNorm ingredient of the ATC code (rule V3), starting and ending on the index
#     date, with the ED visit, linked by the ATC (drug_source_value and drug_source_concept_id);
#   - one EPISODE_EVENT for each of them, with the patient's episode (rule P4).
# An instance is skipped if the antimicrobial is empty or "0".
# Block 10.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R")); source(ruta("lib", "semantica.R")); source(ruta("lib", "motor.R"))
cfg <- etl_inicio("10 empirical treatment")
CAMPO <- CAMPO_ENLACE
sch <- cfg$destino$schema; TIPO <- cfg$tipo_registro
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
ros <- roseta(cfg)
atc <- atc2ingrediente(con, sch, cfg)

x <- origen_formulario(cfg, "tratamiento_empirico")
campos <- setdiff(names(x), c("record_id", "instancia"))
salta <- filas_vacias(x, campos, ceros = TRUE)
log_msg("Source: ", nrow(x), " instances; skipping ", sum(salta), " empty or all-zero")
x <- con_contexto(x[!salta], contexto(con, sch, ros))
x[episodios(con, sch), on = "person_id", episode_id := i.episode_id]

filas <- procesar(x, function(f, pon) {
  fz <- atc(f$antimicrobiano_empirico)
  for (i in fz$ids) {
    ref_d <- pon("drug_exposure", person_id = f$person_id, drug_concept_id = i, drug_exposure_start_date = f$ingreso,
                 drug_exposure_end_date = f$ingreso, drug_type_concept_id = TIPO, visit_occurrence_id = f$visit_id,
                 drug_source_value = f$antimicrobiano_empirico, drug_source_concept_id = fz$atc)
    pon("episode_event", episode_id = f$episode_id, event_id = ref_d, episode_event_field_concept_id = CAMPO[["drug_exposure"]])
  }
})

transaccion(con, sch, filas, 10, "10 empirical treatment")

