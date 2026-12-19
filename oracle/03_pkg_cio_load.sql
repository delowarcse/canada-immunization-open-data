-- =============================================================================
-- 03_pkg_cio_load.sql  -  run as CIO
--
-- Loads one publisher release:
--   1. registers it in SOURCE_RELEASE (snapshot checksum, publisher release time);
--   2. stages it: the long "Characteristics" rows are pivoted into one row
--      per estimate, numbers converted with DEFAULT NULL ON CONVERSION ERROR;
--   3. merges it into the versioned table. Rows are compared by a SHA-256 hash
--      of their values: an estimate whose value changed is revised (the current
--      version is closed and a new one inserted), one absent from the release
--      is withdrawn, an identical one is left alone.
-- Nothing commits here; the caller decides (the tests roll back).
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON VERIFY OFF

CREATE OR REPLACE PACKAGE cio_load AUTHID DEFINER AS
  TYPE t_counts IS RECORD (staged NUMBER, inserted NUMBER, revised NUMBER, withdrawn NUMBER, unchanged NUMBER);

  PROCEDURE load_reference;
  FUNCTION  register_release(p_source VARCHAR2, p_sha256 VARCHAR2, p_publisher_release VARCHAR2) RETURN NUMBER;
  PROCEDURE stage_coverage;
  PROCEDURE stage_flu;
  FUNCTION  merge_coverage(p_release_id NUMBER) RETURN t_counts;
  FUNCTION  merge_flu(p_release_id NUMBER) RETURN t_counts;
  PROCEDURE load_cndss(p_release_id NUMBER);
  -- Register, stage and merge one source; returns the release id.
  FUNCTION  load_release(p_source VARCHAR2, p_sha256 VARCHAR2, p_publisher_release VARCHAR2) RETURN NUMBER;
END cio_load;
/

