-- =============================================================================
-- 02_pkg_cio_stats.sql  -  run as CIO
--
-- Statistics for published aggregate estimates, in PL/SQL. These functions
-- are a third, independent implementation (after the Snowflake SQL and R) of
-- standard-error recovery from 95% limits and the tests built on it.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON VERIFY OFF

CREATE OR REPLACE PACKAGE cio_stats AUTHID DEFINER AS
  c_z975 CONSTANT NUMBER := 1.959963984540054;

  FUNCTION logit(p NUMBER) RETURN NUMBER DETERMINISTIC;
  -- SE on the logit scale from limits in percent; NULL at 0 or 100.
  FUNCTION se_logit(p_lci NUMBER, p_uci NUMBER) RETURN NUMBER DETERMINISTIC;
  -- Variance of a proportion (0-1) by the delta method.
  FUNCTION var_p(p_pct NUMBER, p_lci NUMBER, p_uci NUMBER) RETURN NUMBER DETERMINISTIC;
  -- -1, 0 or 1 for a two-sided test at 5%.
  FUNCTION sig(p_z NUMBER) RETURN NUMBER DETERMINISTIC;

  PROCEDURE log_msg(p_step VARCHAR2, p_message VARCHAR2);
END cio_stats;
/

CREATE OR REPLACE PACKAGE BODY cio_stats AS

  FUNCTION logit(p NUMBER) RETURN NUMBER DETERMINISTIC IS
  BEGIN
    IF p IS NULL OR p <= 0 OR p >= 1 THEN RETURN NULL; END IF;
    RETURN LN(p / (1 - p));
  END;

  FUNCTION se_logit(p_lci NUMBER, p_uci NUMBER) RETURN NUMBER DETERMINISTIC IS
  BEGIN
    IF p_lci IS NULL OR p_uci IS NULL OR p_lci <= 0 OR p_uci >= 100 THEN RETURN NULL; END IF;
    RETURN (logit(p_uci / 100) - logit(p_lci / 100)) / (2 * c_z975);
  END;

  FUNCTION var_p(p_pct NUMBER, p_lci NUMBER, p_uci NUMBER) RETURN NUMBER DETERMINISTIC IS
    l_p NUMBER := p_pct / 100;
  BEGIN
    RETURN POWER(se_logit(p_lci, p_uci) * l_p * (1 - l_p), 2);
  END;

  FUNCTION sig(p_z NUMBER) RETURN NUMBER DETERMINISTIC IS
  BEGIN
    IF p_z IS NULL THEN RETURN NULL; END IF;
    RETURN CASE WHEN ABS(p_z) > c_z975 THEN SIGN(p_z) ELSE 0 END;
  END;

  PROCEDURE log_msg(p_step VARCHAR2, p_message VARCHAR2) IS
    PRAGMA AUTONOMOUS_TRANSACTION;  -- the log survives a rollback of the caller
  BEGIN
    INSERT INTO run_log (step, message) VALUES (p_step, SUBSTR(p_message, 1, 4000));
    COMMIT;
  END;

END cio_stats;
/

SHOW ERRORS PACKAGE BODY cio_stats
EXIT
