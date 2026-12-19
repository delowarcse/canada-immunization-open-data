-- =============================================================================
-- 10_reporter_check.sql  -  run as CIO_REPORTER
-- The reporting account can read the analysis views and nothing else.
--   &1  output directory
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK OFF VERIFY OFF HEADING OFF PAGESIZE 0 LINESIZE 1000 TRIMSPOOL ON SERVEROUTPUT ON

SPOOL &1/reporter_access.csv
PROMPT object,can_read,detail
DECLARE
  PROCEDURE probe(p_obj VARCHAR2) IS
    l_n NUMBER;
  BEGIN
    EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM cio.' || p_obj INTO l_n;
    DBMS_OUTPUT.put_line(p_obj || ',Y,' || l_n || ' rows');
  EXCEPTION WHEN OTHERS THEN
    DBMS_OUTPUT.put_line(p_obj || ',N,' || REPLACE(SQLERRM, ',', ';'));
  END;
BEGIN
  probe('v_coverage_stats');
  probe('v_flu_tests');
  probe('coverage_estimate');
  probe('flu_estimate');
  probe('stg_coverage');
END;
/
SPOOL OFF
EXIT
