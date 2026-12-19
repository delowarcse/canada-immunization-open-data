"""Run the warehouse natively on Snowflake and compare it with the DuckDB build.

Credentials come only from the environment (GitHub Actions secrets in CI):

    SNOWFLAKE_ACCOUNT       account identifier, e.g. myorg-myaccount
    SNOWFLAKE_USER          service user with RSA key-pair authentication
    SNOWFLAKE_PRIVATE_KEY   PEM text of the user's private key (PKCS#8)
    SNOWFLAKE_PRIVATE_KEY_PASSPHRASE   optional
    SNOWFLAKE_ROLE          default CIO_TRANSFORMER
    SNOWFLAKE_WAREHOUSE     default CIO_WH
    SNOWFLAKE_DATABASE      default CIO_OPEN_DATA

Password authentication is not supported on purpose. Objects are created
by sql/snowflake/00_setup.sql, which an administrator runs once.
"""

from __future__ import annotations

import json
import os
from decimal import Decimal
from pathlib import Path

import numpy as np
import pandas as pd

from .contracts import contracts_frame, run_contracts
from .sources import MARTS_DIR, OUT_DIR, SOURCES
from .warehouse import MARTS, RAW_TABLES, SQL_DIR, model_files, split_statements

SF_OUT = OUT_DIR / "snowflake"
REQUIRED = ("SNOWFLAKE_ACCOUNT", "SNOWFLAKE_USER", "SNOWFLAKE_PRIVATE_KEY")


def configured() -> bool:
    return all(os.environ.get(k) for k in REQUIRED)


def connect():
    import snowflake.connector
    from cryptography.hazmat.primitives import serialization

    pem = os.environ["SNOWFLAKE_PRIVATE_KEY"].encode()
    pw = os.environ.get("SNOWFLAKE_PRIVATE_KEY_PASSPHRASE") or None
    key = serialization.load_pem_private_key(pem, password=pw.encode() if pw else None)
    der = key.private_bytes(
        encoding=serialization.Encoding.DER,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )
    return snowflake.connector.connect(
        account=os.environ["SNOWFLAKE_ACCOUNT"],
        user=os.environ["SNOWFLAKE_USER"],
        private_key=der,
        role=os.environ.get("SNOWFLAKE_ROLE", "CIO_TRANSFORMER"),
        warehouse=os.environ.get("SNOWFLAKE_WAREHOUSE", "CIO_WH"),
        database=os.environ.get("SNOWFLAKE_DATABASE", "CIO_OPEN_DATA"),
        session_parameters={"QUERY_TAG": "cio-ci", "TIMEZONE": "UTC"},
        application="cio-open-data",
    )


def _exec(con, sql: str):
    cur = con.cursor()
    try:
        cur.execute(sql)
        return cur.fetchall() if cur.description else None
    finally:
        cur.close()


def load_raw(con) -> dict[str, int]:
    for stmt in split_statements((SQL_DIR / "01_raw_tables.sql").read_text()):
        _exec(con, stmt)
    loaded = {}
    for key, table in RAW_TABLES.items():
        path = SOURCES[key].snapshot_path.resolve()
        _exec(con, f"PUT 'file://{path.as_posix()}' @RAW.SNAPSHOTS OVERWRITE = TRUE AUTO_COMPRESS = TRUE")
        rows = _exec(con, f"""COPY INTO {table} FROM @RAW.SNAPSHOTS
                              FILES = ('{path.name}.gz')
                              FILE_FORMAT = (FORMAT_NAME = 'RAW.FF_CSV')
                              ON_ERROR = ABORT_STATEMENT FORCE = TRUE""")
        loaded[table] = int(sum(r[3] for r in rows)) if rows else 0  # rows_loaded column
    return loaded


def run_models(con) -> list[str]:
    ran = []
    for f in model_files():
        for stmt in split_statements(f.read_text()):
            _exec(con, stmt)
        ran.append(f.name)
    return ran


