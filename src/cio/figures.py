"""Python figures (CNDSS). The R figures cover the coverage surveys."""

from __future__ import annotations

import json

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import pandas as pd  # noqa: E402

from .sources import MARTS_DIR, OUT_DIR  # noqa: E402

BLUE, ORANGE, AQUA = "#257de0", "#f47230", "#00b894"
INK, INK2, GRID = "#191919", "#666666", "#e6e6e6"
FIG = OUT_DIR / "figures"


def _style(ax):
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    for s in ("left", "bottom"):
        ax.spines[s].set_color(INK2)
    ax.tick_params(colors=INK2, labelsize=9)
    ax.grid(axis="y", color=GRID, linewidth=0.8)
    ax.set_axisbelow(True)


def pertussis_figure():
    fit = pd.read_csv(OUT_DIR / "python" / "pertussis_fit.csv")
    res = json.loads((OUT_DIR / "python" / "results.json").read_text())["pertussis"]
    fig, ax = plt.subplots(figsize=(8, 4.2), dpi=150)
    _style(ax)
    ax.plot(fit.ref_year, fit.rate_per_100k, color=BLUE, lw=2, marker="o", ms=4.5,
            markeredgecolor="white", markeredgewidth=1, label="Reported rate")
    ax.plot(fit.ref_year, fit.fitted_rate_break, color=ORANGE, lw=2,
            label=f"Negative binomial fit, trend change at {res['break_year']}")
    ax.axvline(res["break_year"], color=INK2, lw=0.8, ls=(0, (3, 3)))
    ax.set_ylabel("Cases per 100,000", color=INK2, fontsize=9)
    ax.set_ylim(bottom=0)
    ax.legend(frameon=False, fontsize=9, loc="upper right", labelcolor=INK)
    b, a = res["irr_per_year_before"], res["irr_per_year_after"]
    ax.set_title(f"Pertussis in Canada: {100 * (b - 1):+.0f}%/year to {res['break_year']}, "
                 f"{100 * (a - 1):+.0f}%/year after", loc="left", color=INK, fontsize=11)
    fig.text(0.01, 0.01, "Source: PHAC, Canadian Notifiable Disease Surveillance System, 1990-2016. "
             f"Bootstrap p = {res['p_value_bootstrap']} for a change in trend.", fontsize=7.5, color=INK2)
    fig.tight_layout(rect=(0, 0.04, 1, 1))
    fig.savefig(FIG / "pertussis_trend.png")
    plt.close(fig)


def mumps_figure():
    v = pd.read_csv(MARTS_DIR / "fct_vpd_cases.csv")
    d = v[(v.disease == "Mumps") & v.ref_year.between(1995, 2016)]
    fig, ax = plt.subplots(figsize=(8, 4.2), dpi=150)
    _style(ax)
    ax.bar(d.ref_year, d.cases, color=BLUE, width=0.75, label="Reported cases", zorder=2)
    ax.plot(d.ref_year, d.cases_5y_mean, color=ORANGE, lw=2, label="Five-year mean", zorder=3)
    ax.axhline(100, color=INK, lw=1, ls=(0, (4, 3)), zorder=3, label="2025 target: five-year mean below 100")
    ax.set_ylabel("Cases", color=INK2, fontsize=9)
    ax.legend(frameon=False, fontsize=9, loc="upper left", bbox_to_anchor=(0, 0.93), labelcolor=INK)
    last = d[d.ref_year == 2016].cases_5y_mean.iloc[0]
    ax.set_title(f"Mumps: five-year mean of {last:.0f} cases in 2016, above the target of 100",
                 loc="left", color=INK, fontsize=11)
    fig.text(0.01, 0.01, "Source: PHAC, Canadian Notifiable Disease Surveillance System.",
             fontsize=7.5, color=INK2)
    fig.tight_layout(rect=(0, 0.04, 1, 1))
    fig.savefig(FIG / "mumps_target.png")
    plt.close(fig)


def run():
    FIG.mkdir(parents=True, exist_ok=True)
    pertussis_figure()
    mumps_figure()
