# MePRAM-Cohort ETL: from the REDCap export to OMOP CDM v5.4 (release v1.0.0)

This package holds the R code that loads the MePRAM-Cohort OMOP CDM v5.4 instance from the REDCap export, the mapping
tables it applies and the SQL queries that check the links between records. It is S5 File of the article
"MePRAM-Cohort: de novo construction of a semantically interoperable OMOP Common Data Model resource on suspected
bloodstream infection in the emergency department for the European Health Data Space" (PLOS Digital Health), and the
same code is release v1.0.0 of https://github.com/BU-ISCIII/mepram-omop-etl.

The ETL was purpose-built for the REDCap-to-OMOP-CDM transition of this use case and is not proposed as a reusable
tool. The rules it applies (G1 to N1) are described in S4 File, and each script cites in its header the rules it
follows. The package contains no patient data. It is distributed under the GNU General Public License v3.0
(`LICENSE`).

## Principles

- The concepts of the data are in tables. `referencia/roseta.csv` gives the concept of each REDCap variable and value,
  `referencia/atc2ingrediente.csv` the ingredients of each ATC code and `referencia/pruebas_cultivo.csv` the LOINC test
  of each culture by specimen and kingdom of the organism. The code holds the structural rules (which table receives
  each item, how events are linked and which dates they carry) and the OMOP concepts that those rules fix: the field
  concepts of the links (`CAMPO_ENLACE`), the episode (32533, object 432250), the status 32890 of the site of infection
  (script 05) and the period type 32809 (script 20). The generic organism 4259632, written when a record has no
  organism (scripts 07, 08, 11 and 12), is also in the code. The relationships of FACT_RELATIONSHIP are looked up by
  name in the vocabulary.
- The source can be swapped. `lib/origen_redcap.R` reads the CSV export (`modo: csv`) or the REDCap API (`modo: api`).
  Both modes return the same thing: per form, raw values and only the forms marked complete or unverified. Each script
  writes in its log the source file and the start of its md5.
- Identifiers are deterministic. They derive from source keys (site, record number, REDCap instance) and never from
  the load order. Each block has its range: `id_base(block, sub) = block × 10^7 + sub × 10^6`.
- Each script can be run again: it deletes its block and loads it again in one transaction.
- The load stops at any failure and rolls back the block: a row the database would reject (unknown column, empty
  required field, text too long), an unresolved reference between rows, a value with no row in the mapping table, an
  ATC code without ingredients, or a code with more than one 'Maps to' where only one is expected.
- Credentials are only read from the environment: `OMOP_USER` and `OMOP_PASSWORD` for PostgreSQL (`OMOP_HOST` and
  `OMOP_PORT` optional) and, in api mode, the REDCap variables named in `config/etl.yml`.
- Reports are aggregated: concepts and counts, never patient identifiers or dates.

## The mapping table

`referencia/roseta.csv` (separator `;`, UTF-8, 437 rows) has one row per form, variable, branch and value of REDCap,
with its standard and valid concept:
`form;variable;branch;source_value;vocabulary_id;concept_name;concept_code;concept_id;domain_id;source_concept_id`.

- The branch says which OMOP column the concept fills: `semantic_link` the concept of the row (`*_concept_id`),
  `value_link` the value (`value_as_concept_id`), `units_link` the unit and `operator_link` the operator.
- An empty field means there is no concept. An empty `source_value` is the row of the variable without a value (for
  example, the concept of the observation of sex).
- `vocabulary_id`, `concept_name`, `concept_code` and `domain_id` are those of the vocabulary, except in the threshold
  rows, whose `concept_code` is the number compared (36, 38, 90...).
- `domain_id` decides the table of the symptoms (rule H1).
- `source_concept_id` is only filled where the ETL writes it.
- The variables with an open code (organisms as SNOMED CT codes, cancer types as ICD-10-CM codes) have `source_value`
  `ALL` and `concept_code` `EMBEDDED`: the concept is the 'Maps to' of the recorded code.
- For cultures, the mapping table gives the bacterial test of the specimen (600-7 blood, 630-4 urine, 6463-4 other
  specimen). The ETL uses it to know the specimen and takes the final test from `referencia/pruebas_cultivo.csv`.

`referencia/atc2ingrediente.csv` (164 rows) has one row per ATC code and standard RxNorm ingredient, with the rule that
justifies it (rule V3). `referencia/centros.csv` lists the 14 data access groups of REDCap, which are the sites
(CARE_SITE).

## The culture tests

`referencia/pruebas_cultivo.csv` (rule M1) has one row per specimen (`sangre` blood, `orina` urine, `otra` other) and
kingdom of the organism (`bacteria`, `hongo` fungus, `virus`, `protozoo` protozoon), with the concept of the kingdom and
the LOINC test:
`muestra;reino;reino_vocabulary_id;reino_concept_name;reino_concept_code;reino_concept_id;vocabulary_id;concept_name;concept_code;concept_id;domain_id`.
The kingdom of each organism is computed with `concept_ancestor`. A negative culture has the bacterial test of its
specimen; an organism without a kingdom (the generic organism) has the row `sin reino` (no kingdom), 11475-1.
Protozoa have 38401-6 in any specimen. The source concept of the culture is the test of the mapping table, only if the
isolate is a bacterium or the culture is negative. When the table is read, it is checked against the vocabulary that
codes, concepts and names match, that all of them are standard and valid, that the tests are in the Measurement domain
and that no combination is missing or repeated.

