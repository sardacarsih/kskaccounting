-- Purpose: A report mapping row owned by one IDDATA overrides the shared row (IDDATA NULL) for the same
--          section and account, so a change for one company no longer affects the others.
--          Also records every mapping change in ACCT_REPORT_MAP_AUDIT.
-- Date: 2026-12-28
-- Safe to re-run.

SET SERVEROUTPUT ON;
SET DEFINE OFF;

DECLARE
    v_count NUMBER;
BEGIN
    SELECT COUNT(*) INTO v_count FROM USER_TABLES WHERE TABLE_NAME = 'ACCT_REPORT_MAP_AUDIT';

    IF v_count = 0 THEN
        EXECUTE IMMEDIATE q'[
            CREATE TABLE ACCT_REPORT_MAP_AUDIT (
                AUDIT_ID           NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
                ACTION_TYPE        VARCHAR2(10) NOT NULL,
                ACTION_DATE        TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
                ACTION_BY          VARCHAR2(128),
                OS_USER            VARCHAR2(128),
                CLIENT_HOST        VARCHAR2(128),
                SECTION_ACCOUNT_ID NUMBER NOT NULL,
                SECTION_ID         NUMBER,
                JENIS_AKUNTING     VARCHAR2(20),
                IDDATA             VARCHAR2(20),
                KODEACC_ROOT       VARCHAR2(30),
                MATCH_MODE         VARCHAR2(20),
                GRP_CODE           VARCHAR2(20),
                OLD_IS_ACTIVE      CHAR(1),
                NEW_IS_ACTIVE      CHAR(1),
                OLD_DISPLAY_ORDER  NUMBER(6),
                NEW_DISPLAY_ORDER  NUMBER(6)
            )]';
    END IF;
END;
/

CREATE OR REPLACE TRIGGER TRG_ACCT_REPORT_MAP_AUDIT
AFTER INSERT OR UPDATE OR DELETE ON ACCT_REPORT_SECTION_ACCOUNT
FOR EACH ROW
BEGIN
    INSERT INTO ACCT_REPORT_MAP_AUDIT (
        ACTION_TYPE, ACTION_BY, OS_USER, CLIENT_HOST,
        SECTION_ACCOUNT_ID, SECTION_ID, JENIS_AKUNTING, IDDATA, KODEACC_ROOT, MATCH_MODE, GRP_CODE,
        OLD_IS_ACTIVE, NEW_IS_ACTIVE, OLD_DISPLAY_ORDER, NEW_DISPLAY_ORDER)
    VALUES (
        CASE WHEN INSERTING THEN 'INSERT' WHEN UPDATING THEN 'UPDATE' ELSE 'DELETE' END,
        SUBSTR(SYS_CONTEXT('USERENV', 'CLIENT_IDENTIFIER'), 1, 128),
        SUBSTR(SYS_CONTEXT('USERENV', 'OS_USER'), 1, 128),
        SUBSTR(SYS_CONTEXT('USERENV', 'HOST'), 1, 128),
        NVL(:NEW.SECTION_ACCOUNT_ID, :OLD.SECTION_ACCOUNT_ID),
        NVL(:NEW.SECTION_ID, :OLD.SECTION_ID),
        NVL(:NEW.JENIS_AKUNTING, :OLD.JENIS_AKUNTING),
        NVL(:NEW.IDDATA, :OLD.IDDATA),
        NVL(:NEW.KODEACC_ROOT, :OLD.KODEACC_ROOT),
        NVL(:NEW.MATCH_MODE, :OLD.MATCH_MODE),
        NVL(:NEW.GRP_CODE, :OLD.GRP_CODE),
        :OLD.IS_ACTIVE, :NEW.IS_ACTIVE, :OLD.DISPLAY_ORDER, :NEW.DISPLAY_ORDER);
END;
/

-- Until now an inactive own row had no effect while the shared row was active. Under the new rule it would
-- hide the account, so remove those rows first (the trigger records them). Only before the rule is installed:
-- afterwards such a row is a deliberate per-company deactivation.
DECLARE
    v_patched NUMBER;
