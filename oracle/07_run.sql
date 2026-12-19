-- =============================================================================
-- 07_run.sql  -  run as CIO: load the committed release of each source
--   &1 cnics snapshot sha256     &2 cnics publisher release time
--   &3 cchs_flu snapshot sha256  &4 cchs_flu publisher release time
--   &5 cndss snapshot sha256
-- (values from data/raw/manifest.json; oracle/build.sh reads them)
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON VERIFY OFF SERVEROUTPUT ON

DECLARE
  l_id NUMBER;
BEGIN
  cio_load.load_reference;
  l_id := cio_load.load_release('cnics', '&1', '&2');
  l_id := cio_load.load_release('cchs_flu', '&3', '&4');
  l_id := cio_load.load_release('cndss', '&5', NULL);
  COMMIT;
  cio_quality.score_flags;
  COMMIT;
  FOR r IN (SELECT source_key, rows_read, rows_inserted, rows_revised, rows_withdrawn FROM source_release
             ORDER BY release_id) LOOP
    DBMS_OUTPUT.put_line(RPAD(r.source_key, 10) || ' read ' || r.rows_read || ', inserted ' || r.rows_inserted ||
                         ', revised ' || r.rows_revised || ', withdrawn ' || r.rows_withdrawn);
  END LOOP;
  FOR f IN (SELECT * FROM flag_agreement ORDER BY test_name) LOOP
    DBMS_OUTPUT.put_line(RPAD(f.test_name, 16) || f.agree || '/' || f.cells || ' agree, kappa ' ||
                         TO_CHAR(f.kappa, 'FM0.0000'));
  END LOOP;
END;
/

EXIT
