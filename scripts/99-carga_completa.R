#!/usr/bin/env Rscript
# =============================================================================
# 99-carga_completa.R --confirmar: full load of the ETL from scratch
# -----------------------------------------------------------------------------
# Empties the target CDM and runs all the load scripts in order, each in its own process; stops at the first one
# that fails. Credentials are inherited from the environment.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
args <- commandArgs(TRUE)
cfg <- etl_inicio("99 full load")
if (!"--confirmar" %in% args) stop("Missing --confirmar (the full load first empties the target CDM)")
PASOS <- list(c("00-vaciar_cdm.R", "--confirmar"), "01-paciente.R", "02-sintomas.R", "03-signos.R", "04-comorbilidad.R",
              "05-sepsis.R", "06-factores_riesgo.R", "07-infecciones_previas.R", "08-colonizaciones_previas.R",
              "09-tratamiento_previo.R", "10-tratamiento_empirico.R", "11-hemocultivo.R", "12-otros_cultivos.R",
              "13-relaciones_episodio.R", "14-fechas_episodio.R", "20-periodos_observacion.R")
rscript <- file.path(R.home("bin"), "Rscript")
t0 <- Sys.time()
for (p in PASOS) {
  log_msg(">> ", paste(p, collapse = " "))
  st <- system2(rscript, c(shQuote(ruta("scripts", p[1])), p[-1]))
  if (st != 0) stop("Step ", p[1], " exited with status ", st, "; load stopped")
}
log_msg("Full load finished in ", round(as.numeric(difftime(Sys.time(), t0, units = "mins")), 1), " min")
