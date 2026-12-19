"""Power BI semantic model: TMDL specification and DAX measure replicas.

Each replica is checked against a value computed independently, mostly
the SQL marts, across every filter context the report uses.
"""

from __future__ import annotations

import re

import numpy as np
import pandas as pd
import pytest

from cio import powerbi
from cio.sources import MARTS_DIR


@pytest.fixture(scope="module")
def r():
    return powerbi.Replica()


def test_committed_tmdl_matches_spec():
    assert powerbi.tmdl_drift() == []


def test_every_measure_has_a_replica_or_is_a_plain_sum():
    measures = powerbi.all_measures()
    assert set(measures) == set(powerbi.REPLICA_OF)
    for name, rep in powerbi.REPLICA_OF.items():
        if rep is None:
            assert re.fullmatch(r"SUM \( \w+\[\w+\] \)|SUMX \( FILTER .*", measures[name].dax), name


def test_dax_references_resolve_against_specs():
    cols = {(t.name, c.name) for t in powerbi.TABLES for c in t.cols}
    names = set(powerbi.all_measures())
    for m in powerbi.all_measures().values():
        for t, c in re.findall(r"(\w+)\[([^\]]+)\]", m.dax):
            assert (t, c) in cols, f"{m.name}: {t}[{c}]"
        for ref in re.findall(r"(?<![\w\]])\[([^\]]+)\]", re.sub(r"\w+\[[^\]]+\]", "", m.dax)):
            assert ref in names, f"{m.name}: [{ref}]"


def test_partition_columns_exist_in_marts():
    for t in powerbi.TABLES:
        header = pd.read_csv(MARTS_DIR / t.csv, nrows=0).columns
        assert {c.name for c in t.cols} <= set(header), t.name


def test_relationship_keys_are_unique_on_the_one_side():
    for f, fc, t, tc in powerbi.RELATIONSHIPS:
        spec = next(x for x in powerbi.TABLES if x.name == t)
        dim = pd.read_csv(MARTS_DIR / spec.csv, keep_default_na=False)
        assert dim[tc].is_unique, f"{t}.{tc}"
        # Power BI compares text keys case-insensitively.
        assert dim[tc].astype(str).str.upper().is_unique
        fspec = next(x for x in powerbi.TABLES if x.name == f)
        fact = pd.read_csv(MARTS_DIR / fspec.csv, keep_default_na=False)
        missing = set(fact[fc].astype(str)) - set(dim[tc].astype(str)) - {""}
        assert not missing, f"{f}.{fc} values without a {t} row: {sorted(missing)[:5]}"


def _cov_contexts(r):
    keys = ["ref_year", "geo_code", "cohort_code", "gender_code", "antigen"]
    return r.cov[keys].to_dict(orient="records")


def test_gap_vs_canada_matches_sql(r):
    d = r.cov[(r.cov.geo_level != "National") & r.cov.gap_vs_canada_pp.notna()]
    for row in d.itertuples():
        ctx = {"ref_year": row.ref_year, "geo_code": row.geo_code, "cohort_code": row.cohort_code,
               "gender_code": row.gender_code, "antigen": row.antigen}
        assert r.gap_vs_canada(ctx) == pytest.approx(row.gap_vs_canada_pp, abs=1e-9)


def test_gap_to_goal_matches_sql(r):
    d = r.cov[r.cov.gap_to_goal_pp.notna()]
    for row in d.itertuples():
        ctx = {"ref_year": row.ref_year, "geo_code": row.geo_code, "cohort_code": row.cohort_code,
               "gender_code": row.gender_code, "antigen": row.antigen}
        assert r.gap_to_goal(ctx) == pytest.approx(row.gap_to_goal_pp, abs=1e-9)


def test_goal_counts_match_sql(r):
    d = r.cov[r.cov.geo_level != "National"]
    g = d.groupby(["ref_year", "cohort_code", "gender_code", "antigen"])
    for (y, c, s, a), grp in g:
        ctx = {"ref_year": y, "cohort_code": c, "gender_code": s, "antigen": a}
        assert r.jurisdictions_meeting_goal(ctx) == int((grp.meets_goal == 1).sum())
        assert r.jurisdictions_reporting(ctx) == int(grp.pct.notna().sum())
        assert r.jurisdictions_below_canada(ctx) == int((grp.sig_vs_canada == -1).sum())


def test_change_since_previous_cycle(r):
    d = r.cov[r.cov.pct.notna()].sort_values("ref_year")
    keys = ["geo_code", "cohort_code", "gender_code", "antigen"]
    d = d.assign(expected=d.pct - d.groupby(keys).pct.shift())
    for row in d.itertuples():
        ctx = {"ref_year": row.ref_year, "geo_code": row.geo_code, "cohort_code": row.cohort_code,
               "gender_code": row.gender_code, "antigen": row.antigen}
        got = r.change_since_previous(ctx)
        if np.isnan(row.expected):
            assert got is None
        else:
            assert got == pytest.approx(row.expected, abs=1e-9)


def test_pooled_provinces_reproduce_published_canada(r):
    """Ratio of sums over the ten provinces equals StatCan's Canada (excluding
    territories) estimate to its published precision, in every age and sex."""
    ca = r.flu[(r.flu.geo_code == "CAXT") & r.flu.pct.notna()]
    diffs = []
    for row in ca.itertuples():
        prov = r.flu[(r.flu.ref_year == row.ref_year) & (r.flu.age_code == row.age_code)
                     & (r.flu.sex_code == row.sex_code) & (r.flu.geo_level == "Province")]
        if prov.persons.isna().any():
            continue  # a suppressed province cell makes the pooled value incomplete
        diffs.append(r.flu_pooled({"ref_year": row.ref_year, "age_code": row.age_code,
                                   "sex_code": row.sex_code}) - row.pct)
    diffs = np.abs(diffs)
    assert len(diffs) > 100
    assert diffs.max() < 0.2
    assert np.median(diffs) < 0.05


def test_cases_5y_mean_matches_sql(r):
    for row in r.vpd.itertuples():
        got = r.cases_5y_mean({"disease": row.disease, "ref_year": row.ref_year})
        if pd.isna(row.cases_5y_mean):
            assert got is None
        else:
            assert got == pytest.approx(row.cases_5y_mean, rel=1e-9)


def test_rate_per_100k_reproduces_published_rate(r):
    d = r.vpd[r.vpd.cases.notna() & r.vpd.rate_per_100k.notna()]
    for row in d.itertuples():
        got = r.rate_per_100k({"disease": row.disease, "ref_year": row.ref_year})
        assert got == pytest.approx(row.rate_per_100k, rel=1e-9, abs=1e-12)
    assert r.rate_per_100k({"disease": "Measles"}) is None  # several years: not defined
