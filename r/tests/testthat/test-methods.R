root <- normalizePath(file.path(testthat::test_path(), "..", "..", ".."))
for (f in list.files(file.path(root, "r", "R"), pattern = "\\.R$", full.names = TRUE)) source(f)

test_that("SE recovery inverts a logit-scale interval exactly", {
  p <- c(0.05, 0.3, 0.62, 0.95)
  se <- c(0.4, 0.1, 0.25, 0.3)
  lci <- 100 * expit(logit(p) - Z975 * se)
  uci <- 100 * expit(logit(p) + Z975 * se)
  expect_equal(se_logit_from_ci(lci, uci), se, tolerance = 1e-12)
  expect_true(is.na(se_logit_from_ci(0, 10)))
  expect_true(is.na(se_logit_from_ci(90, 100)))
})

test_that("effective sample size matches a binomial when the CI is a Wald logit CI", {
  n <- 400; p <- 0.3
  se <- 1 / sqrt(n * p * (1 - p))  # SE of logit(p_hat) for a simple random sample
  lci <- 100 * expit(logit(p) - Z975 * se)
  uci <- 100 * expit(logit(p) + Z975 * se)
  expect_equal(n_effective(100 * p, lci, uci), n, tolerance = 1e-10)
})

test_that("rest-of-Canada algebra recovers the complement exactly", {
  w <- 0.12; p_i <- 0.64; p_r <- 0.60; v_i <- 4e-4; v_r <- 2e-5
  p_ca <- w * p_i + (1 - w) * p_r
  v_ca <- w^2 * v_i + (1 - w)^2 * v_r
  r <- rest_of_canada(p_i, v_i, p_ca, v_ca, w)
  expect_equal(r$p_rest, p_r, tolerance = 1e-12)
  expect_equal(r$v_rest, v_r, tolerance = 1e-12)
  # The overlap-corrected variance of p_i - p_CA equals the variance of
  # (1 - w)(p_i - p_rest), so the two tests have the same z.
  z_overlap <- z_test(p_i, v_i, p_ca, v_ca, cov12 = w * v_i)$z
  z_rest <- z_test(p_i, v_i, r$p_rest, r$v_rest)$z
  expect_equal(z_overlap, z_rest, tolerance = 1e-12)
})

test_that("inverse-variance trend equals weighted least squares", {
  yr <- 0:5; y <- c(0.1, 0.25, 0.28, 0.45, 0.52, 0.61); se <- c(0.1, 0.12, 0.09, 0.11, 0.1, 0.08)
  tr <- ivw_trend(yr, y, se)
  fit <- lm(y ~ yr, weights = 1 / se^2)
  expect_equal(tr$slope, unname(coef(fit)[2]))
  expect_gte(tr$phi, 1)
})

test_that("Fay-Herriot shrinks noisy estimates more", {
  set.seed(1)
  D <- c(rep(0.01, 8), rep(0.5, 4))
  y <- rnorm(12, 1, sqrt(0.05 + D))
  fh <- fay_herriot(y, D, matrix(1, 12, 1))
  expect_true(all(fh$gamma > 0 & fh$gamma < 1))
  expect_lt(mean(fh$gamma[9:12]), mean(fh$gamma[1:8]))
  expect_true(all(fh$mse <= D + 1e-12 | fh$gamma > 0.99))
})

test_that("kappa matches a hand-worked example", {
  expect_equal(cohen_kappa(c(1, 1, 1, 0, 0, 0), c(1, 1, 0, 0, 0, 0)), 2 / 3)
})