def fetch_mart(con, name: str) -> pd.DataFrame:
    keys = ", ".join(MARTS[name])
    cur = con.cursor()
    try:
        cur.execute(f"SELECT * FROM MARTS.{name} ORDER BY {keys}")
        cols = [d[0].lower() for d in cur.description]
        df = pd.DataFrame(cur.fetchall(), columns=cols)
    finally:
        cur.close()
    for c in df.columns:
        if df[c].map(lambda v: isinstance(v, Decimal)).any():
            df[c] = df[c].map(lambda v: float(v) if v is not None else np.nan)
        elif df[c].map(lambda v: isinstance(v, bool)).any():
            df[c] = df[c].map(lambda v: int(v) if v is not None else np.nan)
    return df


def compare_frames(sf: pd.DataFrame, local: pd.DataFrame, keys: tuple[str, ...], rtol=1e-8) -> dict:
    keys = [k.lower() for k in keys]
    res = {"rows_snowflake": len(sf), "rows_duckdb": len(local), "column_mismatch": [], "cell_differences": {}}
    if set(sf.columns) != set(local.columns):
        res["column_mismatch"] = sorted(set(sf.columns) ^ set(local.columns))
    m = sf.merge(local, on=keys, how="outer", suffixes=("_sf", "_dk"), indicator=True)
    res["only_in_snowflake"] = int((m._merge == "left_only").sum())
    res["only_in_duckdb"] = int((m._merge == "right_only").sum())
    both = m[m._merge == "both"]
    for c in sorted(set(sf.columns) & set(local.columns) - set(keys)):
        a, b = both[f"{c}_sf"], both[f"{c}_dk"]
        an, bn = pd.to_numeric(a, errors="coerce"), pd.to_numeric(b, errors="coerce")
        if an.notna().sum() == a.notna().sum() and bn.notna().sum() == b.notna().sum() and a.notna().any():
            same = (an.isna() & bn.isna()) | np.isclose(an, bn, rtol=rtol, atol=1e-9, equal_nan=False)
        else:
            same = (a.isna() & b.isna()) | (a.astype(str) == b.astype(str))
        n = int((~same).sum())
        if n:
            res["cell_differences"][c] = n
    res["identical"] = (not res["column_mismatch"] and res["only_in_snowflake"] == 0
                        and res["only_in_duckdb"] == 0 and not res["cell_differences"])
    return res


def run(out_dir: Path = SF_OUT) -> dict:
    out_dir.mkdir(parents=True, exist_ok=True)
    con = connect()
    try:
        info = {"session": dict(zip(
            ("account", "region", "version", "role", "warehouse", "database"),
            _exec(con, "SELECT CURRENT_ACCOUNT(), CURRENT_REGION(), CURRENT_VERSION(), CURRENT_ROLE(), "
                       "CURRENT_WAREHOUSE(), CURRENT_DATABASE()")[0], strict=True))}
        info["raw_rows_loaded"] = load_raw(con)
        info["models"] = run_models(con)
        checks = contracts_frame(run_contracts(con))
        checks.to_csv(out_dir / "contracts_snowflake.csv", index=False)
        info["contracts_failed"] = int((checks.status == "FAIL").sum())
        info["marts"] = {}
        for name, keys in MARTS.items():
            sf = fetch_mart(con, name)
            local = pd.read_csv(MARTS_DIR / f"{name.lower()}.csv", keep_default_na=False, na_values=[""])
            sf = sf.replace({None: np.nan})
            info["marts"][name] = compare_frames(sf, local, keys)
        info["all_identical"] = all(v["identical"] for v in info["marts"].values())
    finally:
        con.close()
    info["session"].pop("account", None)  # keep the account locator out of committed outputs
    (out_dir / "comparison.json").write_text(json.dumps(info, indent=2, default=str) + "\n")
    return info
