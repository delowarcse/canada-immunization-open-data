-- MARTS.FCT_FLU
-- CCHS influenza immunization cells (province x year x age x sex), with
--   * the population each cell represents, PERSONS / PCT,
--   * the SE recovered from the published 95% limits on the logit scale,
--   * an effective sample size N_EFF = p(1-p) / Var(p), which lets survey
--     cells be modelled as binomial counts (R glm and SPSS LOGISTIC REGRESSION),
--   * three re-derived tests, each scored later against StatCan's own flag:
--       vs Canada, ignoring that the province is part of Canada;
--       vs Canada, with Cov(p_i, p_CA) = w_i Var(p_i), w_i = population share;
--       vs the previous published year.
CREATE OR REPLACE TABLE MARTS.FCT_FLU AS
WITH S AS (
    SELECT
        S.*,
        G.GEO_CODE, G.GEO_LEVEL,
        COALESCE(S.STATUS_CODE, 'OK') AS QUALITY_CODE,
        S.PCT / 100 AS P,
        IFF(S.PCT_LCI > 0 AND S.PCT_UCI < 100,
            (LN(S.PCT_UCI / (100 - S.PCT_UCI)) - LN(S.PCT_LCI / (100 - S.PCT_LCI))) / (2 * 1.959963984540054),
            NULL) AS SE_LOGIT
    FROM STAGING.STG_CCHS_FLU S
    JOIN MARTS.DIM_GEOGRAPHY G ON G.GEO_NAME = S.GEO_NAME
    WHERE S.PCT IS NOT NULL OR S.STATUS_CODE IN ('F', 'x')
),
V AS (
    SELECT
        S.*,
        IFF(S.PCT > 0, S.PERSONS / S.P, NULL)                  AS POPULATION_EST,
        SQUARE(S.SE_LOGIT * S.P * (1 - S.P))                   AS VAR_P,
        IFF(S.SE_LOGIT > 0, 1 / (SQUARE(S.SE_LOGIT) * S.P * (1 - S.P)), NULL) AS N_EFF
    FROM S
),
C AS (
    SELECT REF_YEAR, AGE_CODE, SEX_CODE, P AS P_CA, VAR_P AS VAR_P_CA, POPULATION_EST AS POP_CA
    FROM V WHERE GEO_CODE = 'CAXT'
),
J AS (
    SELECT
        V.*,
        C.P_CA, C.VAR_P_CA,
        V.POPULATION_EST / C.POP_CA AS POP_SHARE,
        LAG(V.REF_YEAR) OVER (PARTITION BY V.GEO_CODE, V.AGE_CODE, V.SEX_CODE ORDER BY V.REF_YEAR) AS PREV_YEAR,
        LAG(V.P)        OVER (PARTITION BY V.GEO_CODE, V.AGE_CODE, V.SEX_CODE ORDER BY V.REF_YEAR) AS P_PREV,
        LAG(V.VAR_P)    OVER (PARTITION BY V.GEO_CODE, V.AGE_CODE, V.SEX_CODE ORDER BY V.REF_YEAR) AS VAR_P_PREV
    FROM V
    LEFT JOIN C ON C.REF_YEAR = V.REF_YEAR AND C.AGE_CODE = V.AGE_CODE AND C.SEX_CODE = V.SEX_CODE
),
Z AS (
    SELECT
        J.*,
        IFF(J.GEO_LEVEL = 'Province',
            (J.P - J.P_CA) / SQRT(J.VAR_P + J.VAR_P_CA), NULL)                         AS Z_CANADA_NAIVE,
        IFF(J.GEO_LEVEL = 'Province' AND J.VAR_P + J.VAR_P_CA - 2 * J.POP_SHARE * J.VAR_P > 0,
            (J.P - J.P_CA) / SQRT(J.VAR_P + J.VAR_P_CA - 2 * J.POP_SHARE * J.VAR_P), NULL) AS Z_CANADA_OVERLAP,
        IFF(J.P_PREV IS NOT NULL,
            (J.P - J.P_PREV) / SQRT(J.VAR_P + J.VAR_P_PREV), NULL)                     AS Z_PREV
    FROM J
)
SELECT
    REF_YEAR, GEO_CODE, GEO_LEVEL, AGE_CODE, AGE_GROUP, SEX_CODE,
    PERSONS, PERSONS_LCI, PERSONS_UCI, PCT, PCT_LCI, PCT_UCI, QUALITY_CODE,
    POPULATION_EST, SE_LOGIT, VAR_P, N_EFF,
    ROUND(N_EFF * P)       AS VACC_EFF,
    ROUND(N_EFF * (1 - P)) AS UNVACC_EFF,
    P_CA * 100 AS PCT_CANADA, POP_SHARE, PREV_YEAR,
    Z_CANADA_NAIVE, Z_CANADA_OVERLAP, Z_PREV,
    CASE WHEN Z_CANADA_NAIVE IS NULL THEN NULL WHEN ABS(Z_CANADA_NAIVE) > 1.959963984540054 THEN SIGN(Z_CANADA_NAIVE)::INTEGER ELSE 0 END     AS SIG_CANADA_NAIVE,
    CASE WHEN Z_CANADA_OVERLAP IS NULL THEN NULL WHEN ABS(Z_CANADA_OVERLAP) > 1.959963984540054 THEN SIGN(Z_CANADA_OVERLAP)::INTEGER ELSE 0 END AS SIG_CANADA_OVERLAP,
    CASE WHEN Z_PREV IS NULL THEN NULL WHEN ABS(Z_PREV) > 1.959963984540054 THEN SIGN(Z_PREV)::INTEGER ELSE 0 END                             AS SIG_PREV,
    SIG_CANADA_STATCAN, SIG_PREV_STATCAN, SIG_REST_STATCAN
FROM Z;
