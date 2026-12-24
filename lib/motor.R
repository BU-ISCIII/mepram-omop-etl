# =============================================================================
# motor.R: row-by-row pass over a form and load of its block
# -----------------------------------------------------------------------------
# Each form script:
#   1. reads the form (origen_formulario) and skips the empty rows (filas_vacias);
#   2. adds to each row its person, its admission date and its visit (contexto, con_contexto);
#   3. walks the rows with procesar(): the script's function calls pon(tabla, columna = valor, ...) for
#      each OMOP row, and pon() returns a reference to that row so that another row can link to it (events,
#      FACT_RELATIONSHIP, EPISODE_EVENT);
#   4. loads the block with transaccion(): deletes the block's previous rows, checks each row against its table,
#      numbers the rows within the block's range, replaces the references with the identifiers and inserts.
# Any error stops the load: a REDCap row that cannot be represented (a value with no row in the mapping
# table, a number that is not an integer) or an OMOP row the database would not accept (empty concept in a
# mandatory column, invalid type or length). Messages are aggregated: variable, branch and coded value.
# =============================================================================

# --- Context of each patient, read from the target -----------------------------------------------------------
# person_id by record_id, admission date (observation of item 2) and ED visit
contexto <- function(con, sch, ros) {
  fid <- ros$id("fecha_ingreso_urgencias", "semantic_link")
  p <- consulta(con, sprintf("select person_id, person_source_value as record_id from %s.person", sch))
  if (!nrow(p)) stop("PERSON is empty: run 01-paciente.R first")
  f <- consulta(con, sprintf("select person_id, observation_date as ingreso from %s.observation where observation_concept_id = %s", sch, fid))
  v <- consulta(con, sprintf("select person_id, visit_occurrence_id as visit_id from %s.visit_occurrence", sch))
  if (anyDuplicated(f$person_id) || anyDuplicated(v$person_id)) stop("Some persons have more than one admission date or visit")
  ctx <- merge(merge(p, f, by = "person_id", all.x = TRUE), v, by = "person_id", all.x = TRUE)
  ctx[, ingreso := as.Date(ingreso)]
  setkey(ctx, record_id)
  ctx[]
}

# Adds person_id, ingreso and visit_id to the rows of a form; stops if any record has no person
con_contexto <- function(x, ctx) {
  y <- ctx[x, on = "record_id"]
  if (anyNA(y$person_id)) stop(sum(is.na(y$person_id)), " rows from records with no person in the target")
  setorder(y, person_id, instancia, na.last = FALSE)
  y[]
}

# Episode of each patient (one per patient, created by 05-sepsis.R)
episodios <- function(con, sch) {
  e <- consulta(con, sprintf("select person_id, episode_id from %s.episode", sch))
  if (anyDuplicated(e$person_id)) stop("Some patients have more than one episode")
  e
}

# --- Empty rows ---------------------------------------------------------------------------------------------
# A row is skipped if all its fields are empty; with ceros = TRUE, also if the fields that have a value are "0"
# (forms whose '0' asserts nothing on its own: symptoms, sepsis, history items, treatments and cultures).
filas_vacias <- function(x, campos, ceros) {
  m <- as.matrix(x[, ..campos])
  if (ceros) rowSums(!is.na(m) & m != "0") == 0 else rowSums(!is.na(m)) == 0
}

# Integer from a REDCap text field; if it is not one, stops the load
entero <- function(s, variable) {
  if (is.na(s) || !grepl("^\\s*[+-]?[0-9]+\\s*$", s)) stop(sprintf("%s is not an integer", variable), call. = FALSE)
  as.numeric(trimws(s))
}

