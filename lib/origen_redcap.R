# =============================================================================
# origen_redcap.R: reading REDCap, through the API or from the CSV export
# -----------------------------------------------------------------------------
# Both modes return the same as the API export by form (export_form):
# one form at a time, raw values and only the
# rows whose form is complete or unverified ([<form>_complete] = 1 or 2).
#   - api mode: the actual request to the REDCap API (httr2). URL and token come
#     from the environment variables named in config/etl.yml.
#   - csv mode: the full export of the project (records, flat, raw values),
#     with the selection and the filter applied here.
# The REDCap instance (redcap_repeat_instance) is kept as the source key:
# it is used for deterministic numbering.
# The rest of the ETL does not know which mode the data come from.
# =============================================================================

suppressPackageStartupMessages(library(data.table))

.cache_csv <- new.env()

# Full export read once, everything as text and without converting empty values
.csv_completo <- function(cfg) {
  f <- ruta(cfg$origen$csv)
  if (is.null(.cache_csv$datos) || !identical(.cache_csv$fichero, f)) {
    if (!file.exists(f)) stop("REDCap export not found: ", f)
    .cache_csv$datos <- fread(f, colClasses = "character", na.strings = NULL, encoding = "UTF-8", showProgress = FALSE)
    .cache_csv$fichero <- f
  }
  .cache_csv$datos
}

# Fields of each form from the order of the export: the fields of a form are contiguous
# and end in <form>_complete (as in the REDCap data dictionary)
.campos_csv <- function(cfg) {
  cols <- names(.csv_completo(cfg))
  fijas <- c("record_id", "redcap_repeat_instrument", "redcap_repeat_instance", "redcap_data_access_group")
  res <- list(); actuales <- character()
  for (c in cols) {
    if (c %in% fijas) next
    if (grepl("_complete$", c)) { res[[sub("_complete$", "", c)]] <- actuales; actuales <- character() }
    else actuales <- c(actuales, c)
  }
  res
}

.api_post <- function(cfg, cuerpo) {
  url <- Sys.getenv(cfg$origen$api$url_env); token <- Sys.getenv(cfg$origen$api$token_env)
  if (!nzchar(url) || !nzchar(token))
    stop("api mode: missing ", cfg$origen$api$url_env, " and ", cfg$origen$api$token_env, " from the environment")
  resp <- httr2::request(url) |>
    httr2::req_body_form(!!!c(list(token = token), cuerpo)) |>
    httr2::req_retry(max_tries = 3) |>
    httr2::req_perform()
  httr2::resp_body_string(resp)
}

# Rows of a form: record_id, instancia (NA for a non-repeating form) and its fields, as text (empty -> NA)
origen_formulario <- function(cfg, formulario, campos = NULL) {
  if (cfg$origen$modo == "csv") {
    todo <- .csv_completo(cfg)
    campos_form <- .campos_csv(cfg)[[formulario]]
    if (is.null(campos_form)) stop("Form ", formulario, " is not in the export")
    compl <- paste0(formulario, "_complete")
    repetible <- formulario %in% todo$redcap_repeat_instrument
    filas <- if (repetible) todo[redcap_repeat_instrument == formulario] else todo[redcap_repeat_instrument == ""]
    filas <- filas[get(compl) %in% c("1", "2")]
    x <- filas[, c("record_id", "redcap_repeat_instance", campos_form), with = FALSE]
  } else if (cfg$origen$modo == "api") {
    txt <- .api_post(cfg, list(content = "record", action = "export", format = "csv", type = "flat",
                               "fields[0]" = "record_id", "forms[0]" = formulario,
                               rawOrLabel = "raw", rawOrLabelHeaders = "raw", exportCheckboxLabel = "false",
                               exportSurveyFields = "false", exportDataAccessGroups = "false",
                               filterLogic = sprintf("[%1$s_complete] = 2 or [%1$s_complete] = 1", formulario),
                               returnFormat = "json"))
    x <- fread(text = txt, colClasses = "character", na.strings = NULL, encoding = "UTF-8")
    if (!"redcap_repeat_instance" %in% names(x)) x[, redcap_repeat_instance := ""]
    x <- x[, setdiff(names(x), c("redcap_repeat_instrument", paste0(formulario, "_complete"))), with = FALSE]
  } else stop("Unknown source mode: ", cfg$origen$modo)
  setnames(x, "redcap_repeat_instance", "instancia")
  x[, instancia := as.integer(vacio_a_na(instancia))]
  if (!is.null(campos)) {
    # Keeps the requested fields in the order of the export, not in the order requested
    faltan <- setdiff(campos, names(x))
    if (length(faltan)) stop(formulario, ": fields not in the export: ", paste(faltan, collapse = ", "))
    x <- x[, c("record_id", "instancia", intersect(setdiff(names(x), c("record_id", "instancia")), campos)), with = FALSE]
  }
  for (n in setdiff(names(x), "instancia")) set(x, j = n, value = vacio_a_na(x[[n]]))
  setorder(x, record_id, instancia, na.last = FALSE)
  x[]
}

# REDCap data access groups (= hospitals): data_access_group_id and data_access_group_name
origen_centros <- function(cfg) {
  if (cfg$origen$modo == "api") {
    x <- fread(text = .api_post(cfg, list(content = "dag", format = "csv", returnFormat = "json")), colClasses = "character")
    # Display name of the group, not unique_group_name
    x <- x[, .(data_access_group_id = as.integer(data_access_group_id), data_access_group_name)]
  } else {
    x <- fread(ruta(cfg$origen$centros), colClasses = c("integer", "integer", "character"))[, .(data_access_group_id, data_access_group_name)]
  }
  setorder(x, data_access_group_id)
  x[]
}

# Record number within its site (record_id "621-15" -> site 621, number 15)
centro_de_registro <- function(record_id) as.integer(sub("-.*$", "", record_id))
numero_de_registro <- function(record_id) as.integer(sub("^.*-", "", record_id))
