# Phase 2 Final Report: ETL Pipeline, Schema Refinement, and Data Integration

## Executive Summary

This project implements an end-to-end ETL (Extract, Transform, Load) pipeline to consolidate fragmented healthcare data from four heterogeneous hospital source systems (`Source_A`, `Source_B`, `Source_C`, and `Source_D`). Each source presented distinct structural and data quality challenges, including varying file formats (pipe-delimited TXT, CSV, XML, and nested/flattened JSON), inconsistent date and timestamp formats, differing measurement units, and overlapping local primary keys. The final deliverable is a unified, constraint-enforced 26-table relational database in PostgreSQL (`hospital_db`) that preserves full source-system and continent traceability while maintaining strict referential integrity.

---

## Task 1 & Task 2: Extraction, Profiling, Cleaning, and Standardization

### 1. Data Profiling (`run_all.py`)
We developed a modular Python profiling pipeline orchestrated by `run_all.py` alongside source-specific loaders (`ETL_Load_SourceA.py`, `ETL_Load_SourceB.py`, `ETL_Load_SourceC.py`, and `ETL_Load_SourceD.py`) and `profile.py`. For every table across all four sources, the profiler generated Markdown reports in `Profiles/` detailing row counts, column data types, null distributions, distinct counts, and sample values to uncover anomalies before transformation.

### 2. Harmonization, Cleaning, and Quarantine (`Task2.ipynb`)
Using `Task2.ipynb`, all four sources were parsed, harmonized to a unified target schema, validated, and separated into `./Cleaned_Source/` and `./Quarantined_Source/`:
* **Schema & Attribute Alignment:** Source-specific column names (such as `mrn`, `patientId`, `dob`, `icu_unit`, `note_format`, and `diagnosis_code`) were mapped to unified attributes (`patient_id`, `date_birth`, `unit_type`, `type`, and `icd9_code`). Nested JSON objects in Source D (such as patient names, vitals, and radiology findings) and comma-separated diagnosis codes in `SourceD_admissions.json` were flattened and normalized into relational tables.
* **Date & Timestamp Standardization:** Mixed date representations—including European formats in Source B, XML timestamps in Source C, and UNIX epoch timestamps in Source D—were standardized into ISO-8601 format (`YYYY-MM-DD` for dates and UTC `TIMESTAMPTZ` for clinical events).
* **Unit & Categorical Normalization:** Temperatures recorded in Fahrenheit (`temp_fahrenheit`) were converted to Celsius (`body_temperature`), blood pressure strings were parsed into numeric `bp_systolic` and `bp_diastolic` columns, and categorical values such as gender (`M`/`F` -> `MALE`/`FEMALE`) and boolean indicators (`TRUE`/`FALSE`) were standardized.
* **Audit-Preserving Error Quarantine:** Records violating required-field rules, primary-key uniqueness, valid clinical bounds, or parent-child foreign-key dependencies were isolated into `./Quarantined_Source/` with `_reason` and `_missing_required_fields` metadata rather than silently deleted. Every table verified that `Before = Retained + Quarantined`.

### 3. Documented Source & Quarantine Limitations
* **Empty Discharge Tables (`Source_B`, `Source_C`, `Source_D`):** All discharge records in Sources B (1,148 rows), C (1,167 rows), and D (1,136 rows) were quarantined because `discharge_status` is a required attribute in the unified schema (`NOT NULL`) and is absent from those three source datasets. Only Source A (1,020 rows) retained valid discharge records.
* **Empty Clinical Notes (`Source_C`) & Radiology Reports (`Source_A`):** All 1,075 clinical notes in Source C were quarantined due to missing `creation_date` values, and all 260 radiology reports in Source A were quarantined because they lacked a valid `examination_id` or `order_id` foreign-key reference.

---

## Task 3: Data Integration and Schema Refinement (`integrate.py` & `SQL/SQL_Schema.sql`)

