-- Task 5: Enforce integrity through database constraints wherever supported. Use application
-- checks,triggers, or post-import validation for rules that cannot be expressed directly using
-- ordinary constraints.

-- What needs to be enforced:
-- • primary keys are unique and non-null.
-- • Foreign keys reference existing records.
-- • Every admission belongs to an existing patient.
-- • Every diagnosis references an existing admission and ICD-9 dictionary entry.
-- • Where both patient and admission identifiers are stored, they identify the same patient.
-- • Discharge times occur after admission times.
-- • Unit exit times occur after unit entry times.
-- • Examinations and procedures occur within the relevant admission period.
-- • Every completed admission has at least one primary ICD-9-coded diagnosis.
-- • Discharge information agrees with admission status.
-- • Required values and categorical domains satisfy documented rules
-- Note : A patient may have multiple admissions and multiple diagnoses. Your integration process
-- must preserve these relationships.

--    1.​ primary keys are unique and non-null.
--        This is enforced by the PRIMARY KEY that’s declared on the tables in the schema.
--        (since the key is unique and non null).
--    2.​ foreign keys reference existing records.
--        This is enforced by the references in the schema. The only foreign key missing is the
--        fk_diagnoses_icd9 (will be added in statement 4).
--    3.​ every admission belongs to an existing patient.
--        This is enforced in the schema by
--        Unified_Admissions.global_patient_id BIGINT NOT NULL
--                REFERENCES "Unified_Patients"(global_patient_id)

--        Not null makes it so that every admission has a patient and the references makes it so
--        the patient exists. A patient can also have multiple different admissions.

--    4.​ every diagnosis references an existing admission and ICD-9 dictionary entry.
--        The admission part is already enforced in the schema by
--        Unified_Diagnoses.global_admission_id BIGINT NOT NULL
--               REFERENCES "Unified_Admissions"(global_admission_id)

--      Since there’s no UNIQUE, an admission can have multiple diagnoses. As for the ICD-9
--      part (as well as the previous missing foreign key from statement 2), we can enforce it
--      using:
ALTER TABLE "Unified_Diagnoses"
     ADD CONSTRAINT fk_diagnoses_icd9
     FOREIGN KEY (icd9_code) REFERENCES "Unified_ICD9_Dict"(icd9_code);
--    5.​ where both patient and admission identifiers are stored, they identify the same patient.
--        The tables storing both are Unified_diagnoses, Unified_Diagnostic_Orders,
--        Unified_Surgical_Procedures. The patient_id can either hold the global patient_id or the
--        source patient id (Map_patients.source_id). However, either must resolve to the patient
--        of the referenced admissions. Since we cannot do that with foreign keys, we need to use
--        triggers to enforce.

--        We can start with a helper function:
CREATE OR REPLACE FUNCTION fn_patient_matches_admission(p_admission_id BIGINT,
p_patient_id TEXT)
RETURNS BOOLEAN LANGUAGE sql STABLE AS $$
       SELECT p_patient_id IS NULL
              OR EXISTS (
                     SELECT 1
                     FROM "Unified_Admissions" a
                     LEFT JOIN "Map_Patients" m ON m.global_patient_id =
                     a.global_patient_id
                     WHERE a.global_admission_id = p_admission_id
                             AND (p_patient_id = a.global_patient_id::TEXT OR p_patient_id =
                     m.source_id)
);
$$;

-- This functions is returns true when the patient id is null or when it belongs to the admissions
-- patient.

-- Now, we can make a function to check for the insert/update of a diagnosis or order of
-- procedure:
CREATE OR REPLACE FUNCTION trg_check_patient_matches_admission()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
      IF NOT fn_patient_matches_admission(NEW.global_admission_id, NEW.patient_id)
      THEN
             RAISE EXCEPTION '%: patient_id % does not match the patient of admission
      %',
                    TG_TABLE_NAME, NEW.patient_id, NEW.global_admission_id
                    USING ERRCODE = 'integrity_constraint_violation';
      END IF;
      RETURN NULL;
END;
$$;

-- Here are now the constraints trigger for the tables storing both:
CREATE CONSTRAINT TRIGGER ctrg_dx_patient_matches
       AFTER INSERT OR UPDATE OF patient_id, global_admission_id ON
       "Unified_Diagnoses"
       DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
       EXECUTE FUNCTION trg_check_patient_matches_admission();

