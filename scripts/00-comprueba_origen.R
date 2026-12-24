#!/usr/bin/env Rscript
# =============================================================================
# 00-comprueba_origen.R: checks the source layer without touching any database
# -----------------------------------------------------------------------------
# For each form the ETL uses: rows, records, instances and fields returned by
# origen_formulario(). Checks that each row of the export of a complete form
# appears once, and that every record_id follows the pattern <site>-<number>
# with a known site.
# Output: aggregate counts (no patient data) in salida/origen_formularios.csv
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R"))
cfg <- etl_inicio("00 source check")
log_msg("Source mode: ", cfg$origen$modo)

FORMULARIOS <- c("paciente", "sintomas", "signos", "comorbilidad", "sepsis",
                 "factores_de_riesgo_de_infeccion_por_bacteria_multi", "infecciones_previas",
                 "colonizaciones_previas", "tratamiento_antibiotico_previo", "tratamiento_empirico",
                 "hemocultivo_de_urgencias", "otros_cultivos_en_urgencias")

res <- rbindlist(lapply(FORMULARIOS, function(f) {
  x <- origen_formulario(cfg, f)
  dup <- x[, .N, by = .(record_id, instancia)][N > 1, .N]
  data.table(formulario = f, filas = nrow(x), registros = uniqueN(x$record_id),
             repetible = any(!is.na(x$instancia)), max_instancia = suppressWarnings(max(x$instancia, na.rm = TRUE)),
             campos = ncol(x) - 2L, claves_duplicadas = dup)
}))
res[!is.finite(max_instancia), max_instancia := NA]
print(res)

centros <- origen_centros(cfg)
pac <- origen_formulario(cfg, "paciente")
sin_centro <- pac[!centro_de_registro(record_id) %in% centros$data_access_group_id, .N]
log_msg("Sites: ", nrow(centros), "; patients: ", nrow(pac), "; patients from an unknown site: ", sin_centro)
stopifnot(res$claves_duplicadas == 0, sin_centro == 0, nrow(pac) == uniqueN(pac$record_id))

dir.create(ruta(cfg$salida), showWarnings = FALSE)
fwrite(res, ruta(cfg$salida, "origen_formularios.csv"))
log_msg("Written ", ruta(cfg$salida, "origen_formularios.csv"))
