"""Command line: cio <step>.

  fetch          download sources, write data/raw snapshots and manifest
  verify         check snapshots against the manifest (offline)
  live-check     re-download and report whether publishers changed the data
  build          DuckDB build from the Snowflake SQL, contracts, export marts
  reproduce      rebuild into a temporary folder and compare with the committed marts
  analyze        Python analytics and figures
  powerbi        regenerate TMDL and expected measure values
  powerbi-drift  fail if committed TMDL differs from the generated TMDL
  snowflake      native Snowflake build and comparison (needs env credentials)
  all            verify, build, analyze, powerbi
"""

from __future__ import annotations

import json
import sys

from .sources import OUT_DIR


def _build() -> None:
    from .contracts import assert_contracts, contracts_frame, run_contracts
    from .warehouse import build

    con, info = build()
    checks = run_contracts(con)
    df = contracts_frame(checks)
    (OUT_DIR / "dq").mkdir(parents=True, exist_ok=True)
    df.to_csv(OUT_DIR / "dq" / "contracts.csv", index=False)
    print(f"raw rows {info['raw_rows']}")
    print(f"marts {info['mart_rows']}")
    print(f"contracts: {(df.status == 'pass').sum()} pass, {(df.status == 'warn').sum()} warn, "
          f"{(df.status == 'FAIL').sum()} fail")
    assert_contracts(checks)


def main(argv: list[str] | None = None) -> int:
    argv = sys.argv[1:] if argv is None else argv
    step = argv[0] if argv else "all"

    if step == "fetch":
        from .fetch import fetch_all
        fetch_all(argv[1:] or None)
    elif step in ("verify", "all"):
        from .fetch import verify_snapshots
        problems = verify_snapshots()
        if problems:
            print("\n".join(problems))
            return 1
        print("snapshots match manifest")
        if step == "all":
            for s in ("build", "analyze", "powerbi"):
                rc = main([s])
                if rc:
                    return rc
    elif step == "live-check":
        from .fetch import live_check
        rep = live_check()
        (OUT_DIR / "dq").mkdir(parents=True, exist_ok=True)
        (OUT_DIR / "dq" / "live_check.json").write_text(json.dumps(rep, indent=2) + "\n")
        print(json.dumps(rep, indent=2))
        if "--strict" in argv and any(v["status"] == "changed" for v in rep["sources"].values()):
            return 1
    elif step == "build":
        _build()
    elif step == "reproduce":
        import tempfile
        from pathlib import Path

        from .sources import MARTS_DIR
        from .warehouse import build, compare_mart_dirs, export_marts

        con, _ = build(export=False)
        with tempfile.TemporaryDirectory() as tmp:
            export_marts(con, Path(tmp))
            diffs = compare_mart_dirs(MARTS_DIR, Path(tmp))
        if diffs:
            print("rebuilt marts differ from the committed marts:", *[f"{k}: {v}" for k, v in diffs.items()],
                  sep="\n  ")
            return 1
        print("rebuilt marts equal the committed marts (text exact, numbers to 1e-12 relative)")
    elif step == "analyze":
        from . import analysis, figures
        res = analysis.run()
        figures.run()
        print(json.dumps(res["flag_agreement"], indent=2))
    elif step == "powerbi":
        from . import powerbi
        powerbi.write_tmdl()
        powerbi.expected_values()
        print("TMDL written; expected measure values in outputs/powerbi")
    elif step == "powerbi-drift":
        from . import powerbi
        drift = powerbi.tmdl_drift()
        if drift:
            print("TMDL out of date (run `cio powerbi`):", *drift, sep="\n  ")
            return 1
        print("TMDL matches its specification")
    elif step == "snowflake":
        from . import snowflake_run
        if not snowflake_run.configured():
            print("Snowflake credentials not set; skipping (see docs/snowflake_setup.md)")
            return 0
        info = snowflake_run.run()
        print(json.dumps({k: v for k, v in info.items() if k != "marts"}, indent=2, default=str))
        for name, r in info["marts"].items():
            print(f"{name:26s} identical={r['identical']} rows sf={r['rows_snowflake']} duckdb={r['rows_duckdb']} "
                  f"diffs={r['cell_differences']}")
        if info["contracts_failed"] or not info["all_identical"]:
            return 1
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
