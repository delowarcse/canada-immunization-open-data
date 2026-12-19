-- =============================================================================
-- 01_tables.sql  -  run as CIO
--
-- External tables over the committed publisher snapshots (no copy, no
-- client loader), and versioned target tables. Each source release is a row
-- in SOURCE_RELEASE. Estimates are type-2 history: a revised value closes
-- the current row and opens a new one, so any published number can be traced
-- to the release that carried it.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON VERIFY OFF

-- Statistics Canada full-table CSVs (18 columns, every field quoted).
CREATE TABLE ext_statcan_13100870 (
  ref_date VARCHAR2(10), geo VARCHAR2(100), dguid VARCHAR2(30), target_population VARCHAR2(200),
  sex VARCHAR2(30), antigen VARCHAR2(200), characteristics VARCHAR2(200), uom VARCHAR2(50),
  uom_id VARCHAR2(10), scalar_factor VARCHAR2(20), scalar_id VARCHAR2(10), vector VARCHAR2(20),
  coordinate VARCHAR2(30), value VARCHAR2(30), status VARCHAR2(5), symbol VARCHAR2(5),
  terminated VARCHAR2(5), decimals VARCHAR2(5)
)
ORGANIZATION EXTERNAL (
  TYPE oracle_loader DEFAULT DIRECTORY cio_raw
  ACCESS PARAMETERS (
    RECORDS DELIMITED BY NEWLINE CHARACTERSET AL32UTF8 SKIP 1
    BADFILE cio_log:'cnics.bad' LOGFILE cio_log:'cnics.log'
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
    MISSING FIELD VALUES ARE NULL
    ( ref_date, geo, dguid, target_population CHAR(200), sex, antigen CHAR(200),
      characteristics CHAR(200), uom, uom_id, scalar_factor, scalar_id, vector, coordinate,
      value, status, symbol, terminated, decimals )
  )
  LOCATION ('statcan_13100870.csv')
) REJECT LIMIT 0;

CREATE TABLE ext_statcan_13100096_flu (
  ref_date VARCHAR2(10), geo VARCHAR2(100), dguid VARCHAR2(30), age_group VARCHAR2(60),
  sex VARCHAR2(30), indicators VARCHAR2(200), characteristics VARCHAR2(200), uom VARCHAR2(50),
  uom_id VARCHAR2(10), scalar_factor VARCHAR2(20), scalar_id VARCHAR2(10), vector VARCHAR2(20),
  coordinate VARCHAR2(30), value VARCHAR2(30), status VARCHAR2(5), symbol VARCHAR2(5),
  terminated VARCHAR2(5), decimals VARCHAR2(5)
)
ORGANIZATION EXTERNAL (
  TYPE oracle_loader DEFAULT DIRECTORY cio_raw
  ACCESS PARAMETERS (
    RECORDS DELIMITED BY NEWLINE CHARACTERSET AL32UTF8 SKIP 1
    BADFILE cio_log:'cchs.bad' LOGFILE cio_log:'cchs.log'
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
    MISSING FIELD VALUES ARE NULL
    ( ref_date, geo, dguid, age_group, sex, indicators CHAR(200), characteristics CHAR(200),
      uom, uom_id, scalar_factor, scalar_id, vector, coordinate, value, status, symbol,
      terminated, decimals )
  )
  LOCATION ('statcan_13100096_flu.csv')
) REJECT LIMIT 0;

CREATE TABLE ext_phac_cndss (
  disease VARCHAR2(200), year VARCHAR2(10), cases VARCHAR2(20), rate VARCHAR2(20)
)
ORGANIZATION EXTERNAL (
  TYPE oracle_loader DEFAULT DIRECTORY cio_raw
  ACCESS PARAMETERS (
    RECORDS DELIMITED BY NEWLINE CHARACTERSET AL32UTF8 SKIP 1
    BADFILE cio_log:'cndss.bad' LOGFILE cio_log:'cndss.log'
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
    MISSING FIELD VALUES ARE NULL
    ( disease CHAR(200), year, cases, rate )
  )
  LOCATION ('phac_cndss_vpd.csv')
) REJECT LIMIT 0;

-- Releases --------------------------------------------------------------------
CREATE TABLE source_release (
  release_id      NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  source_key      VARCHAR2(20) NOT NULL,
  snapshot_sha256 VARCHAR2(64) NOT NULL,
  publisher_release VARCHAR2(30),
  loaded_at       TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
  rows_read       NUMBER,
  rows_inserted   NUMBER,
  rows_revised    NUMBER,
  rows_withdrawn  NUMBER,
  rows_unchanged  NUMBER,
  CONSTRAINT source_release_key_ck CHECK (source_key IN ('cnics', 'cchs_flu', 'cndss'))
);

CREATE TABLE ref_geography (
  geo_name  VARCHAR2(60) PRIMARY KEY,
  geo_code  VARCHAR2(4)  NOT NULL UNIQUE,
  geo_level VARCHAR2(10) NOT NULL CHECK (geo_level IN ('National', 'Province', 'Territory'))
);

-- Staging: the pivoted release being loaded (one row per estimate). --------------
CREATE TABLE stg_coverage (
  ref_year NUMBER(4), geo_name VARCHAR2(60), cohort_code VARCHAR2(5), gender_code VARCHAR2(1),
  antigen VARCHAR2(200), pct NUMBER, pct_lci NUMBER, pct_uci NUMBER, status_code VARCHAR2(2),
  n_source_rows NUMBER
);

