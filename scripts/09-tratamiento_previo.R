#!/usr/bin/env Rscript
# =============================================================================
# 09-tratamiento_previo.R: repeating form "tratamiento_antibiotico_previo" -> DRUG_EXPOSURE (rule D1)
# -----------------------------------------------------------------------------
#   - start: administration date (empty -> admission - 90 days);
#   - end: start + days of treatment - 1 (empty -> start + 29);
#   - one row per standard RxNorm ingredient of the ATC code (referencia/atc2ingrediente.csv; rule V3), all with the
#     same ATC in drug_source_value and its concept in drug_source_concept_id, so the rows of a combination stay
#     linked. A code that is not in the table stops the load;
#   - no visit (rule P5). The route of administration is not loaded.
# An instance is skipped if all its values are empty or "0". A record without an antimicrobial is not loaded.
# Block 9.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R")); source(ruta("lib", "semantica.R")); source(ruta("lib", "motor.R"))
cfg <- etl_inicio("09 previous antibiotic treatment")
sch <- cfg$destino$schema; TIPO <- cfg$tipo_registro
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
ros <- roseta(cfg)
atc <- atc2ingrediente(con, sch, cfg)

x <- origen_formulario(cfg, "tratamiento_antibiotico_previo")
campos <- setdiff(names(x), c("record_id", "instancia"))
salta <- filas_vacias(x, campos, ceros = TRUE)
log_msg("Source: ", nrow(x), " instances; skipping ", sum(salta), " empty or all-zero")
x <- con_contexto(x[!salta], contexto(con, sch, ros))
sin_farmaco <- is.na(x$antimicrobiano_previo)
log_msg("Records without an antimicrobial, not loaded: ", sum(sin_farmaco))
x <- x[!sin_farmaco]

filas <- procesar(x, function(f, pon) {
  if (is.na(f$fecha_administracion_antib)) {
    if (is.na(f$ingreso)) stop("no admission date", call. = FALSE)
    inicio <- f$ingreso - 90
  } else {
    inicio <- as.Date(f$fecha_administracion_antib, format = "%Y-%m-%d")
    if (is.na(inicio) || !grepl("^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}$", f$fecha_administracion_antib))
      stop("fecha_administracion_antib is not a date", call. = FALSE)
  }
  fin <- if (!is.na(f$dias_trat_antimicrobiano)) inicio + (entero(f$dias_trat_antimicrobiano, "dias_trat_antimicrobiano") - 1) else inicio + 29
  inicio_txt <- if (is.na(f$fecha_administracion_antib)) inicio else f$fecha_administracion_antib
  fz <- atc(f$antimicrobiano_previo)
  for (i in fz$ids)
    pon("drug_exposure", person_id = f$person_id, drug_concept_id = i, drug_exposure_start_date = inicio_txt,
        drug_exposure_end_date = fin, drug_type_concept_id = TIPO, visit_occurrence_id = NA,
        drug_source_value = f$antimicrobiano_previo, drug_source_concept_id = fz$atc)
})

transaccion(con, sch, filas, 9, "09 previous antibiotic treatment")