CREATE CONSTRAINT TRIGGER ctrg_order_patient_matches
     AFTER INSERT OR UPDATE OF patient_id, global_admission_id ON
     "Unified_Diagnostic_Orders"
     DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
     EXECUTE FUNCTION trg_check_patient_matches_admission();

CREATE CONSTRAINT TRIGGER ctrg_proc_patient_matches
     AFTER INSERT OR UPDATE OF patient_id, global_admission_id ON
     "Unified_Surgical_Procedures"
     DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
     EXECUTE FUNCTION trg_check_patient_matches_admission();

-- There is now another check we need to do for when we are moving an admission to another
-- patient since it shouldn’t leave rows that name the old patient. So we can make a function to do
-- that:
CREATE OR REPLACE FUNCTION trg_admission_patient_consistent()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
DECLARE
        v_id BIGINT := NEW.global_admission_id;
BEGIN
        IF EXISTS (SELECT 1 FROM "Unified_Diagnoses" WHERE global_admission_id = v_id
        AND NOT
                 fn_patient_matches_admission(v_id, patient_id))
        OR EXISTS (SELECT 1 FROM "Unified_Diagnostic_Orders" WHERE
        global_admission_id = v_id AND NOT
                 fn_patient_matches_admission(v_id, patient_id))
        OR EXISTS (SELECT 1 FROM "Unified_Surgical_Procedures" WHERE
        global_admission_id = v_id AND NOT
                 fn_patient_matches_admission(v_id, patient_id)) THEN
                 RAISE EXCEPTION 'Admission %: child rows store a patient_id of a different
        patient', v_id
                        USING ERRCODE = 'integrity_constraint_violation';
        END IF;
        RETURN NULL;
END;
$$;

-- We can now create a trigger based on this function:
CREATE CONSTRAINT TRIGGER ctrg_admission_patient_consistent
     AFTER UPDATE OF global_patient_id ON "Unified_Admissions"
     DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
     EXECUTE FUNCTION trg_admission_patient_consistent();




--    6.​ discharge times occur after admission times.
--        In the schema, the constraints is made so that equal times are allowed instead of the
--        ‘after’. So we can modify that:

ALTER TABLE "Unified_Admissions" DROP CONSTRAINT chk_admission_dates;

--      We can now add a new constraint:
ALTER TABLE "Unified_Admissions"
     ADD CONSTRAINT chk_admission_dates
     CHECK (discharge_date_time IS NULL OR discharge_date_time >
     admission_date_time);

--        This check pretty much replaces >= with >.

--    7.​ unit exit times occur after unit entry times.
--        Same thing as 6 pretty much:
ALTER TABLE "Unified_ICU_Stays" DROP CONSTRAINT chk_icu_dates;

ALTER TABLE "Unified_ICU_Stays"
     ADD CONSTRAINT chk_icu_dates
     CHECK (exit_date_time IS NULL OR exit_date_time > entry_date_time);

--    8.​ examinations and procedures occur within the relevant admission period.
--        Since this rule spans 2 tables, we need to use triggers to enforce it.

