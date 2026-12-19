# Canadian immunization surveillance from open data

[![CI](https://github.com/delowarcse/canada-immunization-open-data/actions/workflows/ci.yml/badge.svg)](https://github.com/delowarcse/canada-immunization-open-data/actions/workflows/ci.yml)

Real, public immunization data, from Statistics Canada and the Public
Health Agency of Canada, taken from download to dashboard through
**Python, Snowflake SQL, R, SPSS syntax, Oracle PL/SQL and a Power BI
semantic model**. Each engine's results are checked against the others and
against the publisher's own published figures.

| Source | What it gives | Years |
|---|---|---|
| Statistics Canada 13-10-0870-01 (Childhood National Immunization Coverage Survey) | Coverage by antigen for ages 2, 7, 14, 17 and pregnancy, Canada, provinces and territories, with 95% limits | 2011–2021 |
| Statistics Canada 13-10-0096-01 (Canadian Community Health Survey) | Influenza vaccination by province, age group and sex, with counts, 95% limits and significance flags | 2015–2022 |
| PHAC Canadian Notifiable Disease Surveillance System | National cases and rates for 14 vaccine-preventable diseases | 1924–2016 |

Licences and attribution: [docs/data_sources.md](docs/data_sources.md).

## Findings

**Alberta's 2-year-olds are below the national 95% goal for all 11 antigens
that have one (2021).** In each case the upper 95% limit is under 95%.
Measles is 88.4% (83.3–92.1), against 91.6% for Canada. Only Prince Edward
Island and Newfoundland and Labrador reach the measles goal; Nunavut is at
34.6%.

![Measles coverage at age 2, 2021](outputs/figures/measles_scorecard_2021.png)

**Nationally, newer vaccines caught up while DTaP stalled.** From 2011 to
2021, varicella coverage at age 2 rose from 70.8% to 87.5% (odds ratio 1.12
per year). Pertussis-containing vaccine went from 69.7% to 77.1%, with no
significant trend (p = 0.17).

![National trends](outputs/figures/national_trends_age2.png)

**Influenza, adults 65+.** Alberta (66.3% in 2022) is significantly above
the rest of Canada (z = 2.9). It is still 13.7 points short of the 80% goal,
as every province is.

![Alberta influenza 65+](outputs/figures/alberta_flu_65plus.png)

**Disease.** Pertussis incidence fell 10% a year from 1990 to 2010 and has
risen 14% a year since (negative binomial, bootstrap p = 0.004 for the
change in trend). The mumps five-year mean was 121 cases in 2016, above the
2025 target of 100.

![Pertussis](outputs/figures/pertussis_trend.png)

## Reproducing the publisher's own statistics

Statistics Canada publishes 95% limits, not standard errors. The limits
are symmetric on the logit scale, a property checked on every build, so the
SE can be recovered exactly. The repository then re-derives significance
tests from the published table alone and scores them against the flags
Statistics Canada computed from the microdata:

| Re-derived test | Agreement with Statistics Canada | κ |
|---|---:|---:|
| Province vs Canada, independence assumed | 1,031 / 1,071 (96.3%) | 0.936 |
| Province vs Canada, overlap-corrected (province ⊂ Canada) | **1,068 / 1,070 (99.8%)** | **0.997** |
| Province vs rest of Canada | 168 / 169 (99.4%) | 0.989 |
| Year vs previous year | 973 / 978 (99.5%) | 0.985 |

Pooling the ten provinces' published counts reproduces the published
"Canada (excluding territories)" estimate in all 108 complete cells (median
difference 0.03 points, largest 0.07). Derivations are in [docs/methodology.md](docs/methodology.md).

## How the pieces fit

```mermaid
flowchart LR
  SC[Statistics Canada WDS] --> F[Python fetch<br/>snapshots + SHA-256 manifest]
  PH[PHAC open data] --> F
  F --> SQL[Snowflake SQL models<br/>RAW → STAGING → MARTS]
  SQL -->|sqlglot → DuckDB| M[data/marts]
  SQL -->|native| SF[(Snowflake)]
  SF -. compare every cell .- M
  M --> PY[Python: contracts, NB models,<br/>DAX replicas, figures]
  M --> R[R: SE recovery, tests, trends,<br/>Fay-Herriot, logistic model]
  R --> SPSS[SPSS syntax in PSPP:<br/>weighted tables, logistic]
  SPSS -. compare .- R
  F --> ORA[(Oracle: external tables,<br/>versioned load, PL/SQL stats)]
  ORA -. compare .- M
  M --> PBI[Power BI TMDL model<br/>19 DAX measures]
```

| Tool | What it does here | Where |
|---|---|---|
| **Python** | Download from the Statistics Canada Web Data Service and PHAC; checksummed snapshots; 34 data contracts; negative binomial trend models with bootstrap; DAX replicas; figures; CLI | `src/cio/` |
| **Snowflake** | The only copy of the transformation logic, in Snowflake SQL (`IFF`, `TRY_TO_DOUBLE`, `QUALIFY`, `COUNT_IF`); warehouse, roles, stage, file format, resource monitor; CI job running natively with key-pair auth | `sql/snowflake/` |
| **R** | SE recovery, tests vs Canada and rest of Canada, inverse-variance trends, Fay-Herriot shrinkage, logistic model, ggplot2 figures, cross-checks | `r/` |
| **SPSS** | Data dictionary, frequency-weighted CROSSTABS and AGGREGATE, LOGISTIC REGRESSION; runs in GNU PSPP in CI | `spss/` |
| **Oracle** | External tables over the snapshots; type-2 release history with a partial unique index; PL/SQL packages (stats, load, quality with BULK COLLECT); views; in-database tests; least-privilege reporting role | `oracle/` |
| **Power BI** | Star-schema semantic model in TMDL: 7 tables, 8 relationships, 19 measures, Power Query partitions; validated with Microsoft's Tabular Object Model | `powerbi/` |

## Verified

| Check | Where | Result |
|---|---|---|
| Snapshot checksums match the manifest | CI, local | pass |
| 34 data contracts (keys, ranges, CI containment, logit symmetry, additivity, reconciliation) | CI, local | 34 pass |
| Marts rebuilt in CI equal the committed marts (text exact, numbers to 1e-12 relative) | CI, local | pass |
| Python tests (pipeline, DAX replicas vs SQL) | CI, local | 23 pass |
| R vs SQL marts: SE and z values | CI, local | max difference 8e-14 |
| R tests | CI, local | pass |
| SPSS (PSPP) vs R: weighted proportions, logistic coefficients | CI | proportions identical (75 groups); 21 of 21 coefficients within 0.005 (PSPP prints 2 decimals) — [output](outputs/r/crosscheck_spss.json) |
| Oracle vs SQL marts and R: every estimate, SE, z, rank; in-database tests; reporting role | CI | 945 + 1,419 rows matched; estimates identical, SE and z within 6e-14; 15 of 15 in-database tests; reporter reads 2 views, denied 3 tables — [output](outputs/r/crosscheck_oracle.json) |
| Power BI TMDL through the Tabular Object Model | CI (Windows) | 7 tables, 8 relationships, 19 measures, 42 DAX references resolved, round trip clean — [output](outputs/powerbi/tom_check.json) |
| Snowflake native run vs DuckDB, every mart cell | CI, once secrets are set ([setup](docs/snowflake_setup.md)) | skipped until configured |

## Run it

```bash
python3 -m venv .venv && .venv/bin/pip install -e ".[dev]"
.venv/bin/cio all            # verify snapshots, build, contracts, analytics, Power BI files
Rscript r/run.R analyze      # R analytics and figures (needs jsonlite, ggplot2)
Rscript r/run.R check-sql
.venv/bin/pytest -q && Rscript r/run.R test
```

`cio fetch` downloads fresh copies and rewrites the snapshots. Oracle,
PSPP and the TOM check need Docker, PSPP and .NET; CI shows the exact
commands.

## Layout

```
src/cio/            Python package (fetch, warehouse, contracts, analysis, powerbi, snowflake_run, cli)
sql/snowflake/      00_setup (admin), 01_raw_tables, models/ (staging, dims, facts, marts)
data/raw/           publisher snapshots + manifest.json      data/marts/  star schema (CSV)
r/                  R methods, analysis, figures, cross-checks, tests
spss/               SPSS syntax
oracle/             SQL*Plus scripts, PL/SQL packages, build.sh
powerbi/            TMDL semantic model; tmdl-check/ (.NET, TOM)
outputs/            figures, results, contract and cross-check reports
docs/               methodology, data sources, Snowflake setup, Power BI report spec
```

## Licence

Code: MIT. Data: see [docs/data_sources.md](docs/data_sources.md). Adapted
from Statistics Canada; this does not constitute an endorsement by
Statistics Canada of this product. Contains information licensed under the
Open Government Licence – Canada.