CREATE TABLE stg_flu (
  ref_year NUMBER(4), geo_name VARCHAR2(60), age_code VARCHAR2(6), sex_code VARCHAR2(1),
  persons NUMBER, persons_lci NUMBER, persons_uci NUMBER, pct NUMBER, pct_lci NUMBER, pct_uci NUMBER,
  sig_canada_statcan NUMBER(2), sig_prev_statcan NUMBER(2), sig_rest_statcan NUMBER(2),
  status_code VARCHAR2(2), n_source_rows NUMBER
);

-- Versioned estimates -----------------------------------------------------------
CREATE TABLE coverage_estimate (
  estimate_id   NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ref_year      NUMBER(4)     NOT NULL,
  geo_name      VARCHAR2(60)  NOT NULL REFERENCES ref_geography,
  cohort_code   VARCHAR2(5)   NOT NULL,
  gender_code   VARCHAR2(1)   NOT NULL,
  antigen       VARCHAR2(200) NOT NULL,
  pct           NUMBER CHECK (pct BETWEEN 0 AND 100),
  pct_lci       NUMBER,
  pct_uci       NUMBER,
  status_code   VARCHAR2(2),
  row_hash      RAW(32)       NOT NULL,
  release_id    NUMBER        NOT NULL REFERENCES source_release,
  closed_by_release NUMBER    REFERENCES source_release,
  is_current    CHAR(1) DEFAULT 'Y' NOT NULL CHECK (is_current IN ('Y', 'N')),
  CONSTRAINT coverage_ci_ck CHECK (pct IS NULL OR (pct_lci <= pct AND pct <= pct_uci))
);
-- Exactly one current version per estimate: a unique index on the key that
-- only indexes current rows (NULL keys are not indexed).
CREATE UNIQUE INDEX coverage_current_uk ON coverage_estimate (
  CASE is_current WHEN 'Y' THEN ref_year END, CASE is_current WHEN 'Y' THEN geo_name END,
  CASE is_current WHEN 'Y' THEN cohort_code END, CASE is_current WHEN 'Y' THEN gender_code END,
  CASE is_current WHEN 'Y' THEN antigen END);

CREATE TABLE flu_estimate (
  estimate_id   NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ref_year      NUMBER(4)    NOT NULL,
  geo_name      VARCHAR2(60) NOT NULL REFERENCES ref_geography,
  age_code      VARCHAR2(6)  NOT NULL,
  sex_code      VARCHAR2(1)  NOT NULL,
  persons       NUMBER,
  pct           NUMBER CHECK (pct BETWEEN 0 AND 100),
  pct_lci       NUMBER,
  pct_uci       NUMBER,
  sig_canada_statcan NUMBER(2),
  sig_prev_statcan   NUMBER(2),
  sig_rest_statcan   NUMBER(2),
  status_code   VARCHAR2(2),
  row_hash      RAW(32)      NOT NULL,
  release_id    NUMBER       NOT NULL REFERENCES source_release,
  closed_by_release NUMBER   REFERENCES source_release,
  is_current    CHAR(1) DEFAULT 'Y' NOT NULL CHECK (is_current IN ('Y', 'N'))
);
CREATE UNIQUE INDEX flu_current_uk ON flu_estimate (
  CASE is_current WHEN 'Y' THEN ref_year END, CASE is_current WHEN 'Y' THEN geo_name END,
  CASE is_current WHEN 'Y' THEN age_code END, CASE is_current WHEN 'Y' THEN sex_code END);

CREATE TABLE vpd_cases (
  disease   VARCHAR2(100) NOT NULL,
  ref_year  NUMBER(4)     NOT NULL,
  cases     NUMBER CHECK (cases >= 0),
  rate_per_100k NUMBER,
  release_id NUMBER NOT NULL REFERENCES source_release,
  CONSTRAINT vpd_cases_pk PRIMARY KEY (disease, ref_year)
);

-- The release being merged, with a SHA-256 hash of the values that make a
-- revision. Rows with no estimate for the cycle ('..') are not loaded;
-- suppressed rows ('F', 'x') are, so suppression is visible.
CREATE OR REPLACE VIEW v_stg_coverage AS
SELECT s.*,
       STANDARD_HASH(s.pct || '|' || s.pct_lci || '|' || s.pct_uci || '|' || s.status_code, 'SHA256') AS row_hash
  FROM stg_coverage s
 WHERE s.pct IS NOT NULL OR s.status_code IN ('F', 'x');

CREATE OR REPLACE VIEW v_stg_flu AS
SELECT s.*,
       STANDARD_HASH(s.persons || '|' || s.pct || '|' || s.pct_lci || '|' || s.pct_uci || '|' ||
                     s.sig_canada_statcan || '|' || s.sig_prev_statcan || '|' || s.sig_rest_statcan || '|' ||
                     s.status_code, 'SHA256') AS row_hash
  FROM stg_flu s
 WHERE s.pct IS NOT NULL OR s.status_code IN ('F', 'x');

-- Statistical results, written by PL/SQL. -----------------------------------------
CREATE TABLE flag_agreement (
  test_name   VARCHAR2(30) PRIMARY KEY,
  cells       NUMBER, agree NUMBER, missed NUMBER, extra NUMBER, opposite NUMBER, kappa NUMBER
);

CREATE TABLE test_result (
  test_name VARCHAR2(80) PRIMARY KEY,
  passed    CHAR(1) NOT NULL CHECK (passed IN ('Y', 'N')),
  detail    VARCHAR2(4000)
);

CREATE TABLE run_log (
  log_id    NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  logged_at TIMESTAMP DEFAULT SYSTIMESTAMP,
  step      VARCHAR2(60),
  message   VARCHAR2(4000)
);

EXIT
