
-- Helper functions for validations:
-- 1.  Null and duplicate primary-key values in every table
-- if no primary key, return -1 

CREATE OR REPLACE FUNCTION fn_check_primary_keys()
RETURNS TABLE (table_name TEXT, pk_columns TEXT, null_keys BIGINT, duplicate_keys BIGINT)
LANGUAGE plpgsql AS $$
DECLARE
    t RECORD;
BEGIN
    FOR t IN
        SELECT c.relname::TEXT AS tbl
        FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public' AND c.relkind = 'r'
          AND NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = c.oid AND k.contype = 'p')
    LOOP
        table_name := t.tbl; pk_columns := '(none)'; null_keys := -1; duplicate_keys := -1;
        RETURN NEXT;
    END LOOP;

    FOR t IN
        SELECT c.relname::TEXT AS tbl,
               string_agg(quote_ident(a.attname), ', ' ORDER BY k.ord) AS cols,
               string_agg(quote_ident(a.attname) || ' IS NULL', ' OR ' ORDER BY k.ord) AS null_pred
        FROM pg_constraint con
        JOIN pg_class c ON c.oid = con.conrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        CROSS JOIN LATERAL unnest(con.conkey) WITH ORDINALITY AS k(attnum, ord)
        JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum = k.attnum
        WHERE con.contype = 'p' AND n.nspname = 'public'
        GROUP BY c.relname
    LOOP
        table_name := t.tbl;
        pk_columns := t.cols;
        EXECUTE format('SELECT count(*) FROM %I WHERE %s', t.tbl, t.null_pred) INTO null_keys;
        EXECUTE format('SELECT count(*) - count(DISTINCT (%s)) FROM %I', t.cols, t.tbl) INTO duplicate_keys;
        RETURN NEXT;
    END LOOP;
END;
$$;
--Helper function for validation:
--Orphan rows for all foreign key (fk)

CREATE OR REPLACE FUNCTION fn_check_foreign_keys()
RETURNS TABLE (constraint_name TEXT, child_table TEXT, parent_table TEXT, orphan_rows BIGINT)
LANGUAGE plpgsql AS $$
DECLARE
    f RECORD;
BEGIN
    FOR f IN
        SELECT con.conname::TEXT AS cname,
               ch.relname::TEXT  AS child,
               pa.relname::TEXT  AS parent,
               string_agg(format('c.%I IS NOT NULL', ca.attname), ' AND ' ORDER BY k.ord) AS not_null_pred,
               string_agg(format('p.%I = c.%I', pa_att.attname, ca.attname), ' AND ' ORDER BY k.ord) AS join_pred
        FROM pg_constraint con
        JOIN pg_class ch ON ch.oid = con.conrelid
        JOIN pg_class pa ON pa.oid = con.confrelid
        JOIN pg_namespace n ON n.oid = ch.relnamespace
        CROSS JOIN LATERAL unnest(con.conkey, con.confkey) WITH ORDINALITY AS k(child_att, parent_att, ord)
        JOIN pg_attribute ca     ON ca.attrelid = ch.oid     AND ca.attnum = k.child_att
        JOIN pg_attribute pa_att ON pa_att.attrelid = pa.oid AND pa_att.attnum = k.parent_att
        WHERE con.contype = 'f' AND n.nspname = 'public'
        GROUP BY con.conname, ch.relname, pa.relname
    LOOP
        constraint_name := f.cname;
        child_table     := f.child;
        parent_table    := f.parent;
        EXECUTE format('SELECT count(*) FROM %I c WHERE %s AND NOT EXISTS (SELECT 1 FROM %I p WHERE %s)',
                       f.child, f.not_null_pred, f.parent, f.join_pred)
            INTO orphan_rows;
        RETURN NEXT;
    END LOOP;
END;
$$;


--- Validation ---- :

CREATE OR REPLACE VIEW v_integrity_report AS

-- R1 represents rule 1 ex. fk is foreign key and pk is primary key.ABORT
--1:
SELECT 'R1' AS rule_id, 'PK unique and non-null' AS rule, table_name AS checked_table,
       CASE WHEN null_keys < 0 THEN 1 ELSE null_keys + duplicate_keys END AS violations
FROM fn_check_primary_keys()

