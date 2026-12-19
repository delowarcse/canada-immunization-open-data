# Statistical methods for published aggregate estimates.
#
# Everything here starts from what Statistics Canada publishes: an estimate
# and its 95% confidence limits. Nothing here reads the SQL-derived columns,
# so R is an independent implementation of the same ideas. crosscheck.R
# compares the two.

Z975 <- stats::qnorm(0.975)

logit <- function(p) log(p / (1 - p))
expit <- function(x) 1 / (1 + exp(-x))

#' Standard error on the logit scale recovered from published limits.
#' Statistics Canada's limits are symmetric on the logit scale (see the
#' ci_symmetric_on_logit_scale contract), so the half-width there is 1.96 SE.
se_logit_from_ci <- function(lci, uci) {
  ok <- !is.na(lci) & !is.na(uci) & lci > 0 & uci < 100
  out <- rep(NA_real_, length(lci))
  out[ok] <- (logit(uci[ok] / 100) - logit(lci[ok] / 100)) / (2 * Z975)
  out
}

#' Variance of a proportion (0-1 scale) by the delta method.
var_p_from_ci <- function(pct, lci, uci) {
  p <- pct / 100
  (se_logit_from_ci(lci, uci) * p * (1 - p))^2
}

#' Effective sample size: the simple-random-sample size with the same variance.
n_effective <- function(pct, lci, uci) {
  p <- pct / 100
  p * (1 - p) / var_p_from_ci(pct, lci, uci)
}

#' Two-sided z test of two estimates; covariance optional.
z_test <- function(p1, v1, p2, v2, cov12 = 0) {
  z <- (p1 - p2) / sqrt(v1 + v2 - 2 * cov12)
  data.frame(z = z, p_value = 2 * stats::pnorm(-abs(z)), sig = ifelse(abs(z) > Z975, sign(z), 0))
}

#' A province against the rest of Canada, from published province and
#' Canada estimates. With w the province's population share and provinces
#' sampled independently, p_CA = w p_i + (1 - w) p_rest, so
#'   p_rest = (p_CA - w p_i) / (1 - w)
#'   V_rest = (V_CA - w^2 V_i) / (1 - w)^2.
rest_of_canada <- function(p_i, v_i, p_ca, v_ca, w) {
  p_rest <- (p_ca - w * p_i) / (1 - w)
  v_rest <- (v_ca - w^2 * v_i) / (1 - w)^2
  v_rest[v_rest <= 0] <- NA_real_
  data.frame(p_rest = p_rest, v_rest = v_rest)
}

#' Inverse-variance weighted linear trend on the logit scale, with a
#' multiplicative dispersion correction when residual heterogeneity exceeds
#' what the sampling variances explain (Q > df).
ivw_trend <- function(year, est_logit, se_logit) {
  w <- 1 / se_logit^2
  fit <- stats::lm(est_logit ~ year, weights = w)
  b <- stats::coef(fit)[["year"]]
  q <- sum(w * stats::residuals(fit)^2)
  df <- length(year) - 2
  phi <- max(1, q / df)
  xbar <- sum(w * year) / sum(w)
  se_b <- sqrt(phi / sum(w * (year - xbar)^2))
  list(slope = b, se = se_b, q = q, df = df, phi = phi,
       p_value = 2 * stats::pnorm(-abs(b / se_b)),
       or_per_year = exp(b), or_lo = exp(b - Z975 * se_b), or_hi = exp(b + Z975 * se_b))
}

#' Fay-Herriot area-level model with REML variance and Prasad-Rao MSE.
#' y: direct estimates, D: their sampling variances (treated as known).
fay_herriot <- function(y, D, X) {
  m <- length(y)
  reml_negll <- function(log_s2) {
    V <- exp(log_s2) + D
    Vi <- 1 / V
    XtViX <- crossprod(X, X * Vi)
    beta <- solve(XtViX, crossprod(X, y * Vi))
    r <- y - X %*% beta
    0.5 * (sum(log(V)) + as.numeric(determinant(XtViX, logarithm = TRUE)$modulus) + sum(r^2 * Vi))
  }
  opt <- stats::optimize(reml_negll, c(log(1e-8), log(10 * stats::var(y) + 1e-6)))
  s2u <- exp(opt$minimum)
  Vi <- 1 / (s2u + D)
  XtViX <- crossprod(X, X * Vi)
  beta <- solve(XtViX, crossprod(X, y * Vi))
  synth <- as.numeric(X %*% beta)
  gamma <- s2u / (s2u + D)
  eblup <- gamma * y + (1 - gamma) * synth
  inv <- solve(XtViX)
  g1 <- gamma * D
  g2 <- (1 - gamma)^2 * rowSums((X %*% inv) * X)
  g3 <- D^2 / (s2u + D)^3 * (2 / sum(Vi^2))
  list(eblup = eblup, mse = g1 + g2 + 2 * g3, gamma = gamma, beta = as.numeric(beta), s2u = s2u,
       synthetic = synth)
}

#' Cohen's kappa for two vectors of categorical codes.
cohen_kappa <- function(a, b) {
  lv <- sort(unique(c(a, b)))
  t <- table(factor(a, lv), factor(b, lv))
  n <- sum(t)
  po <- sum(diag(t)) / n
  pe <- sum(rowSums(t) * colSums(t)) / n^2
  (po - pe) / (1 - pe)
}
