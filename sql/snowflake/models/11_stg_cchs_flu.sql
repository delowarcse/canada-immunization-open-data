-- STAGING.STG_CCHS_FLU
-- One row per year x geography x age group x sex for "Influenza immunization
-- in the past 12 months". Keeps StatCan's own significance flags so the
-- reconstructed tests downstream can be scored against them.
CREATE OR REPLACE TABLE STAGING.STG_CCHS_FLU AS
SELECT
    TRY_TO_NUMBER(REF_DATE)::INTEGER AS REF_YEAR,
    GEO                              AS GEO_NAME,
    CASE AGE_GROUP
        WHEN '12 to 17 years'           THEN 'A12_17'
        WHEN '18 to 34 years'           THEN 'A18_34'
        WHEN '35 to 49 years'           THEN 'A35_49'
        WHEN '50 to 64 years'           THEN 'A50_64'
        WHEN '65 years and over'        THEN 'A65P'
        WHEN 'Total, 12 years and over' THEN 'T12P'
        WHEN 'Total, 18 years and over' THEN 'T18P'
    END                              AS AGE_CODE,
    AGE_GROUP,
    CASE SEX WHEN 'Both sexes' THEN 'T' WHEN 'Males' THEN 'M' WHEN 'Females' THEN 'F' END AS SEX_CODE,
    MAX(IFF(CHARACTERISTICS = 'Number of persons', TRY_TO_DOUBLE(VALUE), NULL))                                   AS PERSONS,
    MAX(IFF(CHARACTERISTICS = 'Low 95% confidence interval, number of persons', TRY_TO_DOUBLE(VALUE), NULL))      AS PERSONS_LCI,
    MAX(IFF(CHARACTERISTICS = 'High 95% confidence interval, number of persons', TRY_TO_DOUBLE(VALUE), NULL))     AS PERSONS_UCI,
    MAX(IFF(CHARACTERISTICS = 'Percent', TRY_TO_DOUBLE(VALUE), NULL))                                             AS PCT,
    MAX(IFF(CHARACTERISTICS = 'Low 95% confidence interval, percent', TRY_TO_DOUBLE(VALUE), NULL))                AS PCT_LCI,
    MAX(IFF(CHARACTERISTICS = 'High 95% confidence interval, percent', TRY_TO_DOUBLE(VALUE), NULL))               AS PCT_UCI,
    MAX(IFF(CHARACTERISTICS = 'Statistically different from previous reference period',
            TRY_TO_NUMBER(VALUE), NULL))::INTEGER                                                                  AS SIG_PREV_STATCAN,
    MAX(IFF(CHARACTERISTICS = 'Statistically different from the Canada (excluding territories) rate',
            TRY_TO_NUMBER(VALUE), NULL))::INTEGER                                                                  AS SIG_CANADA_STATCAN,
    MAX(IFF(CHARACTERISTICS = 'Statistically different from the rest of Canada',
            TRY_TO_NUMBER(VALUE), NULL))::INTEGER                                                                  AS SIG_REST_STATCAN,
    MAX(IFF(CHARACTERISTICS = 'Percent', NULLIF(TRIM(STATUS), ''), NULL))                                         AS STATUS_CODE,
    COUNT(*)                         AS N_SOURCE_ROWS
FROM RAW.STATCAN_13100096_FLU
WHERE INDICATORS = 'Influenza immunization in the past 12 months'
GROUP BY 1, 2, 3, 4, 5;
