# Cross-engine checks. Each compares values computed separately:
#   check_sql     R (from published limits) vs the Snowflake SQL marts (DuckDB)
#   check_oracle  Oracle PL/SQL views vs the marts, and Oracle vs R for the
#                 rest-of-Canada test the marts do not carry
#   check_spss    PSPP running the SPSS syntax vs R
# Each returns a list with $passed and writes outputs/r/crosscheck_<name>.json.

TOL <- 1e-9

max_abs_diff <- function(a, b) {
  both <- !is.na(a) & !is.na(b)
  list(compared = sum(both), max_abs_diff = if (any(both)) max(abs(a[both] - b[both])) else 0,
       na_mismatch = sum(is.na(a) != is.na(b)))
}

save_check <- function(res, name) {
  dir.create(R_OUT, showWarnings = FALSE, recursive = TRUE)
  jsonlite::write_json(res, file.path(R_OUT, paste0("crosscheck_", name, ".json")), auto_unbox = TRUE,
                       digits = 12, pretty = TRUE)
  res
}

check_sql <- function() {
  cov <- read_mart("fct_child_coverage")
  flu <- read_mart("fct_flu")
  se_r <- se_logit_from_ci(cov$pct_lci, cov$pct_uci)
  tests <- flu_tests(flu)
  m <- merge(tests, flu[, c("ref_year", "geo_code", "age_code", "sex_code", "z_canada_naive",
                            "sig_canada_overlap", "n_eff", "vacc_eff", "unvacc_eff")],
             by = c("ref_year", "geo_code", "age_code", "sex_code"))
  cells <- flu_cells(flu)
  mc <- merge(cells[, c("ref_year", "geo_code", "age_code", "sex_code", "vacc", "unvacc")],
              flu[, c("ref_year", "geo_code", "age_code", "sex_code", "vacc_eff", "unvacc_eff")])
  res <- list(
    se_logit = max_abs_diff(se_r, cov$se_logit),
    z_canada_naive = max_abs_diff(m$z_naive, m$z_canada_naive),
    z_canada_overlap = max_abs_diff(m$z_overlap, m$z_overlap_sql),
    sig_overlap_disagreements = sum(m$sig_overlap != m$sig_canada_overlap, na.rm = TRUE),
    effective_counts_differ = sum(mc$vacc != mc$vacc_eff | mc$unvacc != mc$unvacc_eff)
  )
  res$passed <- res$se_logit$max_abs_diff < TOL && res$se_logit$na_mismatch == 0 &&
    res$z_canada_naive$max_abs_diff < TOL && res$z_canada_overlap$max_abs_diff < TOL &&
    res$z_canada_overlap$na_mismatch == 0 && res$sig_overlap_disagreements == 0 &&
    res$effective_counts_differ == 0
  save_check(res, "sql")
}

check_oracle <- function(dir = "outputs/oracle") {
  ora <- utils::read.csv(file.path(dir, "coverage_stats.csv"), na.strings = "", stringsAsFactors = FALSE)
  cov <- read_mart("fct_child_coverage")
  keys <- c("ref_year", "geo_code", "cohort_code", "gender_code", "antigen")
  m <- merge(ora, cov, by = keys, suffixes = c("_ora", "_sql"), all = TRUE)
  of <- utils::read.csv(file.path(dir, "flu_tests.csv"), na.strings = "", stringsAsFactors = FALSE)
  flu <- read_mart("fct_flu")
  fk <- c("ref_year", "geo_code", "age_code", "sex_code")
  mf <- merge(transform(of, in_ora = TRUE), transform(flu, in_sql = TRUE), by = fk,
              suffixes = c("_ora", "_sql"), all = TRUE)
  rt <- flu_tests(flu)
  mr <- merge(of, rt, by = fk, suffixes = c("_ora", "_r"))
  fa <- utils::read.csv(file.path(dir, "flag_agreement.csv"), stringsAsFactors = FALSE)
  tr <- utils::read.csv(file.path(dir, "test_results.csv"), stringsAsFactors = FALSE)
  acc <- utils::read.csv(file.path(dir, "reporter_access.csv"), stringsAsFactors = FALSE)

  res <- list(
    coverage_rows = list(oracle = nrow(ora), sql = nrow(cov), unmatched = sum(is.na(m$pct_ora) & is.na(m$quality_code_ora)) +
                           sum(is.na(m$quality_code_sql))),
    pct = max_abs_diff(m$pct_ora, m$pct_sql),
    se_logit = max_abs_diff(m$se_logit_ora, m$se_logit_sql),
    z_vs_canada = max_abs_diff(m$z_vs_canada_ora, m$z_vs_canada_sql),
    sig_vs_canada_disagreements = sum(m$sig_vs_canada_ora != m$sig_vs_canada_sql, na.rm = TRUE),
    rank_disagreements = sum(xor(is.na(m$rank_among_jurisdictions_ora), is.na(m$rank_among_jurisdictions_sql))) +
      sum(m$rank_among_jurisdictions_ora != m$rank_among_jurisdictions_sql, na.rm = TRUE),
    flu_rows = list(oracle = nrow(of), sql = nrow(flu), unmatched = sum(is.na(mf$in_ora) | is.na(mf$in_sql))),
    flu_pct = max_abs_diff(mf$pct_ora, mf$pct_sql),
    z_canada_overlap = max_abs_diff(mf$z_canada_overlap_ora, mf$z_canada_overlap_sql),
    z_prev = max_abs_diff(mf$z_prev_ora, mf$z_prev_sql),
    z_rest_vs_r = max_abs_diff(mr$z_rest_ora, mr$z_rest_r),
    oracle_flag_agreement = fa,
    oracle_tests = list(total = nrow(tr), passed = sum(tr$passed == "Y")),
    reporter_access = acc
  )
  view_ok <- all(acc$can_read[acc$object %in% c("v_coverage_stats", "v_flu_tests")] == "Y")
  base_blocked <- all(acc$can_read[!acc$object %in% c("v_coverage_stats", "v_flu_tests")] == "N")
  res$passed <- res$coverage_rows$unmatched == 0 && res$pct$max_abs_diff == 0 &&
    res$se_logit$max_abs_diff < TOL && res$se_logit$na_mismatch == 0 &&
    res$z_vs_canada$max_abs_diff < TOL && res$z_vs_canada$na_mismatch == 0 &&
    res$sig_vs_canada_disagreements == 0 && res$rank_disagreements == 0 &&
    res$flu_rows$unmatched == 0 && res$flu_pct$max_abs_diff == 0 && res$flu_pct$na_mismatch == 0 &&
    res$z_canada_overlap$max_abs_diff < TOL &&
    res$z_canada_overlap$na_mismatch == 0 && res$z_prev$max_abs_diff < TOL && res$z_prev$na_mismatch == 0 &&
    res$z_rest_vs_r$max_abs_diff < TOL && res$z_rest_vs_r$na_mismatch == 0 &&
    res$oracle_tests$passed == res$oracle_tests$total && view_ok && base_blocked
  save_check(res, "oracle")
}