--2:
UNION ALL
SELECT 'R2', 'FK ' || constraint_name || ' references existing ' || parent_table, child_table, orphan_rows
FROM fn_check_foreign_keys()
--3:
UNION ALL
SELECT 'R3', 'Admission belongs to an existing patient', 'Unified_Admissions', count(*)
FROM "Unified_Admissions" a
WHERE a.global_patient_id IS NULL
   OR NOT EXISTS (SELECT 1 FROM "Unified_Patients" p WHERE p.global_patient_id = a.global_patient_id)


--4:
UNION ALL
SELECT 'R4', 'Diagnosis references an existing admission', 'Unified_Diagnoses', count(*)
FROM "Unified_Diagnoses" d
WHERE NOT EXISTS (SELECT 1 FROM "Unified_Admissions" a WHERE a.global_admission_id = d.global_admission_id)
UNION ALL
SELECT 'R4', 'Diagnosis references an existing ICD-9 entry', 'Unified_Diagnoses', count(*)
FROM "Unified_Diagnoses" d
WHERE NOT EXISTS (SELECT 1 FROM "Unified_ICD9_Dict" i WHERE i.icd9_code = d.icd9_code)

--5:
UNION ALL
SELECT 'R5', 'patient_id matches admission patient', 'Unified_Diagnoses', count(*)
FROM "Unified_Diagnoses" WHERE NOT fn_patient_matches_admission(global_admission_id, patient_id)
UNION ALL
SELECT 'R5', 'patient_id matches admission patient', 'Unified_Diagnostic_Orders', count(*)
FROM "Unified_Diagnostic_Orders" WHERE NOT fn_patient_matches_admission(global_admission_id, patient_id)
UNION ALL
SELECT 'R5', 'patient_id matches admission patient', 'Unified_Surgical_Procedures', count(*)
FROM "Unified_Surgical_Procedures" WHERE NOT fn_patient_matches_admission(global_admission_id, patient_id)

--6:
UNION ALL
SELECT 'R6', 'Discharge after admission', 'Unified_Admissions', count(*)
FROM "Unified_Admissions"
WHERE discharge_date_time IS NOT NULL AND discharge_date_time <= admission_date_time
UNION ALL
SELECT 'R6', 'Discharge after admission', 'Unified_Discharge_Records', count(*)
FROM "Unified_Discharge_Records" r JOIN "Unified_Admissions" a USING (global_admission_id)
WHERE r.discharge_date_time <= a.admission_date_time

--7:
UNION ALL
SELECT 'R7', 'Unit exit after unit entry', 'Unified_ICU_Stays', count(*)
FROM "Unified_ICU_Stays"
WHERE exit_date_time IS NOT NULL AND exit_date_time <= entry_date_time

--8:

UNION ALL
SELECT 'R8', 'Within admission period', 'Unified_Surgical_Procedures', count(*)
FROM "Unified_Surgical_Procedures" x JOIN "Unified_Admissions" a USING (global_admission_id)
WHERE x.procedure_date_time < a.admission_date_time
   OR x.procedure_date_time > COALESCE(a.discharge_date_time, 'infinity')
UNION ALL
SELECT 'R8', 'Within admission period', 'Unified_Diagnostic_Orders', count(*)
FROM "Unified_Diagnostic_Orders" x JOIN "Unified_Admissions" a USING (global_admission_id)
WHERE x.request_date_time < a.admission_date_time
   OR x.request_date_time > COALESCE(a.discharge_date_time, 'infinity')
UNION ALL
SELECT 'R8', 'Within admission period', 'Unified_Radiology_Examinations', count(*)
FROM "Unified_Radiology_Examinations" x
JOIN "Unified_Diagnostic_Orders" o USING (global_order_id)
JOIN "Unified_Admissions" a ON a.global_admission_id = o.global_admission_id
WHERE x.examination_date_time < a.admission_date_time
   OR x.examination_date_time > COALESCE(a.discharge_date_time, 'infinity')
