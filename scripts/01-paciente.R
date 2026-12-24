#!/usr/bin/env Rscript
# =============================================================================
# 01-paciente.R: form "paciente" -> CARE_SITE, PERSON, VISIT_OCCURRENCE, OBSERVATION and CDM_SOURCE
# -----------------------------------------------------------------------------
#   - CARE_SITE: one site per REDCap data access group;
#   - PERSON: person_id by (site, record number), sex and date of birth (rule P1);
#   - VISIT_OCCURRENCE: the emergency department (ED) visit, starting on the day of admission (item 2, index date;
#     rule P2). Here it lasts one day; script 20 sets its end;
#   - OBSERVATION, with the visit and the index date (rules P5 and P7): ED contact (item 2), postal code,
#     nursing home resident, pregnant and, if item 8 is Yes, age over 65 years (no value; rule P1).
# OBSERVATION_PERIOD is created at the end (script 20).
# Block 1: visits in id_base(1, 1), observations in id_base(1, 2).
# This is the base block: it refuses to run if there are data from other blocks.
# =============================================================================
source(file.path(dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))), "..", "lib", "utils.R"))
source(ruta("lib", "origen_redcap.R")); source(ruta("lib", "semantica.R"))
cfg <- etl_inicio("01 patient")
sch <- cfg$destino$schema; TIPO <- as.integer(cfg$tipo_registro)
con <- conectar_destino(cfg); on.exit(dbDisconnect(con), add = TRUE)

# --- Base block: there must be no data from other blocks ------------------------------------------------------
otros <- c(condition_occurrence = "true", drug_exposure = "true", measurement = "true", specimen = "true",
           procedure_occurrence = "true", episode = "true", episode_event = "true", fact_relationship = "true",
           observation_period = "true",
           observation = sprintf("observation_id not between %d and %d", id_base(1, 2) + 1L, id_base(1, 2) + 999999L))
ocupadas <- names(otros)[mapply(function(t, w) cdm_contar(con, sch, t, w) > 0, names(otros), otros)]
if (length(ocupadas)) stop("There are data from other blocks in: ", paste(ocupadas, collapse = ", "), ". Run 00-vaciar_cdm.R --confirmar first")

