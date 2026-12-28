-- Purpose: Give every IDDATA its own report mappings. The shared rows (IDDATA NULL) become a template that is
--          read only by a company without settings of its own, so a change for one company never affects another.
--          ACCT_REPORT_MAP_OWNER lists the companies that own their settings. While it is empty the new filter
--          equals the old one, so the packages can be replaced first and the copy takes effect in one commit.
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

    SELECT COUNT(*) INTO v_count FROM USER_TABLES WHERE TABLE_NAME = 'ACCT_REPORT_MAP_OWNER';

    IF v_count = 0 THEN
        EXECUTE IMMEDIATE q'[
            CREATE TABLE ACCT_REPORT_MAP_OWNER (
                IDDATA      VARCHAR2(20) NOT NULL,
                REPORT_CODE VARCHAR2(30) NOT NULL,
                CREATED_AT  DATE DEFAULT SYSDATE NOT NULL,
                CONSTRAINT PK_ACCT_REPORT_MAP_OWNER PRIMARY KEY (IDDATA, REPORT_CODE)
            )]';
    END IF;
END;
/

CREATE OR REPLACE TRIGGER TRG_ACCT_REPORT_MAP_AUDIT
AFTER INSERT OR UPDATE OR DELETE ON ACCT_REPORT_SECTION_ACCOUNT
FOR EACH ROW
DECLARE
    v_action VARCHAR2(10) := CASE WHEN INSERTING THEN 'INSERT' WHEN UPDATING THEN 'UPDATE' ELSE 'DELETE' END;
