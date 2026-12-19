# R analytics on the marts. Run from the repository root (r/run.R).

MARTS <- "data/marts"
R_OUT <- "outputs/r"
SPSS_IN <- "data/spss"

read_mart <- function(name) {
  # "" is missing; literal strings such as "NA" or ".." stay text.
  utils::read.csv(file.path(MARTS, paste0(name, ".csv")), na.strings = "", stringsAsFactors = FALSE,
                  check.names = FALSE)
}

write_out <- function(df, name, dir = R_OUT) {
  dir.create(dir, showWarnings = FALSE, recursive = TRUE)
  utils::write.csv(df, file.path(dir, name), row.names = FALSE, na = "")
  invisible(df)
}

# --------------------------------------------------------------------------
# cNICS: national trends, 2-year-olds, 2011-2021
# --------------------------------------------------------------------------
national_trends <- function(cov = read_mart("fct_child_coverage")) {
  d <- cov[cov$geo_code == "CA" & cov$cohort_code == "AGE02" & cov$gender_code == "T" & !is.na(cov$pct), ]
  d$se <- se_logit_from_ci(d$pct_lci, d$pct_uci)
  out <- lapply(split(d, d$antigen), function(a) {
    if (nrow(a) < 4) return(NULL)
    tr <- ivw_trend(a$ref_year - 2011, logit(a$pct / 100), a$se)
    data.frame(antigen = a$antigen[1], cycles = nrow(a), first_year = min(a$ref_year),
               last_year = max(a$ref_year), pct_first = a$pct[which.min(a$ref_year)],
               pct_last = a$pct[which.max(a$ref_year)], or_per_year = tr$or_per_year,
               or_lo = tr$or_lo, or_hi = tr$or_hi, p_value = tr$p_value, q = tr$q, df = tr$df,
               dispersion = tr$phi)
  })
  out <- do.call(rbind, out)
  out[order(out$or_per_year), ]
}

# --------------------------------------------------------------------------
# cNICS: Fay-Herriot shrinkage of 2021 jurisdiction estimates
# --------------------------------------------------------------------------
fh_jurisdictions <- function(cov = read_mart("fct_child_coverage"), year = 2021, cohort = "AGE02") {
  d <- cov[cov$ref_year == year & cov$cohort_code == cohort & cov$gender_code == "T" &
             cov$geo_level != "National" & !is.na(cov$pct), ]
  res <- lapply(split(d, d$antigen), function(a) {
    a <- a[order(a$geo_code), ]
    se <- se_logit_from_ci(a$pct_lci, a$pct_uci)
    ok <- !is.na(se)
    a <- a[ok, ]
    se <- se[ok]
    y <- logit(a$pct / 100)
    fh <- fay_herriot(y, se^2, matrix(1, nrow(a), 1))
    data.frame(antigen = a$antigen, geo_code = a$geo_code, direct_pct = a$pct,
               direct_lci = a$pct_lci, direct_uci = a$pct_uci, se_logit = se,
               eblup_pct = 100 * expit(fh$eblup),
               eblup_lci = 100 * expit(fh$eblup - Z975 * sqrt(fh$mse)),
               eblup_uci = 100 * expit(fh$eblup + Z975 * sqrt(fh$mse)),
               gamma = fh$gamma, mse_ratio = fh$mse / se^2, s2u = fh$s2u,
               synthetic_pct = 100 * expit(fh$synthetic))
  })
  do.call(rbind, res)
}