--       Since we want the examinations and procedures to occur within the admission period,
--       we can make a helper function to raise an error when its not within the admission period:
CREATE OR REPLACE FUNCTION fn_assert_within_admission(p_admission_id BIGINT, p_ts
TIMESTAMPTZ, p_what TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE
      v_start TIMESTAMPTZ;
      v_end TIMESTAMPTZ;
BEGIN
      IF p_ts IS NULL THEN
               RETURN;
       END IF;
       SELECT admission_date_time, discharge_date_time INTO v_start, v_end
       FROM "Unified_Admissions" WHERE global_admission_id = p_admission_id;
       IF p_ts < v_start OR p_ts > COALESCE(v_end, 'infinity'::TIMESTAMPTZ) THEN
               RAISE EXCEPTION '% (%) is outside admission % period [%, %]',
                      p_what, p_ts, p_admission_id, v_start, COALESCE(v_end::TEXT, 'open')
                      USING ERRCODE = 'check_violation';
       END IF;
END;
$$;

-- For the surgical procedures:
CREATE OR REPLACE FUNCTION trg_procedure_within_admission()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
       PERFORM fn_assert_within_admission(NEW.global_admission_id,
NEW.procedure_date_time,
               format('Surgical procedure %s', NEW.global_procedure_id));
       RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER ctrg_proc_within_admission
        AFTER INSERT OR UPDATE OF procedure_date_time, global_admission_id ON
"Unified_Surgical_Procedures"
        DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
        EXECUTE FUNCTION trg_procedure_within_admission();

-- Diagnostic orders:
CREATE OR REPLACE FUNCTION trg_order_within_admission()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
      PERFORM fn_assert_within_admission(NEW.global_admission_id,
      NEW.request_date_time,
              format('Diagnostic order %s', NEW.global_order_id));
      IF EXISTS (SELECT 1 FROM "Unified_Radiology_Examinations" r
                      WHERE r.global_order_id = NEW.global_order_id
                      AND r.examination_date_time < NEW.request_date_time) THEN
              RAISE EXCEPTION 'Diagnostic order %: request time % is after one of its
      examinations',
                      NEW.global_order_id, NEW.request_date_time USING ERRCODE =
              'check_violation';
      END IF;
       RETURN NULL;
END;
$$;
CREATE CONSTRAINT TRIGGER ctrg_order_within_admission
        AFTER INSERT OR UPDATE OF request_date_time, global_admission_id ON
"Unified_Diagnostic_Orders"
        DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
        EXECUTE FUNCTION trg_order_within_admission();

-- Radiology examinations:
CREATE OR REPLACE FUNCTION trg_exam_within_admission()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
DECLARE
    v_admission_id BIGINT;
    v_requested TIMESTAMPTZ;
BEGIN
    SELECT global_admission_id, request_date_time INTO v_admission_id, v_requested
    FROM "Unified_Diagnostic_Orders" WHERE global_order_id = NEW.global_order_id;
        PERFORM fn_assert_within_admission(v_admission_id, NEW.examination_date_time,
            format('Radiology examination %s', NEW.global_examination_id));
    IF NEW.examination_date_time < v_requested THEN
        RAISE EXCEPTION 'Radiology examination % (%) occurs before its order was requested (%)',
            NEW.global_examination_id, NEW.examination_date_time, v_requested
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NULL;
END;
$$;

--trigger
CREATE CONSTRAINT TRIGGER ctrg_exam_within_admission
    AFTER INSERT OR UPDATE OF examination_date_time, global_order_id ON "Unified_Radiology_Examinations"
    DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
    EXECUTE FUNCTION trg_exam_within_admission();

--ICU stays (inside admissions)
CREATE OR REPLACE FUNCTION trg_icu_within_admission()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_assert_within_admission(NEW.global_admission_id, NEW.entry_date_time,
        format('ICU stay %s entry', NEW.global_icu_id));
    PERFORM fn_assert_within_admission(NEW.global_admission_id, NEW.exit_date_time,
        format('ICU stay %s exit', NEW.global_icu_id));
    RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER ctrg_icu_within_admission
    AFTER INSERT OR UPDATE OF entry_date_time, exit_date_time, global_admission_id ON "Unified_ICU_Stays"
    DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
    EXECUTE FUNCTION trg_icu_within_admission();

-- Check on admission side: when changing the admission and discharge time,
--  need to keep existing procedures and order, examinations and ICU stay
-- inside
CREATE OR REPLACE FUNCTION trg_admission_period_consistent()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
DECLARE
    v_id BIGINT := NEW.global_admission_id;
    r    RECORD;
BEGIN
    FOR r IN SELECT global_procedure_id, procedure_date_time FROM "Unified_Surgical_Procedures" WHERE global_admission_id = v_id LOOP
        PERFORM fn_assert_within_admission(v_id, r.procedure_date_time, format('Surgical procedure %s', r.global_procedure_id));
    END LOOP;
    FOR r IN SELECT global_order_id, request_date_time FROM "Unified_Diagnostic_Orders" WHERE global_admission_id = v_id LOOP
        PERFORM fn_assert_within_admission(v_id, r.request_date_time, format('Diagnostic order %s', r.global_order_id));
    END LOOP;
    FOR r IN SELECT e.global_examination_id, e.examination_date_time
             FROM "Unified_Radiology_Examinations" e
             JOIN "Unified_Diagnostic_Orders" o ON o.global_order_id = e.global_order_id
             WHERE o.global_admission_id = v_id LOOP
        PERFORM fn_assert_within_admission(v_id, r.examination_date_time, format('Radiology examination %s', r.global_examination_id));
    END LOOP;
    FOR r IN SELECT global_icu_id, entry_date_time, exit_date_time FROM "Unified_ICU_Stays" WHERE global_admission_id = v_id LOOP
        PERFORM fn_assert_within_admission(v_id, r.entry_date_time, format('ICU stay %s entry', r.global_icu_id));
        PERFORM fn_assert_within_admission(v_id, r.exit_date_time,  format('ICU stay %s exit',  r.global_icu_id));
    END LOOP;
    RETURN NULL;
END;
$$;

--trigger:

CREATE CONSTRAINT TRIGGER ctrg_admission_period_consistent
    AFTER UPDATE OF admission_date_time, discharge_date_time ON "Unified_Admissions"
    DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
    EXECUTE FUNCTION trg_admission_period_consistent();

--    9.​ every completed admission has at least one primary ICD-9-coded diagnosis.
--we need to use trigger for this rule since we need rows in another table to exist. These triggers will be initialy deferred
-- so checked when comit. (we can load a admission and diagnoses in same transaction.)

--Helper function. Will raise an error whenn completed admission doesnt have a primary diagnosis
-- whose code already in the ICD-9 dictionary
CREATE OR REPLACE FUNCTION fn_assert_has_primary_dx(p_admission_id BIGINT)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM "Unified_Admissions" a
               WHERE a.global_admission_id = p_admission_id
                 AND a.discharge_date_time IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM "Unified_Diagnoses" d
                       JOIN "Unified_ICD9_Dict" i ON i.icd9_code = d.icd9_code
                       WHERE d.global_admission_id = p_admission_id
                         AND d.primary_diagnosis) THEN
        RAISE EXCEPTION 'Completed admission % has no primary ICD-9 diagnosis', p_admission_id
            USING ERRCODE = 'integrity_constraint_violation';
    END IF;
