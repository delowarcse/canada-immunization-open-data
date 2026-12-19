"""Data contracts: checks every build runs before anything is exported.

Each check returns a row with how many records fail. ``error`` checks
stop the pipeline; ``warn`` checks are reported (some known publisher
quirks, such as trailing spaces in CNDSS disease names, are expected to
warn and are fixed in staging).
"""

from __future__ import annotations

import json
from dataclasses import asdict, dataclass

import duckdb
import pandas as pd
import sqlglot

from .sources import RAW_DIR
from .warehouse import MARTS, RAW_TABLES


@dataclass
class Check:
    name: str
    severity: str  # error | warn
    failures: int
    checked: int
    detail: str

    @property
    def passed(self) -> bool:
        return self.failures == 0


def _q(con, sql: str) -> tuple:
    """Run Snowflake-dialect SQL: transpiled for DuckDB, native on Snowflake."""
    if isinstance(con, duckdb.DuckDBPyConnection):
        return con.execute(sqlglot.transpile(sql, read="snowflake", write="duckdb")[0]).fetchone()
    cur = con.cursor()
    try:
        return cur.execute(sql).fetchone()
    finally:
        cur.close()


def _n(con, sql: str) -> int:
    return int(_q(con, sql)[0])


# Rounding bound for logit-scale symmetry: each of P, L, U is published to
# 0.1 percentage points, so each can be off by 0.05; d logit(x) = dx / (x(1-x)).
SYMMETRY_SQL = """
SELECT COUNT(*) AS n,
       COUNT_IF(ABS((LN(PCT_UCI/(100-PCT_UCI)) - LN(PCT/(100-PCT)))
                  - (LN(PCT/(100-PCT)) - LN(PCT_LCI/(100-PCT_LCI))))
                > 0.0005 * (1/(PCT_UCI/100*(1-PCT_UCI/100)) + 2/(PCT/100*(1-PCT/100))
                            + 1/(PCT_LCI/100*(1-PCT_LCI/100))) + 1e-9) AS bad
FROM {t}
WHERE PCT_LCI > 0 AND PCT_UCI < 100 AND PCT > 0 AND PCT < 100
"""


