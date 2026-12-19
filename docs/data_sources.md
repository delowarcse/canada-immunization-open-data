# Data sources

All three sources are public aggregate tables, licensed for reuse, and
downloadable without an account. `cio fetch` downloads them, keeps the rows
in scope, and writes `data/raw/*.csv` with publisher column names and values
unchanged. `data/raw/manifest.json` records the download URL, the
publisher's release time, the row count and the SHA-256 of each snapshot.

| Key | Table | Publisher | Release in snapshot | Rows kept | Filter |
|---|---|---|---|---:|---|
| `cnics` | [13-10-0870-01](https://www150.statcan.gc.ca/t1/tbl1/en/tv.action?pid=1310087001) Vaccine coverage estimates for recommended vaccines in children and pregnant women | Statistics Canada (Childhood National Immunization Coverage Survey) | 2023-06-12 | 10,836 | none |
| `cchs_flu` | [13-10-0096-01](https://www150.statcan.gc.ca/t1/tbl1/en/tv.action?pid=1310009601) Health characteristics, annual estimates | Statistics Canada (Canadian Community Health Survey) | 2024-10-02 | 12,789 | Indicators = "Influenza immunization in the past 12 months" |
| `cndss` | [CNDSS annual counts and rates, 1924–2016](https://open.canada.ca/data/en/dataset/f2a711f9-be80-4b98-a205-8ac9e5e0d126) | Public Health Agency of Canada | n/a | 1,302 | 14 vaccine-preventable diseases |

The Statistics Canada tables are downloaded through the Web Data Service
(`getFullTableDownloadCSV`, `getCubeMetadata`). The CNDSS extract is
Latin-1 and is re-encoded as UTF-8 in the snapshot.

## Reproducibility and revisions

* CI verifies the checksums, rebuilds the marts from the snapshots, and
  fails if the result differs from the committed `data/marts`.
* A weekly scheduled run (`cio live-check`) downloads every source again
  and reports whether the publisher's current release still matches the
  snapshot. A changed table is reported, not silently absorbed.
* The Oracle load keeps release history: a revised estimate closes its
  current version and opens a new one (`v_coverage_history`).

## Status codes kept from Statistics Canada

| Code | Meaning | Handling |
|---|---|---|
| (blank) | Published | used |
| `E` | Use with caution | used, labelled (`quality_code = 'E'`) |
| `F` | Too unreliable to be published | row kept, estimate NULL |
| `x` | Suppressed (confidentiality) | row kept, estimate NULL |
| `..` | Not available for the reference period | row dropped |

## Attribution

Source: Statistics Canada, Table 13-10-0870-01 (Vaccine coverage estimates
for recommended vaccines in children and pregnant women) and Table
13-10-0096-01 (Health characteristics, annual estimates). Adapted from
Statistics Canada under the Statistics Canada Open Licence. This does not
constitute an endorsement by Statistics Canada of this product.

Contains information licensed under the Open Government Licence – Canada
(Public Health Agency of Canada, Canadian Notifiable Disease Surveillance
System).

National goals and targets: Public Health Agency of Canada,
[Vaccination coverage goals and vaccine preventable disease reduction targets by 2025](https://www.canada.ca/en/public-health/services/immunization-vaccine-priorities/national-immunization-strategy/vaccination-coverage-goals-vaccine-preventable-diseases-reduction-targets-2025.html).