END;
$$;

--Admission side: admission inserted or updated as completed:
CREATE OR REPLACE FUNCTION trg_admission_has_primary_dx()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_assert_has_primary_dx(NEW.global_admission_id);
    RETURN NULL;
END;
$$;

--Trigger:
CREATE CONSTRAINT TRIGGER ctrg_admission_has_primary_dx
    AFTER INSERT OR UPDATE OF discharge_date_time ON "Unified_Admissions"
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
    EXECUTE FUNCTION trg_admission_has_primary_dx();

--Updating or deleting the last primary disgnosis.
CREATE OR REPLACE FUNCTION trg_diagnosis_keeps_primary_dx()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_assert_has_primary_dx(OLD.global_admission_id);
    RETURN NULL;
END;
$$;

--trigger:
CREATE CONSTRAINT TRIGGER ctrg_diagnosis_keeps_primary_dx
    AFTER UPDATE OF primary_diagnosis, global_admission_id, icd9_code OR DELETE ON "Unified_Diagnoses"
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
    EXECUTE FUNCTION trg_diagnosis_keeps_primary_dx();

--    10.​discharge information agrees with admission status.
-- --> what this implies:
-- theres at most one discharge record per admission
-- a discharge record requires a discharged admission
-- both store the same discharge date/time
-- discharge status deceased goes with destination mortuary
-- and mortuary goes with deceased.

--Let's start with the at most one discharge record per admission:
ALTER TABLE "Unified_Discharge_Records"
    ADD CONSTRAINT uq_discharge_one_per_admission UNIQUE (global_admission_id);
--Now, we can make a helper function that raises an error when discharge record of an
-- admission disagrees with the admission or the patient
CREATE OR REPLACE FUNCTION fn_assert_discharge_agrees(p_admission_id BIGINT)
RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE
    v_adm_discharge TIMESTAMPTZ;
    r               RECORD;
