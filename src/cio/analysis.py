"""Python analytics on the marts.

1. Agreement between significance tests re-derived from published 95% limits
   and Statistics Canada's own flags (CCHS). This is an external check of
   the SE recovery and the covariance correction.
2. Pertussis incidence 1990-2016: negative binomial regression with the
   surveilled population as exposure, and a profile-likelihood search for a
   change in trend.
3. National 2025 disease reduction targets that the CNDSS series can speak
   to, evaluated on its last five years (2012-2016) as a historical baseline.
"""

from __future__ import annotations

import json
from pathlib import Path

import numpy as np
import pandas as pd
import statsmodels.api as sm
from scipy import stats

from .sources import MARTS_DIR, OUT_DIR

PY_OUT = OUT_DIR / "python"


def read_mart(name: str) -> pd.DataFrame:
    return pd.read_csv(MARTS_DIR / f"{name}.csv")


# --------------------------------------------------------------------------- 1
def cohen_kappa(a: pd.Series, b: pd.Series) -> float:
    cats = sorted(set(a) | set(b))
    t = pd.crosstab(a, b).reindex(index=cats, columns=cats, fill_value=0).to_numpy(float)
    n = t.sum()
    po = np.trace(t) / n
    pe = (t.sum(0) * t.sum(1)).sum() / n**2
    return float((po - pe) / (1 - pe))


def flag_agreement(flu: pd.DataFrame | None = None) -> tuple[pd.DataFrame, dict]:
    flu = read_mart("fct_flu") if flu is None else flu
    rows, summary = [], {}
    pairs = {
        "canada_naive": ("sig_canada_statcan", "sig_canada_naive"),
        "canada_overlap": ("sig_canada_statcan", "sig_canada_overlap"),
        "previous_year": ("sig_prev_statcan", "sig_prev"),
    }
    for label, (ref, ours) in pairs.items():
        d = flu.dropna(subset=[ref, ours])
        a, b = d[ref].astype(int), d[ours].astype(int)
        agree = int((a == b).sum())
        summary[label] = {
            "cells": len(d),
            "agree": agree,
            "agreement": round(agree / len(d), 4),
            "kappa": round(cohen_kappa(a, b), 4),
            # StatCan says different, we say not: our test too conservative
            "missed_differences": int(((a != 0) & (b == 0)).sum()),
            # we say different, StatCan says not
            "extra_differences": int(((a == 0) & (b != 0)).sum()),
            "opposite_direction": int(((a * b) < 0).sum()),
        }
        ct = pd.crosstab(a.rename("statcan"), b.rename("ours"))
        for (s, o), n in ct.stack().items():
            rows.append({"test": label, "statcan": s, "ours": o, "cells": int(n)})
    return pd.DataFrame(rows), summary


# --------------------------------------------------------------------------- 2

def nb_alpha(y, X, offset) -> float:
    """Method-of-moments NB dispersion from a Poisson fit (Cameron and Trivedi)."""
    pois = sm.GLM(y, X, family=sm.families.Poisson(), offset=offset).fit()
    mu = pois.fittedvalues
    aux = ((y - mu) ** 2 - y) / mu
    return float(max(np.sum(aux * mu) / np.sum(mu**2), 1e-6))