# --------------------------------------------------------------------------
# CCHS: tests re-derived in R, scored against Statistics Canada's flags
# --------------------------------------------------------------------------
flu_tests <- function(flu = read_mart("fct_flu")) {
  f <- flu[!is.na(flu$pct), ]
  f$p <- f$pct / 100
  f$v <- var_p_from_ci(f$pct, f$pct_lci, f$pct_uci)
  f$pop <- f$persons / f$p
  ca <- f[f$geo_code == "CAXT", c("ref_year", "age_code", "sex_code", "p", "v", "pop")]
  names(ca)[4:6] <- c("p_ca", "v_ca", "pop_ca")
  pr <- merge(f[f$geo_level == "Province", ], ca, by = c("ref_year", "age_code", "sex_code"))
  pr$w <- pr$pop / pr$pop_ca
  naive <- z_test(pr$p, pr$v, pr$p_ca, pr$v_ca)
  over <- z_test(pr$p, pr$v, pr$p_ca, pr$v_ca, cov12 = pr$w * pr$v)
  rest <- rest_of_canada(pr$p, pr$v, pr$p_ca, pr$v_ca, pr$w)
  vs_rest <- z_test(pr$p, pr$v, rest$p_rest, rest$v_rest)
  out <- data.frame(pr[, c("ref_year", "geo_code", "age_code", "sex_code", "pct", "w")],
                    z_naive = naive$z, sig_naive = naive$sig,
                    z_overlap = over$z, sig_overlap = over$sig,
                    pct_rest = 100 * rest$p_rest, z_rest = vs_rest$z, sig_rest = vs_rest$sig,
                    sig_canada_statcan = pr$sig_canada_statcan, sig_rest_statcan = pr$sig_rest_statcan,
                    z_overlap_sql = pr$z_canada_overlap)
  out[order(out$ref_year, out$geo_code, out$age_code, out$sex_code), ]
}

score_flags <- function(ours, theirs) {
  ok <- !is.na(ours) & !is.na(theirs)
  list(cells = sum(ok), agree = sum(ours[ok] == theirs[ok]), agreement = mean(ours[ok] == theirs[ok]),
       kappa = cohen_kappa(theirs[ok], ours[ok]),
       missed = sum(theirs[ok] != 0 & ours[ok] == 0), extra = sum(theirs[ok] == 0 & ours[ok] != 0),
       opposite = sum(theirs[ok] * ours[ok] < 0))
}

alberta_65_trend <- function(tests = flu_tests(), flu = read_mart("fct_flu")) {
  ab <- flu[flu$geo_code == "AB" & flu$age_code == "A65P" & flu$sex_code == "T" & !is.na(flu$pct),
            c("ref_year", "pct", "pct_lci", "pct_uci")]
  ca <- flu[flu$geo_code == "CAXT" & flu$age_code == "A65P" & flu$sex_code == "T" & !is.na(flu$pct),
            c("ref_year", "pct", "pct_lci", "pct_uci")]
  t <- tests[tests$geo_code == "AB" & tests$age_code == "A65P" & tests$sex_code == "T",
             c("ref_year", "pct_rest", "z_rest", "sig_rest", "z_overlap", "sig_overlap")]
  m <- merge(merge(ab, ca, by = "ref_year", suffixes = c("_ab", "_ca")), t, by = "ref_year")
  m$gap_to_goal_ab <- m$pct_ab - 80
  m
}

# --------------------------------------------------------------------------
# CCHS: logistic model of influenza vaccination on effective counts
# --------------------------------------------------------------------------
AGE_LEVELS <- c("A18_34", "A12_17", "A35_49", "A50_64", "A65P")
PROV_LEVELS <- c("ON", "NL", "PE", "NS", "NB", "QC", "MB", "SK", "AB", "BC")

flu_cells <- function(flu = read_mart("fct_flu")) {
  d <- flu[flu$geo_level == "Province" & flu$age_code %in% AGE_LEVELS & flu$sex_code %in% c("M", "F") &
             !is.na(flu$pct) & !is.na(flu$pct_lci), ]
  n <- n_effective(d$pct, d$pct_lci, d$pct_uci)
  d$vacc <- round(n * d$pct / 100)
  d$unvacc <- round(n * (1 - d$pct / 100))
  d <- d[order(d$ref_year, d$geo_code, d$age_code, d$sex_code), ]
  d$cell_id <- seq_len(nrow(d))
  d
}

