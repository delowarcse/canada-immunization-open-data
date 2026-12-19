# Methodology

Every number in this repository starts from published aggregates:
an estimate, its 95% confidence limits, and (for CCHS) a weighted count.
No microdata are used. This page explains what can be recovered from such
tables, how that recovery is checked, and what the limits are.

## 1. Standard errors from published confidence limits

Statistics Canada publishes 95% limits, not standard errors. For both tables
used here the limits are **symmetric on the logit scale**: for 937 cNICS and
1,400 CCHS estimates, the asymmetry
`(logit U − logit P) − (logit P − logit L)` stays within what the 0.1-point
rounding of P, L and U can produce. The `ci_symmetric_on_logit_scale`
contract checks this on every build. So

```
SE(logit p) = (logit U − logit L) / (2 × 1.959963984540054)
Var(p)      = (SE(logit p) × p(1 − p))²            (delta method)
n_eff       = p(1 − p) / Var(p)                    (effective sample size)
```

Rebuilding the limits from P and the recovered SE gives back the published
limits within rounding for more than 99% of estimates (Python and Oracle
tests).

Three engines implement this separately: the Snowflake SQL models (run on
DuckDB and natively on Snowflake), R (`r/R/methods.R`), and Oracle PL/SQL
(`cio_stats`). They agree to within 1e-13.

## 2. Comparing a province with Canada

A province is part of Canada, so the two estimates are positively
correlated. With provinces sampled independently and `w` the province's
share of the population (CCHS publishes counts, so `w` = persons / percent,
relative to Canada), `Cov(p_i, p_CA) = w Var(p_i)` and

```
Var(p_i − p_CA) = Var(p_i) + Var(p_CA) − 2 w Var(p_i)
```

Ignoring the covariance overstates the variance, so differences are missed.

**Check against the publisher.** CCHS publishes its own "statistically
different from Canada" flag for each cell, computed from the microdata with
bootstrap weights. The re-derived tests were scored against those flags:

| Test | Cells | Agree | κ | Missed | Extra | Opposite |
|---|---:|---:|---:|---:|---:|---:|
| vs Canada, independence assumed | 1,071 | 1,031 (96.3%) | 0.936 | 40 | 0 | 0 |
| vs Canada, overlap-corrected | 1,070 | 1,068 (99.8%) | 0.997 | 0 | 2 | 0 |
| vs rest of Canada (2022) | 169 | 168 (99.4%) | 0.989 | 0 | 1 | 0 |
| vs previous year | 978 | 973 (99.5%) | 0.985 | 2 | 3 | 0 |

So the publisher's significance tests can be reproduced from the published
table alone, and the overlap correction matters: it recovers all 40
differences the naive test missed.

**Rest of Canada.** With `p_CA = w p_i + (1 − w) p_rest`:

```
p_rest = (p_CA − w p_i) / (1 − w)
V_rest = (V_CA − w² V_i) / (1 − w)²
```

Algebraically the province-vs-rest z equals the overlap-corrected
province-vs-Canada z (`r/tests/testthat/test-methods.R` proves it
numerically).

cNICS does not publish counts, so its province-vs-Canada tests
(`FCT_CHILD_COVERAGE.Z_VS_CANADA`) assume independence and are
conservative.

**Pooling.** Pooling the ten provinces as a ratio of sums
(Σ persons / Σ persons ÷ p) reproduces the published "Canada (excluding
territories)" percent in 108 complete cells. The median difference is 0.03
points and the largest is 0.07. That validates the population
back-calculation the Power BI pooled measure relies on.

## 3. Models

**National trends (R, `ivw_trend`).** Inverse-variance weighted regression
of logit coverage on year over the six cNICS cycles. When residual
heterogeneity exceeds sampling error (Q > df), the slope SE is inflated by
√(Q/df). Pneumococcal coverage has Q/df ≈ 12, which points to a change in
measurement (the schedule definition) rather than a smooth trend, and is
reported as such.

**Fay-Herriot (R, `fay_herriot`).** Area-level model across the 13
jurisdictions for 2021 coverage at age 2, logit scale, sampling variances
treated as known, REML for the between-area variance, Prasad-Rao MSE.
Nunavut's very low coverage makes the between-area variance large, so
shrinkage is small: the median MSE ratio is 0.97 and Alberta's γ is 0.96.
The model is included because it is the right tool. The honest result is
that, with this spread, the direct estimates already stand.

**Influenza logistic model (R and SPSS).** Binomial GLM on the effective
counts (vaccinated, unvaccinated) of 682 province × year × age × sex cells
(10 provinces, 5 age groups, 2 sexes, 7 years). The Pearson dispersion is
2.9: cells vary more than effective-count binomial sampling implies (rounding
of n_eff, design effects not captured). The SPSS syntax fits the same model
with frequency weights. R reports both model-based and quasi-binomial SEs.

**Pertussis (Python, `analysis.pertussis_trend`).** Negative binomial
regression of annual national cases, 1990–2016, with
log(surveilled population) as offset, plus a hinge term for a change in
trend. The break year is chosen by profile likelihood. Because the break
year is searched, the likelihood-ratio statistic's p-value comes from a
parametric bootstrap (499 replicates) under the no-break model, not
from χ²(1).

**Surveilled population.** CNDSS rates exclude provinces that did not
report a disease that year (PHAC's guide lists them), so cases ÷ rate gives
the population actually under surveillance. That population, not census
population, is the correct exposure. For congenital rubella syndrome the
denominator is live births.

## 4. National goals and targets

Coverage goals (95% by age 2 and 7, 90% for adolescents, 80% influenza
65+) and disease reduction targets are from PHAC,
[Vaccination coverage goals and vaccine preventable disease reduction targets by 2025](https://www.canada.ca/en/public-health/services/immunization-vaccine-priorities/national-immunization-strategy/vaccination-coverage-goals-vaccine-preventable-diseases-reduction-targets-2025.html).
The page measures the MMR goal at age 2 by mumps coverage; measles and
rubella carry the same goal and are marked `SAME_VACCINE` in
`DIM_COVERAGE_GOAL`. cNICS reports coverage by antigen, which is a close but
not identical proxy for the dose-count definitions on that page.

CNDSS ends in 2016, so the target checks are a historical baseline
(2012–2016), not current performance. The measles target concerns
*endemic* cases, which CNDSS counts do not separate from imported ones, so
measles is not scored.

## 5. Limitations

* cNICS coverage rests on parent-reported and record-checked vaccination
  in a sample survey. Provincial estimates exist only for 2013, 2017 and 2021.
* CCHS 2021 influenza estimates were not published. "Previous reference
  period" for 2022 is therefore 2020.
* The recovered SEs reproduce the published intervals, but covariances
  between estimates (other than province ⊂ Canada) are unknown. Contrasts
  between ages or years in one province treat them as independent.
* Gender categories differ by source (cNICS: Men+ / Women+; CCHS: males /
  females) and are not combined.
* CNDSS counts reflect reporting practice. PHAC notes systematic
  under-reporting of chickenpox, which is kept descriptive only.
