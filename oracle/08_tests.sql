-- =============================================================================
-- 08_tests.sql  -  run as CIO: in-database tests
--   &1 cnics snapshot sha256  &2 cnics publisher release time
--
-- Results go to TEST_RESULT through an autonomous transaction, so tests
-- that change data can roll back without losing their verdict. The script
-- fails if any test fails.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK OFF VERIFY OFF SERVEROUTPUT ON

DELETE FROM test_result;
COMMIT;

DECLARE
  r        cio_load.t_counts;
  l_rel    NUMBER;
  l_n      NUMBER;
  l_m      NUMBER;
  l_txt    VARCHAR2(4000);

  PROCEDURE record(p_name VARCHAR2, p_ok BOOLEAN, p_detail VARCHAR2) IS
    PRAGMA AUTONOMOUS_TRANSACTION;
  BEGIN
    INSERT INTO test_result VALUES (p_name, CASE WHEN p_ok THEN 'Y' ELSE 'N' END, p_detail);
    COMMIT;
  END;
BEGIN
  -- 1. Staging contracts -----------------------------------------------------
  SELECT COUNT(*) INTO l_n FROM stg_coverage WHERE n_source_rows <> 3;
  record('stage_cnics_three_rows_per_estimate', l_n = 0, l_n || ' estimates without exactly 3 rows');
  SELECT COUNT(*) INTO l_n FROM stg_flu WHERE n_source_rows NOT BETWEEN 7 AND 9;
  record('stage_cchs_cell_rows', l_n = 0, l_n || ' cells outside 7-9 rows');

  -- 2. Every loadable staged estimate has exactly one current version ---------
  SELECT COUNT(*) INTO l_n FROM v_stg_coverage;
  SELECT COUNT(*) INTO l_m FROM coverage_estimate WHERE is_current = 'Y';
  record('coverage_current_equals_staged', l_n = l_m, l_m || ' current, ' || l_n || ' staged');
  SELECT COUNT(*) INTO l_n FROM v_stg_flu;
  SELECT COUNT(*) INTO l_m FROM flu_estimate WHERE is_current = 'Y';
  record('flu_current_equals_staged', l_n = l_m, l_m || ' current, ' || l_n || ' staged');

  -- 3. Reloading an identical release changes nothing -------------------------
  l_rel := cio_load.register_release('cnics', '&1', '&2');
  cio_load.stage_coverage;
  r := cio_load.merge_coverage(l_rel);
  record('reload_identical_release_is_a_no_op',
         r.inserted = 0 AND r.revised = 0 AND r.withdrawn = 0 AND r.unchanged = r.staged,
         'inserted ' || r.inserted || ', revised ' || r.revised || ', withdrawn ' || r.withdrawn ||
         ', unchanged ' || r.unchanged || ' of ' || r.staged);
  ROLLBACK;

  -- 4. A revised value and a withdrawn estimate are versioned, not overwritten --
  l_rel := cio_load.register_release('cnics', 'simulated-revision', '&2');
  cio_load.stage_coverage;
  UPDATE stg_coverage SET pct_uci = pct_uci + 0.1
   WHERE ref_year = 2021 AND geo_name = 'Alberta' AND cohort_code = 'AGE02' AND gender_code = 'T'
     AND antigen = 'Measles';
  DELETE FROM stg_coverage
   WHERE ref_year = 2021 AND geo_name = 'Nunavut' AND cohort_code = 'AGE02' AND gender_code = 'T'
     AND antigen = 'Rubella';
  r := cio_load.merge_coverage(l_rel);
  SELECT COUNT(*), MAX(CASE WHEN is_current = 'Y' THEN pct_uci END),
         MAX(CASE WHEN is_current = 'N' THEN closed_by_release END)
    INTO l_n, l_m, l_txt
    FROM coverage_estimate
   WHERE ref_year = 2021 AND geo_name = 'Alberta' AND cohort_code = 'AGE02' AND gender_code = 'T'
     AND antigen = 'Measles';
  record('revision_creates_new_version',
         r.revised = 1 AND r.withdrawn = 1 AND r.inserted = 1 AND l_n = 2 AND l_m = 92.2 AND l_txt = TO_CHAR(l_rel),
         'revised ' || r.revised || ', withdrawn ' || r.withdrawn || ', inserted ' || r.inserted ||
         '; Alberta measles versions ' || l_n || ', current upper limit ' || l_m);
  SELECT COUNT(*) INTO l_n FROM coverage_estimate
   WHERE ref_year = 2021 AND geo_name = 'Nunavut' AND cohort_code = 'AGE02' AND gender_code = 'T'
     AND antigen = 'Rubella' AND is_current = 'Y';
  record('withdrawn_estimate_has_no_current_version', l_n = 0, l_n || ' current rows');
  ROLLBACK;

  -- 5. Integrity constraints ---------------------------------------------------
  BEGIN
    INSERT INTO coverage_estimate (ref_year, geo_name, cohort_code, gender_code, antigen, pct, pct_lci,
                                   pct_uci, row_hash, release_id)
    SELECT ref_year, geo_name, cohort_code, gender_code, antigen, pct, pct_lci, pct_uci, row_hash, release_id
      FROM coverage_estimate WHERE is_current = 'Y' AND ROWNUM = 1;
    record('one_current_version_per_estimate', FALSE, 'duplicate current row accepted');
    ROLLBACK;
  EXCEPTION WHEN DUP_VAL_ON_INDEX THEN
    record('one_current_version_per_estimate', TRUE, 'ORA-00001 from COVERAGE_CURRENT_UK');
  END;
  BEGIN
    INSERT INTO coverage_estimate (ref_year, geo_name, cohort_code, gender_code, antigen, pct, pct_lci,
                                   pct_uci, row_hash, release_id, is_current)
    SELECT 1999, 'Alberta', 'AGE02', 'T', 'Test', 50, 60, 70, HEXTORAW('00'), MIN(release_id), 'N'
      FROM source_release;
    record('estimate_must_lie_inside_ci', FALSE, 'pct below its lower limit accepted');
    ROLLBACK;
  EXCEPTION WHEN OTHERS THEN
    record('estimate_must_lie_inside_ci', SQLCODE = -2290, SQLERRM);
  END;

  -- 6. Statistics ---------------------------------------------------------------
  SELECT agree / cells, opposite INTO l_n, l_m FROM flag_agreement WHERE test_name = 'canada_overlap';
  record('overlap_test_reproduces_statcan_flags', l_n > 0.99 AND l_m = 0,
         'agreement ' || TO_CHAR(l_n, 'FM0.0000') || ', opposite ' || l_m);
  SELECT kappa INTO l_n FROM flag_agreement WHERE test_name = 'canada_naive';
  SELECT kappa INTO l_m FROM flag_agreement WHERE test_name = 'canada_overlap';
  record('overlap_correction_improves_kappa', l_m > l_n,
         'naive ' || TO_CHAR(l_n, 'FM0.0000') || ', overlap ' || TO_CHAR(l_m, 'FM0.0000'));
  SELECT COUNT(*) INTO l_n FROM v_coverage_stats
   WHERE se_logit IS NOT NULL
     AND ABS(100 / (1 + EXP(-(logit_pct - cio_stats.c_z975 * se_logit))) - pct_lci) > 0.16;
  record('recovered_se_reproduces_lower_limit', l_n <= 5, l_n || ' estimates off by more than 0.16 points (at most 5 allowed: one-decimal rounding near 0 or 100)');

  -- 7. Known published values ---------------------------------------------------
  SELECT cases INTO l_n FROM vpd_cases WHERE disease = 'Measles' AND ref_year = 2011;
  record('cndss_measles_2011', l_n = 752, l_n || ' cases');
  SELECT pct INTO l_n FROM v_coverage_stats
   WHERE ref_year = 2021 AND geo_code = 'AB' AND cohort_code = 'AGE02' AND gender_code = 'T' AND antigen = 'Measles';
  record('cnics_alberta_measles_2021', l_n = 88.4, l_n || '%');
  SELECT COUNT(*) INTO l_n FROM vpd_cases WHERE disease <> TRIM(disease);
  record('cndss_names_trimmed', l_n = 0, l_n || ' untrimmed names');
END;
/

SET FEEDBACK ON
COLUMN test_name FORMAT A45
COLUMN detail FORMAT A80
SELECT test_name, passed, detail FROM test_result ORDER BY test_name;

DECLARE
  l_failed NUMBER;
BEGIN
  SELECT COUNT(*) INTO l_failed FROM test_result WHERE passed = 'N';
  IF l_failed > 0 THEN
    RAISE_APPLICATION_ERROR(-20002, l_failed || ' Oracle test(s) failed');
  END IF;
END;
/

EXIT
