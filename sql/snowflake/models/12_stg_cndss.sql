-- STAGING.STG_CNDSS
-- Annual national counts and rates. 'N/A' and '' become NULL. Disease names
-- are trimmed (the publisher's file has trailing spaces). The rate's
-- denominator excludes provinces that did not report the disease that year,
-- so cases / rate recovers the population under surveillance. Models of the
-- counts use it as the exposure offset.
CREATE OR REPLACE TABLE STAGING.STG_CNDSS AS
SELECT
    TRIM(REGEXP_REPLACE(DISEASE, '<[^>]+>', ''))          AS DISEASE,
    TRY_TO_NUMBER(YEAR)::INTEGER                           AS REF_YEAR,
    TRY_TO_NUMBER(NUMBER_OF_REPORTED_CASES)::INTEGER       AS CASES,
    TRY_TO_DOUBLE(RATE_PER_100000_POPULATION)              AS RATE_PER_100K,
    IFF(NUMBER_OF_REPORTED_CASES = 'N/A', 'N/A', NULL)     AS CASES_FLAG,
    CASE RATE_PER_100000_POPULATION WHEN 'N/A' THEN 'N/A' WHEN '' THEN 'BLANK' END AS RATE_FLAG,
    DISEASE <> TRIM(DISEASE)                               AS NAME_HAD_WHITESPACE
FROM RAW.PHAC_CNDSS;