CREATE OR REPLACE PACKAGE BODY cio_load AS

  PROCEDURE load_reference IS
  BEGIN
    MERGE INTO ref_geography g
    USING (
      SELECT 'Canada' geo_name, 'CA' geo_code, 'National' geo_level FROM dual UNION ALL
      SELECT 'Canada (excluding territories)', 'CAXT', 'National' FROM dual UNION ALL
      SELECT 'Newfoundland and Labrador', 'NL', 'Province' FROM dual UNION ALL
      SELECT 'Prince Edward Island', 'PE', 'Province' FROM dual UNION ALL
      SELECT 'Nova Scotia', 'NS', 'Province' FROM dual UNION ALL
      SELECT 'New Brunswick', 'NB', 'Province' FROM dual UNION ALL
      SELECT 'Quebec', 'QC', 'Province' FROM dual UNION ALL
      SELECT 'Ontario', 'ON', 'Province' FROM dual UNION ALL
      SELECT 'Manitoba', 'MB', 'Province' FROM dual UNION ALL
      SELECT 'Saskatchewan', 'SK', 'Province' FROM dual UNION ALL
      SELECT 'Alberta', 'AB', 'Province' FROM dual UNION ALL
      SELECT 'British Columbia', 'BC', 'Province' FROM dual UNION ALL
      SELECT 'Yukon', 'YT', 'Territory' FROM dual UNION ALL
      SELECT 'Northwest Territories', 'NT', 'Territory' FROM dual UNION ALL
      SELECT 'Nunavut', 'NU', 'Territory' FROM dual
    ) s ON (g.geo_name = s.geo_name)
    WHEN NOT MATCHED THEN INSERT (geo_name, geo_code, geo_level) VALUES (s.geo_name, s.geo_code, s.geo_level);
  END;

  FUNCTION register_release(p_source VARCHAR2, p_sha256 VARCHAR2, p_publisher_release VARCHAR2) RETURN NUMBER IS
    l_id NUMBER;
  BEGIN
    INSERT INTO source_release (source_key, snapshot_sha256, publisher_release)
    VALUES (p_source, p_sha256, p_publisher_release)
    RETURNING release_id INTO l_id;
    RETURN l_id;
  END;

  PROCEDURE stage_coverage IS
  BEGIN
    DELETE FROM stg_coverage;
    INSERT INTO stg_coverage (ref_year, geo_name, cohort_code, gender_code, antigen,
                              pct, pct_lci, pct_uci, status_code, n_source_rows)
    SELECT TO_NUMBER(ref_date DEFAULT NULL ON CONVERSION ERROR),
           geo,
           CASE target_population
             WHEN 'Recommended vaccines for 2-year-old children'  THEN 'AGE02'
             WHEN 'Recommended vaccines for 7-year-old children'  THEN 'AGE07'
             WHEN 'Recommended vaccines for 14-year-old children' THEN 'AGE14'
             WHEN 'Recommended vaccines for 17-year-old children' THEN 'AGE17'
             WHEN 'Recommended vaccines during pregnancy'         THEN 'PREG' END,
           CASE sex WHEN 'Total - Gender' THEN 'T' WHEN 'Men+' THEN 'M' WHEN 'Women+' THEN 'W' END,
           antigen,
           MAX(CASE WHEN characteristics = 'Percentage vaccinated'
                    THEN TO_NUMBER(value DEFAULT NULL ON CONVERSION ERROR) END),
           MAX(CASE WHEN characteristics LIKE 'Low 95%'
                    THEN TO_NUMBER(value DEFAULT NULL ON CONVERSION ERROR) END),
           MAX(CASE WHEN characteristics LIKE 'High 95%'
                    THEN TO_NUMBER(value DEFAULT NULL ON CONVERSION ERROR) END),
           MAX(CASE WHEN characteristics = 'Percentage vaccinated' THEN TRIM(status) END),
           COUNT(*)
      FROM ext_statcan_13100870
     GROUP BY ref_date, geo, target_population, sex, antigen;
  END;

  PROCEDURE stage_flu IS
  BEGIN
    DELETE FROM stg_flu;
    INSERT INTO stg_flu (ref_year, geo_name, age_code, sex_code, persons, persons_lci, persons_uci,
                         pct, pct_lci, pct_uci, sig_canada_statcan, sig_prev_statcan, sig_rest_statcan,
                         status_code, n_source_rows)
    SELECT TO_NUMBER(ref_date DEFAULT NULL ON CONVERSION ERROR),
           geo,
           CASE age_group
             WHEN '12 to 17 years' THEN 'A12_17' WHEN '18 to 34 years' THEN 'A18_34'
             WHEN '35 to 49 years' THEN 'A35_49' WHEN '50 to 64 years' THEN 'A50_64'
             WHEN '65 years and over' THEN 'A65P' WHEN 'Total, 12 years and over' THEN 'T12P'
             WHEN 'Total, 18 years and over' THEN 'T18P' END,
           CASE sex WHEN 'Both sexes' THEN 'T' WHEN 'Males' THEN 'M' WHEN 'Females' THEN 'F' END,
           MAX(CASE characteristics WHEN 'Number of persons' THEN num END),
           MAX(CASE characteristics WHEN 'Low 95% confidence interval, number of persons' THEN num END),
           MAX(CASE characteristics WHEN 'High 95% confidence interval, number of persons' THEN num END),
           MAX(CASE characteristics WHEN 'Percent' THEN num END),
           MAX(CASE characteristics WHEN 'Low 95% confidence interval, percent' THEN num END),
           MAX(CASE characteristics WHEN 'High 95% confidence interval, percent' THEN num END),
           MAX(CASE characteristics WHEN 'Statistically different from the Canada (excluding territories) rate'
                    THEN num END),
           MAX(CASE characteristics WHEN 'Statistically different from previous reference period' THEN num END),
           MAX(CASE characteristics WHEN 'Statistically different from the rest of Canada' THEN num END),
           MAX(CASE characteristics WHEN 'Percent' THEN TRIM(status) END),
           COUNT(*)
      FROM (SELECT e.*, TO_NUMBER(value DEFAULT NULL ON CONVERSION ERROR) num
              FROM ext_statcan_13100096_flu e
             WHERE indicators = 'Influenza immunization in the past 12 months')
     GROUP BY ref_date, geo, age_group, sex;
  END;

  FUNCTION merge_coverage(p_release_id NUMBER) RETURN t_counts IS
    r t_counts;
  BEGIN
    SELECT COUNT(*) INTO r.staged FROM v_stg_coverage;
    UPDATE coverage_estimate c SET is_current = 'N', closed_by_release = p_release_id
     WHERE c.is_current = 'Y'
       AND EXISTS (SELECT 1 FROM v_stg_coverage s
                    WHERE s.ref_year = c.ref_year AND s.geo_name = c.geo_name AND s.cohort_code = c.cohort_code
                      AND s.gender_code = c.gender_code AND s.antigen = c.antigen AND s.row_hash <> c.row_hash);
    r.revised := SQL%ROWCOUNT;
    UPDATE coverage_estimate c SET is_current = 'N', closed_by_release = p_release_id
     WHERE c.is_current = 'Y'
       AND NOT EXISTS (SELECT 1 FROM v_stg_coverage s
                        WHERE s.ref_year = c.ref_year AND s.geo_name = c.geo_name AND s.cohort_code = c.cohort_code
                          AND s.gender_code = c.gender_code AND s.antigen = c.antigen);
    r.withdrawn := SQL%ROWCOUNT;
    INSERT INTO coverage_estimate (ref_year, geo_name, cohort_code, gender_code, antigen, pct, pct_lci, pct_uci,
                                   status_code, row_hash, release_id)
    SELECT s.ref_year, s.geo_name, s.cohort_code, s.gender_code, s.antigen, s.pct, s.pct_lci, s.pct_uci,
           s.status_code, s.row_hash, p_release_id
      FROM v_stg_coverage s
     WHERE NOT EXISTS (SELECT 1 FROM coverage_estimate c
                        WHERE c.is_current = 'Y' AND s.ref_year = c.ref_year AND s.geo_name = c.geo_name
                          AND s.cohort_code = c.cohort_code AND s.gender_code = c.gender_code
                          AND s.antigen = c.antigen);
    r.inserted := SQL%ROWCOUNT;
    r.unchanged := r.staged - r.inserted;
    RETURN r;
  END;

  FUNCTION merge_flu(p_release_id NUMBER) RETURN t_counts IS
    r t_counts;
  BEGIN
    SELECT COUNT(*) INTO r.staged FROM v_stg_flu;
    UPDATE flu_estimate c SET is_current = 'N', closed_by_release = p_release_id
     WHERE c.is_current = 'Y'
       AND EXISTS (SELECT 1 FROM v_stg_flu s
                    WHERE s.ref_year = c.ref_year AND s.geo_name = c.geo_name AND s.age_code = c.age_code
                      AND s.sex_code = c.sex_code AND s.row_hash <> c.row_hash);
    r.revised := SQL%ROWCOUNT;
    UPDATE flu_estimate c SET is_current = 'N', closed_by_release = p_release_id
     WHERE c.is_current = 'Y'
       AND NOT EXISTS (SELECT 1 FROM v_stg_flu s
                        WHERE s.ref_year = c.ref_year AND s.geo_name = c.geo_name AND s.age_code = c.age_code
                          AND s.sex_code = c.sex_code);
    r.withdrawn := SQL%ROWCOUNT;
    INSERT INTO flu_estimate (ref_year, geo_name, age_code, sex_code, persons, pct, pct_lci, pct_uci,
                              sig_canada_statcan, sig_prev_statcan, sig_rest_statcan, status_code,
                              row_hash, release_id)
    SELECT s.ref_year, s.geo_name, s.age_code, s.sex_code, s.persons, s.pct, s.pct_lci, s.pct_uci,
           s.sig_canada_statcan, s.sig_prev_statcan, s.sig_rest_statcan, s.status_code, s.row_hash, p_release_id
      FROM v_stg_flu s
     WHERE NOT EXISTS (SELECT 1 FROM flu_estimate c
                        WHERE c.is_current = 'Y' AND s.ref_year = c.ref_year AND s.geo_name = c.geo_name
                          AND s.age_code = c.age_code AND s.sex_code = c.sex_code);
    r.inserted := SQL%ROWCOUNT;
    r.unchanged := r.staged - r.inserted;
    RETURN r;
  END;

  PROCEDURE load_cndss(p_release_id NUMBER) IS
  BEGIN
    MERGE INTO vpd_cases v
    USING (SELECT TRIM(REGEXP_REPLACE(disease, '<[^>]+>', '')) disease,
                  TO_NUMBER(year DEFAULT NULL ON CONVERSION ERROR) ref_year,
                  TO_NUMBER(cases DEFAULT NULL ON CONVERSION ERROR) cases,
                  TO_NUMBER(rate DEFAULT NULL ON CONVERSION ERROR) rate
             FROM ext_phac_cndss) s
       ON (v.disease = s.disease AND v.ref_year = s.ref_year)
     WHEN MATCHED THEN UPDATE SET v.cases = s.cases, v.rate_per_100k = s.rate, v.release_id = p_release_id
          WHERE DECODE(v.cases, s.cases, 0, 1) = 1 OR DECODE(v.rate_per_100k, s.rate, 0, 1) = 1
     WHEN NOT MATCHED THEN INSERT (disease, ref_year, cases, rate_per_100k, release_id)
          VALUES (s.disease, s.ref_year, s.cases, s.rate, p_release_id);
  END;

  FUNCTION load_release(p_source VARCHAR2, p_sha256 VARCHAR2, p_publisher_release VARCHAR2) RETURN NUMBER IS
    l_id NUMBER := register_release(p_source, p_sha256, p_publisher_release);
    r t_counts;
  BEGIN
    IF p_source = 'cnics' THEN
      stage_coverage;
      r := merge_coverage(l_id);
    ELSIF p_source = 'cchs_flu' THEN
      stage_flu;
      r := merge_flu(l_id);
    ELSE
      load_cndss(l_id);
      SELECT COUNT(*), COUNT(*), 0, 0, 0 INTO r.staged, r.inserted, r.revised, r.withdrawn, r.unchanged
        FROM vpd_cases WHERE release_id = l_id;
    END IF;
    UPDATE source_release
       SET rows_read = r.staged, rows_inserted = r.inserted, rows_revised = r.revised,
           rows_withdrawn = r.withdrawn, rows_unchanged = r.unchanged
     WHERE release_id = l_id;
    cio_stats.log_msg('load_release', p_source || ' release ' || l_id || ': staged ' || r.staged ||
                      ', inserted ' || r.inserted || ', revised ' || r.revised || ', withdrawn ' ||
                      r.withdrawn || ', unchanged ' || r.unchanged);
    RETURN l_id;
  END;

END cio_load;
/

SHOW ERRORS PACKAGE BODY cio_load
EXIT
