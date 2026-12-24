# =============================================================================
# huella.R: content fingerprint of the clinical tables of a CDM
# -----------------------------------------------------------------------------
# To compare two instances or two loads whose identifiers may not match.
# The key of each row is the md5 of all its columns except its own
# identifier. Each reference is replaced by the key of the row it
# points to:
#   - fixed reference columns (person_id, visit_occurrence_id, episode_id...);
#   - polymorphic events (measurement_event_id, observation_event_id, event_id),
#     whose table is given by the field concept (CDM vocabulary, "table.column");
#   - both sides of FACT_RELATIONSHIP, whose table is given by the domain concept.
# Rows identical in content have the same key: the comparison is between
# multisets. Reports are aggregated (concepts and coded source values,
# never identifiers or dates).
# sin: columns left out of the fingerprint ("table.column"), to check that an
# ETL change only touches those columns (pass the same ones when saving and comparing).
# =============================================================================

suppressPackageStartupMessages({ library(data.table); library(openssl) })

DEF_HUELLA <- list(
  location             = list(id = "location_id"),
  care_site            = list(id = "care_site_id", refs = c(location_id = "location")),
  person               = list(id = "person_id", refs = c(care_site_id = "care_site", location_id = "location")),
  visit_occurrence     = list(id = "visit_occurrence_id", refs = c(person_id = "person", care_site_id = "care_site")),
  observation_period   = list(id = "observation_period_id", refs = c(person_id = "person")),
  death                = list(id = NULL, refs = c(person_id = "person")),
  episode              = list(id = "episode_id", refs = c(person_id = "person")),
  condition_occurrence = list(id = "condition_occurrence_id", refs = c(person_id = "person", visit_occurrence_id = "visit_occurrence")),
  drug_exposure        = list(id = "drug_exposure_id", refs = c(person_id = "person", visit_occurrence_id = "visit_occurrence")),
  procedure_occurrence = list(id = "procedure_occurrence_id", refs = c(person_id = "person", visit_occurrence_id = "visit_occurrence")),
  device_exposure      = list(id = "device_exposure_id", refs = c(person_id = "person", visit_occurrence_id = "visit_occurrence")),
  specimen             = list(id = "specimen_id", refs = c(person_id = "person")),
  measurement          = list(id = "measurement_id", refs = c(person_id = "person", visit_occurrence_id = "visit_occurrence"),
                              poli = c(id = "measurement_event_id", campo = "meas_event_field_concept_id")),
  observation          = list(id = "observation_id", refs = c(person_id = "person", visit_occurrence_id = "visit_occurrence"),
                              poli = c(id = "observation_event_id", campo = "obs_event_field_concept_id")),
  episode_event        = list(id = NULL, refs = c(episode_id = "episode"),
                              poli = c(id = "event_id", campo = "episode_event_field_concept_id")),
  fact_relationship    = list(id = NULL, fr = TRUE)
)

# Columns that summarise a row in the aggregated reports
DESCRIPTOR <- list(
  care_site = "care_site_source_value", person = "gender_concept_id", visit_occurrence = "visit_concept_id",
  observation_period = "period_type_concept_id", episode = c("episode_concept_id", "episode_object_concept_id"),
  condition_occurrence = c("condition_concept_id", "condition_source_value"),
  drug_exposure = c("drug_concept_id", "drug_source_value"), procedure_occurrence = c("procedure_concept_id", "procedure_source_value"),
  specimen = "specimen_concept_id", measurement = c("measurement_concept_id", "measurement_source_value", "meas_event_field_concept_id"),
  observation = c("observation_concept_id", "observation_source_value", "obs_event_field_concept_id"),
  episode_event = "episode_event_field_concept_id",
  fact_relationship = c("domain_concept_id_1", "domain_concept_id_2", "relationship_concept_id")
)

DOMINIO_TABLA <- c(Condition = "condition_occurrence", Drug = "drug_exposure", Observation = "observation",
                   Measurement = "measurement", Specimen = "specimen", Procedure = "procedure_occurrence",
                   Visit = "visit_occurrence", Device = "device_exposure", Episode = "episode", Person = "person")

.texto <- function(v) {
  if (inherits(v, c("Date", "IDate"))) v <- format(v, "%Y-%m-%d")
  else if (inherits(v, "POSIXt")) v <- format(v, "%Y-%m-%d %H:%M:%S")
  v <- as.character(v); v[is.na(v)] <- "∅"; v
}
.md5_filas <- function(m) as.character(md5(do.call(paste, c(unname(as.list(m)), sep = "\u001f"))))

