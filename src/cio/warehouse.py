"""Build the warehouse from the Snowflake SQL on DuckDB.

The SQL in sql/snowflake is written in Snowflake's dialect and is the only
copy of the transformation logic. Locally and in CI it runs on DuckDB after
sqlglot transpiles it; the ``snowflake`` CI job runs the same files natively
and compares the marts (src/cio/snowflake_run.py).
"""

from __future__ import annotations

import re
from pathlib import Path

import duckdb
import pandas as pd
import sqlglot

from .sources import MARTS_DIR, ROOT, SOURCES

SQL_DIR = ROOT / "sql" / "snowflake"
MODEL_DIR = SQL_DIR / "models"

RAW_TABLES = {
    "cnics": "RAW.STATCAN_13100870",
    "cchs_flu": "RAW.STATCAN_13100096_FLU",
    "cndss": "RAW.PHAC_CNDSS",
}

# Exported marts and their keys (used for ordering, contracts and comparisons).
MARTS: dict[str, tuple[str, ...]] = {
    "DIM_GEOGRAPHY": ("GEO_CODE",),
    "DIM_COHORT": ("COHORT_CODE",),
    "DIM_STATUS": ("STATUS_CODE",),
    "DIM_COVERAGE_GOAL": ("COHORT_CODE", "ANTIGEN"),
    "DIM_YEAR": ("REF_YEAR",),
    "FCT_CHILD_COVERAGE": ("REF_YEAR", "GEO_CODE", "COHORT_CODE", "GENDER_CODE", "ANTIGEN"),
    "FCT_FLU": ("REF_YEAR", "GEO_CODE", "AGE_CODE", "SEX_CODE"),
    "FCT_VPD_CASES": ("DISEASE", "REF_YEAR"),
    "MART_PROVINCE_SCORECARD": ("GEO_CODE", "ANTIGEN"),
}


def split_statements(sql: str) -> list[str]:
    """Split a script on semicolons that end a statement (no procedural code here)."""
    sql = re.sub(r"--[^\n]*", "", sql)
    return [s.strip() for s in sql.split(";") if s.strip()]


def to_duckdb(sql: str) -> list[str]:
    out = []
    for stmt in split_statements(sql):
        out.extend(sqlglot.transpile(stmt, read="snowflake", write="duckdb"))
    return out


def model_files() -> list[Path]:
    return sorted(MODEL_DIR.glob("*.sql"))


def connect(path: str | Path = ":memory:") -> duckdb.DuckDBPyConnection:
    con = duckdb.connect(str(path))
    for schema in ("RAW", "STAGING", "MARTS"):
        con.execute(f"CREATE SCHEMA IF NOT EXISTS {schema}")
    return con


def load_raw(con: duckdb.DuckDBPyConnection) -> dict[str, int]:
    for stmt in to_duckdb((SQL_DIR / "01_raw_tables.sql").read_text()):
        con.execute(stmt)
    counts = {}
    for key, table in RAW_TABLES.items():
        path = SOURCES[key].snapshot_path
        # Positional insert, all VARCHAR, '' kept as '' (as COPY INTO does with
        # EMPTY_FIELD_AS_NULL = FALSE): staging decides what is missing.
        con.execute(
            f"INSERT INTO {table} SELECT * FROM read_csv(?, header = true, all_varchar = true, "
            "quote = '\"', escape = '\"', allow_quoted_nulls = false, nullstr = '\\N')",
            [str(path)],
        )
        counts[table] = con.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0]
    return counts


def run_models(con: duckdb.DuckDBPyConnection) -> list[str]:
    ran = []
    for f in model_files():
        for stmt in to_duckdb(f.read_text()):
            con.execute(stmt)
        ran.append(f.name)
    return ran


def read_mart(con: duckdb.DuckDBPyConnection, name: str) -> pd.DataFrame:
    keys = ", ".join(MARTS[name])
    return con.execute(f"SELECT * FROM MARTS.{name} ORDER BY {keys}").df()


def export_marts(con: duckdb.DuckDBPyConnection, out_dir: Path = MARTS_DIR) -> dict[str, int]:
    out_dir.mkdir(parents=True, exist_ok=True)
    rows = {}
    for name in MARTS:
        df = read_mart(con, name)
        df.columns = [c.lower() for c in df.columns]
        for c in df.columns:
            if df[c].dtype == bool or str(df[c].dtype) == "boolean":
                df[c] = df[c].astype("Int64")  # 1/0 for SPSS, Oracle and Power BI
        df.to_csv(out_dir / f"{name.lower()}.csv", index=False, float_format="%.15g", lineterminator="\n")
        rows[name] = len(df)
    return rows


def build(db_path: str | Path = ":memory:", export: bool = True) -> tuple[duckdb.DuckDBPyConnection, dict]:
    con = connect(db_path)
    raw = load_raw(con)
    models = run_models(con)
    info = {"raw_rows": raw, "models": models}
    if export:
        info["mart_rows"] = export_marts(con)
    return con, info


def compare_mart_dirs(a: Path, b: Path, rtol: float = 1e-12) -> dict[str, str]:
    """Differences between two exports of the marts: text and integers exactly,
    floating point to a relative tolerance (math libraries differ in the last
    digit between platforms)."""
    import numpy as np

    out = {}
    for name in MARTS:
        f = f"{name.lower()}.csv"
        x = pd.read_csv(a / f, keep_default_na=False, na_values=[""])
        y = pd.read_csv(b / f, keep_default_na=False, na_values=[""])
        if list(x.columns) != list(y.columns) or len(x) != len(y):
            out[name] = f"shape {x.shape} vs {y.shape}"
            continue
        bad = []
        for c in x.columns:
            if pd.api.types.is_float_dtype(x[c]) or pd.api.types.is_float_dtype(y[c]):
                same = np.isclose(x[c].astype(float), y[c].astype(float), rtol=rtol, atol=1e-15, equal_nan=True)
            else:
                xs = x[c].astype(object).where(x[c].notna(), "<NA>").astype(str)
                ys = y[c].astype(object).where(y[c].notna(), "<NA>").astype(str)
                same = (xs == ys).to_numpy()
            if not same.all():
                bad.append(f"{c} ({int((~same).sum())} rows)")
        if bad:
            out[name] = ", ".join(bad)
    return out
