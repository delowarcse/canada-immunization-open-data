-- =============================================================================
-- 04_views.sql  -  run as CIO
--
-- Analysis views over the current version of every estimate. They compute
-- in Oracle what the Snowflake models compute (SE recovery, tests against
-- Canada, ranks) plus the test against the rest of Canada. r/run.R
-- check-oracle compares them with the marts value by value.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON VERIFY OFF

CREATE OR REPLACE VIEW v_coverage_stats AS
WITH c AS (
  SELECT e.ref_year, g.geo_code, g.geo_level, e.cohort_code, e.gender_code, e.antigen,
         e.pct, e.pct_lci, e.pct_uci, NVL(e.status_code, 'OK') AS quality_code,
         cio_stats.logit(e.pct / 100) AS logit_pct,
         cio_stats.se_logit(e.pct_lci, e.pct_uci) AS se_logit,
         e.release_id
    FROM coverage_estimate e
    JOIN ref_geography g ON g.geo_name = e.geo_name
   WHERE e.is_current = 'Y'
),
n AS (
  SELECT ref_year, cohort_code, gender_code, antigen,
         pct AS pct_canada, logit_pct AS logit_ca, se_logit AS se_ca
    FROM c WHERE geo_code = 'CA'
),
z AS (
  SELECT c.*, n.pct_canada,
         CASE WHEN c.geo_level <> 'National' THEN c.pct - n.pct_canada END AS gap_vs_canada_pp,
         CASE WHEN c.geo_level <> 'National'
              THEN (c.logit_pct - n.logit_ca) / SQRT(POWER(c.se_logit, 2) + POWER(n.se_ca, 2)) END AS z_vs_canada,
         CASE WHEN c.geo_level <> 'National' AND c.pct IS NOT NULL THEN
           RANK() OVER (PARTITION BY c.ref_year, c.cohort_code, c.gender_code, c.antigen,
                                     CASE WHEN c.geo_level = 'National' OR c.pct IS NULL THEN 0 ELSE 1 END
                        ORDER BY c.pct DESC)
         END AS rank_among_jurisdictions
    FROM c
    LEFT JOIN n ON n.ref_year = c.ref_year AND n.cohort_code = c.cohort_code
               AND n.gender_code = c.gender_code AND n.antigen = c.antigen
)
SELECT z.*, cio_stats.sig(z.z_vs_canada) AS sig_vs_canada FROM z;

CREATE OR REPLACE VIEW v_flu_tests AS
WITH s AS (
  SELECT e.ref_year, g.geo_code, g.geo_level, e.age_code, e.sex_code, e.persons,
         e.pct, e.pct_lci, e.pct_uci, NVL(e.status_code, 'OK') AS quality_code,
         e.sig_canada_statcan, e.sig_prev_statcan, e.sig_rest_statcan,
         e.pct / 100 AS p,
         cio_stats.var_p(e.pct, e.pct_lci, e.pct_uci) AS var_p,
         CASE WHEN e.pct > 0 THEN e.persons / (e.pct / 100) END AS pop
    FROM flu_estimate e
    JOIN ref_geography g ON g.geo_name = e.geo_name
   WHERE e.is_current = 'Y'
),
ca AS (
  SELECT ref_year, age_code, sex_code, p AS p_ca, var_p AS var_ca, pop AS pop_ca
    FROM s WHERE geo_code = 'CAXT'
),
j AS (
  SELECT s.*, ca.p_ca, ca.var_ca, s.pop / ca.pop_ca AS w,
         LAG(s.p)     OVER (PARTITION BY s.geo_code, s.age_code, s.sex_code ORDER BY s.ref_year) AS p_prev,
         LAG(s.var_p) OVER (PARTITION BY s.geo_code, s.age_code, s.sex_code ORDER BY s.ref_year) AS var_prev
    FROM s
    LEFT JOIN ca ON ca.ref_year = s.ref_year AND ca.age_code = s.age_code AND ca.sex_code = s.sex_code
),
z AS (
  SELECT j.*,
         CASE WHEN geo_level = 'Province' THEN (p - p_ca) / SQRT(var_p + var_ca) END AS z_canada_naive,
         CASE WHEN geo_level = 'Province' AND var_p + var_ca - 2 * w * var_p > 0
              THEN (p - p_ca) / SQRT(var_p + var_ca - 2 * w * var_p) END AS z_canada_overlap,
         -- Rest of Canada: p_CA = w p + (1 - w) p_rest with independent provinces.
         CASE WHEN geo_level = 'Province' AND var_ca - w * w * var_p > 0
              THEN (p - (p_ca - w * p) / (1 - w))
                   / SQRT(var_p + (var_ca - w * w * var_p) / POWER(1 - w, 2)) END AS z_rest,
         CASE WHEN p_prev IS NOT NULL THEN (p - p_prev) / SQRT(var_p + var_prev) END AS z_prev
    FROM j
)
SELECT z.*,
       cio_stats.sig(z_canada_naive)   AS sig_canada_naive,
       cio_stats.sig(z_canada_overlap) AS sig_canada_overlap,
       cio_stats.sig(z_rest)           AS sig_rest,
       cio_stats.sig(z_prev)           AS sig_prev
  FROM z;

-- Release history: every version of an estimate, with the release that
-- carried it and the one that replaced it.
CREATE OR REPLACE VIEW v_coverage_history AS
SELECT e.ref_year, g.geo_code, e.cohort_code, e.gender_code, e.antigen, e.pct, e.pct_lci, e.pct_uci,
       e.status_code, e.is_current,
       r.release_id, r.publisher_release, r.loaded_at,
       e.closed_by_release
  FROM coverage_estimate e
  JOIN ref_geography g ON g.geo_name = e.geo_name
  JOIN source_release r ON r.release_id = e.release_id;

EXIT
