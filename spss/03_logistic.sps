* Encoding: UTF-8.
* =============================================================================.
* 03_logistic.sps
* Logistic regression of influenza vaccination on age group, sex, province
* and year, fitted to the effective counts (frequency weights). R fits the
* same model with glm(cbind(vacc, unvacc) ~ ...) and the CI cross-check
* compares the coefficients.
*
* Standard errors here treat effective respondents as independent. The
* model's Pearson dispersion (reported by R, about 2.9) shows the cells vary
* more than that, so R also reports quasi-binomial standard errors.
* =============================================================================.

GET FILE='outputs/spss/flu_cells.sav'.
WEIGHT BY count.

LOGISTIC REGRESSION VARIABLES=vaccinated
  WITH a12_17 a35_49 a50_64 a65p male nl pe ns nb qc mb sk ab bc
       y2016 y2017 y2018 y2019 y2020 y2022
  /CRITERIA=BCON(0.00000001) ITERATE(100) CUT(0.5)
  /PRINT=CI(95).

WEIGHT OFF.
