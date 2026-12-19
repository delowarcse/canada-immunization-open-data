-- MARTS.FCT_CHILD_COVERAGE
-- cNICS coverage estimates with standard errors recovered from the published
-- 95% limits. The limits are symmetric on the logit scale (checked in
-- tests/test_contracts.py), so SE(logit p) = (logit U - logit L) / (2 x 1.96)
-- is exact up to the publisher's one-decimal rounding.
--
-- Rows with STATUS '..' (no estimate for that cycle) are dropped. 'F' and 'x'
-- rows are kept with a NULL estimate so they stay visible as suppressed.
-- Comparisons with Canada treat the two estimates as independent. Because a
-- province is part of Canada, this is conservative; the CCHS fact below shows
-- the overlap correction, which needs population shares cNICS does not publish.
CREATE OR REPLACE TABLE MARTS.FCT_CHILD_COVERAGE AS
WITH S AS (
    SELECT
        S.*,
        COALESCE(S.STATUS_CODE, 'OK') AS QUALITY_CODE,
        IFF(S.PCT > 0 AND S.PCT < 100, LN(S.PCT / (100 - S.PCT)), NULL) AS LOGIT_PCT,
        IFF(S.PCT_LCI > 0 AND S.PCT_UCI < 100,
            (LN(S.PCT_UCI / (100 - S.PCT_UCI)) - LN(S.PCT_LCI / (100 - S.PCT_LCI))) / (2 * 1.959963984540054),
            NULL) AS SE_LOGIT
    FROM STAGING.STG_CNICS S
    WHERE S.PCT IS NOT NULL OR S.STATUS_CODE IN ('F', 'x')
),
N AS (
    SELECT REF_YEAR, COHORT_CODE, GENDER_CODE, ANTIGEN,
           PCT AS PCT_CANADA, LOGIT_PCT AS LOGIT_CANADA, SE_LOGIT AS SE_LOGIT_CANADA
    FROM S
    WHERE GEO_NAME = 'Canada'
),
J AS (
    SELECT
        S.REF_YEAR, G.GEO_CODE, G.GEO_LEVEL, S.COHORT_CODE, S.GENDER_CODE, S.ANTIGEN,
        S.PCT, S.PCT_LCI, S.PCT_UCI, S.QUALITY_CODE,
        S.LOGIT_PCT, S.SE_LOGIT,
        -- Effective sample size: p(1-p) / Var(p), with Var(p) from the delta method.
        IFF(S.SE_LOGIT > 0,
            1 / (SQUARE(S.SE_LOGIT) * (S.PCT / 100) * (1 - S.PCT / 100)),
            NULL) AS N_EFFECTIVE,
        N.PCT_CANADA,
        IFF(G.GEO_LEVEL <> 'National', S.PCT - N.PCT_CANADA, NULL) AS GAP_VS_CANADA_PP,
        IFF(G.GEO_LEVEL <> 'National',
            (S.LOGIT_PCT - N.LOGIT_CANADA) / SQRT(SQUARE(S.SE_LOGIT) + SQUARE(N.SE_LOGIT_CANADA)),
            NULL) AS Z_VS_CANADA,
        GL.GOAL_PCT,
        GL.GOAL_ROLE
    FROM S
    JOIN MARTS.DIM_GEOGRAPHY G ON G.GEO_NAME = S.GEO_NAME
    LEFT JOIN N
      ON N.REF_YEAR = S.REF_YEAR AND N.COHORT_CODE = S.COHORT_CODE
     AND N.GENDER_CODE = S.GENDER_CODE AND N.ANTIGEN = S.ANTIGEN
    LEFT JOIN MARTS.DIM_COVERAGE_GOAL GL
      ON GL.COHORT_CODE = S.COHORT_CODE AND GL.ANTIGEN = S.ANTIGEN
)
SELECT
    J.*,
    CASE WHEN J.Z_VS_CANADA IS NULL THEN NULL
         WHEN ABS(J.Z_VS_CANADA) > 1.959963984540054 THEN SIGN(J.Z_VS_CANADA)::INTEGER
         ELSE 0 END                                                   AS SIG_VS_CANADA,
    IFF(J.GOAL_PCT IS NULL OR J.PCT IS NULL, NULL, J.PCT >= J.GOAL_PCT) AS MEETS_GOAL,
    J.PCT - J.GOAL_PCT                                                AS GAP_TO_GOAL_PP,
    IFF(J.GEO_LEVEL = 'National' OR J.PCT IS NULL, NULL,
        RANK() OVER (PARTITION BY J.REF_YEAR, J.COHORT_CODE, J.GENDER_CODE, J.ANTIGEN,
                                  IFF(J.GEO_LEVEL = 'National' OR J.PCT IS NULL, 0, 1)
                     ORDER BY J.PCT DESC))                            AS RANK_AMONG_JURISDICTIONS
FROM J;