BEGIN
    INSERT INTO ACCT_REPORT_MAP_AUDIT (
        ACTION_TYPE, ACTION_BY, OS_USER, CLIENT_HOST,
        SECTION_ACCOUNT_ID, SECTION_ID, JENIS_AKUNTING, IDDATA, KODEACC_ROOT, MATCH_MODE, GRP_CODE,
        OLD_IS_ACTIVE, NEW_IS_ACTIVE, OLD_DISPLAY_ORDER, NEW_DISPLAY_ORDER)
    VALUES (
        v_action,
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

-- Copies the template into the company's own rows. Does nothing when the company already owns its settings.
-- The caller commits.
CREATE OR REPLACE PROCEDURE ACCT_REPORT_MAP_ADOPT(
    p_IDDATA      IN VARCHAR2,
    p_JENIS       IN VARCHAR2,
    p_REPORT_CODE IN VARCHAR2
)
IS
BEGIN
    BEGIN
        INSERT INTO ACCT_REPORT_MAP_OWNER (IDDATA, REPORT_CODE) VALUES (p_IDDATA, p_REPORT_CODE);
    EXCEPTION
        WHEN DUP_VAL_ON_INDEX THEN
            RETURN;
    END;

    -- An own row that is inactive had no effect while the template row was active, so it becomes active.
    MERGE INTO ACCT_REPORT_SECTION_ACCOUNT target
    USING (
        SELECT account.SECTION_ID,
               account.KODEACC_ROOT,
               account.DISPLAY_ORDER,
               account.INCLUDE_CHILDREN,
               NVL(account.MATCH_MODE, 'TREE') MATCH_MODE,
               account.GRP_CODE
          FROM ACCT_REPORT_SECTION_ACCOUNT account
          JOIN ACCT_REPORT_SECTION section
            ON section.SECTION_ID = account.SECTION_ID
         WHERE section.REPORT_CODE = p_REPORT_CODE
           AND account.IDDATA IS NULL
           AND account.IS_ACTIVE = 'Y'
           AND (
                (p_JENIS = 'PKS' AND account.JENIS_AKUNTING = 'PKS')
                OR
                (p_JENIS <> 'PKS' AND account.JENIS_AKUNTING IN ('*', p_JENIS))
                OR
                -- Databases that skipped 20260729_001 have no PKS Neraca template; PKS uses the general one there.
                (p_JENIS = 'PKS' AND p_REPORT_CODE = 'NERACA' AND account.JENIS_AKUNTING = '*' AND NOT EXISTS (
                    SELECT 1
                      FROM ACCT_REPORT_SECTION_ACCOUNT pks
                      JOIN ACCT_REPORT_SECTION pks_section ON pks_section.SECTION_ID = pks.SECTION_ID
                     WHERE pks_section.REPORT_CODE = 'NERACA'
                       AND pks.JENIS_AKUNTING = 'PKS'
                       AND pks.IDDATA IS NULL
                       AND pks.IS_ACTIVE = 'Y'))
           )
    ) source
       ON (target.IDDATA = p_IDDATA
           AND target.JENIS_AKUNTING = p_JENIS
           AND target.SECTION_ID = source.SECTION_ID
           AND target.KODEACC_ROOT = source.KODEACC_ROOT
           AND NVL(target.MATCH_MODE, 'TREE') = source.MATCH_MODE
           AND NVL(target.GRP_CODE, '-') = NVL(source.GRP_CODE, '-'))
     WHEN MATCHED THEN
        UPDATE SET target.IS_ACTIVE = 'Y',
                   target.DISPLAY_ORDER = source.DISPLAY_ORDER
     WHEN NOT MATCHED THEN
        INSERT (SECTION_ID, JENIS_AKUNTING, IDDATA, KODEACC_ROOT, DISPLAY_ORDER,
                INCLUDE_CHILDREN, IS_ACTIVE, MATCH_MODE, GRP_CODE)
        VALUES (source.SECTION_ID, p_JENIS, p_IDDATA, source.KODEACC_ROOT, source.DISPLAY_ORDER,
                source.INCLUDE_CHILDREN, 'Y', source.MATCH_MODE, source.GRP_CODE);
END;
/

-- SQL*Plus only warns about compilation errors, and an invalid trigger would block every mapping change.
DECLARE
    v_error VARCHAR2(1000);
BEGIN
    SELECT MAX(NAME || ' baris ' || LINE || ': ' || TEXT) KEEP (DENSE_RANK FIRST ORDER BY NAME, SEQUENCE)
      INTO v_error
      FROM USER_ERRORS
     WHERE NAME IN ('TRG_ACCT_REPORT_MAP_AUDIT', 'ACCT_REPORT_MAP_ADOPT')
       AND ATTRIBUTE = 'ERROR';

    IF v_error IS NOT NULL THEN
        EXECUTE IMMEDIATE 'DROP TRIGGER TRG_ACCT_REPORT_MAP_AUDIT';
        RAISE_APPLICATION_ERROR(-20976, SUBSTR(v_error, 1, 900));
    END IF;
END;
/

DECLARE
    c_old CONSTANT VARCHAR2(4000) := '(account.IDDATA IS NULL OR account.IDDATA = p_IDDATA)';
    c_new CONSTANT VARCHAR2(4000) := REPLACE(q'~(account.IDDATA = p_IDDATA OR (account.IDDATA IS NULL AND NOT EXISTS (
                    SELECT 1
                      FROM ACCT_REPORT_MAP_OWNER setup
                      JOIN ACCT_REPORT_SECTION setup_section ON setup_section.REPORT_CODE = setup.REPORT_CODE
                     WHERE setup.IDDATA = p_IDDATA
                       AND setup_section.SECTION_ID = account.SECTION_ID)))~', CHR(13));

    PROCEDURE patch_body(p_name IN VARCHAR2) IS
        v_old CLOB := 'CREATE OR REPLACE ';
        v_new CLOB;
    BEGIN
        FOR line IN (SELECT TEXT FROM USER_SOURCE WHERE NAME = p_name AND TYPE = 'PACKAGE BODY' ORDER BY LINE) LOOP
            v_old := v_old || line.TEXT;
        END LOOP;

        IF INSTR(v_old, 'ACCT_REPORT_MAP_OWNER') > 0 THEN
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

