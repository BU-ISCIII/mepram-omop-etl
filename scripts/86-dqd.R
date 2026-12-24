#!/usr/bin/env Rscript
# =============================================================================
# 86-dqd.R: DataQualityDashboard on the ETL instance (db_mepram_omop)
# -----------------------------------------------------------------------------
# DQD 2.8.4, CDM 5.4, cdmSourceName MEPRAM, TABLE, FIELD and CONCEPT levels; excludes the vocabulary and the tables
# the ETL does not fill (eras, costs, notes, providers, visit detail, cohorts). OBSERVATION_PERIOD is evaluated.
# Credentials (OMOP_USER, OMOP_PASSWORD) are inherited from the environment and never written.
# Usage: Rscript scripts/86-dqd.R
# Output: salida/dqd/dqd_<date>_db_mepram_omop.json
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
cfg <- etl_inicio("86 DQD")
options(java.parameters = c("-Xms512m", "-Xmx8g"))
suppressPackageStartupMessages({ library(DatabaseConnector); library(DataQualityDashboard) })
stopifnot(as.character(packageVersion("DataQualityDashboard")) == "2.8.4")
user <- Sys.getenv("OMOP_USER"); pwd <- Sys.getenv("OMOP_PASSWORD")
if (!nzchar(user) || !nzchar(pwd)) stop("OMOP_USER and OMOP_PASSWORD are missing from the environment")
if (!nzchar(Sys.getenv("DATABASECONNECTOR_JAR_FOLDER")))
  Sys.setenv(DATABASECONNECTOR_JAR_FOLDER = file.path(Sys.getenv("USERPROFILE"), ".databaseconnector_jars"))

out_dir <- ruta("salida", "dqd")
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
fichero <- sprintf("dqd_%s_%s.json", format(Sys.Date(), "%Y%m%d"), cfg$destino$db)
origen <- ruta(cfg$origen$csv)
log_msg("Instance: ", cfg$destino$db, ".", cfg$destino$schema, " | loaded from ", basename(origen),
        " (md5 ", substr(unname(tools::md5sum(origen)), 1, 8), "… on disk)")

connectionDetails <- createConnectionDetails(
  dbms = "postgresql",
  server = paste0(Sys.getenv("OMOP_HOST", "localhost"), "/", cfg$destino$db),
  port = Sys.getenv("OMOP_PORT", "5432"),
  user = user, password = pwd)

tablesToExclude <- c("CONCEPT", "VOCABULARY", "CONCEPT_ANCESTOR", "CONCEPT_RELATIONSHIP", "CONCEPT_CLASS",
                     "CONCEPT_SYNONYM", "RELATIONSHIP", "DOMAIN", "drug_era", "condition_era", "dose_era", "note_nlp",
                     "metadata", "payer_plan_method", "cost", "cohort", "cohort_definition", "provider", "visit_detail",
                     "drug_strength")

DataQualityDashboard::executeDqChecks(
  connectionDetails = connectionDetails,
  cdmDatabaseSchema = cfg$destino$schema,
  resultsDatabaseSchema = "results",
  cdmSourceName = "MEPRAM",
  cdmVersion = "5.4",
  numThreads = 1,
  sqlOnly = FALSE,
  sqlOnlyUnionCount = 1,
  sqlOnlyIncrementalInsert = FALSE,
  outputFolder = out_dir,
  outputFile = fichero,
  verboseMode = FALSE,
  writeToTable = FALSE,
  writeToCsv = FALSE,
  csvFile = "",
  checkLevels = c("TABLE", "FIELD", "CONCEPT"),
  tablesToExclude = tablesToExclude,
  checkNames = c())
log_msg("Written ", file.path(out_dir, fichero))