UNION ALL
SELECT 'R8', 'Examination not before its order', 'Unified_Radiology_Examinations', count(*)
FROM "Unified_Radiology_Examinations" x JOIN "Unified_Diagnostic_Orders" o USING (global_order_id)
WHERE x.examination_date_time < o.request_date_time
UNION ALL
SELECT 'R8', 'Within admission period', 'Unified_ICU_Stays', count(*)
FROM "Unified_ICU_Stays" x JOIN "Unified_Admissions" a USING (global_admission_id)
WHERE x.entry_date_time < a.admission_date_time
   OR x.entry_date_time > COALESCE(a.discharge_date_time, 'infinity')
   OR x.exit_date_time  > COALESCE(a.discharge_date_time, 'infinity')



--9:
UNION ALL
SELECT 'R9', 'Completed admission has a primary ICD-9 diagnosis', 'Unified_Admissions', count(*)
FROM "Unified_Admissions" a
WHERE (a.discharge_date_time IS NOT NULL
       OR EXISTS (SELECT 1 FROM "Unified_Discharge_Records" r WHERE r.global_admission_id = a.global_admission_id))
  AND NOT EXISTS (SELECT 1 FROM "Unified_Diagnoses" d
                  JOIN "Unified_ICD9_Dict" i ON i.icd9_code = d.icd9_code
                  WHERE d.global_admission_id = a.global_admission_id AND d.primary_diagnosis)

--- 10:
UNION ALL
SELECT 'R10', 'At most one discharge record per admission', 'Unified_Discharge_Records', count(*)
FROM (SELECT global_admission_id FROM "Unified_Discharge_Records"
      GROUP BY global_admission_id HAVING count(*) > 1) dup
UNION ALL
SELECT 'R10', 'Discharge record requires discharged admission', 'Unified_Discharge_Records', count(*)
FROM "Unified_Discharge_Records" r JOIN "Unified_Admissions" a USING (global_admission_id)
WHERE a.discharge_date_time IS NULL
UNION ALL
SELECT 'R10', 'Discharge record time equals admission discharge time', 'Unified_Discharge_Records', count(*)
FROM "Unified_Discharge_Records" r JOIN "Unified_Admissions" a USING (global_admission_id)
WHERE r.discharge_date_time <> a.discharge_date_time
UNION ALL
SELECT 'R10', 'DECEASED discharge goes with destination MORTUARY', 'Unified_Discharge_Records', count(*)
FROM "Unified_Discharge_Records"
WHERE (upper(discharge_status) = 'DECEASED' AND upper(COALESCE(discharge_destination, '')) <> 'MORTUARY')
   OR (upper(COALESCE(discharge_destination, '')) = 'MORTUARY' AND upper(discharge_status) <> 'DECEASED')


--11:
UNION ALL
SELECT 'R11', 'Required: request_date_time', 'Unified_Diagnostic_Orders', count(*)
FROM "Unified_Diagnostic_Orders" WHERE request_date_time IS NULL
UNION ALL
SELECT 'R11', 'Required: primary/secondary flags set', 'Unified_Diagnoses', count(*)
FROM "Unified_Diagnoses" WHERE primary_diagnosis IS NULL OR secondary_diagnosis IS NULL
UNION ALL
SELECT 'R11', 'Required: non-blank patient name', 'Unified_Patients', count(*)
FROM "Unified_Patients" WHERE btrim(full_name) = ''
UNION ALL
SELECT 'R11', 'Finalized exam has a date/time', 'Unified_Radiology_Examinations', count(*)
FROM "Unified_Radiology_Examinations"
WHERE upper(examination_status) = 'FINALIZED' AND examination_date_time IS NULL
UNION ALL
SELECT 'R11', 'Domain: ICD-9 code format', 'Unified_ICD9_Dict', count(*)
FROM "Unified_ICD9_Dict" WHERE icd9_code !~ '^([0-9]{3}|V[0-9]{2}|E[0-9]{3})(\.?[0-9]{1,2})?$'
UNION ALL
SELECT 'R11', 'Domain: continent', 'Source_Systems', count(*)
FROM "Source_Systems"
WHERE continent NOT IN ('North America', 'Europe', 'Asia', 'South America')
UNION ALL
SELECT 'R11', 'Domain: gender', 'Unified_Patients', count(*)
FROM "Unified_Patients" WHERE btrim(gender) <> '' AND upper(gender) NOT IN ('MALE', 'FEMALE')
UNION ALL
SELECT 'R11', 'Domain: life_status', 'Unified_Patients', count(*)
FROM "Unified_Patients" WHERE btrim(life_status) <> '' AND upper(life_status) NOT IN ('ALIVE')
UNION ALL
SELECT 'R11', 'Domain: admission_type', 'Unified_Admissions', count(*)
FROM "Unified_Admissions"
WHERE btrim(admission_type) <> '' AND upper(admission_type) NOT IN ('EMERGENCY', 'URGENT', 'ELECTIVE', 'OBSERVATION')
UNION ALL
SELECT 'R11', 'Domain: diagnosis not both primary and secondary', 'Unified_Diagnoses', count(*)
FROM "Unified_Diagnoses" WHERE primary_diagnosis AND secondary_diagnosis
UNION ALL
SELECT 'R11', 'Domain: unit_type', 'Unified_ICU_Stays', count(*)
FROM "Unified_ICU_Stays" WHERE upper(unit_type) NOT IN ('ICU', 'MICU', 'SICU', 'CCU')
UNION ALL
SELECT 'R11', 'Domain: triage scheme and level', 'Unified_Triage', count(*)
FROM "Unified_Triage"
WHERE (btrim(triage_scheme) <> '' AND upper(triage_scheme) NOT IN ('ESI', 'LOCAL_A'))
   OR (btrim(triage_priority_level) <> '' AND upper(triage_priority_level) NOT IN
       ('ESI-1', 'ESI-2', 'ESI-3', 'ESI-4', 'ESI-5', 'URGENT', 'ROUTINE', 'HIGH_PRIORITY_EMERGENCY', 'STAT'))