def pertussis_trend(vpd: pd.DataFrame | None = None, first: int = 1990, last: int = 2016) -> tuple[pd.DataFrame, dict]:
    vpd = read_mart("fct_vpd_cases") if vpd is None else vpd
    d = vpd[(vpd.disease == "Pertussis") & vpd.ref_year.between(first, last)].dropna(
        subset=["cases", "surveilled_population"]).sort_values("ref_year")
    y = d.cases.to_numpy(float)
    off = np.log(d.surveilled_population.to_numpy(float))
    t = (d.ref_year - first).to_numpy(float)

    X0 = sm.add_constant(t)
    alpha = nb_alpha(y, X0, off)
    fam = sm.families.NegativeBinomial(alpha=alpha)
    m0 = sm.GLM(y, X0, family=fam, offset=off).fit()

    # Hinge at each candidate year; profile the log-likelihood.
    profile = []
    for b in range(first + 4, last - 3):
        Xb = np.column_stack([np.ones_like(t), t, np.maximum(0, t - (b - first))])
        mb = sm.GLM(y, Xb, family=fam, offset=off).fit()
        profile.append((b, mb.llf))
    prof = pd.DataFrame(profile, columns=["break_year", "loglik"])
    best = int(prof.loc[prof.loglik.idxmax(), "break_year"])
    Xb = np.column_stack([np.ones_like(t), t, np.maximum(0, t - (best - first))])
    m1 = sm.GLM(y, Xb, family=fam, offset=off).fit()
    # The break year is searched, so the naive chi-square(1) p-value is anti-
    # conservative; a parametric bootstrap under the no-break model calibrates it.
    lr = 2 * (m1.llf - m0.llf)
    rng = np.random.default_rng(20261219)
    mu0 = np.asarray(m0.fittedvalues)
    boot = []
    for _ in range(499):
        r = 1 / alpha
        ys = rng.negative_binomial(r, r / (r + mu0))
        a0 = sm.GLM(ys, X0, family=fam, offset=off).fit().llf
        a1 = max(
            sm.GLM(ys, np.column_stack([np.ones_like(t), t, np.maximum(0, t - (bb - first))]),
                   family=fam, offset=off).fit().llf
            for bb in range(first + 4, last - 3)
        )
        boot.append(2 * (a1 - a0))
    p_boot = (1 + sum(b >= lr for b in boot)) / (1 + len(boot))

    pre = m1.params[1]
    post = m1.params[1] + m1.params[2]
    cov = m1.cov_params()
    se_post = float(np.sqrt(cov[1, 1] + cov[2, 2] + 2 * cov[1, 2]))
    z = stats.norm.ppf(0.975)
    fit = d[["ref_year", "cases", "rate_per_100k", "surveilled_population"]].copy()
    fit["fitted_rate_no_break"] = np.asarray(m0.fittedvalues) / d.surveilled_population.to_numpy() * 1e5
    fit["fitted_rate_break"] = np.asarray(m1.fittedvalues) / d.surveilled_population.to_numpy() * 1e5
    res = {
        "years": [first, last],
        "nb_alpha": round(alpha, 4),
        "irr_per_year_no_break": round(float(np.exp(m0.params[1])), 4),
        "irr_per_year_no_break_ci": [round(float(np.exp(m0.params[1] - z * m0.bse[1])), 4),
                                     round(float(np.exp(m0.params[1] + z * m0.bse[1])), 4)],
        "break_year": best,
        "irr_per_year_before": round(float(np.exp(pre)), 4),
        "irr_per_year_before_ci": [round(float(np.exp(pre - z * m1.bse[1])), 4),
                                   round(float(np.exp(pre + z * m1.bse[1])), 4)],
        "irr_per_year_after": round(float(np.exp(post)), 4),
        "irr_per_year_after_ci": [round(float(np.exp(post - z * se_post)), 4),
                                  round(float(np.exp(post + z * se_post)), 4)],
        "lr_statistic": round(float(lr), 3),
        "p_value_bootstrap": round(float(p_boot), 4),
        "bootstrap_replicates": len(boot),
        "aic_no_break": round(float(m0.aic), 2),
        "aic_break": round(float(m1.aic), 2),
    }
    return fit, {"pertussis": res, "profile": prof.to_dict(orient="records")}


# --------------------------------------------------------------------------- 3
TARGETS = [
    # disease, rule, threshold, statistic, note
    ("Poliomyelitis", "cases == 0", 0, "cases", "Maintain 0 cases of polio"),
    ("Congenital Rubella Syndrome", "cases == 0", 0, "cases", "Maintain 0 cases of CRS"),
    ("Tetanus", "cases < 5", 5, "cases", "Fewer than 5 tetanus cases a year"),
    ("Mumps", "5y mean < 100", 100, "cases_5y_mean", "Five-year mean below 100 mumps cases"),
]


def target_baseline(vpd: pd.DataFrame | None = None, years=range(2012, 2017)) -> pd.DataFrame:
    vpd = read_mart("fct_vpd_cases") if vpd is None else vpd
    out = []
    for disease, rule, thr, stat, note in TARGETS:
        for y in years:
            r = vpd[(vpd.disease == disease) & (vpd.ref_year == y)]
            v = float(r[stat].iloc[0]) if len(r) and pd.notna(r[stat].iloc[0]) else np.nan
            met = (v == 0) if rule == "cases == 0" else (v < thr)
            out.append({"disease": disease, "target": note, "ref_year": y, "statistic": stat,
                        "value": v, "met": bool(met) if pd.notna(v) else None})
    return pd.DataFrame(out)


# --------------------------------------------------------------------------- run
def run(out_dir: Path = PY_OUT) -> dict:
    out_dir.mkdir(parents=True, exist_ok=True)
    ct, flags = flag_agreement()
    ct.to_csv(out_dir / "flag_agreement_crosstab.csv", index=False)
    fit, trend = pertussis_trend()
    fit.to_csv(out_dir / "pertussis_fit.csv", index=False, float_format="%.6g")
    pd.DataFrame(trend["profile"]).to_csv(out_dir / "pertussis_break_profile.csv", index=False)
    tgt = target_baseline()
    tgt.to_csv(out_dir / "vpd_target_baseline.csv", index=False)
    results = {
        "flag_agreement": flags,
        "pertussis": trend["pertussis"],
        "targets_met_2016": {r.disease: r.met for r in tgt[tgt.ref_year == 2016].itertuples()},
    }
    (out_dir / "results.json").write_text(json.dumps(results, indent=2) + "\n")
    return results