BEGIN
    SELECT a.discharge_date_time INTO v_adm_discharge
    FROM "Unified_Admissions" a
    WHERE a.global_admission_id = p_admission_id;

    FOR r IN SELECT * FROM "Unified_Discharge_Records" WHERE global_admission_id = p_admission_id LOOP
        IF v_adm_discharge IS NULL THEN
            RAISE EXCEPTION 'Discharge record % exists but admission % has no discharge time',
                r.global_discharge_id, p_admission_id USING ERRCODE = 'check_violation';
        END IF;
        IF r.discharge_date_time <> v_adm_discharge THEN
            RAISE EXCEPTION 'Discharge record % time % differs from admission % discharge time %',
                r.global_discharge_id, r.discharge_date_time, p_admission_id, v_adm_discharge
                USING ERRCODE = 'check_violation';
        END IF;
        IF upper(r.discharge_status) = 'DECEASED' AND upper(COALESCE(r.discharge_destination, '')) <> 'MORTUARY' THEN
            RAISE EXCEPTION 'Discharge record % is DECEASED but destination is %',
                r.global_discharge_id, COALESCE(r.discharge_destination, 'NULL')
                USING ERRCODE = 'check_violation';
        END IF;
        IF upper(COALESCE(r.discharge_destination, '')) = 'MORTUARY' AND upper(r.discharge_status) <> 'DECEASED' THEN
            RAISE EXCEPTION 'Discharge record % destination is MORTUARY but status is %',
                r.global_discharge_id, r.discharge_status
                USING ERRCODE = 'check_violation';
        END IF;
    END LOOP;
END;
$$;
-- On the dischare record side:
CREATE OR REPLACE FUNCTION trg_discharge_record_agrees()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_assert_discharge_agrees(NEW.global_admission_id);
    RETURN NULL;
END;
$$;
-- And then the trigger:
CREATE CONSTRAINT TRIGGER ctrg_discharge_record_agrees
    AFTER INSERT OR UPDATE ON "Unified_Discharge_Records"
    DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
    EXECUTE FUNCTION trg_discharge_record_agrees();

-- As for the admission side ( changing/ clearing the admission discharge time):
CREATE OR REPLACE FUNCTION trg_admission_discharge_agrees()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_assert_discharge_agrees(NEW.global_admission_id);
    RETURN NULL;
END;
$$;

--Trigger:
CREATE CONSTRAINT TRIGGER ctrg_admission_discharge_agrees
    AFTER UPDATE OF discharge_date_time ON "Unified_Admissions"
    DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
    EXECUTE FUNCTION trg_admission_discharge_agrees();

--    11.​required values and categorical domains satisfy documented rules.
--for the comparions, we use the upper() so that differences in uppercase and lowercase are still accepted.
-- blank recognised as missing 

--Required values (not null) --

--Diagnosis flags must be set (also need to decide what is primary)
UPDATE "Unified_Diagnoses" SET primary_diagnosis   = FALSE WHERE primary_diagnosis   IS NULL;
UPDATE "Unified_Diagnoses" SET secondary_diagnosis = FALSE WHERE secondary_diagnosis IS NULL;
ALTER TABLE "Unified_Diagnoses"
    ALTER COLUMN primary_diagnosis   SET DEFAULT FALSE,
    ALTER COLUMN primary_diagnosis   SET NOT NULL,
    ALTER COLUMN secondary_diagnosis SET DEFAULT FALSE,
    ALTER COLUMN secondary_diagnosis SET NOT NULL;

--admission_type is blank on some rows so it stays nullable
ALTER TABLE "Unified_Diagnostic_Orders" ALTER COLUMN request_date_time SET NOT NULL;

--The required text value cant be blank
ALTER TABLE "Source_Systems"              ADD CONSTRAINT chk_src_not_blank        CHECK (btrim(source_system) <> '' AND btrim(continent) <> '');
ALTER TABLE "Unified_ICD9_Dict"           ADD CONSTRAINT chk_icd9_title_not_blank CHECK (btrim(official_diagnosis_title) <> '');
ALTER TABLE "Unified_Physicians"          ADD CONSTRAINT chk_phys_name_not_blank  CHECK (btrim(name) <> '');
ALTER TABLE "Unified_Nurses"              ADD CONSTRAINT chk_nurse_name_not_blank CHECK (btrim(name) <> '');
ALTER TABLE "Unified_Patients"            ADD CONSTRAINT chk_pat_name_not_blank   CHECK (btrim(full_name) <> '');
ALTER TABLE "Unified_Surgical_Procedures" ADD CONSTRAINT chk_proc_name_not_blank  CHECK (btrim(procedure_name) <> '');
ALTER TABLE "Unified_ICU_Stays"           ADD CONSTRAINT chk_unit_not_blank       CHECK (btrim(unit_type) <> '');