# --- Row-by-row pass -------------------------------------------------------------------------------------------
# fun(f, pon) processes one row (a list of its fields) and calls pon(tabla, columna = valor, ...) for each OMOP row.
# pon() returns a reference "@<row>.<order>" to the row created, to be used as the value of a column of another
# row; cargar_bloque() replaces it with the assigned identifier. Returns the rows by table. If any REDCap row
# fails, stops the load with the count of errors.
procesar <- function(x, fun) {
  n <- nrow(x); acum <- vector("list", n); err <- rep(NA_character_, n)
  for (i in seq_len(n)) {
    f <- lapply(x, `[[`, i)
    buf <- list()
    pon <- function(tabla, ...) {
      v <- list(...)
      v <- lapply(v, function(z) if (is.null(z) || length(z) == 0) NA_character_
                                 else if (inherits(z, "Date")) format(z, "%Y-%m-%d")
                                 else if (is.numeric(z)) format(z, scientific = FALSE, trim = TRUE) else as.character(z))
      k <- length(buf) + 1L; ref <- paste0("@", i, ".", k)
      buf[[k]] <<- c(list(.tabla = tabla, .orden = k, .ref = ref, .person_id = f$person_id,
                          .instancia = if (is.na(f$instancia)) 0L else f$instancia), v)
      invisible(ref)
    }
    err[i] <- tryCatch({ fun(f, pon); NA_character_ }, error = function(e) conditionMessage(e))
    acum[[i]] <- buf
  }
  errores <- data.table(error = err)[!is.na(error), .N, by = error][order(-N)]
  if (nrow(errores))
    stop("REDCap rows that cannot be loaded: ", sum(errores$N), " (", paste(sprintf("%d x %s", errores$N, errores$error), collapse = "; "), ")")
  todas <- unlist(acum, recursive = FALSE)
  tablas <- unique(vapply(todas, `[[`, "", ".tabla"))
  lapply(setNames(tablas, tablas), function(t) {
    d <- rbindlist(Filter(function(z) z$.tabla == t, todas), fill = TRUE)
    d[, .tabla := NULL]
    setorder(d, .person_id, .instancia, .orden)
    d[]
  })
}

# --- Checking the rows against the table -------------------------------------------------------------------------
.re_entero <- "^\\s*[+-]?[0-9]+\\s*$"
.re_numero <- "^\\s*[+-]?([0-9]+\\.?[0-9]*|\\.[0-9]+)([eE][+-]?[0-9]+)?\\s*$"

# Reason why the database would not accept each row (NA if it would). A reference "@..." not yet resolved
# counts as valid.
motivos_rechazo <- function(cols, d, tabla) {
  propias <- setdiff(names(d), grep("^\\.", names(d), value = TRUE))
  desconocidas <- setdiff(propias, cols$column_name)
  if (length(desconocidas)) stop(tabla, ": columns that do not exist: ", paste(desconocidas, collapse = ", "))
  malo <- rep(NA_character_, nrow(d))
  for (c in propias) {
    ci <- cols[column_name == c]; v <- d[[c]]
    b <- switch(ci$data_type,
                integer = , bigint = !is.na(v) & !startsWith(v, "@") & !grepl(.re_entero, v),
                numeric = !is.na(v) & !grepl(.re_numero, v),
                `character varying` = !is.na(v) & !is.na(ci$character_maximum_length) & nchar(v) > ci$character_maximum_length,
                date = !is.na(v) & (!grepl("^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}$", v) | is.na(as.Date(v, format = "%Y-%m-%d"))),
                rep(FALSE, length(v)))
    if (ci$is_nullable == "NO") b <- b | is.na(v)
    nuevo <- b & is.na(malo)
    que <- ifelse(is.na(v[nuevo]), "NULL",
                  ifelse(ci$data_type %in% c("integer", "bigint") & v[nuevo] == "NONE", "empty concept in the mapping table",
                         ifelse(ci$data_type == "character varying", "text too long", "invalid value")))
    malo[nuevo] <- paste0(c, ": ", que)
  }
  malo
}

tipar <- function(cols, d) {
  for (c in setdiff(names(d), grep("^\\.", names(d), value = TRUE))) {
    tipo <- cols[column_name == c, data_type]
    if (tipo %in% c("integer", "bigint")) set(d, j = c, value = as.integer(d[[c]]))
    else if (tipo == "numeric") set(d, j = c, value = as.numeric(d[[c]]))
    else if (tipo == "date") set(d, j = c, value = as.Date(d[[c]]))
  }
  d
}

parar_si_rechazos <- function(m, tabla) {
  m <- m[!is.na(m)]
  if (length(m)) {
    r <- data.table(motivo = m)[, .N, by = motivo][order(-N)]
    stop(tabla, ": ", length(m), " rows the database would not accept (", paste(sprintf("%d x %s", r$N, r$motivo), collapse = "; "), ")")
  }
}

# --- Identifiers and load of a block --------------------------------------------------------------------------
# Each table with an identifier has the same sub-range in every block: id_base(bloque, sub)
TABLA_ID <- c(condition_occurrence = "condition_occurrence_id", measurement = "measurement_id", observation = "observation_id",
              episode = "episode_id", procedure_occurrence = "procedure_occurrence_id", specimen = "specimen_id",
              drug_exposure = "drug_exposure_id")
TABLA_SUB <- c(condition_occurrence = 1L, measurement = 2L, observation = 3L, episode = 4L, procedure_occurrence = 5L,
               specimen = 6L, drug_exposure = 7L)
TABLAS_BLOQUE <- c(names(TABLA_ID), "episode_event", "fact_relationship")

