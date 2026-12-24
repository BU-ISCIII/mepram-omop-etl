# MePRAM event links: queries for the relationships between events in OMOP CDM v5.4

This folder holds SQL queries that follow the links between rows of the MePRAM-Cohort OMOP CDM v5.4 instance
(`db_mepram_omop`), and checks of the integrity of those links. OMOP CDM v5.4 has three ways to relate two
events:

- the event fields of MEASUREMENT and OBSERVATION (`measurement_event_id` with `meas_event_field_concept_id`,
  `observation_event_id` with `obs_event_field_concept_id`);
- FACT_RELATIONSHIP (two facts, their domains and a relationship concept);
- EPISODE and EPISODE_EVENT.

The MePRAM ETL uses the three of them. A microbiology chain goes from the specimen to the culture, the organism, the
multidrug-resistance flag and the resistance phenotypes through event fields; previous infections and colonisations
reach their organism through FACT_RELATIONSHIP; the site of infection reaches the empirical treatment through
FACT_RELATIONSHIP; and the ED episode groups the site, the empirical drugs and the ED microbiology. The OHDSI Data
Quality Dashboard checks fields and values but does not follow these links, so a broken chain can pass it.

## Conventions

Every file holds one PostgreSQL SELECT statement (common table expressions allowed) without a trailing semicolon.
Tables are written `@cdm.<table>`; replace `@cdm` with the schema that holds the clinical and vocabulary tables, for
example with `SqlRender::render(sql, cdm = "cdm")` or a plain text replacement. Dates are subtracted with the
PostgreSQL `date - date` operator; other platforms need `DATEDIFF`.

The queries in `sql/` return one row per link and include `person_id`: they are meant to be run by whoever has access
to the data. The checks in `checks/` return aggregated counts only and can be shared.

## Queries (`sql/`)

| File | Relationship | One row per |
|---|---|---|
| `01_culture_chains.sql` | Specimen, culture, organism and multidrug-resistance flag, with the origin of the chain (ED blood culture, other ED culture, previous infection, previous colonisation) | culture and organism |
| `02_resistance_phenotypes.sql` | Organism and the susceptibility tests that define its resistance phenotypes | organism and phenotype |
| `03_previous_infections.sql` | Previous infection (condition) and its organism, with the days before the index date | infection and organism |
| `04_previous_colonisations.sql` | Previous colonisation (carrier state) and its organism, with the days before the index date | colonisation and organism |
| `05_site_empirical_treatment.sql` | Site of infection and the empirical drug exposures (May be treated by) | site and drug row |
| `06_episode_events.sql` | Episode and each linked event, resolved to its table and concept | episode and event |
| `07_history_items.sql` | History pattern of OBSERVATION: the qualifier (History of event family or a negation) and the event in `value_as_concept_id`, decoded as present or absent | history row |
| `08_antimicrobial_records.sql` | Ingredients of one eCRF antimicrobial record (one DRUG_EXPOSURE per ingredient), grouped and numbered without row ids | drug row |
| `09_previous_treatment_infection_window.sql` | Previous treatment and the previous infections of the same person in a time window. Derived, not recorded: the eCRF does not link them | treatment row and infection |

Queries 01 to 06 follow links written by the ETL. Query 07 decodes a representation convention, and query 08 regroups
rows that the ETL split. Query 09 is the only one that builds a relationship the data do not contain; its window is
an analysis choice and is marked in the file.

## Checks (`checks/`)

| File | What it counts |
|---|---|
| `c1_event_field_links.sql` | For MEASUREMENT and OBSERVATION rows with an event field: links whose target exists or is missing, incomplete links, and links to another person or another day |
| `c2_fact_relationship_links.sql` | For each domain pair and relationship of FACT_RELATIONSHIP: missing facts, links between two persons, and missing reverse rows (the reverse relationship is read from the vocabulary table RELATIONSHIP) |
| `c3_episode_event_links.sql` | For each EPISODE_EVENT field: links whose target exists or is missing, and links to another person |
| `c4_mepram_chain_rules.sql` | MePRAM rules of the microbiology chains by origin: positive cultures with an organism and negative ones without, same day along the chain, phenotypes only for organisms flagged multidrug-resistant, ED chains with visit and episode |

Checks c1 to c3 are generic and run on any OMOP CDM v5.4 instance. Check c4 and the concept_ids quoted in the queries
(for example 37017134 Multidrug-resistant bacteria, 4280828 Carrier of infectious organism, 4001225 Blood specimen)
describe the MePRAM ETL.

## Validation on db_mepram_omop

Run on the instance of the article (3,855 persons), loaded with this ETL. The checks were run as they are; the queries
in `sql/` were run inside aggregated wrappers, so that no patient row left the database. Every link is intact:

- c1: 27,380 event-field links (MEASUREMENT to SPECIMEN 8,500 and to OBSERVATION 5,990; OBSERVATION to MEASUREMENT
  6,464 and to OBSERVATION 6,426); no incomplete link, no missing target, no target of another person or another day.
- c2: 18,104 FACT_RELATIONSHIP rows in six domain-relationship pairs (site to empirical drug 6,362 and back; previous
  infection to organism 2,346 and back; colonisation to organism 344 and back); no missing fact, no link between two
  persons, and every row has its reverse row.
- c3: 32,646 EPISODE_EVENT links in 3,855 episodes; no missing target and none of another person.
- c4: the chains follow the MePRAM rules. ED blood cultures: 4,008 cultures in 3,855 persons with 1,972 organisms (the
  isolates of S4 Table), 788 flagged multidrug-resistant and 1,765 phenotypes. Other ED cultures: 1,802 organisms.
  Previous infections: 2,346 organisms in 1,200 persons; previous colonisations: 344 in 227 persons. No positive
  culture without organism, no negative culture with organism, no row on another day than its specimen, and no
  phenotype of an organism not flagged multidrug-resistant. The multidrug-resistance flag is empty for fewer than 10
  organisms of other ED cultures and 36 of previous infections, where the source answer is empty.
- Queries 01 to 09 ran without errors. Query 03 dates every previous infection within the 365 days before the index
  date and none after it, and query 04 does the same for every colonisation. Query 07 decodes 129,348 history rows
  (114,261 negations and 15,087 assertions, all with the ED visit). Query 09 pairs 1,619 of the 4,351
  previous-treatment rows with at least one previous infection in its window.
