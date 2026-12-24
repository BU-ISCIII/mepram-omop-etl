# =============================================================================
# semantica.R: the mapping table (REDCap variable -> OMOP concept), the open codes, the culture tests and the
# structural constants
# -----------------------------------------------------------------------------
# referencia/roseta.csv is the single concept table: one row per (variable, branch, value) with the standard and
# valid concept that is written. Branches: semantic_link (main concept of the row), value_link (value, or the
# threshold of a vital sign in concept_code), operator_link (operator of a threshold) and units_link (unit). An empty
# source_value means 'no value' (the variable always gives the same concept). source_concept_id is the concept
# written to *_source_concept_id (empty: none). The open-code variables (organism SNOMED CT, cancer type ICD-10-CM,
# antimicrobial ATC) appear with the value ALL and are translated with the vocabulary (maps_to_todos and
# referencia/atc2ingrediente.csv). The LOINC test of each culture comes from referencia/pruebas_cultivo.csv (rule M1).
# A lookup without a row in the mapping table stops the load.
# =============================================================================

leer_roseta <- function(cfg) {
  r <- fread(ruta(cfg$semantica$roseta), sep = ";", colClasses = "character", na.strings = NULL, encoding = "UTF-8")
  for (c in names(r)) set(r, i = which(r[[c]] == ""), j = c, value = "NONE")
  if (anyDuplicated(r, by = c("variable", "branch", "source_value"))) stop("mapping table: duplicated (variable, branch, value) keys")
  setkey(r, variable, branch, source_value)
  r[]
}

# Lookup functions: id(variable, rama, valor), codigo(...), fuente(...) and dominio(...). id, codigo and dominio
# stop the load if there is no row (also when the value is NA); fuente returns NA if the row has no source concept.
roseta <- function(cfg) {
  r <- leer_roseta(cfg)
  clave <- paste(r$variable, r$branch, r$source_value, sep = "\u001f")
  tabla <- function(col) { v <- r[[col]]; v[v == "NONE" & col == "source_concept_id"] <- NA_character_; setNames(v, clave) }
  ids <- tabla("concept_id"); cods <- tabla("concept_code"); doms <- tabla("domain_id"); fuentes <- tabla("source_concept_id")
  k <- function(variable, rama, valor) paste(variable, rama, if (is.na(valor)) "\u2205" else valor, sep = "\u001f")
  busca <- function(t, que, variable, rama, valor) {
    v <- t[k(variable, rama, valor)]
    if (is.na(v)) stop(sprintf("mapping table lacks %s: %s / %s / %s", que, variable, rama, if (is.na(valor)) "NA" else valor), call. = FALSE)
    unname(v)
  }
  list(id = function(variable, rama, valor = "NONE") busca(ids, "concept", variable, rama, valor),
       codigo = function(variable, rama, valor = "NONE") busca(cods, "code", variable, rama, valor),
       dominio = function(variable, rama, valor = "NONE") busca(doms, "domain", variable, rama, valor),
       fuente = function(variable, rama, valor = "NONE") unname(fuentes[k(variable, rama, valor)]))
}

# Vectorised lookup on the table already read (01-paciente.R); NA if there is no row
.roseta_campo <- function(r, campo, variable, rama, valor) {
  valor <- as.character(valor); valor[is.na(valor)] <- "NONE"
  q <- data.table(variable = variable, branch = rama, source_value = valor)
  r[q, on = .(variable, branch, source_value), get(campo)]
}
roseta_id <- function(r, variable, rama, valor = "NONE") .roseta_campo(r, "concept_id", variable, rama, valor)

# Integer concept or NA; "NONE" (no concept) also gives NA
como_concepto <- function(x) suppressWarnings(as.integer(ifelse(x == "NONE", NA, x)))

# --- Open codes --------------------------------------------------------------------------------------------------
# All valid 'Maps to' of each code, ordered by concept_id (list code -> concepts; NA if it has none). Rule V2: a code
# with several 'Maps to' gives one row per concept.
maps_to_todos <- function(con, sch, vocabulario, codigos) {
  codigos <- unique(na.omit(as.character(codigos)))
  if (!length(codigos)) return(list())
  r <- consulta(con, sprintf("select c.concept_code as codigo, cr.concept_id_2 as concepto from %1$s.concept c
                              join %1$s.concept_relationship cr on cr.concept_id_1 = c.concept_id
                              where c.vocabulary_id = '%2$s' and cr.relationship_id = 'Maps to' and cr.invalid_reason is null
                                and c.concept_code in (%3$s)",
                             sch, vocabulario, paste0("'", gsub("'", "''", codigos), "'", collapse = ",")))
  setorder(r, codigo, concepto)
  res <- lapply(setNames(codigos, codigos), function(k) { v <- as.character(r[codigo == k, concepto]); if (length(v)) v else NA_character_ })
  n <- lengths(res)
  log_msg(vocabulario, ": ", length(codigos), " distinct codes; ", sum(is.na(sapply(res, `[`, 1))), " without Maps to; ", sum(n > 1),
          " with more than one", if (any(n > 1)) paste0(": ", paste(sprintf("%s (%d)", names(res)[n > 1], n[n > 1]), collapse = ", ")))
  res
}