# Fingerprint of all the DEF_HUELLA tables in a database. Returns, by table, the data, the texts
# (with the references already resolved) and the key of each row.
# Order: first the tables without polymorphic events; then MEASUREMENT and OBSERVATION together, because
# they reference each other (organism -> culture, multidrug resistance -> organism, marker -> multidrug resistance);
# finally EPISODE_EVENT and FACT_RELATIONSHIP, which nothing points to.
huella_contenido <- function(con, schema, sin = character()) {
  campos <- consulta(con, sprintf("select concept_id, split_part(concept_name, '.', 1) as tabla from %s.concept
                                   where vocabulary_id = 'CDM' and concept_class_id = 'Field'", schema))
  campo_tabla <- setNames(campos$tabla, campos$concept_id)
  dom <- consulta(con, sprintf("select concept_id, concept_name from %s.concept where vocabulary_id = 'Domain'", schema))
  dominio_tabla <- setNames(DOMINIO_TABLA[dom$concept_name], dom$concept_id)

  claves <- list()          # table -> named character (id -> key; NA until resolved)
  res <- list()
  busca <- function(tabla, ids) {
    out <- rep("\u2205", length(ids)); hay <- !is.na(ids)
    if (any(hay)) {
      k <- claves[[tabla]]
      out[hay] <- if (is.null(k)) NA_character_ else unname(k[as.character(ids[hay])])
    }
    out
  }
  prepara <- function(t) {
    d <- DEF_HUELLA[[t]]
    x <- consulta(con, sprintf("select * from %s.%s", schema, t))
    txt <- copy(x)
    if (!is.null(d$id)) txt[, (d$id) := NULL]
    fuera <- intersect(sub("^[^.]+\\.", "", sin[startsWith(sin, paste0(t, "."))]), names(txt))
    if (length(fuera)) txt[, (fuera) := NULL]
    for (c in names(txt)) set(txt, j = c, value = .texto(txt[[c]]))
    for (c in names(d$refs)) if (c %in% names(x)) {
      v <- busca(d$refs[[c]], x[[c]]); v[is.na(v)] <- "ROTA"; set(txt, j = c, value = v)
    }
    list(datos = x, textos = txt)
  }
  cierra <- function(t, r) {
    r$clave <- .md5_filas(r$textos)
    if (!is.null(DEF_HUELLA[[t]]$id)) claves[[t]] <<- setNames(r$clave, r$datos[[DEF_HUELLA[[t]]$id]])
    res[[t]] <<- r
  }
  POLI <- c("measurement", "observation")
  # 1. Tables without polymorphic events
  for (t in setdiff(names(DEF_HUELLA), c(POLI, "episode_event", "fact_relationship"))) cierra(t, prepara(t))
  # 2. MEASUREMENT and OBSERVATION, until no further row is resolved
  est <- lapply(setNames(POLI, POLI), function(t) {
    r <- prepara(t); d <- DEF_HUELLA[[t]]
    r$destino <- campo_tabla[as.character(r$datos[[d$poli[["campo"]]]])]
    r$ref <- ifelse(is.na(r$datos[[d$poli[["id"]]]]), "\u2205", NA_character_)
    r$clave <- rep(NA_character_, nrow(r$datos))
    r
  })
  for (t in POLI) claves[[t]] <- setNames(est[[t]]$clave, est[[t]]$datos[[DEF_HUELLA[[t]]$id]])
  repeat {
    nuevas <- 0L
    for (t in POLI) {
      r <- est[[t]]; d <- DEF_HUELLA[[t]]; col_id <- d$poli[["id"]]
      pend <- which(is.na(r$ref))
      for (tt in unique(r$destino[pend])) {
        i <- pend[r$destino[pend] %in% tt]
        r$ref[i] <- if (is.na(tt)) "ROTA" else busca(tt, r$datos[[col_id]][i])
      }
      listas <- which(is.na(r$clave) & !is.na(r$ref))
      if (length(listas)) {
        tmp <- r$textos[listas]; set(tmp, j = col_id, value = r$ref[listas])
        r$clave[listas] <- .md5_filas(tmp)
        claves[[t]] <- setNames(r$clave, r$datos[[d$id]])
        nuevas <- nuevas + length(listas)
      }
      est[[t]] <- r
    }
    if (nuevas == 0L) break
  }
  for (t in POLI) {
    r <- est[[t]]; col_id <- DEF_HUELLA[[t]]$poli[["id"]]
    r$ref[is.na(r$ref)] <- "CICLO"
    set(r$textos, j = col_id, value = r$ref)
    cierra(t, list(datos = r$datos, textos = r$textos))
  }
  # 3. EPISODE_EVENT
  r <- prepara("episode_event")
  dest <- campo_tabla[as.character(r$datos$episode_event_field_concept_id)]
  v <- rep("ROTA", nrow(r$datos))
  for (tt in unique(na.omit(dest))) { i <- which(dest == tt); z <- busca(tt, r$datos$event_id[i]); z[is.na(z)] <- "ROTA"; v[i] <- z }
  set(r$textos, j = "event_id", value = v)
  cierra("episode_event", r)
  # 4. FACT_RELATIONSHIP
  r <- prepara("fact_relationship")
  for (lado in 1:2) {
    tab <- dominio_tabla[as.character(r$datos[[paste0("domain_concept_id_", lado)]])]
    ids <- r$datos[[paste0("fact_id_", lado)]]
    v <- rep("ROTA", nrow(r$datos))
    for (tt in unique(na.omit(tab))) { i <- which(tab == tt); z <- busca(tt, ids[i]); z[is.na(z)] <- "ROTA"; v[i] <- z }
    set(r$textos, j = paste0("fact_id_", lado), value = v)
  }
  cierra("fact_relationship", r)
  res[names(DEF_HUELLA)]
}

# Compares two fingerprints (a = target, b = reference). Returns the summary by table,
# the detail aggregated by descriptor and, for each table with differences, the columns
# whose exclusion most reduces the differences.
compara_huellas <- function(a, b) {
  resumen <- list(); detalle <- list(); culpables <- list()
  for (t in names(DEF_HUELLA)) {
    ka <- data.table(clave = a[[t]]$clave)[, .(na = .N), by = clave]
    kb <- data.table(clave = b[[t]]$clave)[, .(nb = .N), by = clave]
    m <- merge(ka, kb, by = "clave", all = TRUE); m[is.na(na), na := 0L]; m[is.na(nb), nb := 0L]
    solo_a <- m[, sum(pmax(na - nb, 0L))]; solo_b <- m[, sum(pmax(nb - na, 0L))]
    resumen[[t]] <- data.table(tabla = t, filas_destino = length(a[[t]]$clave), filas_referencia = length(b[[t]]$clave),
                               solo_destino = solo_a, solo_referencia = solo_b, igual = solo_a == 0 && solo_b == 0)
    if (solo_a + solo_b == 0) next
    dif <- m[na != nb]
    desc <- intersect(DESCRIPTOR[[t]], names(a[[t]]$textos))
    if (length(desc)) {
      agg <- function(tx, cl, lado) {
        z <- tx[, ..desc][, clave := cl][dif, on = "clave", nomatch = 0]
        z[, exceso := if (lado == "destino") pmax(na - nb, 0L) else pmax(nb - na, 0L)]
        z[, divisor := if (lado == "destino") pmax(na, 1L) else pmax(nb, 1L)]
        z[, .(filas = sum(exceso / divisor)), by = desc]
      }
      za <- agg(a[[t]]$textos, a[[t]]$clave, "destino"); setnames(za, "filas", "solo_destino")
      zb <- agg(b[[t]]$textos, b[[t]]$clave, "referencia"); setnames(zb, "filas", "solo_referencia")
      z <- merge(za, zb, by = desc, all = TRUE); for (c in c("solo_destino", "solo_referencia")) set(z, which(is.na(z[[c]])), c, 0)
      z <- z[solo_destino > 0 | solo_referencia > 0]
      # Totals by descriptor: with partial loads, a descriptor already in the target with
      # solo_referencia > 0 points to missing rows (or to another form with the same descriptor)
      ta <- a[[t]]$textos[, .(total_destino = .N), by = desc]
      tb <- b[[t]]$textos[, .(total_referencia = .N), by = desc]
      z <- merge(merge(z, ta, by = desc, all.x = TRUE), tb, by = desc, all.x = TRUE)
      for (c in c("total_destino", "total_referencia")) set(z, which(is.na(z[[c]])), c, 0L)
      detalle[[t]] <- cbind(data.table(tabla = t), z)
    }
    cols <- names(a[[t]]$textos)
    culpables[[t]] <- rbindlist(lapply(cols, function(c) {
      otras <- setdiff(cols, c)
      ca <- .md5_filas(a[[t]]$textos[, ..otras]); cb <- .md5_filas(b[[t]]$textos[, ..otras])
      mm <- merge(data.table(clave = ca)[, .(na = .N), by = clave], data.table(clave = cb)[, .(nb = .N), by = clave], by = "clave", all = TRUE)
      mm[is.na(na), na := 0L]; mm[is.na(nb), nb := 0L]
      data.table(tabla = t, columna_excluida = c, diferencias = mm[, sum(abs(na - nb))])
    }))[order(diferencias)][diferencias < (solo_a + solo_b)]
  }
  list(resumen = rbindlist(resumen), detalle = rbindlist(detalle, fill = TRUE), culpables = rbindlist(culpables))
}
