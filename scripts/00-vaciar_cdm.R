#!/usr/bin/env Rscript
# =============================================================================
# 00-vaciar_cdm.R --confirmar: empties the clinical tables of the TARGET database
# -----------------------------------------------------------------------------
# Does not touch the vocabulary. Refuses to run without --confirmar.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
cfg <- etl_inicio("00 empty the target CDM")
if (!"--confirmar" %in% commandArgs(TRUE)) stop("Missing --confirmar")

CLINICAS <- c("care_site", "cdm_source", "condition_era", "condition_occurrence", "cost", "death", "device_exposure",
              "dose_era", "drug_era", "drug_exposure", "episode", "episode_event", "fact_relationship", "location",
              "measurement", "metadata", "note", "note_nlp", "observation", "observation_period", "payer_plan_period",
              "person", "procedure_occurrence", "provider", "specimen", "visit_detail", "visit_occurrence")
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)
dbExecute(con, sprintf("truncate table %s", paste(paste0(cfg$destino$schema, ".", CLINICAS), collapse = ", ")))
log_msg("Emptied ", length(CLINICAS), " clinical tables in ", cfg$destino$db)
