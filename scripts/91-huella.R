#!/usr/bin/env Rscript
# =============================================================================
# 91-huella.R: saves the content fingerprint of db_mepram_omop or compares the database with a saved fingerprint
# -----------------------------------------------------------------------------
# The fingerprint (lib/huella.R) gives each row a key from its content, with references replaced by the key of
# the row they point to; two loads with different identifiers can thus be compared row by row.
#   --guardar <file.rds>    saves the fingerprint (it holds row content: keep it private and delete it after use)
#   --comparar <file.rds>   compares with the saved fingerprint; aggregated output in salida/huella_<date>_*.csv
#   --sin table.column,...  leaves those columns out of the fingerprint (the same ones when saving and comparing)
# Usage: scripts/91-huella.R --guardar <file.rds>
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "huella.R"))
cfg <- etl_inicio("91 database fingerprint")
a <- commandArgs(TRUE)
modo <- intersect(a, c("--guardar", "--comparar"))
if (length(modo) != 1) stop("Usage: 91-huella.R --guardar <file.rds> | --comparar <file.rds> [--sin table.column,...]")
f <- ruta(a[match(modo, a) + 1])
sin <- if ("--sin" %in% a) strsplit(a[match("--sin", a) + 1], ",")[[1]] else character()
if (length(sin)) log_msg("Columns left out of the fingerprint: ", paste(sin, collapse = ", "))
cd <- conectar_destino(cfg); on.exit(dbDisconnect(cd), add = TRUE)
t0 <- Sys.time()
h <- huella_contenido(cd, cfg$destino$schema, sin)
log_msg("Fingerprint of ", cfg$destino$db, " in ", round(as.numeric(difftime(Sys.time(), t0, units = "secs"))), " s")
if (modo == "--guardar") {
  dir.create(dirname(f), showWarnings = FALSE, recursive = TRUE)
  saveRDS(h, f)
  log_msg("Saved to ", f, " (", paste(sprintf("%s %d", names(h), vapply(h, function(t) length(t$clave), 0L)), collapse = ", "), ")")
} else {
  cmp <- compara_huellas(h, readRDS(f))
  setnames(cmp$resumen, c("filas_destino", "filas_referencia", "solo_destino", "solo_referencia"),
           c("filas_ahora", "filas_guardada", "solo_ahora", "solo_guardada"))
  options(width = 200); print(cmp$resumen, row.names = FALSE)
  pref <- ruta(cfg$salida, sprintf("huella_%s", format(Sys.time(), "%Y%m%d_%H%M%S")))
  dir.create(ruta(cfg$salida), showWarnings = FALSE)
  fwrite(cmp$resumen, paste0(pref, "_resumen.csv"))
  for (k in c("detalle", "culpables")) {
    out <- paste0(pref, "_", k, ".csv")
    if (nrow(cmp[[k]])) fwrite(cmp[[k]], out) else writeLines("no differences", out)
  }
  if (all(cmp$resumen$igual)) log_msg("IDENTICAL: all tables match the saved fingerprint by content")
  else log_msg("DIFFERENT: ", sum(!cmp$resumen$igual), " tables with differences; see ", basename(pref), "_*.csv")
}
