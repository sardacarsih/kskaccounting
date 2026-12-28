-- Purpose: Go back to shared mappings plus company extras, and stop auditing.
--          Own rows that repeat an active template row are removed (they would count twice under the old filter).
-- Note: accounts a company deactivated or moved show the template again. ACCT_REPORT_MAP_AUDIT is kept: it is history.

SET SERVEROUTPUT ON;
SET DEFINE OFF;

-- With ACCT_REPORT_MAP_OWNER empty the new filter equals the old one, so this commit is the actual switch.
BEGIN
    DELETE FROM ACCT_REPORT_SECTION_ACCOUNT own
     WHERE own.IDDATA IS NOT NULL
       AND EXISTS (SELECT 1 FROM ACCT_REPORT_MAP_OWNER setup WHERE setup.IDDATA = own.IDDATA)
       AND EXISTS (
           SELECT 1
             FROM ACCT_REPORT_SECTION_ACCOUNT shared
            WHERE shared.IDDATA IS NULL
              AND shared.IS_ACTIVE = 'Y'
              AND shared.SECTION_ID = own.SECTION_ID
              AND shared.KODEACC_ROOT = own.KODEACC_ROOT
              AND NVL(shared.MATCH_MODE, 'TREE') = NVL(own.MATCH_MODE, 'TREE')
              AND NVL(shared.GRP_CODE, '-') = NVL(own.GRP_CODE, '-')
              AND (shared.JENIS_AKUNTING = own.JENIS_AKUNTING
                   OR (shared.JENIS_AKUNTING = '*' AND own.JENIS_AKUNTING <> 'PKS')
                   -- PKS Neraca copied from the general template (see ACCT_REPORT_MAP_ADOPT).
                   OR (shared.JENIS_AKUNTING = '*' AND EXISTS (
                           SELECT 1 FROM ACCT_REPORT_SECTION section
                            WHERE section.SECTION_ID = shared.SECTION_ID AND section.REPORT_CODE = 'NERACA')
                       AND NOT EXISTS (
                           SELECT 1
                             FROM ACCT_REPORT_SECTION_ACCOUNT pks
                             JOIN ACCT_REPORT_SECTION pks_section ON pks_section.SECTION_ID = pks.SECTION_ID
                            WHERE pks_section.REPORT_CODE = 'NERACA'
                              AND pks.JENIS_AKUNTING = 'PKS'
                              AND pks.IDDATA IS NULL
                              AND pks.IS_ACTIVE = 'Y'))));
    DBMS_OUTPUT.PUT_LINE('OWN COPIES REMOVED: ' || SQL%ROWCOUNT);
    DELETE FROM ACCT_REPORT_MAP_OWNER;
    COMMIT;
END;
/

DECLARE
    c_old CONSTANT VARCHAR2(4000) := REPLACE(q'~(account.IDDATA = p_IDDATA OR (account.IDDATA IS NULL AND NOT EXISTS (
                    SELECT 1
                      FROM ACCT_REPORT_MAP_OWNER setup
                      JOIN ACCT_REPORT_SECTION setup_section ON setup_section.REPORT_CODE = setup.REPORT_CODE
                     WHERE setup.IDDATA = p_IDDATA
                       AND setup_section.SECTION_ID = account.SECTION_ID)))~', CHR(13));
    c_new CONSTANT VARCHAR2(4000) := '(account.IDDATA IS NULL OR account.IDDATA = p_IDDATA)';

    PROCEDURE patch_body(p_name IN VARCHAR2) IS
        v_old CLOB := 'CREATE OR REPLACE ';
        v_new CLOB;
    BEGIN
        FOR line IN (SELECT TEXT FROM USER_SOURCE WHERE NAME = p_name AND TYPE = 'PACKAGE BODY' ORDER BY LINE) LOOP
            v_old := v_old || line.TEXT;
        END LOOP;

        IF INSTR(v_old, 'ACCT_REPORT_MAP_OWNER') = 0 THEN
            DBMS_OUTPUT.PUT_LINE('SKIP: ' || p_name);
            RETURN;
        END IF;

        v_new := REPLACE(v_old, c_old, c_new);
        IF v_new = v_old THEN
            RAISE_APPLICATION_ERROR(-20971, 'Filter IDDATA tidak ditemukan pada ' || p_name);
        END IF;

        BEGIN
            EXECUTE IMMEDIATE v_new;
        EXCEPTION
            WHEN OTHERS THEN
                -- Put the working body back before failing.
                EXECUTE IMMEDIATE v_old;
                RAISE;
        END;
        DBMS_OUTPUT.PUT_LINE('RESTORED: ' || p_name);
    END;
BEGIN
    patch_body('ACCT_REPORT_ENGINE_V1');
    patch_body('ACCT_LAPORAN_V2');
    patch_body('ACCT_JURNAL_CLOSING_V2');
    patch_body('ACCT_REPORT_DRILLDOWN_V1');
END;
/

DECLARE
    v_count NUMBER;
BEGIN
    SELECT COUNT(*) INTO v_count FROM USER_TRIGGERS WHERE TRIGGER_NAME = 'TRG_ACCT_REPORT_MAP_AUDIT';
    IF v_count > 0 THEN
        EXECUTE IMMEDIATE 'DROP TRIGGER TRG_ACCT_REPORT_MAP_AUDIT';
    END IF;
    EXECUTE IMMEDIATE 'DROP PROCEDURE ACCT_REPORT_MAP_ADOPT';
    EXECUTE IMMEDIATE 'DROP TABLE ACCT_REPORT_MAP_OWNER';
END;
/
