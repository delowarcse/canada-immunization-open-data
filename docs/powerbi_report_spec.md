# Power BI: semantic model and report specification

## What is in the repository

`powerbi/CanadaImmunization.SemanticModel/` is a Power BI Project (PBIP)
semantic model in TMDL. It has:

| Table | Source | Role |
|---|---|---|
| DimGeography, DimYear, DimCohort, DimStatus | `data/marts/dim_*.csv` | Dimensions (one side) |
| FactChildCoverage | `fct_child_coverage.csv` | cNICS estimates with recovered SEs, tests, goals |
| FactFlu | `fct_flu.csv` | CCHS influenza cells with population and tests |
| FactVpdCases | `fct_vpd_cases.csv` | CNDSS annual cases |

It also has eight many-to-one relationships with single-direction filters,
19 DAX measures in display folders, and a `DataFolder` Power Query parameter
that points at `data/marts`. Implicit measures are discouraged, so every
number on a report comes from a defined measure.

The TMDL is generated from `src/cio/powerbi.py`, which also holds a pandas
replica of each measure. CI checks that:

1. the committed TMDL equals the generated TMDL (no hand edits drift);
2. Microsoft's Tabular Object Model deserializes it, every DAX reference
   resolves, relationship columns have matching types, every partition's CSV
   has the table's columns, and a serialize/deserialize round trip changes
   nothing (`powerbi/tmdl-check`, on Windows);
3. each measure's replica matches values computed independently in SQL
   across every filter context the visuals below use (`tests/test_powerbi.py`).

No `.pbix`, no report layout and no rendered DAX are in CI. Power BI Desktop
is Windows-only and not scriptable. The report below is a specification;
`outputs/powerbi/expected_measure_values.csv` lists the numbers it should show.

## Opening it

1. In Power BI Desktop, enable **File → Options → Preview features → Power BI
   Project (.pbip) save option** and **Store semantic model using TMDL**.
2. Create a blank report and **Save as** a `.pbip` project.
3. Close Desktop. Replace the project's `<name>.SemanticModel/definition`
   folder with this repository's `definition` folder.
4. Reopen the `.pbip`, set the **DataFolder** parameter to the full path of
   `data/marts` with a trailing backslash, and refresh.

Tabular Editor can also open the `definition` folder directly.

## Report pages

### 1. Scorecard: children aged 2

* **Slicers:** antigen (default Measles), year (default 2021).
* **Cards:** `Jurisdictions meeting goal`, `Jurisdictions reporting`,
  `Share meeting goal`, `Jurisdictions below Canada`.
  For measles in 2021: 2, 13, 15%, 3.
* **Dot plot with error bars** (deneb, or a line-and-clustered-column chart
  with error bars): `Coverage %` by DimGeography[geo_name], bounds
  `Coverage lower 95%` / `Coverage upper 95%`, constant line at `Goal %`.
* **Table:** geo_name, `Coverage %`, `Gap vs Canada (pp)`, `Gap to goal (pp)`,
  `Change since previous cycle (pp)`, with conditional icons from
  `FactChildCoverage[sig_vs_canada]`. Alberta measles 2021 shows 88.4, −3.2,
  −6.6, −3.3.

### 2. National trends

* Line chart, DimYear[ref_year] on the axis, `Coverage %` with the
  geography fixed to Canada (page filter geo_code = CA, cohort AGE02, gender T),
  small multiples by antigen.

### 3. Influenza, adults 65+

* **Page filters:** FactFlu[age_group] = "65 years and over", sex_code = T.
* **Line chart:** `Flu coverage % (provinces pooled)` by year. Shows 61.8 (2015)
  … 62.1 (2022), matching Statistics Canada's Canada (excluding territories).
* **Card:** `Flu gap to 80% goal (pp)`.
* **Slicer** on DimGeography[geo_name] to compare one province with the pool.

### 4. Vaccine-preventable disease

* **Slicer:** disease (default Mumps).
* **Column + line:** `Reported cases` and `Cases 5-year mean` by year, with a
  constant line at 100. Shows the 2016 five-year mean of 121.4.
* **Card:** `Rate per 100k` (blank unless one year and one disease are selected).

## Measure notes

* `Coverage %` returns BLANK unless the filter context isolates exactly one
  published estimate. Averaging survey percentages across jurisdictions
  would be wrong, so the measure refuses to do it.
* Influenza pooling is a ratio of sums over provinces. National rows are
  excluded inside the measure, so a slicer that includes "Canada" cannot
  double-count.
* `Rate per 100k` uses the surveilled population (cases ÷ published rate).
  Years with zero cases have no recoverable denominator, so the measure is
  defined only for a single disease and year.