-- Copy for every company, all or nothing. The mappings each company reads must be identical before and after.
DECLARE
    v_rows_before NUMBER;
    v_hash_before NUMBER;
    v_rows_after  NUMBER;
    v_hash_after  NUMBER;
    v_companies   NUMBER := 0;
    v_neraca_by_jenis NUMBER;

    PROCEDURE snapshot(p_IDDATA IN VARCHAR2, p_JENIS IN VARCHAR2, p_REPORT_CODE IN VARCHAR2,
                       p_rows OUT NUMBER, p_hash OUT NUMBER) IS
    BEGIN
        SELECT COUNT(*),
               NVL(SUM(ORA_HASH(account.SECTION_ID || '|' || account.KODEACC_ROOT || '|' ||
                                NVL(account.MATCH_MODE, 'TREE') || '|' || account.GRP_CODE)), 0)
          INTO p_rows, p_hash
          FROM ACCT_REPORT_SECTION section
          JOIN ACCT_REPORT_SECTION_ACCOUNT account
            ON account.SECTION_ID = section.SECTION_ID
         WHERE section.REPORT_CODE = p_REPORT_CODE
           AND account.IS_ACTIVE = 'Y'
           AND (
                (p_REPORT_CODE = 'NERACA' AND v_neraca_by_jenis = 0)
                OR
                (p_JENIS = 'PKS' AND account.JENIS_AKUNTING = 'PKS')
                OR
                (p_JENIS <> 'PKS' AND account.JENIS_AKUNTING IN ('*', p_JENIS))
           )
           AND (account.IDDATA = p_IDDATA OR (account.IDDATA IS NULL AND NOT EXISTS (
                    SELECT 1
                      FROM ACCT_REPORT_MAP_OWNER setup
                      JOIN ACCT_REPORT_SECTION setup_section ON setup_section.REPORT_CODE = setup.REPORT_CODE
                     WHERE setup.IDDATA = p_IDDATA
                       AND setup_section.SECTION_ID = account.SECTION_ID)));
    END;
BEGIN
    -- LAP_NERACA_V2 filters on JENIS_AKUNTING only where 20260729_001 ran; compare what it really reads.
    SELECT COUNT(*)
      INTO v_neraca_by_jenis
      FROM USER_SOURCE
     WHERE NAME = 'ACCT_LAPORAN_V2'
       AND TYPE = 'PACKAGE BODY'
       AND TEXT LIKE '%account.JENIS_AKUNTING%';

    FOR company IN (
        SELECT detail.IDDATA,
               CASE WHEN MAX(CASE WHEN TRIM(detail.JENIS_AKUNTANSI) = 'PKS' THEN 1 ELSE 0 END) = 1 THEN 'PKS'
                    ELSE NVL(MAX(TRIM(detail.JENIS_AKUNTANSI)), '*') END JENIS,
               report.REPORT_CODE
          FROM MASTER_PT_DTL detail
         CROSS JOIN (SELECT DISTINCT REPORT_CODE FROM ACCT_REPORT_SECTION) report
         WHERE detail.IDDATA IS NOT NULL
         GROUP BY detail.IDDATA, report.REPORT_CODE
         ORDER BY detail.IDDATA, report.REPORT_CODE
    ) LOOP
        snapshot(company.IDDATA, company.JENIS, company.REPORT_CODE, v_rows_before, v_hash_before);
        ACCT_REPORT_MAP_ADOPT(company.IDDATA, company.JENIS, company.REPORT_CODE);
        snapshot(company.IDDATA, company.JENIS, company.REPORT_CODE, v_rows_after, v_hash_after);

        IF v_rows_before <> v_rows_after OR v_hash_before <> v_hash_after THEN
            RAISE_APPLICATION_ERROR(-20974, 'Mapping ' || company.REPORT_CODE || ' ' || company.IDDATA ||
                ' berubah: ' || v_rows_before || ' menjadi ' || v_rows_after ||
                ' baris. Periksa akun yang aktif di global dan di perusahaan sekaligus.');
        END IF;
        v_companies := v_companies + 1;
    END LOOP;

    COMMIT;
    DBMS_OUTPUT.PUT_LINE('OWN SETTINGS CHECKED: ' || v_companies);
EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK;
        RAISE;
END;
/