## Contents

| Path | Content |
|---|---|
| `config/etl.yml` | Source, target database, concept tables and metadata of `cdm_source` |
| `lib/utils.R` | Configuration, log, connection, identifiers and insertion with a check of the columns |
| `lib/origen_redcap.R` | Reading of REDCap (csv or api) and of the sites (data access groups) |
| `lib/semantica.R` | Reading of the mapping table and of the ATC and culture test tables, 'Maps to' of the vocabulary and field concepts of the links |
| `lib/motor.R` | Rows that refer to each other, numbering by block, check and load of each block in one transaction |
| `lib/huella.R` | Fingerprint of the content of the clinical tables and comparison of two fingerprints |
| `referencia/` | The mapping table, the ATC ingredients, the culture tests and the sites |
| `scripts/00-comprueba_origen.R` | Checks the source without touching any database (aggregated counts per form) |
| `scripts/00-vaciar_cdm.R --confirmar` | Empties the clinical tables of the target |
| `scripts/01-paciente.R` … `12-otros_cultivos.R` | One script per REDCap form (blocks 1 to 12) |
| `scripts/13-relaciones_episodio.R` | FACT_RELATIONSHIP between the condition of the site of infection and the empirical drugs of the episode |
| `scripts/14-fechas_episodio.R` | Start and end dates of the EPISODE from its facts |
| `scripts/20-periodos_observacion.R` | OBSERVATION_PERIOD and end of the ED visit |
| `scripts/99-carga_completa.R --confirmar` | Empties the target and runs 01 to 14 and 20 in order; stops at the first step that fails |
| `scripts/91-huella.R --guardar <file.rds>` / `--comparar <file.rds>` [`--sin table.column,...`] | Saves the fingerprint of the database or compares the database with a saved one, leaving columns out if asked |
| `scripts/86-dqd.R` | OHDSI DataQualityDashboard 2.8.4 on the target; output in `salida/dqd/` (counts and queries only) |
| `consultas_enlaces/` | SQL queries that follow the links between events, and checks of their integrity (`consultas_enlaces/README.md`) |

The names in the code (scripts, configuration keys, columns of the reference tables) are in Spanish, the language of
the eCRF; the REDCap form and variable names are those of the eCRF (S1 Table). The main ones are: paciente (patient),
sintomas (symptoms), signos (vital signs), comorbilidad (comorbidity), factores_riesgo (risk factors),
infecciones_previas (previous infections), colonizaciones_previas (previous colonisations), tratamiento_previo
(previous antibiotic treatment), tratamiento_empirico (empirical treatment), hemocultivo (blood culture),
otros_cultivos (other cultures), relaciones_episodio and fechas_episodio (episode relationships and dates),
periodos_observacion (observation periods), carga_completa (full load), comprueba_origen (check the source), vaciar
(empty), huella (fingerprint), roseta (mapping table), centros (sites), origen (source), destino (target), semantica
(semantics), salida (output), muestra (specimen), reino (kingdom), regla (rule), guardar (save), comparar (compare),
sin (without) and confirmar (confirm).

## Requirements

- R 4.5 with the packages data.table, DBI, RPostgres, yaml and openssl; for `86-dqd.R`, DataQualityDashboard 2.8.4
  and DatabaseConnector (which needs Java and the PostgreSQL JDBC driver).
- A PostgreSQL database with an empty OMOP CDM v5.4 schema created with the official DDL
  (https://github.com/OHDSI/CommonDataModel) and the OHDSI standardized vocabularies loaded in the same schema,
  downloaded from Athena (https://athena.ohdsi.org). The instance of the article used the vocabulary release
  v5.0 27-AUG-25. `86-dqd.R` writes its results in a
  `results` schema.
- The REDCap export of the MePRAM-Cohort eCRF (records, flat, raw values), or access to its REDCap API. Neither is
  included: the patient data are not publicly available (see the Data Availability Statement of the article).

`config/etl.yml` gives the path of the export, the target database and schema, and the metadata written to
CDM_SOURCE. Relative paths are resolved from the folder that contains `config/`.

## Full load

With the credentials in the environment:

```
Rscript scripts/99-carga_completa.R --confirmar
```

Script 01 is the base of the others and requires an empty target. Scripts 13, 14 and 20 run after all the forms.

To check that a change in the code or in the mapping tables does not alter the load, save the fingerprint before
(`Rscript scripts/91-huella.R --guardar <file.rds>`), reload and compare (`--comparar <file.rds>`). If a change should
only touch some columns, leave them out of the fingerprint with `--sin` when saving and when comparing. The
fingerprint holds the content of the rows: keep it private and delete it after use. The comparison writes aggregated
results only.

## Data quality

`Rscript scripts/86-dqd.R` runs the OHDSI DataQualityDashboard 2.8.4 on the target. The results of the instance of the
article are S1 Quality check.

## Link checks

`consultas_enlaces/` holds queries that follow the three ways OMOP CDM v5.4 has to relate events (event fields,
FACT_RELATIONSHIP and EPISODE_EVENT) and four checks of their integrity, c1 to c4. The checks return aggregated counts
only. Their conventions and their results on the instance of the article are in `consultas_enlaces/README.md`.