# Deletes what a block loaded: its rows with an identifier, the EPISODE_EVENT rows of its events and the
# FACT_RELATIONSHIP rows between two of its facts
borrar_bloque <- function(con, sch, bloque) {
  en <- function(col) sprintf("%s between %d and %d", col, id_base(bloque) + 1L, id_base(bloque + 1L) - 1L)
  cdm_borrar(con, sch, "episode_event", en("event_id"))
  cdm_borrar(con, sch, "fact_relationship", paste(en("fact_id_1"), "and", en("fact_id_2")))
  for (t in names(TABLA_ID)) cdm_borrar(con, sch, t, en(TABLA_ID[[t]]))
}

# Loads the rows of a block:
#   1. checks each row against its table (stops if any would not be accepted);
#   2. numbers the rows within the block's range, ordered by person, instance and creation order;
#   3. replaces each reference "@..." with the assigned identifier;
#   4. checks again (mandatory references resolved) and inserts.
cargar_bloque <- function(con, sch, filas, bloque) {
  filas <- Filter(function(d) !is.null(d) && nrow(d) > 0, filas)
  otras <- setdiff(names(filas), TABLAS_BLOQUE)
  if (length(otras)) stop("Unexpected tables: ", paste(otras, collapse = ", "))
  cols <- lapply(setNames(names(filas), names(filas)), function(t) cdm_columnas(con, sch, t))
  mapa <- character()
  for (t in names(filas)) {
    parar_si_rechazos(motivos_rechazo(cols[[t]], filas[[t]], t), t)
    if (t %in% names(TABLA_ID)) {
      set(filas[[t]], j = TABLA_ID[[t]], value = as.character(ids_bloque(nrow(filas[[t]]), bloque, TABLA_SUB[[t]])))
      mapa <- c(mapa, setNames(filas[[t]][[TABLA_ID[[t]]]], filas[[t]]$.ref))
    }
  }
  for (t in names(filas)) for (c in setdiff(names(filas[[t]]), grep("^\\.", names(filas[[t]]), value = TRUE))) {
    v <- filas[[t]][[c]]; r <- !is.na(v) & startsWith(v, "@")
    if (any(r)) {
      v[r] <- unname(mapa[v[r]])
      if (anyNA(v[r])) stop(t, ".", c, ": references to rows outside the block")
      set(filas[[t]], j = c, value = v)
    }
  }
  for (t in TABLAS_BLOQUE[TABLAS_BLOQUE %in% names(filas)]) {
    parar_si_rechazos(motivos_rechazo(cols[[t]], filas[[t]], t), t)
    d <- tipar(cols[[t]], filas[[t]])
    d[, grep("^\\.", names(d), value = TRUE) := NULL]
    cdm_insertar(con, sch, d, t)
  }
  invisible(TRUE)
}

# Loads a block in a transaction: deletes the block's previous rows and loads the new ones; rolls back on any failure
transaccion <- function(con, sch, filas, bloque, etiqueta) {
  dbBegin(con)
  tryCatch({
    borrar_bloque(con, sch, bloque)
    cargar_bloque(con, sch, filas, bloque)
    dbCommit(con)
  }, error = function(e) { dbRollback(con); stop(etiqueta, " rolled back: ", conditionMessage(e)) })
  log_msg(etiqueta, " finished")
}

# --- FACT_RELATIONSHIP concepts --------------------------------------------------------------------------------
# Domains (Domain vocabulary) and relationships (RELATIONSHIP table): cause of the infection or colonisation
# (SNOMED) and treatment of the site of infection (NDF-RT, 'May be treated by' from condition to drug and
# 'May treat' the other way round). Each must exist exactly once.
conceptos_relacion <- function(con, sch) {
  uno <- function(sql, que) {
    r <- dbGetQuery(con, sql)
    if (nrow(r) != 1) stop("FACT_RELATIONSHIP: ", que, " does not return exactly one concept")
    as.character(r[[1]])
  }
  dom <- function(n) uno(sprintf("SELECT concept_id FROM %s.concept WHERE concept_name = '%s' AND vocabulary_id = 'Domain'", sch, n), n)
  rel <- function(n) uno(sprintf("SELECT relationship_concept_id FROM %s.relationship WHERE relationship_name = '%s'", sch, n), n)
  x <- list(Condition = dom("Condition"), Observation = dom("Observation"), Drug = dom("Drug"),
            tiene_agente = rel("Has causative agent (SNOMED)"), agente_de = rel("Causative agent of (SNOMED)"),
            tratado_con = rel("May be treated by (NDF-RT)"), trata = rel("May treat (NDF-RT)"))
  log_msg("FACT_RELATIONSHIP concepts: ", paste(names(x), unlist(x), sep = "=", collapse = ", "))
  x
}