BEGIN
    SELECT COUNT(*)
      INTO v_patched
      FROM USER_SOURCE
     WHERE NAME IN ('ACCT_REPORT_ENGINE_V1', 'ACCT_LAPORAN_V2', 'ACCT_JURNAL_CLOSING_V2', 'ACCT_REPORT_DRILLDOWN_V1')
       AND TYPE = 'PACKAGE BODY'
       AND TEXT LIKE '%IDDATA_OVERRIDE%';

    IF v_patched = 0 THEN
        DELETE FROM ACCT_REPORT_SECTION_ACCOUNT own
         WHERE own.IDDATA IS NOT NULL
           AND own.IS_ACTIVE = 'N'
           AND EXISTS (
               SELECT 1
                 FROM ACCT_REPORT_SECTION_ACCOUNT shared
                WHERE shared.IDDATA IS NULL
                  AND shared.IS_ACTIVE = 'Y'
                  AND shared.SECTION_ID = own.SECTION_ID
                  AND shared.KODEACC_ROOT = own.KODEACC_ROOT
                  AND NVL(shared.MATCH_MODE, 'TREE') = NVL(own.MATCH_MODE, 'TREE')
                  AND NVL(shared.GRP_CODE, '-') = NVL(own.GRP_CODE, '-')
                  AND DECODE(shared.JENIS_AKUNTING, 'PKS', 1, 0) = DECODE(own.JENIS_AKUNTING, 'PKS', 1, 0));
        DBMS_OUTPUT.PUT_LINE('INACTIVE OWN ROWS REMOVED: ' || SQL%ROWCOUNT);
        COMMIT;
    END IF;
END;
/

DECLARE
    c_old CONSTANT VARCHAR2(4000) := '(account.IDDATA IS NULL OR account.IDDATA = p_IDDATA)';
    c_new CONSTANT VARCHAR2(4000) := REPLACE(q'~(account.IDDATA = p_IDDATA OR (account.IDDATA IS NULL AND NOT EXISTS (
                    SELECT 1 /* IDDATA_OVERRIDE */
                      FROM ACCT_REPORT_SECTION_ACCOUNT own
                     WHERE own.IDDATA = p_IDDATA
                       AND own.SECTION_ID = account.SECTION_ID
                       AND own.KODEACC_ROOT = account.KODEACC_ROOT
                       AND NVL(own.MATCH_MODE, 'TREE') = NVL(account.MATCH_MODE, 'TREE')
                       AND NVL(own.GRP_CODE, '-') = NVL(account.GRP_CODE, '-')
                       AND DECODE(own.JENIS_AKUNTING, 'PKS', 1, 0) = DECODE(account.JENIS_AKUNTING, 'PKS', 1, 0))))~', CHR(13));

    PROCEDURE patch_body(p_name IN VARCHAR2) IS
        v_old CLOB := 'CREATE OR REPLACE ';
        v_new CLOB;
    BEGIN
        FOR line IN (SELECT TEXT FROM USER_SOURCE WHERE NAME = p_name AND TYPE = 'PACKAGE BODY' ORDER BY LINE) LOOP
            v_old := v_old || line.TEXT;
        END LOOP;

        IF INSTR(v_old, 'IDDATA_OVERRIDE') > 0 THEN
            DBMS_OUTPUT.PUT_LINE('SKIP: ' || p_name);
            RETURN;
        END IF;

        v_new := REPLACE(v_old, c_old, c_new);
        IF v_new = v_old THEN
            RAISE_APPLICATION_ERROR(-20970, 'Filter IDDATA tidak ditemukan pada ' || p_name);
        END IF;

        BEGIN
            EXECUTE IMMEDIATE v_new;
        EXCEPTION
            WHEN OTHERS THEN
                -- Put the working body back before failing.
                EXECUTE IMMEDIATE v_old;
                RAISE;
        END;
        DBMS_OUTPUT.PUT_LINE('PATCHED: ' || p_name);
    END;
BEGIN
    patch_body('ACCT_REPORT_ENGINE_V1');
    patch_body('ACCT_LAPORAN_V2');
    patch_body('ACCT_JURNAL_CLOSING_V2');
    patch_body('ACCT_REPORT_DRILLDOWN_V1');
END;
/
