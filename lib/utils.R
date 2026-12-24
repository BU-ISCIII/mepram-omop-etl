# =============================================================================
# utils.R: common utilities of the MePRAM-Cohort ETL (REDCap -> OMOP CDM 5.4)
# -----------------------------------------------------------------------------
# Principles:
#   - Each script owns a block of rows and can be re-run.
#   - Identifiers are deterministic: they derive from source keys
#     (record_id, REDCap instance), not from the load order. Each block uses
#     its own range: id_base(bloque, sub) = bloque * 10^7 + sub * 10^6.
#   - Before inserting, the columns are checked against the actual table: an
#     unknown column or an empty mandatory one stops the load.
#   - Credentials are read only from environment variables.
# =============================================================================

suppressPackageStartupMessages({
  library(data.table)
  library(DBI)
  library(RPostgres)
  library(yaml)
})
options(scipen = 999)

# ETL root: the folder that contains config/etl.yml, searched upwards from the running script (or ETL_RAIZ from the
# environment)
raiz_proyecto <- function() {
  r <- Sys.getenv("ETL_RAIZ")
  if (nzchar(r)) return(normalizePath(r, winslash = "/"))
  arg <- grep("^--file=", commandArgs(FALSE), value = TRUE)
  d <- if (length(arg)) dirname(normalizePath(sub("^--file=", "", arg[1]), winslash = "/")) else getwd()
  repeat {
    if (file.exists(file.path(d, "config", "etl.yml"))) return(d)
    p <- dirname(d)
    if (p == d) stop("Cannot find config/etl.yml above ", d)
    d <- p
  }
}

ruta <- function(...) {
  p <- file.path(...)
  if (grepl("^([A-Za-z]:|/)", p)) p else file.path(raiz_proyecto(), p)
}

etl_config <- function() {
  cfg <- yaml::read_yaml(file.path(raiz_proyecto(), "config", "etl.yml"))
  cfg$raiz <- raiz_proyecto()
  cfg
}

# Script arguments
args_etl <- function() commandArgs(TRUE)

# --- Logging ---------------------------------------------------------------------------------------------
.log_fichero <- NULL
etl_inicio <- function(nombre) {
  cfg <- etl_config()
  dir.create(ruta(cfg$logs), showWarnings = FALSE, recursive = TRUE)
  .log_fichero <<- ruta(cfg$logs, sprintf("etl_%s.log", format(Sys.Date(), "%Y%m%d")))
  log_msg("==== ", nombre, " ====")
  if (cfg$origen$modo == "csv") {
    f <- ruta(cfg$origen$csv)
    log_msg("Source: ", basename(f), if (file.exists(f)) paste0(" (md5 ", substr(unname(tools::md5sum(f)), 1, 8), "…)"))
  }
  cfg
}
log_msg <- function(...) {
  linea <- sprintf("%s  %s", format(Sys.time(), "%H:%M:%S"), paste0(...))
  cat(linea, "\n", sep = "")
  if (!is.null(.log_fichero)) cat(linea, "\n", sep = "", file = .log_fichero, append = TRUE)
}

# --- Connection --------------------------------------------------------------------------------------------
conectar <- function(db) {
  user <- Sys.getenv("OMOP_USER"); pwd <- Sys.getenv("OMOP_PASSWORD")
  if (!nzchar(user) || !nzchar(pwd)) stop("OMOP_USER and OMOP_PASSWORD are missing from the environment")
  dbConnect(Postgres(), host = Sys.getenv("OMOP_HOST", "localhost"),
            port = as.integer(Sys.getenv("OMOP_PORT", "5432")),
            dbname = db, user = user, password = pwd, bigint = "integer64")
}
conectar_destino <- function(cfg) conectar(cfg$destino$db)

consulta <- function(con, sql) {
  x <- as.data.table(dbGetQuery(con, sql))
  for (n in names(x)) if (inherits(x[[n]], "integer64")) set(x, j = n, value = as.numeric(x[[n]]))
  x
}

# --- Identifiers -------------------------------------------------------------------------------------------
id_base <- function(bloque, sub = 0L) as.integer(bloque) * 10000000L + as.integer(sub) * 1000000L
ids_bloque <- function(n, bloque, sub = 0L) {
  if (n > 999999L) stop("Block ", bloque, ".", sub, " does not fit in its identifier range")
  id_base(bloque, sub) + seq_len(n)
}

# --- Writing to the CDM ------------------------------------------------------------------------------------
cdm_columnas <- function(con, schema, tabla) {
  consulta(con, sprintf("select column_name, is_nullable, data_type, character_maximum_length
                         from information_schema.columns where table_schema = '%s' and table_name = '%s'
                         order by ordinal_position", schema, tabla))
}

# Checks the data.table against the table and returns it with its columns in the order of the table
cdm_comprobar <- function(con, schema, dt, tabla) {
  cols <- cdm_columnas(con, schema, tabla)
  if (!nrow(cols)) stop("No such table: ", schema, ".", tabla)
  desconocidas <- setdiff(names(dt), cols$column_name)
  if (length(desconocidas)) stop(tabla, ": columns that do not exist: ", paste(desconocidas, collapse = ", "))
  oblig <- cols[is_nullable == "NO", column_name]
  faltan <- setdiff(oblig, names(dt))
  if (length(faltan)) stop(tabla, ": missing mandatory columns: ", paste(faltan, collapse = ", "))
  for (c in oblig) if (anyNA(dt[[c]])) stop(tabla, ".", c, " is mandatory and has ", sum(is.na(dt[[c]])), " NA")
  lim <- cols[!is.na(character_maximum_length) & column_name %in% names(dt)]
  for (i in seq_len(nrow(lim))) {
    n <- sum(nchar(as.character(dt[[lim$column_name[i]]])) > lim$character_maximum_length[i], na.rm = TRUE)
    if (n) stop(tabla, ".", lim$column_name[i], ": ", n, " values exceed ", lim$character_maximum_length[i], " characters")
  }
  dt[, intersect(cols$column_name, names(dt)), with = FALSE]
}

cdm_insertar <- function(con, schema, dt, tabla) {
  dt <- cdm_comprobar(con, schema, as.data.table(dt), tabla)
  if (!nrow(dt)) { log_msg(tabla, ": nothing to insert"); return(invisible(0L)) }
  dbWriteTable(con, Id(schema = schema, table = tabla), as.data.frame(dt), append = TRUE, row.names = FALSE)
  log_msg(tabla, ": inserted ", format(nrow(dt), big.mark = ".", decimal.mark = ","), " rows")
  invisible(nrow(dt))
}

cdm_contar <- function(con, schema, tabla, donde = "true") {
  consulta(con, sprintf("select count(*) as n from %s.%s where %s", schema, tabla, donde))$n
}

# Deletes the rows of a block (by identifier range or by condition)
cdm_borrar <- function(con, schema, tabla, donde) {
  n <- dbExecute(con, sprintf("delete from %s.%s where %s", schema, tabla, donde))
  if (n) log_msg(tabla, ": deleted ", n, " rows (", donde, ")")
  invisible(n)
}
cdm_borrar_rango <- function(con, schema, tabla, col_id, bloque, sub = 0L) {
  b <- id_base(bloque, sub)
  cdm_borrar(con, schema, tabla, sprintf("%s between %d and %d", col_id, b + 1L, b + 999999L))
}

# --- Source utilities --------------------------------------------------------------------------------------
vacio_a_na <- function(x) { x <- as.character(x); x[!is.na(x) & trimws(x) == ""] <- NA_character_; x }
fecha_iso <- function(x) as.IDate(vacio_a_na(x), format = "%Y-%m-%d")