fit_flu_model <- function(cells = flu_cells()) {
  cells$age <- factor(cells$age_code, AGE_LEVELS)
  cells$sex <- factor(cells$sex_code, c("F", "M"))
  cells$prov <- factor(cells$geo_code, PROV_LEVELS)
  cells$year <- factor(cells$ref_year)
  fit <- stats::glm(cbind(vacc, unvacc) ~ age + sex + prov + year, family = stats::binomial, data = cells)
  co <- summary(fit)$coefficients
  phi <- sum(stats::residuals(fit, type = "pearson")^2) / fit$df.residual
  list(fit = fit, coef = data.frame(term = rownames(co), b = co[, 1], se = co[, 2],
                                    or = exp(co[, 1]), or_lo = exp(co[, 1] - Z975 * co[, 2]),
                                    or_hi = exp(co[, 1] + Z975 * co[, 2]),
                                    se_quasi = co[, 2] * sqrt(phi), row.names = NULL),
       dispersion = phi, n_cells = nrow(cells), n_eff_total = sum(cells$vacc + cells$unvacc))
}

#' Long file for SPSS: one row per cell and outcome, weighted by count.
write_spss_input <- function(cells = flu_cells(), path = file.path(SPSS_IN, "flu_cells_long.csv")) {
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
  base <- cells[, c("cell_id", "ref_year", "geo_code", "age_code", "sex_code", "pct")]
  long <- rbind(cbind(base, vaccinated = 1L, count = cells$vacc),
                cbind(base, vaccinated = 0L, count = cells$unvacc))
  long <- long[order(long$cell_id, -long$vaccinated), ]
  utils::write.csv(long, path, row.names = FALSE)
  invisible(long)
}

# --------------------------------------------------------------------------
run_analysis <- function() {
  dir.create(R_OUT, showWarnings = FALSE, recursive = TRUE)
  cov <- read_mart("fct_child_coverage")
  flu <- read_mart("fct_flu")
  tr <- write_out(national_trends(cov), "national_trends_age2.csv")
  fh <- write_out(fh_jurisdictions(cov), "fay_herriot_2021_age2.csv")
  tests <- write_out(flu_tests(flu), "cchs_flu_tests.csv")
  ab <- write_out(alberta_65_trend(tests, flu), "alberta_flu_65plus.csv")
  cells <- flu_cells(flu)
  model <- fit_flu_model(cells)
  write_out(model$coef, "flu_logistic_coefficients.csv")
  write_spss_input(cells)

  fh_ab <- fh[fh$geo_code == "AB" & fh$antigen == "Measles", ]
  res <- list(
    national_trends = lapply(split(tr, tr$antigen), function(x) as.list(x[, c("or_per_year", "or_lo", "or_hi",
                                                                              "p_value", "dispersion")])),
    fay_herriot_measles_alberta = as.list(fh_ab[, c("direct_pct", "eblup_pct", "eblup_lci", "eblup_uci",
                                                    "gamma", "mse_ratio")]),
    fay_herriot_median_mse_ratio = stats::median(fh$mse_ratio),
    flags_vs_canada_naive = score_flags(tests$sig_naive, tests$sig_canada_statcan),
    flags_vs_canada_overlap = score_flags(tests$sig_overlap, tests$sig_canada_statcan),
    flags_vs_rest_of_canada = score_flags(tests$sig_rest, tests$sig_rest_statcan),
    alberta_65plus = ab[, c("ref_year", "pct_ab", "pct_ca", "pct_rest", "z_rest", "gap_to_goal_ab")],
    flu_model = list(n_cells = model$n_cells, n_eff_total = model$n_eff_total, dispersion = model$dispersion,
                     or = stats::setNames(as.list(model$coef$or), model$coef$term))
  )
  jsonlite::write_json(res, file.path(R_OUT, "results.json"), auto_unbox = TRUE, digits = 8, pretty = TRUE)
  invisible(res)
}
