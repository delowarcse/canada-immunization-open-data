-- =============================================================================
-- 05_pkg_cio_quality.sql  -  run as CIO (after the views it reads)
--
-- Scores the tests re-derived in V_FLU_TESTS against the flags Statistics
-- Canada publishes: agreement and Cohen's kappa over the 3 x 3 table of
-- codes -1 (lower), 0 (no difference), 1 (higher).
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON VERIFY OFF

CREATE OR REPLACE PACKAGE cio_quality AUTHID DEFINER AS
  PROCEDURE score_flags;
END cio_quality;
/

CREATE OR REPLACE PACKAGE BODY cio_quality AS

  TYPE t_pairs IS TABLE OF NUMBER;

  PROCEDURE score_one(p_name VARCHAR2, p_ref t_pairs, p_ours t_pairs) IS
    TYPE t_mat IS TABLE OF PLS_INTEGER INDEX BY PLS_INTEGER;
    l_m        t_mat;    -- index (ref + 1) * 3 + (ours + 1)
    l_n        PLS_INTEGER := p_ref.COUNT;
    l_agree    PLS_INTEGER := 0;
    l_missed   PLS_INTEGER := 0;
    l_extra    PLS_INTEGER := 0;
    l_opposite PLS_INTEGER := 0;
    l_po       NUMBER;
    l_pe       NUMBER := 0;
    l_kappa    NUMBER;
  BEGIN
    FOR k IN 0 .. 8 LOOP l_m(k) := 0; END LOOP;
    FOR i IN 1 .. l_n LOOP
      l_m((p_ref(i) + 1) * 3 + p_ours(i) + 1) := l_m((p_ref(i) + 1) * 3 + p_ours(i) + 1) + 1;
      IF p_ref(i) = p_ours(i) THEN l_agree := l_agree + 1; END IF;
      IF p_ref(i) <> 0 AND p_ours(i) = 0 THEN l_missed := l_missed + 1; END IF;
      IF p_ref(i) = 0 AND p_ours(i) <> 0 THEN l_extra := l_extra + 1; END IF;
      IF p_ref(i) * p_ours(i) < 0 THEN l_opposite := l_opposite + 1; END IF;
    END LOOP;
    l_po := l_agree / l_n;
    FOR a IN 0 .. 2 LOOP
      l_pe := l_pe + (l_m(a * 3) + l_m(a * 3 + 1) + l_m(a * 3 + 2))   -- StatCan marginal
                   * (l_m(a) + l_m(3 + a) + l_m(6 + a)) / (l_n * l_n); -- re-derived marginal
    END LOOP;
    l_kappa := (l_po - l_pe) / (1 - l_pe);

    MERGE INTO flag_agreement f
    USING (SELECT p_name AS test_name FROM dual) s ON (f.test_name = s.test_name)
    WHEN MATCHED THEN UPDATE SET f.cells = l_n, f.agree = l_agree, f.missed = l_missed,
                                 f.extra = l_extra, f.opposite = l_opposite, f.kappa = l_kappa
    WHEN NOT MATCHED THEN INSERT (test_name, cells, agree, missed, extra, opposite, kappa)
                          VALUES (p_name, l_n, l_agree, l_missed, l_extra, l_opposite, l_kappa);
  END;

  PROCEDURE score_flags IS
    l_ref  t_pairs;
    l_ours t_pairs;
  BEGIN
    SELECT sig_canada_statcan, sig_canada_naive BULK COLLECT INTO l_ref, l_ours
      FROM v_flu_tests WHERE sig_canada_statcan IS NOT NULL AND sig_canada_naive IS NOT NULL;
    score_one('canada_naive', l_ref, l_ours);

    SELECT sig_canada_statcan, sig_canada_overlap BULK COLLECT INTO l_ref, l_ours
      FROM v_flu_tests WHERE sig_canada_statcan IS NOT NULL AND sig_canada_overlap IS NOT NULL;
    score_one('canada_overlap', l_ref, l_ours);

    SELECT sig_rest_statcan, sig_rest BULK COLLECT INTO l_ref, l_ours
      FROM v_flu_tests WHERE sig_rest_statcan IS NOT NULL AND sig_rest IS NOT NULL;
    score_one('rest_of_canada', l_ref, l_ours);

    SELECT sig_prev_statcan, sig_prev BULK COLLECT INTO l_ref, l_ours
      FROM v_flu_tests WHERE sig_prev_statcan IS NOT NULL AND sig_prev IS NOT NULL;
    score_one('previous_year', l_ref, l_ours);

    cio_stats.log_msg('score_flags', 'scored 4 tests against Statistics Canada flags');
  END;

END cio_quality;
/

SHOW ERRORS PACKAGE BODY cio_quality
EXIT