--Also a final radiology exam need to have date/time
--status for finished exam is finalized.
ALTER TABLE "Unified_Radiology_Examinations"
    ADD CONSTRAINT chk_rad_finalized_has_time
    CHECK (examination_status IS NULL
           OR btrim(examination_status) = ''
           OR upper(examination_status) <> 'FINALIZED'
           OR examination_date_time IS NOT NULL);


-- Categorical Domains --
-- So the ICD-9 Code format is: 3 digits, V + 2 digits, or E + 3 digits
-- and theres also an optional 2 decimals after.
ALTER TABLE "Unified_ICD9_Dict"
    ADD CONSTRAINT chk_icd9_format
    CHECK (icd9_code ~ '^([0-9]{3}|V[0-9]{2}|E[0-9]{3})(\.?[0-9]{1,2})?$');


--other checks:
ALTER TABLE "Source_Systems"
    ADD CONSTRAINT chk_continent_domain
    CHECK (continent IN ('North America', 'Europe', 'Asia', 'South America'));

--

ALTER TABLE "Unified_Patients"
    ADD CONSTRAINT chk_gender_domain
    CHECK (gender IS NULL OR btrim(gender) = '' OR upper(gender) IN ('MALE', 'FEMALE')),
    ADD CONSTRAINT chk_life_status_domain
    CHECK (life_status IS NULL OR btrim(life_status) = '' OR upper(life_status) IN ('ALIVE'));

--

ALTER TABLE "Unified_Admissions"
    ADD CONSTRAINT chk_admission_type_domain
    CHECK (admission_type IS NULL OR btrim(admission_type) = ''
           OR upper(admission_type) IN ('EMERGENCY', 'URGENT', 'ELECTIVE', 'OBSERVATION'));

--Diagnosis cant be primary and secondary at same time:
ALTER TABLE "Unified_Diagnoses"
    ADD CONSTRAINT chk_dx_primary_xor_secondary
    CHECK (NOT (primary_diagnosis AND secondary_diagnosis));

--more checks:
ALTER TABLE "Unified_ICU_Stays"
    ADD CONSTRAINT chk_unit_type_domain
    CHECK (upper(unit_type) IN ('ICU', 'MICU', 'SICU', 'CCU'));

--

ALTER TABLE "Unified_Triage"
    ADD CONSTRAINT chk_triage_scheme_domain
    CHECK (triage_scheme IS NULL OR btrim(triage_scheme) = ''
           OR upper(triage_scheme) IN ('ESI', 'LOCAL_A')),
    ADD CONSTRAINT chk_triage_level_domain
    CHECK (triage_priority_level IS NULL OR btrim(triage_priority_level) = ''
           OR upper(triage_priority_level) IN
              ('ESI-1', 'ESI-2', 'ESI-3', 'ESI-4', 'ESI-5',
               'URGENT', 'ROUTINE', 'HIGH_PRIORITY_EMERGENCY', 'STAT'));

--
ALTER TABLE "Unified_Diagnostic_Orders"
    ADD CONSTRAINT chk_order_priority_domain
    CHECK (priority IS NULL OR btrim(priority) = ''
           OR upper(priority) IN ('ROUTINE', 'URGENT', 'STAT', 'LEVEL_1', 'LEVEL_2', 'LEVEL_3', 'LEVEL_4')),
    ADD CONSTRAINT chk_order_status_domain
    CHECK (order_status IS NULL OR btrim(order_status) = ''
           OR upper(order_status) IN ('PENDING', 'COMPLETED', 'CANCELLED'));

--

ALTER TABLE "Unified_Radiology_Examinations"
    ADD CONSTRAINT chk_exam_status_domain
    CHECK (examination_status IS NULL OR btrim(examination_status) = ''
           OR upper(examination_status) IN ('PENDING', 'IN_PROGRESS', 'FINALIZED'));