dbBegin(con)
tryCatch({
  cdm_borrar_rango(con, sch, "observation", "observation_id", 1, 2)
  cdm_borrar(con, sch, "visit_occurrence", "true")
  cdm_borrar(con, sch, "person", "true")
  cdm_borrar(con, sch, "care_site", "true")
  cdm_borrar(con, sch, "cdm_source", "true")

  roseta <- leer_roseta(cfg)
  centros <- origen_centros(cfg)
  pac <- origen_formulario(cfg, "paciente", c("fecha_ingreso_urgencias", "fecha_nacimiento", "sexo",
                                               "codigo_postal", "mujer_gestante", "paciente_residencia", "mayor_65"))
  log_msg("Source: ", nrow(pac), " patients from ", nrow(centros), " sites")

  # CARE_SITE: one site per REDCap data access group, in identifier order
  care_site <- centros[, .(care_site_id = seq_len(.N), care_site_name = data_access_group_name,
                           care_site_source_value = as.character(data_access_group_id))]
  cdm_insertar(con, sch, care_site, "care_site")

  # PERSON
  pac[, `:=`(centro = centro_de_registro(record_id), numero = numero_de_registro(record_id))]
  setorder(pac, centro, numero)
  pac[, person_id := seq_len(.N)]
  pac[, gender := como_concepto(roseta_id(roseta, "sexo", "semantic_link", sexo))]
  if (anyNA(pac$gender)) stop(sum(is.na(pac$gender)), " patients without a sex concept in the mapping table")
  pac[, centro_txt := as.character(centro)]
  pac[care_site, on = .(centro_txt = care_site_source_value), care_site_id := i.care_site_id]
  person <- pac[, .(person_id, gender_concept_id = gender, year_of_birth = as.integer(substr(fecha_nacimiento, 1, 4)),
                    month_of_birth = as.integer(substr(fecha_nacimiento, 6, 7)),
                    day_of_birth = as.integer(substr(fecha_nacimiento, 9, 10)),
                    birth_datetime = paste(fecha_nacimiento, "00:00:00"), race_concept_id = 0L, ethnicity_concept_id = 0L,
                    care_site_id, person_source_value = record_id, gender_source_value = sexo)]
  # P1: year, month and day of birth complete and consistent with birth_datetime
  mal <- person[is.na(year_of_birth) | is.na(month_of_birth) | is.na(day_of_birth) |
                as.Date(sprintf("%04d-%02d-%02d", year_of_birth, month_of_birth, day_of_birth)) != as.Date(substr(birth_datetime, 1, 10)), .N]
  if (mal > 0) stop(mal, " patients with an incomplete or wrongly split date of birth")
  cdm_insertar(con, sch, person, "person")

  # VISIT_OCCURRENCE: the ED visit, lasting one day (script 20 sets its end)
  pac[, ingreso := as.Date(fecha_iso(fecha_ingreso_urgencias))]
  visit <- pac[, .(visit_occurrence_id = id_base(1, 1) + person_id, person_id, visit_concept_id = 9203L,
                   visit_start_date = ingreso, visit_end_date = ingreso, visit_type_concept_id = TIPO)]
  cdm_insertar(con, sch, visit, "visit_occurrence")

  # OBSERVATION: ED contact, postal code, nursing home, pregnant and over 65 years (in this order per patient)
  obs <- rbindlist(list(
    pac[, .(person_id, orden = 1L, observation_concept_id = como_concepto(roseta_id(roseta, "fecha_ingreso_urgencias", "semantic_link")),
            observation_date = ingreso, value_as_number = NA_real_, value_as_concept_id = NA_integer_,
            value_source_value = fecha_ingreso_urgencias)],
    pac[!is.na(codigo_postal), .(person_id, orden = 2L, observation_concept_id = como_concepto(roseta_id(roseta, "codigo_postal", "semantic_link")),
            observation_date = ingreso, value_as_number = as.numeric(codigo_postal), value_as_concept_id = NA_integer_,
            value_source_value = codigo_postal)],
    pac[!is.na(paciente_residencia), .(person_id, orden = 3L, observation_concept_id = como_concepto(roseta_id(roseta, "paciente_residencia", "semantic_link")),
            observation_date = ingreso, value_as_number = NA_real_,
            value_as_concept_id = como_concepto(roseta_id(roseta, "paciente_residencia", "value_link", paciente_residencia)),
            value_source_value = paciente_residencia)],
    pac[!is.na(mujer_gestante), .(person_id, orden = 4L, observation_concept_id = como_concepto(roseta_id(roseta, "mujer_gestante", "semantic_link")),
            observation_date = ingreso, value_as_number = NA_real_,
            value_as_concept_id = como_concepto(roseta_id(roseta, "mujer_gestante", "value_link", mujer_gestante)),
            value_source_value = mujer_gestante)],
    # item 8 if Yes, without a value (the concept already says 'over 65 years')
    pac[mayor_65 %in% "1", .(person_id, orden = 5L, observation_concept_id = como_concepto(roseta_id(roseta, "mayor_65", "semantic_link")),
            observation_date = ingreso, value_as_number = NA_real_, value_as_concept_id = NA_integer_,
            value_source_value = mayor_65, observation_source_value = "mayor_65")]), fill = TRUE)
  log_msg("Over 65 years (item 8 = Yes): ", sum(obs$orden == 5L), " observations")
  setorder(obs, person_id, orden)
  obs[, `:=`(observation_id = ids_bloque(.N, 1, 2), observation_type_concept_id = TIPO,
             visit_occurrence_id = id_base(1, 1) + person_id,
             orden = NULL)]
  cdm_insertar(con, sch, obs, "observation")

  # CDM_SOURCE
  vocab <- consulta(con, sprintf("select vocabulary_version from %s.vocabulary where vocabulary_id = 'None'", sch))$vocabulary_version
  cs <- cfg$cdm_source
  cdm_insertar(con, sch, data.table(cdm_source_name = cs$cdm_source_name, cdm_source_abbreviation = cs$cdm_source_abbreviation,
                                    cdm_holder = cs$cdm_holder, source_description = cs$source_description,
                                    source_release_date = Sys.Date(), cdm_release_date = Sys.Date(), cdm_version = cs$cdm_version,
                                    cdm_version_concept_id = as.integer(cs$cdm_version_concept_id), vocabulary_version = vocab),
               "cdm_source")
  dbCommit(con)
}, error = function(e) { dbRollback(con); stop("01 patient rolled back: ", conditionMessage(e)) })
log_msg("01 patient finished")