def run_contracts(con) -> list[Check]:
    checks: list[Check] = []
    add = checks.append
    manifest = json.loads((RAW_DIR / "manifest.json").read_text())

    for key, table in RAW_TABLES.items():
        got = _n(con, f"SELECT COUNT(*) FROM {table}")
        exp = manifest[key]["snapshot_rows"]
        add(Check(f"raw_rows_match_manifest[{key}]", "error", int(got != exp), 1, f"{got} loaded, {exp} expected"))

    # Every estimate arrives as complete sets of Characteristics rows.
    bad = _n(con, "SELECT COUNT(*) FROM STAGING.STG_CNICS WHERE N_SOURCE_ROWS <> 3")
    add(Check("cnics_three_characteristics_per_estimate", "error", bad,
              _n(con, "SELECT COUNT(*) FROM STAGING.STG_CNICS"), "estimate, low and high 95% limits"))
    bad = _n(con, "SELECT COUNT(*) FROM STAGING.STG_CCHS_FLU WHERE N_SOURCE_ROWS NOT BETWEEN 7 AND 9")
    add(Check("cchs_characteristics_per_cell", "error", bad,
              _n(con, "SELECT COUNT(*) FROM STAGING.STG_CCHS_FLU"), "7 to 9 characteristics per cell"))

    # Keys are unique in every exported mart.
    for name, keys in MARTS.items():
        k = ", ".join(keys)
        dup = _n(con, f"SELECT COUNT(*) FROM (SELECT {k} FROM MARTS.{name} GROUP BY {k} HAVING COUNT(*) > 1)")
        add(Check(f"unique_key[{name}]", "error", dup, _n(con, f"SELECT COUNT(*) FROM MARTS.{name}"), k))

    for t in ("MARTS.FCT_CHILD_COVERAGE", "MARTS.FCT_FLU"):
        bad = _n(con, f"SELECT COUNT(*) FROM {t} WHERE PCT < 0 OR PCT > 100 OR PCT_LCI < 0 OR PCT_UCI > 100")
        add(Check(f"percent_in_range[{t}]", "error", bad, _n(con, f"SELECT COUNT(*) FROM {t}"), "0 to 100"))
        bad = _n(con, f"SELECT COUNT(*) FROM {t} WHERE NOT (PCT_LCI <= PCT AND PCT <= PCT_UCI)")
        add(Check(f"estimate_inside_ci[{t}]", "error", bad,
                  _n(con, f"SELECT COUNT(*) FROM {t} WHERE PCT IS NOT NULL"), "L <= P <= U"))
        r = _q(con, SYMMETRY_SQL.format(t=t))
        add(Check(f"ci_symmetric_on_logit_scale[{t}]", "error", int(r[1]), int(r[0]),
                  "asymmetry within the bound implied by 0.1-point rounding; justifies SE recovery"))
        bad = _n(con, f"SELECT COUNT(*) FROM {t} WHERE PCT IS NULL AND QUALITY_CODE NOT IN ('F', 'x')")
        add(Check(f"missing_estimate_is_coded[{t}]", "error", bad,
                  _n(con, f"SELECT COUNT(*) FROM {t} WHERE PCT IS NULL"), "suppressed only as F or x"))
        e = _n(con, f"SELECT COUNT(*) FROM {t} WHERE QUALITY_CODE = 'E'")
        add(Check(f"use_with_caution_cells[{t}]", "warn", 0, e, f"{e} estimates flagged E (kept, labelled)"))

    # Nothing published is lost between staging and the facts.
    lost = _n(con, """SELECT COUNT(*) FROM STAGING.STG_CNICS S
                      LEFT JOIN MARTS.DIM_GEOGRAPHY G USING (GEO_NAME)
                      WHERE S.PCT IS NOT NULL AND G.GEO_CODE IS NULL""")
    add(Check("cnics_geography_conformed", "error", lost, 1, "every published geography is in DIM_GEOGRAPHY"))
    s = _n(con, "SELECT COUNT(*) FROM STAGING.STG_CNICS WHERE PCT IS NOT NULL OR STATUS_CODE IN ('F','x')")
    f = _n(con, "SELECT COUNT(*) FROM MARTS.FCT_CHILD_COVERAGE")
    add(Check("cnics_rows_reconcile", "error", abs(s - f), s, f"staging {s}, fact {f}"))

    # Canada lies within the range of its jurisdictions.
    bad = _n(con, """
        WITH P AS (SELECT REF_YEAR, COHORT_CODE, GENDER_CODE, ANTIGEN, MIN(PCT) LO, MAX(PCT) HI, COUNT(*) N
                   FROM MARTS.FCT_CHILD_COVERAGE WHERE GEO_LEVEL <> 'National' AND PCT IS NOT NULL
                   GROUP BY ALL HAVING COUNT(*) >= 10)
        SELECT COUNT(*) FROM P JOIN MARTS.FCT_CHILD_COVERAGE C USING (REF_YEAR, COHORT_CODE, GENDER_CODE, ANTIGEN)
        WHERE C.GEO_CODE = 'CA' AND (C.PCT < P.LO OR C.PCT > P.HI)""")
    add(Check("canada_within_jurisdiction_range", "error", bad, 1, "cNICS, cycles with 10+ jurisdictions"))

    # CCHS additivity: males + females = both sexes; age groups sum to 12+.
    sex = _q(con, """
        WITH W AS (SELECT REF_YEAR, GEO_CODE, AGE_CODE,
                          MAX(IFF(SEX_CODE='T', PERSONS, NULL)) T,
                          SUM(IFF(SEX_CODE IN ('M','F'), PERSONS, NULL)) MF,
                          COUNT(IFF(SEX_CODE IN ('M','F'), PERSONS, NULL)) K
                   FROM MARTS.FCT_FLU GROUP BY ALL)
        SELECT COUNT(*), COUNT_IF(ABS(MF - T) > 150) FROM W WHERE K = 2 AND T > 0""")
    add(Check("cchs_sexes_add_to_total", "error", int(sex[1]), int(sex[0]),
              "persons: |males + females - both| <= 150; each is rounded to the nearest 100"))
    age = _q(con, """
        WITH W AS (SELECT REF_YEAR, GEO_CODE, SEX_CODE,
                          MAX(IFF(AGE_CODE='T12P', PERSONS, NULL)) T,
                          SUM(IFF(AGE_CODE IN ('A12_17','A18_34','A35_49','A50_64','A65P'), PERSONS, NULL)) S,
                          COUNT(IFF(AGE_CODE IN ('A12_17','A18_34','A35_49','A50_64','A65P'), PERSONS, NULL)) K
                   FROM MARTS.FCT_FLU GROUP BY ALL)
        SELECT COUNT(*), COUNT_IF(ABS(S - T) > 300) FROM W WHERE K = 5 AND T > 0""")
    add(Check("cchs_age_groups_add_to_total", "error", int(age[1]), int(age[0]),
              "persons: five age groups sum to 12 and over within 300 (six values rounded to 100)"))

    bad = _n(con, "SELECT COUNT(*) FROM MARTS.FCT_FLU WHERE NOT (PERSONS_LCI <= PERSONS AND PERSONS <= PERSONS_UCI)")
    add(Check("cchs_persons_inside_ci", "error", bad, _n(con, "SELECT COUNT(*) FROM MARTS.FCT_FLU"), ""))

    # CNDSS
    bad = _n(con, "SELECT COUNT(*) FROM STAGING.STG_CNDSS WHERE CASES < 0 OR RATE_PER_100K < 0")
    add(Check("cndss_non_negative", "error", bad, _n(con, "SELECT COUNT(*) FROM STAGING.STG_CNDSS"), ""))
    ws = _n(con, "SELECT COUNT(DISTINCT DISEASE) FROM STAGING.STG_CNDSS WHERE NAME_HAD_WHITESPACE")
    n_dis = _n(con, "SELECT COUNT(DISTINCT DISEASE) FROM STAGING.STG_CNDSS")
    add(Check("cndss_disease_names_trimmed", "warn", ws, n_dis,
              "publisher names with leading/trailing spaces; trimmed in staging"))
    bad = _n(con, """SELECT COUNT(*) FROM MARTS.FCT_VPD_CASES
                     WHERE CASES >= 20 AND DENOMINATOR = 'Population'
                       AND (SURVEILLED_POPULATION < 5e5 OR SURVEILLED_POPULATION > 4.2e7)""")
    add(Check("cndss_rate_implies_plausible_population", "error", bad,
              _n(con, "SELECT COUNT(*) FROM MARTS.FCT_VPD_CASES WHERE CASES >= 20 AND DENOMINATOR = 'Population'"),
              "cases x 1e5 / rate within 0.5M-42M where cases >= 20 (rates are rounded)"))
    blank = _n(con, "SELECT COUNT(*) FROM STAGING.STG_CNDSS WHERE RATE_FLAG = 'BLANK'")
    add(Check("cndss_blank_rates", "warn", blank, _n(con, "SELECT COUNT(*) FROM STAGING.STG_CNDSS"),
              "rate left empty while a count is present; treated as missing"))
    return checks


def contracts_frame(checks: list[Check]) -> pd.DataFrame:
    df = pd.DataFrame([asdict(c) for c in checks])
    df["status"] = ["pass" if c.passed else ("FAIL" if c.severity == "error" else "warn") for c in checks]
    return df


def assert_contracts(checks: list[Check]) -> None:
    failed = [c for c in checks if c.severity == "error" and not c.passed]
    if failed:
        lines = "\n".join(f"  {c.name}: {c.failures} of {c.checked} ({c.detail})" for c in failed)
        raise AssertionError(f"{len(failed)} data contract(s) failed:\n{lines}")
