"""Pipeline tests: snapshots, SQL portability, contracts, analytics."""

from __future__ import annotations

import pandas as pd
import pytest
import sqlglot

from cio import analysis, fetch, warehouse
from cio.contracts import run_contracts
from cio.sources import SOURCES, Source


@pytest.fixture(scope="session")
def con():
    c, _ = warehouse.build(export=False)
    return c


def test_snapshots_match_manifest():
    assert fetch.verify_snapshots() == []


def test_filter_rows_keeps_only_scope_and_is_deterministic():
    src = Source(key="t", title="", publisher="", licence="", landing_page="", kind="csv",
                 snapshot="t.csv", encoding="latin-1", keep={"disease": ("Measles",)})
    raw = "disease,year,n\nMeasles,2015,195\nTyphoid  ,2015,3\n\"Measles\",2016,13\n".encode("latin-1")
    out, n = fetch.filter_rows(src, raw)
    assert n == 2
    assert out == b"disease,year,n\nMeasles,2015,195\nMeasles,2016,13\n"
    assert fetch.filter_rows(src, raw)[0] == out


def test_every_model_parses_as_snowflake_and_transpiles():
    for f in [warehouse.SQL_DIR / "01_raw_tables.sql", *warehouse.model_files()]:
        for stmt in warehouse.split_statements(f.read_text()):
            sqlglot.parse_one(stmt, read="snowflake")  # raises on a syntax error
            assert warehouse.to_duckdb(stmt)


def test_no_error_contract_fails(con):
    failed = [c for c in run_contracts(con) if c.severity == "error" and not c.passed]
    assert failed == []


def test_raw_rows_equal_snapshot_rows(con):
    for key, table in warehouse.RAW_TABLES.items():
        n = con.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0]
        with open(SOURCES[key].snapshot_path, encoding="utf-8") as fh:
            assert n == sum(1 for _ in fh) - 1


def test_known_published_values(con):
    """Spot values read from the Statistics Canada and PHAC tables."""
    q = con.execute
    ab = q("""SELECT PCT, PCT_LCI, PCT_UCI FROM MARTS.FCT_CHILD_COVERAGE WHERE REF_YEAR = 2021 AND GEO_CODE = 'AB'
              AND COHORT_CODE = 'AGE02' AND GENDER_CODE = 'T' AND ANTIGEN = 'Measles'""").fetchone()
    assert ab == (88.4, 83.3, 92.1)
    ca = q("""SELECT PCT FROM MARTS.FCT_FLU WHERE REF_YEAR = 2015 AND GEO_CODE = 'CAXT'
              AND AGE_CODE = 'A65P' AND SEX_CODE = 'T'""").fetchone()[0]
    assert ca == 61.8
    measles_2011 = q("SELECT CASES FROM MARTS.FCT_VPD_CASES WHERE DISEASE = 'Measles' AND REF_YEAR = 2011").fetchone()
    assert measles_2011 == (752,)


def test_se_recovery_reproduces_published_limits(con):
    df = con.execute("""SELECT PCT, PCT_LCI, PCT_UCI, LOGIT_PCT, SE_LOGIT FROM MARTS.FCT_CHILD_COVERAGE
                        WHERE SE_LOGIT IS NOT NULL""").df()
    import numpy as np
    expit = lambda x: 100 / (1 + np.exp(-x))  # noqa: E731
    lo = expit(df.LOGIT_PCT - 1.959963984540054 * df.SE_LOGIT)
    hi = expit(df.LOGIT_PCT + 1.959963984540054 * df.SE_LOGIT)
    # Rebuilt limits round to the published ones (0.1 points), allowing for rounding of P itself.
    assert (abs(lo - df.PCT_LCI) <= 0.16).mean() > 0.99
    assert (abs(hi - df.PCT_UCI) <= 0.16).mean() > 0.99


def test_overlap_correction_matches_statcan_flags():
    _, s = analysis.flag_agreement()
    assert s["canada_overlap"]["agreement"] > 0.99
    assert s["canada_overlap"]["opposite_direction"] == 0
    # The naive test is conservative: it only ever misses differences.
    assert s["canada_naive"]["extra_differences"] == 0
    assert s["canada_overlap"]["kappa"] > s["canada_naive"]["kappa"]


def test_cohen_kappa_known_values():
    a = pd.Series([1, 1, 0, 0, -1, -1])
    assert analysis.cohen_kappa(a, a) == pytest.approx(1.0)
    b = pd.Series([1, 1, 1, 0, 0, 0])
    c = pd.Series([1, 1, 0, 0, 0, 0])
    # po = 5/6; pe = (3*2 + 3*4)/36 = 1/2; kappa = (5/6 - 1/2) / (1/2) = 2/3
    assert analysis.cohen_kappa(b, c) == pytest.approx(2 / 3)


def test_pertussis_trend_change():
    _, res = analysis.pertussis_trend()
    p = res["pertussis"]
    assert p["irr_per_year_before"] < 1 < p["irr_per_year_after"]
    assert p["p_value_bootstrap"] < 0.05
    assert p["aic_break"] < p["aic_no_break"]


def test_vpd_targets_2016():
    t = analysis.target_baseline()
    got = {r.disease: r.met for r in t[t.ref_year == 2016].itertuples()}
    assert got == {"Poliomyelitis": True, "Congenital Rubella Syndrome": True,
                   "Tetanus": False, "Mumps": False}
