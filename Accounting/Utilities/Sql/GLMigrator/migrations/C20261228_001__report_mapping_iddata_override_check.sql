-- Purpose: Verify that every report mapping reader lets a company row override the shared row, and that
--          mapping changes are audited.

SET SERVEROUTPUT ON;
SET DEFINE OFF;

DECLARE
    v_count NUMBER;
BEGIN
    SELECT COUNT(DISTINCT source.NAME)
      INTO v_count
      FROM USER_SOURCE source
      JOIN USER_OBJECTS object
        ON object.OBJECT_NAME = source.NAME
       AND object.OBJECT_TYPE = source.TYPE
       AND object.STATUS = 'VALID'
     WHERE source.NAME IN ('ACCT_REPORT_ENGINE_V1', 'ACCT_LAPORAN_V2', 'ACCT_JURNAL_CLOSING_V2', 'ACCT_REPORT_DRILLDOWN_V1')
       AND source.TYPE = 'PACKAGE BODY'
       AND source.TEXT LIKE '%IDDATA_OVERRIDE%';

    IF v_count <> 4 THEN
        RAISE_APPLICATION_ERROR(-20972, 'Report packages with the IDDATA override: ' || v_count || '/4.');
    END IF;

    SELECT COUNT(*)
      INTO v_count
      FROM USER_TRIGGERS trg
      JOIN USER_OBJECTS object
        ON object.OBJECT_NAME = trg.TRIGGER_NAME
       AND object.OBJECT_TYPE = 'TRIGGER'
       AND object.STATUS = 'VALID'
     WHERE trg.TRIGGER_NAME = 'TRG_ACCT_REPORT_MAP_AUDIT'
       AND trg.STATUS = 'ENABLED';

    IF v_count <> 1 THEN
        RAISE_APPLICATION_ERROR(-20973, 'TRG_ACCT_REPORT_MAP_AUDIT must be VALID and ENABLED.');
    END IF;

    DBMS_OUTPUT.PUT_LINE('OK: report mapping IDDATA override and audit are active.');
END;
/