### 1. Identifier Management & Collision Resolution
Because local source identifiers (e.g., `patient_id` `1`, `2`, `3`) overlapped across all four hospital systems, concatenating tables directly would have caused primary-key collisions and false patient merges:
* **Global Surrogate Keys:** `integrate.py` generates sequential `BIGINT` surrogate primary keys (`global_patient_id`, `global_admission_id`, `global_triage_id`, `global_diagnosis_id`, `global_icu_id`, `global_note_id`, `global_order_id`, `global_examination_id`, `global_discharge_id`, `global_procedure_id`, `global_physician_id`, and `global_nurse_id`) across all unified tables.
* **Bridge Mapping Tables:** For every entity, a dedicated mapping table (`Map_Patients`, `Map_Admissions`, `Map_Triage`, `Map_Diagnoses`, `Map_ICU_Stays`, `Map_Clinical_Notes`, `Map_Diagnostic_Orders`, `Map_Radiology_Examinations`, `Map_Discharge_Records`, `Map_Surgical_Procedures`, `Map_Physicians`, and `Map_Nurses`) links each `global_*_id` back to its `source_system` and original `source_*_id`.

### 2. Source & Continent Traceability
We introduced a `Source_Systems` lookup table and propagated `source_system` and `continent` into `Map_Patients` (mapping `Source_A` to North America, `Source_B` to Europe, `Source_C` to Asia, and `Source_D` to South America). Every unified record retains its `source_system` column, enabling direct lineage tracing and continent-level analytical aggregation without sacrificing relational normalization.

### 3. Integration Challenges & Solutions
* **Many-to-Many Join Inflation:** During early integration testing, child table row counts (such as `Unified_Triage` and `Unified_Diagnoses`) inflated due to duplicate or differently formatted string/float keys (`"1.0"` vs. `"1"`) in parent lookup frames.
* **Resolution:** We normalized all source identifier columns using regex suffix stripping (`\.0$`) and deduplicated mapping keys on `(source_system, source_admission_id)` prior to joining. This restored exact one-to-many parent-child cardinality across all 4,552 admissions and 3,150 patients.

---

## Task 4: Database Loading (`load_database.py`)

The integrated CSV files in `./Integrated_Data/` are loaded into PostgreSQL (`hospital_db`) via `load_database.py` using `SQLAlchemy` and `psycopg` (version 3):
* **Schema-First & Idempotent Rebuilds:** On each run, `load_database.py` drops existing tables in reverse dependency order (`DROP TABLE IF EXISTS ... CASCADE`), executes `SQL/SQL_Schema.sql` to recreate all **26 constrained tables**, and appends data (`if_exists="append"`) in strict parent-first order (`Source_Systems` and `Unified_ICD9_Dict` -> `Unified_Patients` -> `Unified_Admissions` -> clinical child tables -> `Unified_Radiology_Examinations`).
* **Strict Type Casting & Credential Security:** `load_database.py` explicitly casts surrogate IDs to nullable `Int64` (`BIGINT`), preserves `icd9_code` as `VARCHAR` so trailing zeros (e.g., `250.00`) are retained, parses mixed-format ISO timestamps into UTC `TIMESTAMPTZ`, and reads database credentials from environment variables (`.env`, excluded via `.gitignore`) so no passwords appear in the repository.

---

## Task 5: Data Integrity Enforcement and Validation (`Task5_constraints.sql` & `Task5.sql`)

### 1. Database-Level Constraints
Integrity rules supported directly by PostgreSQL are enforced in `SQL/SQL_Schema.sql` and `SQL/Task5_constraints.sql`:
* **Primary Keys & `NOT NULL`:** Enforced on all surrogate keys, `source_system`, `icd9_code`, and required clinical timestamps.
* **Foreign Keys:** Enforced across all parent-child relationships (`Unified_Admissions` -> `Unified_Patients`, clinical child tables -> `Unified_Admissions`, `Unified_Radiology_Examinations` -> `Unified_Diagnostic_Orders`, `Unified_Diagnoses(icd9_code)` -> `Unified_ICD9_Dict(icd9_code)`, and all `Map_*` tables -> their corresponding `Unified_*` tables and `Source_Systems`).
* **Table-Level `CHECK` Constraints:** Enforced for encounter chronology (`discharge_date_time >= admission_date_time` on `Unified_Admissions` and `exit_date_time >= entry_date_time` on `Unified_ICU_Stays`), valid patient gender domains (`MALE`, `FEMALE`, `OTHER`, `UNKNOWN`), and physiological triage bounds (`heart_rate`, `oxygen_saturation`, and `pain_level`).

### 2. Post-Import Validation Queries (`SQL/Task5.sql`)
Cross-table business rules that cannot be expressed via single-table `CHECK` constraints were verified using five post-import validation queries (where 0 returned rows indicates zero violations):

