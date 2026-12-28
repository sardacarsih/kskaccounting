-- Purpose: Restore the shared mapping filter and stop auditing. ACCT_REPORT_MAP_AUDIT is kept: it is history.
-- Note: per-company deactivations of shared accounts stop working; those accounts show again.

SET SERVEROUTPUT ON;
SET DEFINE OFF;

DECLARE
    c_old CONSTANT VARCHAR2(4000) := REPLACE(q'~(account.IDDATA = p_IDDATA OR (account.IDDATA IS NULL AND NOT EXISTS (
                    SELECT 1 /* IDDATA_OVERRIDE */
                      FROM ACCT_REPORT_SECTION_ACCOUNT own
                     WHERE own.IDDATA = p_IDDATA
                       AND own.SECTION_ID = account.SECTION_ID
                       AND own.KODEACC_ROOT = account.KODEACC_ROOT
                       AND NVL(own.MATCH_MODE, 'TREE') = NVL(account.MATCH_MODE, 'TREE')
                       AND NVL(own.GRP_CODE, '-') = NVL(account.GRP_CODE, '-')
                       AND DECODE(own.JENIS_AKUNTING, 'PKS', 1, 0) = DECODE(account.JENIS_AKUNTING, 'PKS', 1, 0))))~', CHR(13));
    c_new CONSTANT VARCHAR2(4000) := '(account.IDDATA IS NULL OR account.IDDATA = p_IDDATA)';

    PROCEDURE patch_body(p_name IN VARCHAR2) IS
        v_old CLOB := 'CREATE OR REPLACE ';
        v_new CLOB;
    BEGIN
        FOR line IN (SELECT TEXT FROM USER_SOURCE WHERE NAME = p_name AND TYPE = 'PACKAGE BODY' ORDER BY LINE) LOOP
            v_old := v_old || line.TEXT;
        END LOOP;

        IF INSTR(v_old, 'IDDATA_OVERRIDE') = 0 THEN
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
END;
/