--
ALTER TABLE "Unified_Discharge_Records"
    ADD CONSTRAINT chk_discharge_status_domain
    CHECK (upper(discharge_status) IN ('DISCHARGED', 'DECEASED'));

--Now for the numeric values (range)
--Vital signs:
ALTER TABLE "Unified_Triage"
    ADD CONSTRAINT chk_heart_rate      CHECK (heart_rate        IS NULL OR heart_rate        BETWEEN 0 AND 300),
    ADD CONSTRAINT chk_resp_rate       CHECK (respiratory_rate  IS NULL OR respiratory_rate  BETWEEN 0 AND 100),
    ADD CONSTRAINT chk_temp_celsius    CHECK (body_temperature  IS NULL OR body_temperature  BETWEEN 25 AND 45),
    ADD CONSTRAINT chk_temp_fahrenheit CHECK (temp_fahrenheit   IS NULL OR temp_fahrenheit   BETWEEN 77 AND 113),
    ADD CONSTRAINT chk_spo2            CHECK (oxygen_saturation IS NULL OR oxygen_saturation BETWEEN 0 AND 100),
    ADD CONSTRAINT chk_bp_systolic     CHECK (bp_systolic       IS NULL OR bp_systolic       BETWEEN 0 AND 300),
    ADD CONSTRAINT chk_bp_diastolic    CHECK (bp_diastolic      IS NULL OR bp_diastolic      BETWEEN 0 AND 200),
    ADD CONSTRAINT chk_bp_order        CHECK (bp_systolic IS NULL OR bp_diastolic IS NULL OR bp_systolic > bp_diastolic),
    ADD CONSTRAINT chk_pain_level      CHECK (pain_level        IS NULL OR pain_level        BETWEEN 0 AND 10),
    -- Celsius and Fahrenheit need to describe the same temperature (0.5 F of tolerance)
    ADD CONSTRAINT chk_temp_consistent
    CHECK (body_temperature IS NULL OR temp_fahrenheit IS NULL
           OR abs(body_temperature * 9 / 5 + 32 - temp_fahrenheit) <= 0.5);

-- Date of birth:

-- Lower bound for death of birth (since someone born before isnt really plausible)
ALTER TABLE "Unified_Patients"
    ADD CONSTRAINT chk_dob_lower_bound
    CHECK (dob IS NULL OR dob >= DATE '1900-01-01');

--For the upper bound, cannot be in the future and an admission cannot be before birth
-- we use triggers for that (and current date)
CREATE OR REPLACE FUNCTION trg_patient_dob_rules()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.dob > CURRENT_DATE THEN
        RAISE EXCEPTION 'Patient %: date of birth % is in the future', NEW.global_patient_id, NEW.dob
            USING ERRCODE = 'check_violation';
    END IF;
    IF EXISTS (SELECT 1 FROM "Unified_Admissions" a
               WHERE a.global_patient_id = NEW.global_patient_id
                 AND a.admission_date_time::DATE < NEW.dob) THEN
        RAISE EXCEPTION 'Patient %: has an admission before date of birth %', NEW.global_patient_id, NEW.dob
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NULL;
END;
$$;

--trigger:
CREATE CONSTRAINT TRIGGER ctrg_patient_dob_rules
    AFTER INSERT OR UPDATE OF dob ON "Unified_Patients"
    DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
    EXECUTE FUNCTION trg_patient_dob_rules();
--Admission side (so no admission before birth:)

CREATE OR REPLACE FUNCTION trg_admission_after_dob()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
DECLARE
    v_dob DATE;
BEGIN
    SELECT dob INTO v_dob FROM "Unified_Patients" WHERE global_patient_id = NEW.global_patient_id;
    IF NEW.admission_date_time::DATE < v_dob THEN
        RAISE EXCEPTION 'Admission % starts before the patient''s date of birth %', NEW.global_admission_id, v_dob
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NULL;
END;
$$;
-- And now the trigger:
CREATE CONSTRAINT TRIGGER ctrg_admission_after_dob
    AFTER INSERT OR UPDATE OF admission_date_time, global_patient_id ON "Unified_Admissions"
    DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW
    EXECUTE FUNCTION trg_admission_after_dob();