# A single 'Maps to' per code (organisms: the eCRF has one organism per record and its OBSERVATION row is the target
# of the links of the chain). Vector code -> concept; a code with several stops the load.
maps_to_unico <- function(con, sch, vocabulario, codigos) {
  res <- maps_to_todos(con, sch, vocabulario, codigos)
  varios <- names(res)[lengths(res) > 1]
  if (length(varios)) stop(vocabulario, ": codes with more than one 'Maps to': ", paste(varios, collapse = ", "))
  unlist(res)
}

# ATC -> standard RxNorm ingredients, one row per ingredient (referencia/atc2ingrediente.csv; rule V3).
# Returns a function codigo -> list(ids = ingredients, atc = ATC concept); a code that is not listed stops the load.
# When it is created, it checks against the vocabulary that the ingredients are standard and valid and that the ATC
# concept matches its code.
atc2ingrediente <- function(con, sch, cfg) {
  a <- fread(ruta(cfg$semantica$atc2ingrediente), sep = ";", colClasses = "character", encoding = "UTF-8")
  if (a[, uniqueN(atc_concept_id), by = atc_code][V1 > 1, .N]) stop("atc2ingrediente: a code with several ATC concepts")
  ing <- setdiff(unique(a$ingredient_concept_id), "0")
  v <- consulta(con, sprintf("select concept_id from %s.concept where concept_id in (%s) and concept_class_id = 'Ingredient'
                              and standard_concept = 'S' and invalid_reason is null", sch, paste(ing, collapse = ",")))
  malos <- setdiff(ing, as.character(v$concept_id))
  if (length(malos)) stop("atc2ingrediente: ingredients that are not standard or valid in the vocabulary: ", paste(malos, collapse = ", "))
  u <- unique(a[, .(atc_code, atc_concept_id)])
  w <- consulta(con, sprintf("select concept_code, concept_id from %s.concept where vocabulary_id = 'ATC' and concept_id in (%s)",
                             sch, paste(u$atc_concept_id, collapse = ",")))
  u[w[, .(atc_concept_id = as.character(concept_id), concept_code)], on = "atc_concept_id", vocab := i.concept_code]
  if (u[is.na(vocab) | vocab != atc_code, .N]) stop("atc2ingrediente: ATC concepts that do not match their code")
  m <- split(a$ingredient_concept_id, a$atc_code); atc <- setNames(u$atc_concept_id, u$atc_code)
  log_msg("ATC -> ingredients: ", length(m), " codes, ", nrow(a), " rows; ", sum(lengths(m) > 1), " combinations")
  function(codigo) {
    if (!codigo %in% names(m)) stop(sprintf("ATC code without ingredients: %s", codigo), call. = FALSE)
    list(ids = m[[codigo]], atc = unname(atc[codigo]))
  }
}

# --- Links between events -------------------------------------------------------------------------------------------
# *_event_field_concept_id and episode_event_field_concept_id: the field concept of the primary key of the linked
# table (CDM v5.4, 'table.column'; field concept series of 2014-11-11).
CAMPO_ENLACE <- c(specimen = "1147049", measurement = "1147138", observation = "1147165", condition_occurrence = "1147127",
                  drug_exposure = "1147094")

# --- Cultures (rules M1 and M2) -------------------------------------------------------------------------------------
# referencia/pruebas_cultivo.csv gives the LOINC test of the culture according to the specimen and the kingdom of the
# organism ('<Bacteria|Fungus|Virus> identified in <Blood|Urine|Specimen> by Culture'; protozoa, 38401-6 in any
# specimen) and one 'sin reino' (no kingdom) row for what has no test of its own (11475-1). The specimen comes from
# the test that the mapping table gives to the culture variable, which is the bacteria test of its specimen (600-7
# blood, 630-4 urine, 6463-4 other specimen, which is also the one for previous infections and colonisations); the
# kingdom, from concept_ancestor.
# When it is read, it is checked against the vocabulary in the database that each code and each concept match, that
# the tests are standard, valid and in the Measurement domain, that the kingdoms are standard and valid, and that
# there is one test per specimen and kingdom.
leer_pruebas_cultivo <- function(con, sch, cfg) {
  t <- fread(ruta(cfg$semantica$pruebas_cultivo), sep = ";", colClasses = "character", na.strings = "", encoding = "UTF-8")
  sin <- t[reino == "sin reino"]; con_reino <- t[reino != "sin reino"]
  if (nrow(sin) != 1) stop("pruebas_cultivo: there must be exactly one 'sin reino' row")
  if (anyDuplicated(con_reino, by = c("muestra", "reino")) || con_reino[, uniqueN(reino), by = muestra][, any(V1 != uniqueN(con_reino$reino))])
    stop("pruebas_cultivo: a combination of specimen and kingdom is missing or repeated")
  if (con_reino[, uniqueN(reino_concept_id), by = reino][, any(V1 > 1)]) stop("pruebas_cultivo: a kingdom with several concepts")
  fichero <- unique(rbind(t[, .(concept_id, vocabulary_id, concept_code, concept_name, domain_id, prueba = TRUE)],
                          con_reino[, .(concept_id = reino_concept_id, vocabulary_id = reino_vocabulary_id, concept_code = reino_concept_code,
                                        concept_name = reino_concept_name, domain_id = NA_character_, prueba = FALSE)]))
  v <- consulta(con, sprintf("select concept_id::text as concept_id, vocabulary_id, concept_code, concept_name, domain_id, standard_concept,
                              invalid_reason from %s.concept where concept_id in (%s)", sch, paste(unique(fichero$concept_id), collapse = ",")))
  m <- merge(fichero, v, by = "concept_id", all.x = TRUE, suffixes = c("", "_v"))
  mal <- m[is.na(vocabulary_id_v) | vocabulary_id != vocabulary_id_v | concept_code != concept_code_v | concept_name != concept_name_v |
           !standard_concept %in% "S" | !is.na(invalid_reason) | (prueba & !domain_id_v %in% "Measurement"), concept_id]
  if (length(mal)) stop("pruebas_cultivo: concepts that do not match the vocabulary or are not standard and valid: ", paste(unique(mal), collapse = ", "))
  t[]
}

# Returns function(prueba, organismo, negativo): prueba is the mapping-table concept for the culture variable;
# organismo, the organism concept; negativo, whether the culture is negative. A negative culture gets the bacteria
# test of its specimen; an organism without a kingdom, or a mapping-table test that is not the bacteria test of any
# specimen, gets the 'sin reino' test.
prueba_cultivo <- function(con, sch, cfg, organismos) {
  t <- leer_pruebas_cultivo(con, sch, cfg)
  con_reino <- t[reino != "sin reino"]; sin_reino <- t[reino == "sin reino", concept_id]
  reinos <- unique(con_reino[, .(reino, reino_concept_id)])                    # in the order of the file
  muestra <- con_reino[reino == "bacteria", setNames(muestra, concept_id)]     # mapping-table test -> specimen
  prueba_de <- con_reino[, setNames(concept_id, paste(muestra, reino))]
  org <- unique(na.omit(as.character(organismos))); org <- org[grepl("^[0-9]+$", org)]
  tipo_org <- setNames(rep(NA_character_, length(org)), org)
  if (length(org)) {
    a <- consulta(con, sprintf("select ancestor_concept_id::text as reino, descendant_concept_id::text as organismo
                                from %s.concept_ancestor where ancestor_concept_id in (%s) and descendant_concept_id in (%s)",
                               sch, paste(reinos$reino_concept_id, collapse = ","), paste(org, collapse = ",")))
    for (k in seq_len(nrow(reinos))) tipo_org[a[reino == reinos$reino_concept_id[k], organismo]] <- reinos$reino[k]
  }
  log_msg("Culture test by specimen: of ", length(org), " possible organisms, ",
          paste(sapply(reinos$reino, function(k) paste(sum(tipo_org %in% k), k)), collapse = ", "),
          " and ", sum(is.na(tipo_org)), " without kingdom")
  function(prueba, organismo = NA_character_, negativo = FALSE) {
    m <- unname(muestra[as.character(prueba)])
    k <- if (isTRUE(negativo)) "bacteria" else if (is.na(organismo)) NA_character_ else unname(tipo_org[as.character(organismo)])
    if (is.na(m) || is.na(k)) sin_reino else prueba_de[[paste(m, k)]]
  }
}

# Source concept of the culture: the mapping-table test ('Bacteria identified in <specimen> by Culture') when the
# isolate is a bacterium (descendant of the 'bacteria' kingdom of referencia/pruebas_cultivo.csv in concept_ancestor)
# or the culture is negative, because 'no bacteria identified' is true; empty if it is a fungus, a virus, a protozoon
# or the generic Organism. organismos: the organism concepts that the load can produce.
# Returns function(prueba, organismo, negativo).
fuente_cultivo <- function(con, sch, cfg, organismos) {
  bacterias <- leer_pruebas_cultivo(con, sch, cfg)[reino == "bacteria", unique(reino_concept_id)]
  org <- unique(na.omit(as.character(organismos)))
  bact <- if (length(org))
    as.character(dbGetQuery(con, sprintf("select descendant_concept_id from %s.concept_ancestor where ancestor_concept_id = %s
                                          and descendant_concept_id in (%s)", sch, bacterias, paste(org, collapse = ",")))[[1]])
  else character()
  log_msg("Source concept of the culture: ", length(bact), " of ", length(org), " possible organisms are bacteria")
  function(prueba, organismo = NA_character_, negativo = FALSE) {
    if (isTRUE(negativo) || (!is.na(organismo) && organismo %in% bact)) prueba else NA_character_
  }
}

