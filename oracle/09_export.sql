-- =============================================================================
-- 09_export.sql  -  run as CIO: write extracts for the cross-check (CSV)
--   &1  output directory (inside the database host/container)
-- Numbers are written with Oracle's default text conversion (full NUMBER
-- precision); text that can contain commas is quoted.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK OFF VERIFY OFF HEADING OFF PAGESIZE 0 LINESIZE 32767
SET TRIMSPOOL ON TRIMOUT ON TERMOUT OFF TAB OFF
DEFINE out = '&1'

SPOOL &out/coverage_stats.csv
PROMPT ref_year,geo_code,cohort_code,gender_code,antigen,pct,quality_code,se_logit,pct_canada,gap_vs_canada_pp,z_vs_canada,sig_vs_canada,rank_among_jurisdictions
SELECT ref_year || ',' || geo_code || ',' || cohort_code || ',' || gender_code || ',"' || antigen || '",' ||
       pct || ',' || quality_code || ',' || se_logit || ',' || pct_canada || ',' || gap_vs_canada_pp || ',' ||
       z_vs_canada || ',' || sig_vs_canada || ',' || rank_among_jurisdictions
  FROM v_coverage_stats
 ORDER BY ref_year, geo_code, cohort_code, gender_code, antigen;
SPOOL OFF

SPOOL &out/flu_tests.csv
PROMPT ref_year,geo_code,age_code,sex_code,pct,w,z_canada_naive,z_canada_overlap,z_rest,z_prev,sig_canada_naive,sig_canada_overlap,sig_rest,sig_prev
SELECT ref_year || ',' || geo_code || ',' || age_code || ',' || sex_code || ',' || pct || ',' || w || ',' ||
       z_canada_naive || ',' || z_canada_overlap || ',' || z_rest || ',' || z_prev || ',' ||
       sig_canada_naive || ',' || sig_canada_overlap || ',' || sig_rest || ',' || sig_prev
  FROM v_flu_tests
 ORDER BY ref_year, geo_code, age_code, sex_code;
SPOOL OFF

SPOOL &out/flag_agreement.csv
PROMPT test_name,cells,agree,missed,extra,opposite,kappa
SELECT test_name || ',' || cells || ',' || agree || ',' || missed || ',' || extra || ',' || opposite || ',' ||
       TO_CHAR(kappa, 'FM0.000000')
  FROM flag_agreement ORDER BY test_name;
SPOOL OFF

SPOOL &out/source_release.csv
PROMPT release_id,source_key,snapshot_sha256,publisher_release,rows_read,rows_inserted,rows_revised,rows_withdrawn,rows_unchanged
SELECT release_id || ',' || source_key || ',' || snapshot_sha256 || ',' || publisher_release || ',' || rows_read || ',' ||
       rows_inserted || ',' || rows_revised || ',' || rows_withdrawn || ',' || rows_unchanged
  FROM source_release ORDER BY release_id;
SPOOL OFF

SPOOL &out/test_results.csv
PROMPT test_name,passed,detail
SELECT test_name || ',' || passed || ',"' || REPLACE(detail, '"', '""') || '"' FROM test_result ORDER BY test_name;
SPOOL OFF

EXIT
