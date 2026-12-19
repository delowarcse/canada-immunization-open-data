#!/usr/bin/env Rscript
# R steps, run from the repository root:
#   Rscript r/run.R analyze       analytics, SPSS input, figures
#   Rscript r/run.R check-sql     R's independent SE recovery and tests vs the SQL marts
#   Rscript r/run.R check-spss    PSPP output vs R
#   Rscript r/run.R check-oracle  Oracle extracts vs the SQL marts
#   Rscript r/run.R test          testthat suite
args <- commandArgs(trailingOnly = TRUE)
step <- if (length(args)) args[1] else "analyze"

for (f in list.files("r/R", pattern = "\\.R$", full.names = TRUE)) source(f)

if (step == "analyze") {
  res <- run_analysis()
  make_figures()
  cat(jsonlite::toJSON(res[c("flags_vs_canada_overlap", "flags_vs_rest_of_canada", "fay_herriot_measles_alberta")],
                       auto_unbox = TRUE, pretty = TRUE), "\n")
} else if (step == "check-sql") {
  r <- check_sql()
  print(r)
  if (!r$passed) quit(status = 1)
} else if (step == "check-spss") {
  r <- check_spss()
  str(r)
  if (!r$passed) quit(status = 1)
} else if (step == "check-oracle") {
  r <- check_oracle()
  str(r)
  if (!r$passed) quit(status = 1)
} else if (step == "test") {
  res <- testthat::test_dir("r/tests/testthat", reporter = "summary", stop_on_failure = TRUE)
} else {
  stop("unknown step: ", step)
}
