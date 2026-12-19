-- =============================================================================
-- 06_security.sql  -  run as CIO
--
-- The reporting role reads analysis views only, never the versioned base
-- tables or staging. Views run with the owner's rights, so the role needs
-- no grant on the CIO_STATS package the views call.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON VERIFY OFF

GRANT SELECT ON v_coverage_stats   TO cio_read;
GRANT SELECT ON v_flu_tests        TO cio_read;
GRANT SELECT ON v_coverage_history TO cio_read;

-- Recompile everything and stop if any object is invalid (a package body
-- that failed to compile only reports a warning in SQL*Plus).
EXEC DBMS_UTILITY.compile_schema(schema => USER, compile_all => FALSE)

DECLARE
  l_bad VARCHAR2(4000);
BEGIN
  SELECT LISTAGG(object_type || ' ' || object_name, ', ') WITHIN GROUP (ORDER BY object_name)
    INTO l_bad FROM user_objects WHERE status = 'INVALID';
  IF l_bad IS NOT NULL THEN
    FOR e IN (SELECT name, line, position, text FROM user_errors ORDER BY name, sequence) LOOP
      DBMS_OUTPUT.put_line(e.name || ' ' || e.line || ':' || e.position || ' ' || e.text);
    END LOOP;
    RAISE_APPLICATION_ERROR(-20001, 'invalid objects: ' || l_bad);
  END IF;
END;
/

EXIT