| Validation Check | Violating Rows | Status & Findings |
| :--- | :---: | :--- |
| **1. ICD-9 Dictionary Reference** | **0** | 100% compliant; all 7,996 diagnoses match `Unified_ICD9_Dict` (`fk_diagnoses_icd9` enforced). |
| **2. Patient-Admission Consistency** | **0** | 100% compliant; child `patient_id` values match their parent admission's patient across all sources. |
| **3. Primary ICD-9 on Completed Admissions** | **585** | **Documented Limitation:** 585 of 4,552 completed admissions lack a `primary_diagnosis = TRUE` record because raw source flags marked all diagnoses secondary or the primary diagnosis row failed Task 2 validation. |
| **4. Event Chronology Window** | **0** | 100% compliant; all surgical procedures and radiology examinations occur within `[admission_date_time, discharge_date_time]`. |
| **5. Discharge Record Agreement** | **0** | 100% compliant; all 1,020 discharge records match their corresponding admission discharge timestamp. |

---

## Task 6: Analytical Querying and Demonstration (`Task6.sql` & `Phase2_Queries.sql`)

### 1. Cross-Source and Continent Demonstration Queries (`SQL/Task6.sql`)
We executed six analytical and verification queries demonstrating unified querying across all four hospital systems and continents:
1. **Patient & Admission Counts by Source and Continent:** Aggregates distinct `global_patient_id` and `global_admission_id` counts grouped by `source_system` and `continent` via `Map_Patients` (confirming 3,150 total patients and 4,552 total admissions).
2. **Admissions by Standardized Admission Type Across Continents:** Groups `Unified_Admissions` by `Source_Systems.continent` and standardized `admission_type` (`EMERGENCY`, `URGENT`, `ELECTIVE`, `OBSERVATION`).
3. **Top Primary ICD-9 Diagnoses by Continent:** Joins `Unified_Diagnoses`, `Source_Systems`, and `Unified_ICD9_Dict` where `primary_diagnosis = TRUE` to rank the most frequent primary conditions per continent.
4. **Average Completed Length of Stay by Continent:** Computes average hospital stay duration in days (`EXTRACT(EPOCH FROM (discharge_date_time - admission_date_time)) / 86400.0`) across completed admissions per continent.
5. **Duplicate Source ID Resolution Evidence:** Queries `Map_Admissions` for overlapping local IDs (`'1'`, `'2'`, `'3'`) across `Source_A`–`Source_D`, proving each maps to a distinct `global_admission_id`.
6. **Orphaned Record & Chronology Verification:** Confirms 0 orphaned admissions and 0 invalid discharge timestamps in the final database.

### 2. Adapting the 20 Phase 1 Queries (`SQL/Phase2_Queries.sql`)
All 20 Phase 1 analytical queries were migrated to the Phase 2 unified schema by:
* Replacing single-source table names with quoted unified tables (`"Unified_Patients"`, `"Unified_Admissions"`, `"Unified_Triage"`, `"Unified_Diagnoses"`, `"Unified_ICU_Stays"`, `"Unified_Clinical_Notes"`, `"Unified_Diagnostic_Orders"`, `"Unified_Radiology_Examinations"`, `"Unified_Discharge_Records"`, and `"Unified_Surgical_Procedures"`).
* Updating joins to use global surrogate keys (`global_patient_id`, `global_admission_id`, `global_order_id`).
* Aligning attribute references to the harmonized schema (`full_name`, `triage_priority_level`, `unit_type`, `icd9_code`, `type`, `note_text`, `examination_type`, and `examination_date_time`).

*(Note on Query 7: Query 7 returns 0 rows because no patient in the integrated dataset entered via `'Emergency Room'` and subsequently transferred to a unit matching `'ICU'` or `'CCU'` during the same admission; distinct value checks confirm both `'Emergency Room'` admissions and ICU stays exist independently in the dataset.)*

---

## Conclusion

The completed Phase 2 pipeline successfully integrates four heterogeneous hospital datasets into a normalized, 26-table PostgreSQL database. By combining automated profiling, audit-logged quarantine filtering, global surrogate key mapping, database-level constraints, and post-import SQL validation, the system resolves cross-source identifier collisions and schema conflicts while preserving complete data lineage for multi-continent healthcare analytics.

*(See attached query output screenshots and SQL scripts in `SQL/` for complete execution results.)*


