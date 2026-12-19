"""Power BI semantic model: TMDL definition and Python replicas of its measures.

``write_tmdl`` renders powerbi/CanadaImmunization.SemanticModel/definition
from the specs below; CI fails if the committed files differ (no drift) and
a .NET job loads them with Microsoft's Tabular Object Model.

Every DAX measure has a pandas replica in ``Replica``. The tests evaluate
the replicas in many filter contexts and compare them with values computed
independently in SQL, so the numbers a report shows are known in advance.
outputs/powerbi/expected_measure_values.csv lists them for the visuals in
docs/powerbi_report_spec.md, for checking in Power BI Desktop.
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

import numpy as np
import pandas as pd

from .sources import MARTS_DIR, OUT_DIR, ROOT

MODEL_DIR = ROOT / "powerbi" / "CanadaImmunization.SemanticModel"

I, N, T = "int64", "double", "string"  # noqa: E741 - TMDL data types


@dataclass(frozen=True)
class Col:
    name: str
    dtype: str
    hidden: bool = False
    fmt: str | None = None
    sort_by: str | None = None
    summarize: str = "none"


@dataclass(frozen=True)
class Measure:
    name: str
    dax: str
    fmt: str
    folder: str
    description: str


@dataclass(frozen=True)
class Table:
    name: str
    csv: str
    cols: tuple[Col, ...]
    description: str
    measures: tuple[Measure, ...] = ()


PCT = "0.0"
PP = "+0.0;-0.0;0.0"

TABLES: tuple[Table, ...] = (
    Table("DimGeography", "dim_geography.csv", (
        Col("geo_code", T), Col("geo_name", T, sort_by="sort_order"), Col("region", T),
        Col("geo_level", T), Col("sort_order", I, hidden=True),
    ), "Canada, provinces and territories"),
    Table("DimYear", "dim_year.csv", (
        Col("ref_year", I, fmt="0"), Col("decade", I, fmt="0"), Col("is_cnics_cycle", I, hidden=True),
    ), "Reference years across all three sources"),
    Table("DimCohort", "dim_cohort.csv", (
        Col("cohort_code", T), Col("cohort_label", T, sort_by="sort_order"), Col("target_population", T),
        Col("sort_order", I, hidden=True),
    ), "cNICS target populations"),
    Table("DimStatus", "dim_status.csv", (
        Col("status_code", T), Col("status_label", T), Col("is_published", I, hidden=True),
    ), "Statistics Canada quality and status codes"),
    Table("FactChildCoverage", "fct_child_coverage.csv", (
        Col("ref_year", I, hidden=True), Col("geo_code", T, hidden=True), Col("cohort_code", T, hidden=True),
        Col("gender_code", T), Col("antigen", T), Col("pct", N, fmt=PCT), Col("pct_lci", N, fmt=PCT),
        Col("pct_uci", N, fmt=PCT), Col("quality_code", T, hidden=True), Col("se_logit", N, hidden=True),
        Col("n_effective", N, fmt="0"), Col("pct_canada", N, fmt=PCT), Col("gap_vs_canada_pp", N, fmt=PP),
        Col("z_vs_canada", N, fmt="0.00"), Col("goal_pct", N, fmt=PCT), Col("goal_role", T),
        Col("sig_vs_canada", I), Col("meets_goal", I), Col("gap_to_goal_pp", N, fmt=PP),
        Col("rank_among_jurisdictions", I),
    ), "cNICS coverage estimates (Statistics Canada 13-10-0870-01)", (
        Measure("Coverage %",
                "IF ( COUNTROWS ( FactChildCoverage ) = 1, MAX ( FactChildCoverage[pct] ) )",
                PCT, "Coverage", "The published estimate when the filter context selects exactly one."),
        Measure("Coverage lower 95%",
                "IF ( COUNTROWS ( FactChildCoverage ) = 1, MAX ( FactChildCoverage[pct_lci] ) )",
                PCT, "Coverage", "Lower 95% confidence limit of the selected estimate."),
        Measure("Coverage upper 95%",
                "IF ( COUNTROWS ( FactChildCoverage ) = 1, MAX ( FactChildCoverage[pct_uci] ) )",
                PCT, "Coverage", "Upper 95% confidence limit of the selected estimate."),
        Measure("Canada coverage %",
                "CALCULATE ( [Coverage %], REMOVEFILTERS ( DimGeography ), DimGeography[geo_code] = \"CA\" )",
                PCT, "Coverage", "National estimate for the same year, cohort, gender and antigen."),
        Measure("Gap vs Canada (pp)",
                "VAR p = [Coverage %]\nVAR c = [Canada coverage %]\n"
                "RETURN IF ( NOT ISBLANK ( p ) && NOT ISBLANK ( c ), p - c )",
                PP, "Coverage", "Percentage points above (+) or below (-) Canada."),
        Measure("Goal %",
                "SELECTEDVALUE ( FactChildCoverage[goal_pct] )",
                PCT, "Goals", "National 2025 coverage goal for the selected cohort and antigen."),
        Measure("Gap to goal (pp)",
                "VAR p = [Coverage %]\nVAR g = [Goal %]\n"
                "RETURN IF ( NOT ISBLANK ( p ) && NOT ISBLANK ( g ), p - g )",
                PP, "Goals", "Percentage points above (+) or below (-) the goal."),
        Measure("Jurisdictions reporting",
                "CALCULATE ( COUNTROWS ( FactChildCoverage ), NOT ISBLANK ( FactChildCoverage[pct] ), "
                "DimGeography[geo_level] <> \"National\" )",
                "0", "Goals", "Provinces and territories with a published estimate."),
        Measure("Jurisdictions meeting goal",
                "CALCULATE ( COUNTROWS ( FactChildCoverage ), FactChildCoverage[meets_goal] = 1, "
                "DimGeography[geo_level] <> \"National\" )",
                "0", "Goals", "Provinces and territories at or above the goal."),
        Measure("Share meeting goal",
                "DIVIDE ( [Jurisdictions meeting goal], [Jurisdictions reporting] )",
                "0%", "Goals", "Share of reporting jurisdictions at or above the goal."),
        Measure("Jurisdictions below Canada",
                "CALCULATE ( COUNTROWS ( FactChildCoverage ), FactChildCoverage[sig_vs_canada] = -1 )",
                "0", "Coverage", "Jurisdictions significantly below Canada (z test, recovered SEs)."),
        Measure("Change since previous cycle (pp)",
                "VAR y = MAX ( FactChildCoverage[ref_year] )\n"
                "VAR prevYear =\n    CALCULATE (\n        MAX ( FactChildCoverage[ref_year] ),\n"
                "        REMOVEFILTERS ( DimYear ),\n        FactChildCoverage[ref_year] < y,\n"
                "        NOT ISBLANK ( FactChildCoverage[pct] )\n    )\n"
                "VAR cur = [Coverage %]\n"
                "VAR prev = CALCULATE ( [Coverage %], REMOVEFILTERS ( DimYear ), DimYear[ref_year] = prevYear )\n"
                "RETURN IF ( NOT ISBLANK ( cur ) && NOT ISBLANK ( prev ), cur - prev )",
                PP, "Coverage", "Change from the jurisdiction's previous published cycle."),
    )),
    Table("FactFlu", "fct_flu.csv", (
        Col("ref_year", I, hidden=True), Col("geo_code", T, hidden=True), Col("age_code", T, hidden=True),
        Col("age_group", T), Col("sex_code", T), Col("persons", N, fmt="#,0"),
        Col("persons_lci", N, fmt="#,0"), Col("persons_uci", N, fmt="#,0"), Col("pct", N, fmt=PCT),
        Col("pct_lci", N, fmt=PCT), Col("pct_uci", N, fmt=PCT), Col("quality_code", T, hidden=True),
        Col("population_est", N, fmt="#,0"), Col("n_eff", N, fmt="0"),
        Col("sig_canada_overlap", I), Col("sig_canada_statcan", I), Col("sig_prev", I),
        Col("sig_prev_statcan", I),
    ), "CCHS influenza immunization in the past 12 months (Statistics Canada 13-10-0096-01)", (
        Measure("Flu vaccinated persons", "SUM ( FactFlu[persons] )", "#,0", "Influenza",
                "Estimated persons vaccinated in the past 12 months."),
        Measure("Flu population",
                "SUMX ( FILTER ( FactFlu, NOT ISBLANK ( FactFlu[persons] ) ), FactFlu[population_est] )",
                "#,0", "Influenza", "Population represented by cells with a published count."),
        Measure("Flu coverage % (provinces pooled)",
                "VAR v = CALCULATE ( [Flu vaccinated persons], DimGeography[geo_level] = \"Province\" )\n"
                "VAR n = CALCULATE ( [Flu population], DimGeography[geo_level] = \"Province\" )\n"
                "RETURN DIVIDE ( v, n ) * 100",
                PCT, "Influenza", "Ratio of sums over the selected provinces, ages and sexes."),
        Measure("Flu gap to 80% goal (pp)",
                "VAR p = [Flu coverage % (provinces pooled)]\nRETURN IF ( NOT ISBLANK ( p ), p - 80 )",
                PP, "Influenza", "Against the 80% goal for adults 65 and older; filter age to 65+."),
    )),
    Table("FactVpdCases", "fct_vpd_cases.csv", (
        Col("disease", T), Col("ref_year", I, hidden=True), Col("cases", N, fmt="#,0"),
        Col("rate_per_100k", N, fmt="0.00"), Col("denominator", T),
        Col("surveilled_population", N, fmt="#,0"), Col("cases_5y_mean", N, fmt="#,0.0"),
    ), "CNDSS reported cases of vaccine-preventable diseases (PHAC)", (
        Measure("Reported cases", "SUM ( FactVpdCases[cases] )", "#,0", "Disease",
                "Reported cases in the filter context."),
        Measure("Rate per 100k",
                "IF (\n    HASONEVALUE ( DimYear[ref_year] ) && HASONEVALUE ( FactVpdCases[disease] ),\n"
                "    VAR c = SUM ( FactVpdCases[cases] )\n"
                "    VAR pop = SUM ( FactVpdCases[surveilled_population] )\n"
                "    RETURN IF ( c = 0, 0, DIVIDE ( c, pop ) * 100000 )\n)",
                "0.00", "Disease", "One disease and year; the surveilled population is cases / published rate."),
        Measure("Cases 5-year mean",
                "IF (\n    HASONEVALUE ( FactVpdCases[disease] ),\n"
                "    VAR y = MAX ( DimYear[ref_year] )\n"
                "    RETURN CALCULATE ( AVERAGE ( FactVpdCases[cases] ), REMOVEFILTERS ( DimYear ),\n"
                "        DimYear[ref_year] > y - 5, DimYear[ref_year] <= y )\n)",
                "#,0.0", "Disease", "Mean of the five years ending in the selected year (mumps target < 100)."),
    )),
)

RELATIONSHIPS = (
    ("FactChildCoverage", "geo_code", "DimGeography", "geo_code"),
    ("FactChildCoverage", "ref_year", "DimYear", "ref_year"),
    ("FactChildCoverage", "cohort_code", "DimCohort", "cohort_code"),
    ("FactChildCoverage", "quality_code", "DimStatus", "status_code"),
    ("FactFlu", "geo_code", "DimGeography", "geo_code"),
    ("FactFlu", "ref_year", "DimYear", "ref_year"),
    ("FactFlu", "quality_code", "DimStatus", "status_code"),
    ("FactVpdCases", "ref_year", "DimYear", "ref_year"),
)

M_TYPE = {I: "Int64.Type", N: "type number", T: "type text"}


# --------------------------------------------------------------------------- TMDL
def _q(name: str) -> str:
    return f"'{name}'" if not name.replace("_", "").isalnum() else name


def _measure_tmdl(m: Measure) -> list[str]:
    lines = m.dax.split("\n")
    out = [f"\t/// {m.description}"]
    if len(lines) == 1:
        out.append(f"\tmeasure {_q(m.name)} = {lines[0]}")
    else:
        out.append(f"\tmeasure {_q(m.name)} =")
        out += [f"\t\t\t{ln}" for ln in lines]
    out += [f"\t\tformatString: {m.fmt}", f"\t\tdisplayFolder: {m.folder}", ""]
    return out


def table_tmdl(t: Table) -> str:
    out = [f"/// {t.description}", f"table {t.name}", ""]
    for m in t.measures:
        out += _measure_tmdl(m)
    for c in t.cols:
        out.append(f"\tcolumn {c.name}")
        out.append(f"\t\tdataType: {c.dtype}")
        if c.fmt:
            out.append(f"\t\tformatString: {c.fmt}")
        if c.hidden:
            out.append("\t\tisHidden")
        out.append(f"\t\tsummarizeBy: {c.summarize}")
        out.append(f"\t\tsourceColumn: {c.name}")
        if c.sort_by:
            out.append(f"\t\tsortByColumn: {c.sort_by}")
        out.append("")
    types = ", ".join(f'{{"{c.name}", {M_TYPE[c.dtype]}}}' for c in t.cols)
    keep = ", ".join(f'"{c.name}"' for c in t.cols)
    out += [
        f"\tpartition {t.name} = m",
        "\t\tmode: import",
        "\t\tsource =",
        "\t\t\t\tlet",
        f'\t\t\t\t    Source = Csv.Document(File.Contents(DataFolder & "{t.csv}"), '
        "[Delimiter = \",\", Encoding = 65001, QuoteStyle = QuoteStyle.Csv]),",
        "\t\t\t\t    Promoted = Table.PromoteHeaders(Source, [PromoteAllScalars = true]),",
        f"\t\t\t\t    Selected = Table.SelectColumns(Promoted, {{{keep}}}),",
        f'\t\t\t\t    Typed = Table.TransformColumnTypes(Selected, {{{types}}}, "en-US")',
        "\t\t\t\tin",
        "\t\t\t\t    Typed",
        "",
    ]
    return "\n".join(out)


def model_files() -> dict[str, str]:
    files = {
        "definition.pbism": '{\n  "version": "4.0",\n  "settings": {}\n}\n',
        "definition/database.tmdl": "database CanadaImmunization\n\tcompatibilityLevel: 1601\n",
        "definition/model.tmdl": "\n".join([
            "model Model",
            "\tculture: en-CA",
            "\tdefaultPowerBIDataSourceVersion: powerBI_V3",
            "\tsourceQueryCulture: en-CA",
            "\tdiscourageImplicitMeasures",
            "",
            *[f"ref table {t.name}" for t in TABLES],
            "",
        ]),
        "definition/expressions.tmdl": "\n".join([
            "/// Folder holding the mart CSVs (data/marts in this repository), with a trailing separator.",
            'expression DataFolder = "C:\\cio\\data\\marts\\" meta [IsParameterQuery = true, '
            'Type = "Text", IsParameterQueryRequired = true]',
            "",
        ]),
        "definition/relationships.tmdl": "\n".join(
            line
            for f, fc, t, tc in RELATIONSHIPS
            for line in (f"relationship {f}_{fc}_{t}", f"\tfromColumn: {f}.{fc}", f"\ttoColumn: {t}.{tc}", "")
        ),
    }
    for t in TABLES:
        files[f"definition/tables/{t.name}.tmdl"] = table_tmdl(t)
    return files


def write_tmdl(root: Path = MODEL_DIR) -> list[str]:
    written = []
    for rel, text in model_files().items():
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")
        written.append(rel)
    return written


def tmdl_drift(root: Path = MODEL_DIR) -> list[str]:
    """Files whose committed content differs from what the specs generate."""
    out = []
    for rel, text in model_files().items():
        p = root / rel
        if not p.exists() or p.read_text(encoding="utf-8") != text:
            out.append(rel)
    return out


def all_measures() -> dict[str, Measure]:
    return {m.name: m for t in TABLES for m in t.measures}


# --------------------------------------------------------------------------- replicas
class Replica:
    """pandas evaluation of each DAX measure for a filter context.

    A context is a dict of column -> value (or list of values) over the
    dimension and fact columns, the way slicers and visual axes filter. The
    dimension attributes are joined onto the facts as the model's
    relationships do.
    """

    def __init__(self, marts: Path = MARTS_DIR):
        geo = pd.read_csv(marts / "dim_geography.csv", keep_default_na=False, na_values=[""])
        self.cov = pd.read_csv(marts / "fct_child_coverage.csv").merge(
            geo[["geo_code", "geo_level", "region"]], on="geo_code", how="left", suffixes=("_f", ""))
        if "geo_level_f" in self.cov:
            self.cov = self.cov.drop(columns="geo_level_f")
        self.flu = pd.read_csv(marts / "fct_flu.csv").drop(columns="geo_level").merge(
            geo[["geo_code", "geo_level", "region"]], on="geo_code", how="left")
        self.vpd = pd.read_csv(marts / "fct_vpd_cases.csv")

    @staticmethod
    def _f(df: pd.DataFrame, ctx: dict) -> pd.DataFrame:
        m = np.ones(len(df), bool)
        for k, v in ctx.items():
            vals = v if isinstance(v, (list, tuple, set)) else [v]
            m &= df[k].isin(vals).to_numpy()
        return df[m]

    @staticmethod
    def _without(ctx: dict, *cols) -> dict:
        return {k: v for k, v in ctx.items() if k not in cols}

    # FactChildCoverage
    def coverage(self, ctx, col="pct"):
        d = self._f(self.cov, ctx)
        return float(d[col].iloc[0]) if len(d) == 1 and pd.notna(d[col].iloc[0]) else None

    def canada_coverage(self, ctx):
        c = self._without(ctx, "geo_code", "geo_level", "region")
        c["geo_code"] = "CA"
        return self.coverage(c)

    def gap_vs_canada(self, ctx):
        p, c = self.coverage(ctx), self.canada_coverage(ctx)
        return None if p is None or c is None else p - c

    def goal(self, ctx):
        g = self._f(self.cov, ctx).goal_pct.dropna().unique()
        return float(g[0]) if len(g) == 1 else None

    def gap_to_goal(self, ctx):
        p, g = self.coverage(ctx), self.goal(ctx)
        return None if p is None or g is None else p - g

    def jurisdictions_reporting(self, ctx):
        d = self._f(self.cov, self._without(ctx, "geo_level"))
        return int((d.pct.notna() & (d.geo_level != "National")).sum())

    def jurisdictions_meeting_goal(self, ctx):
        d = self._f(self.cov, self._without(ctx, "geo_level"))
        return int(((d.meets_goal == 1) & (d.geo_level != "National")).sum())

    def share_meeting_goal(self, ctx):
        n = self.jurisdictions_reporting(ctx)
        return None if n == 0 else self.jurisdictions_meeting_goal(ctx) / n

    def jurisdictions_below_canada(self, ctx):
        return int((self._f(self.cov, ctx).sig_vs_canada == -1).sum())

    def change_since_previous(self, ctx):
        d = self._f(self.cov, ctx)
        if d.empty:
            return None
        y = d.ref_year.max()
        base = self._without(ctx, "ref_year")
        prior = self._f(self.cov, base)
        prior = prior[(prior.ref_year < y) & prior.pct.notna()]
        if prior.empty:
            return None
        cur = self.coverage(ctx)
        prev = self.coverage({**base, "ref_year": int(prior.ref_year.max())})
        return None if cur is None or prev is None else cur - prev

    # FactFlu
    def flu_pooled(self, ctx):
        d = self._f(self.flu, self._without(ctx, "geo_level"))
        d = d[(d.geo_level == "Province") & d.persons.notna()]
        n = d.population_est.sum()
        return None if n == 0 else 100 * d.persons.sum() / n

    def flu_gap_to_goal(self, ctx):
        p = self.flu_pooled(ctx)
        return None if p is None else p - 80

    # FactVpdCases
    def rate_per_100k(self, ctx):
        d = self._f(self.vpd, ctx)
        if d.ref_year.nunique() != 1 or d.disease.nunique() != 1:
            return None
        c = d.cases.sum(min_count=1)
        if pd.isna(c):
            return None
        if c == 0:
            return 0.0
        pop = d.surveilled_population.sum(min_count=1)
        return None if pd.isna(pop) or pop == 0 else 1e5 * c / pop

    def cases_5y_mean(self, ctx):
        d = self._f(self.vpd, ctx)
        if d.disease.nunique() != 1:
            return None
        y = d.ref_year.max()
        w = self._f(self.vpd, self._without(ctx, "ref_year"))
        w = w[(w.ref_year > y - 5) & (w.ref_year <= y)]
        return None if w.cases.notna().sum() == 0 else float(w.cases.mean())


REPLICA_OF = {
    "Coverage %": "coverage",
    "Coverage lower 95%": "coverage",
    "Coverage upper 95%": "coverage",
    "Canada coverage %": "canada_coverage",
    "Gap vs Canada (pp)": "gap_vs_canada",
    "Goal %": "goal",
    "Gap to goal (pp)": "gap_to_goal",
    "Jurisdictions reporting": "jurisdictions_reporting",
    "Jurisdictions meeting goal": "jurisdictions_meeting_goal",
    "Share meeting goal": "share_meeting_goal",
    "Jurisdictions below Canada": "jurisdictions_below_canada",
    "Change since previous cycle (pp)": "change_since_previous",
    "Flu vaccinated persons": None,  # plain SUM, checked by the additivity contracts
    "Flu population": None,
    "Flu coverage % (provinces pooled)": "flu_pooled",
    "Flu gap to 80% goal (pp)": "flu_gap_to_goal",
    "Reported cases": None,
    "Rate per 100k": "rate_per_100k",
    "Cases 5-year mean": "cases_5y_mean",
}


def expected_values(out_dir: Path = OUT_DIR / "powerbi") -> pd.DataFrame:
    """Measure values for the visuals in docs/powerbi_report_spec.md."""
    r = Replica()
    rows = []
    base = {"cohort_code": "AGE02", "gender_code": "T", "ref_year": 2021}
    for antigen in ("Measles", "Pertussis (whooping cough)"):
        for geo in sorted(r.cov.geo_code.unique()):
            ctx = {**base, "antigen": antigen, "geo_code": geo}
            for m in ("Coverage %", "Gap vs Canada (pp)", "Gap to goal (pp)", "Change since previous cycle (pp)"):
                v = getattr(r, REPLICA_OF[m])(ctx)
                rows.append({"visual": "Scorecard 2021, age 2", "antigen": antigen, "geo_code": geo,
                             "ref_year": 2021, "measure": m, "value": v})
        ctx = {**base, "antigen": antigen}
        for m in ("Jurisdictions reporting", "Jurisdictions meeting goal", "Share meeting goal",
                  "Jurisdictions below Canada"):
            rows.append({"visual": "Goal cards 2021, age 2", "antigen": antigen, "geo_code": "",
                         "ref_year": 2021, "measure": m, "value": getattr(r, REPLICA_OF[m])(ctx)})
    for y in sorted(r.flu.ref_year.unique()):
        ctx = {"ref_year": int(y), "age_code": "A65P", "sex_code": "T"}
        rows.append({"visual": "Influenza 65+ trend", "antigen": "Influenza", "geo_code": "provinces",
                     "ref_year": int(y), "measure": "Flu coverage % (provinces pooled)", "value": r.flu_pooled(ctx)})
    for y in range(2007, 2017):
        rows.append({"visual": "Mumps 5-year mean", "antigen": "Mumps", "geo_code": "CA", "ref_year": y,
                     "measure": "Cases 5-year mean",
                     "value": r.cases_5y_mean({"disease": "Mumps", "ref_year": y})})
    df = pd.DataFrame(rows)
    out_dir.mkdir(parents=True, exist_ok=True)
    df.to_csv(out_dir / "expected_measure_values.csv", index=False, float_format="%.4f")
    return df
