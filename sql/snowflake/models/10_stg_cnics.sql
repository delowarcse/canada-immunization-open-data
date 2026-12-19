-- STAGING.STG_CNICS
-- One row per year x geography x cohort x gender x antigen. The publisher's
-- long format, with three "Characteristics" rows per estimate, is pivoted into
-- estimate and 95% limits. STATUS is kept and decoded.
CREATE OR REPLACE TABLE STAGING.STG_CNICS AS
SELECT
    TRY_TO_NUMBER(REF_DATE)::INTEGER                                   AS REF_YEAR,
    GEO                                                                AS GEO_NAME,
    CASE TARGET_POPULATION
        WHEN 'Recommended vaccines for 2-year-old children'  THEN 'AGE02'
        WHEN 'Recommended vaccines for 7-year-old children'  THEN 'AGE07'
        WHEN 'Recommended vaccines for 14-year-old children' THEN 'AGE14'
        WHEN 'Recommended vaccines for 17-year-old children' THEN 'AGE17'
        WHEN 'Recommended vaccines during pregnancy'         THEN 'PREG'
    END                                                                AS COHORT_CODE,
    CASE SEX WHEN 'Total - Gender' THEN 'T' WHEN 'Men+' THEN 'M' WHEN 'Women+' THEN 'W' END AS GENDER_CODE,
    ANTIGEN_OR_VACCINE                                                 AS ANTIGEN,
    MAX(IFF(CHARACTERISTICS = 'Percentage vaccinated', TRY_TO_DOUBLE(VALUE), NULL))                    AS PCT,
    MAX(IFF(CHARACTERISTICS LIKE 'Low 95%', TRY_TO_DOUBLE(VALUE), NULL))                              AS PCT_LCI,
    MAX(IFF(CHARACTERISTICS LIKE 'High 95%', TRY_TO_DOUBLE(VALUE), NULL))                             AS PCT_UCI,
    MAX(IFF(CHARACTERISTICS = 'Percentage vaccinated', NULLIF(TRIM(STATUS), ''), NULL))               AS STATUS_CODE,
    COUNT(*)                                                           AS N_SOURCE_ROWS
FROM RAW.STATCAN_13100870
GROUP BY 1, 2, 3, 4, 5;
