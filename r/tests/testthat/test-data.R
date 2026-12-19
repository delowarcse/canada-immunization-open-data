root <- normalizePath(file.path(testthat::test_path(), "..", "..", ".."))
for (f in list.files(file.path(root, "r", "R"), pattern = "\\.R$", full.names = TRUE)) source(f)
old <- setwd(root)
withr::defer(setwd(old), teardown_env())

test_that("R reproduces the SQL marts from published limits alone", {
  expect_true(check_sql()$passed)
})

test_that("overlap-corrected tests reproduce Statistics Canada's flags", {
  t <- flu_tests()
  s <- score_flags(t$sig_overlap, t$sig_canada_statcan)
  expect_gt(s$agreement, 0.99)
  expect_equal(s$opposite, 0)
  r <- score_flags(t$sig_rest, t$sig_rest_statcan)
  expect_gt(r$agreement, 0.98)
})

test_that("the logistic model has the expected direction for age", {
  m <- fit_flu_model()
  or <- setNames(m$coef$or, m$coef$term)
  expect_gt(or[["ageA65P"]], or[["ageA50_64"]])
  expect_gt(or[["ageA50_64"]], 1)
  expect_gt(m$dispersion, 1)  # cells vary more than binomial: reported, not hidden
})

test_that("SPSS input has two rows per cell and the cell counts", {
  cells <- flu_cells()
  f <- tempfile(fileext = ".csv")
  long <- write_spss_input(cells, f)
  expect_equal(nrow(long), 2 * nrow(cells))
  expect_equal(sum(long$count), sum(cells$vacc + cells$unvacc))
})

test_that("Oracle extracts agree with the marts (when present)", {
  skip_if_not(file.exists(file.path(root, "outputs", "oracle", "coverage_stats.csv")), "no Oracle extracts")
  expect_true(check_oracle()$passed)
})

test_that("PSPP output agrees with R (when present)", {
  skip_if_not(file.exists(file.path(root, "outputs", "spss", "pspp_output.csv")), "no PSPP output")
  expect_true(check_spss()$passed)
})