UNION ALL
SELECT 'R11', 'Domain: order priority and status', 'Unified_Diagnostic_Orders', count(*)
FROM "Unified_Diagnostic_Orders"
WHERE (btrim(priority) <> '' AND upper(priority) NOT IN
       ('ROUTINE', 'URGENT', 'STAT', 'LEVEL_1', 'LEVEL_2', 'LEVEL_3', 'LEVEL_4'))
   OR (btrim(order_status) <> '' AND upper(order_status) NOT IN ('PENDING', 'COMPLETED', 'CANCELLED'))
UNION ALL
SELECT 'R11', 'Domain: examination_status', 'Unified_Radiology_Examinations', count(*)
FROM "Unified_Radiology_Examinations"
WHERE btrim(examination_status) <> ''
  AND upper(examination_status) NOT IN ('PENDING', 'IN_PROGRESS', 'FINALIZED')
UNION ALL
SELECT 'R11', 'Domain: discharge_status', 'Unified_Discharge_Records', count(*)
FROM "Unified_Discharge_Records"
WHERE upper(discharge_status) NOT IN ('DISCHARGED', 'DECEASED')
UNION ALL
SELECT 'R11', 'Range: vital signs', 'Unified_Triage', count(*)
FROM "Unified_Triage"
WHERE heart_rate NOT BETWEEN 0 AND 300
   OR respiratory_rate NOT BETWEEN 0 AND 100
   OR body_temperature NOT BETWEEN 25 AND 45
   OR temp_fahrenheit NOT BETWEEN 77 AND 113
   OR oxygen_saturation NOT BETWEEN 0 AND 100
   OR bp_systolic NOT BETWEEN 0 AND 300
   OR bp_diastolic NOT BETWEEN 0 AND 200
   OR bp_systolic <= bp_diastolic
   OR pain_level NOT BETWEEN 0 AND 10
   OR abs(body_temperature * 9 / 5 + 32 - temp_fahrenheit) > 0.5
UNION ALL
SELECT 'R11', 'Date of birth not in the future', 'Unified_Patients', count(*)
FROM "Unified_Patients" WHERE dob > CURRENT_DATE
UNION ALL
SELECT 'R11', 'Admission not before date of birth', 'Unified_Admissions', count(*)
FROM "Unified_Admissions" a JOIN "Unified_Patients" p USING (global_patient_id)
WHERE a.admission_date_time::DATE < p.dob;








----------- RUNNING the valiadtion report ---------------------- :::


SELECT * FROM v_integrity_report WHERE violations > 0 ORDER BY rule_id, checked_table;
