-- MARTS.FCT_VPD_CASES
-- National notifiable disease counts for vaccine-preventable diseases, with
-- the population under surveillance (cases / rate) and the five-year rolling
-- mean the 2025 mumps reduction target is defined on.
CREATE OR REPLACE TABLE MARTS.FCT_VPD_CASES AS
SELECT
    S.DISEASE,
    S.REF_YEAR,
    S.CASES,
    S.RATE_PER_100K,
    S.CASES_FLAG,
    S.RATE_FLAG,
    -- PHAC's guide: congenital rubella syndrome rates are per 100,000 live births.
    IFF(S.DISEASE = 'Congenital Rubella Syndrome', 'Live births', 'Population') AS DENOMINATOR,
    IFF(S.RATE_PER_100K > 0, S.CASES * 100000.0 / S.RATE_PER_100K, NULL) AS SURVEILLED_POPULATION,
    AVG(S.CASES) OVER (PARTITION BY S.DISEASE ORDER BY S.REF_YEAR
                       ROWS BETWEEN 4 PRECEDING AND CURRENT ROW)       AS CASES_5Y_MEAN,
    COUNT(S.CASES) OVER (PARTITION BY S.DISEASE ORDER BY S.REF_YEAR
                         ROWS BETWEEN 4 PRECEDING AND CURRENT ROW)     AS CASES_5Y_N
FROM STAGING.STG_CNDSS S
WHERE S.REF_YEAR IS NOT NULL;

-- MARTS.MART_PROVINCE_SCORECARD
-- Latest published 2-year-old coverage per jurisdiction and antigen (both
-- genders), against the national goal. Feeds the Power BI scorecard page.
CREATE OR REPLACE TABLE MARTS.MART_PROVINCE_SCORECARD AS
SELECT
    F.GEO_CODE, F.ANTIGEN, F.REF_YEAR AS LATEST_YEAR,
    F.PCT, F.PCT_LCI, F.PCT_UCI, F.QUALITY_CODE, F.PCT_CANADA,
    F.GAP_VS_CANADA_PP, F.SIG_VS_CANADA, F.GOAL_PCT, F.MEETS_GOAL, F.GAP_TO_GOAL_PP,
    -- the goal is missed with confidence when even the upper limit is below it
    IFF(F.GOAL_PCT IS NULL, NULL, F.PCT_UCI < F.GOAL_PCT) AS BELOW_GOAL_95CI,
    F.RANK_AMONG_JURISDICTIONS
FROM MARTS.FCT_CHILD_COVERAGE F
WHERE F.COHORT_CODE = 'AGE02' AND F.GENDER_CODE = 'T' AND F.PCT IS NOT NULL
QUALIFY ROW_NUMBER() OVER (PARTITION BY F.GEO_CODE, F.ANTIGEN ORDER BY F.REF_YEAR DESC) = 1;