# --- PSPP output -----------------------------------------------------------------
csv_fields <- function(line) {
  if (!nzchar(line)) return(character())
  scan(text = line, what = "", sep = ",", quote = "\"", quiet = TRUE, na.strings = character(),
       strip.white = TRUE, blank.lines.skip = FALSE)
}

pspp_tables <- function(lines, title) {
  starts <- grep(paste0("^\"?Table: ", title), lines)
  lapply(starts, function(i) {
    j <- i + 1
    rows <- list()
    while (j <= length(lines) && nzchar(trimws(lines[j])) && !grepl("^\"?Table: ", lines[j])) {
      rows[[length(rows) + 1]] <- csv_fields(lines[j])
      j <- j + 1
    }
    rows
  })
}

num_after <- function(row, label) {
  k <- which(trimws(row) == label)
  if (!length(k)) return(NA_real_)
  vals <- suppressWarnings(as.numeric(row[(k[1] + 1):length(row)]))
  vals[!is.na(vals)][1]
}

SPSS_TERM <- c("(Intercept)" = "Constant", ageA12_17 = "a12_17", ageA35_49 = "a35_49", ageA50_64 = "a50_64",
               ageA65P = "a65p", sexM = "male", provNL = "nl", provPE = "pe", provNS = "ns", provNB = "nb",
               provQC = "qc", provMB = "mb", provSK = "sk", provAB = "ab", provBC = "bc",
               year2016 = "y2016", year2017 = "y2017", year2018 = "y2018", year2019 = "y2019",
               year2020 = "y2020", year2022 = "y2022")

check_spss <- function(dir = "outputs/spss") {
  cells <- flu_cells()
  long <- rbind(data.frame(age_code = cells$age_code, geo_code = cells$geo_code, ref_year = cells$ref_year,
                           y = 1, w = cells$vacc),
                data.frame(age_code = cells$age_code, geo_code = cells$geo_code, ref_year = cells$ref_year,
                           y = 0, w = cells$unvacc))
  by_age_r <- sapply(split(long, long$age_code), function(d) stats::weighted.mean(d$y, d$w))
  sa <- utils::read.csv(file.path(dir, "flu_by_age.csv"), stringsAsFactors = FALSE)
  sa$age_code <- trimws(sa$age_code)
  key <- paste(long$geo_code, long$ref_year)
  by_py_r <- sapply(split(long, key), function(d) stats::weighted.mean(d$y, d$w))
  sp <- utils::read.csv(file.path(dir, "flu_by_province_year.csv"), stringsAsFactors = FALSE)
  sp_key <- paste(trimws(sp$geo_code), sp$ref_year)

  model <- fit_flu_model(cells)
  lines <- readLines(file.path(dir, "pspp_output.csv"), warn = FALSE)
  tab <- pspp_tables(lines, "Variables in the Equation")
  b_spss <- vapply(names(SPSS_TERM), function(term) {
    for (t in tab) for (row in t) {
      x <- num_after(row, SPSS_TERM[[term]])
      if (!is.na(x)) return(x)
    }
    NA_real_
  }, numeric(1))
  b_r <- stats::setNames(model$coef$b, model$coef$term)[names(SPSS_TERM)]

  res <- list(
    weighted_by_age = max_abs_diff(sa$p_vacc, unname(by_age_r[sa$age_code])),
    weighted_n_by_age = max_abs_diff(sa$n_eff, as.numeric(tapply(long$w, long$age_code, sum)[sa$age_code])),
    weighted_by_province_year = max_abs_diff(sp$p_vacc, unname(by_py_r[sp_key])),
    groups = list(age = nrow(sa), province_year = nrow(sp)),
    logistic_terms_found = sum(!is.na(b_spss)),
    logistic_terms = length(SPSS_TERM),
    logistic_max_abs_diff = max(abs(b_spss - b_r), na.rm = TRUE),
    coefficients = data.frame(term = names(SPSS_TERM), spss = unname(b_spss), r = unname(b_r))
  )
  # PSPP prints coefficients to 3 decimals in its tables; the exported
  # aggregates carry 10, so they are held to a much tighter tolerance.
  res$passed <- res$weighted_by_age$max_abs_diff < TOL && res$weighted_n_by_age$max_abs_diff == 0 &&
    res$weighted_by_province_year$max_abs_diff < TOL && res$groups$age == 5 &&
    res$logistic_terms_found == res$logistic_terms && res$logistic_max_abs_diff < 0.0051
  save_check(res, "spss")
}
