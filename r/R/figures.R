# ggplot2 figures for the coverage surveys. Palette: blue, orange, aqua
# (validated for colour-vision deficiency); ink #191919 / #666666.

BLUE <- "#257de0"; ORANGE <- "#f47230"; AQUA <- "#00b894"
INK <- "#191919"; INK2 <- "#666666"; GRIDC <- "#e6e6e6"
FIG <- "outputs/figures"

theme_cio <- function() {
  ggplot2::theme_minimal(base_size = 10) +
    ggplot2::theme(
      text = ggplot2::element_text(colour = INK),
      axis.text = ggplot2::element_text(colour = INK2),
      axis.title = ggplot2::element_text(colour = INK2, size = 9),
      panel.grid.major = ggplot2::element_line(colour = GRIDC, linewidth = 0.4),
      panel.grid.minor = ggplot2::element_blank(),
      plot.title = ggplot2::element_text(size = 11.5, colour = INK),
      plot.subtitle = ggplot2::element_text(size = 9, colour = INK2),
      plot.caption = ggplot2::element_text(size = 7.5, colour = INK2, hjust = 0),
      plot.title.position = "plot", plot.caption.position = "plot",
      legend.position = "top", legend.justification = "left", legend.title = ggplot2::element_blank()
    )
}

save_fig <- function(p, name, w = 8, h = 4.6) {
  dir.create(FIG, showWarnings = FALSE, recursive = TRUE)
  ggplot2::ggsave(file.path(FIG, name), p, width = w, height = h, dpi = 150, bg = "white")
}

fig_scorecard <- function(cov = read_mart("fct_child_coverage"), geo = read_mart("dim_geography"),
                          antigen = "Measles") {
  d <- cov[cov$ref_year == 2021 & cov$cohort_code == "AGE02" & cov$gender_code == "T" &
             cov$antigen == antigen & !is.na(cov$pct), ]
  d <- merge(d, geo[, c("geo_code", "geo_name")], by = "geo_code")
  lv <- d$geo_name[order(d$pct)]
  d$y <- match(d$geo_name, lv)
  d$kind <- ifelse(d$geo_code == "CA", "Canada", "Province or territory")
  p <- ggplot2::ggplot(d, ggplot2::aes(y = y, x = pct, colour = kind)) +
    ggplot2::geom_vline(xintercept = 95, colour = INK, linewidth = 0.5, linetype = "22") +
    ggplot2::annotate("text", x = 95, y = nrow(d) + 0.9, label = "95% goal", hjust = 1.08, size = 3,
                      colour = INK) +
    ggplot2::geom_errorbar(ggplot2::aes(xmin = pct_lci, xmax = pct_uci), orientation = "y", width = 0,
                           linewidth = 0.9) +
    ggplot2::geom_point(size = 2.6, stroke = 1, fill = "white") +
    ggplot2::scale_colour_manual(values = c("Canada" = ORANGE, "Province or territory" = BLUE)) +
    ggplot2::scale_x_continuous(limits = c(20, 100), breaks = seq(20, 100, 10),
                                labels = function(x) paste0(x, "%")) +
    ggplot2::scale_y_continuous(breaks = seq_along(lv), labels = lv, expand = ggplot2::expansion(add = c(0.6, 1.2))) +
    ggplot2::coord_cartesian(clip = "off") +
    ggplot2::labs(x = "Children aged 2 with measles vaccine (95% CI)", y = NULL,
                  title = "Measles coverage at age 2, 2021: 2 of 13 jurisdictions at the 95% goal",
                  subtitle = "Alberta 88.4% (83.3 to 92.1); Nunavut 34.6% (24.0 to 46.9)",
                  caption = "Source: Statistics Canada, table 13-10-0870-01 (Childhood National Immunization Coverage Survey).") +
    theme_cio() + ggplot2::theme(panel.grid.major.y = ggplot2::element_blank())
  save_fig(p, "measles_scorecard_2021.png", h = 5)
}

fig_national_trends <- function(cov = read_mart("fct_child_coverage")) {
  keep <- c("Measles", "Pertussis (whooping cough)", "Varicella")
  d <- cov[cov$geo_code == "CA" & cov$cohort_code == "AGE02" & cov$gender_code == "T" & cov$antigen %in% keep, ]
  d$antigen <- factor(d$antigen, keep)
  pal <- stats::setNames(c(BLUE, ORANGE, AQUA), keep)
  ends <- d[d$ref_year == max(d$ref_year), ]
  ends$label <- sub(" \\(whooping cough\\)", "", ends$antigen)
  p <- ggplot2::ggplot(d, ggplot2::aes(ref_year, pct, colour = antigen, fill = antigen)) +
    ggplot2::geom_hline(yintercept = 95, colour = INK, linewidth = 0.5, linetype = "22") +
    ggplot2::geom_ribbon(ggplot2::aes(ymin = pct_lci, ymax = pct_uci), alpha = 0.15, colour = NA) +
    ggplot2::geom_line(linewidth = 1) +
    ggplot2::geom_point(size = 2.2, shape = 21, fill = "white", stroke = 1.2) +
    ggplot2::geom_text(data = ends, ggplot2::aes(label = label), hjust = -0.15, size = 3.2, show.legend = FALSE) +
    ggplot2::annotate("text", x = 2011, y = 95, label = "95% goal", vjust = -0.5, hjust = 0, size = 3,
                      colour = INK) +
    ggplot2::scale_colour_manual(values = pal, guide = "none") +
    ggplot2::scale_fill_manual(values = pal, guide = "none") +
    ggplot2::scale_x_continuous(breaks = seq(2011, 2021, 2), expand = ggplot2::expansion(add = c(0.3, 2.2))) +
    ggplot2::scale_y_continuous(limits = c(55, 100), labels = function(x) paste0(x, "%")) +
    ggplot2::labs(x = NULL, y = "Children aged 2 (95% CI)",
                  title = "Canada, age 2: varicella up 17 points since 2011; pertussis still below 80%",
                  caption = "Source: Statistics Canada, table 13-10-0870-01. Survey cycles 2011-2021.") +
    theme_cio()
  save_fig(p, "national_trends_age2.png")
}

fig_alberta_flu <- function(flu = read_mart("fct_flu")) {
  d <- flu[flu$geo_code %in% c("AB", "CAXT") & flu$age_code == "A65P" & flu$sex_code == "T", ]
  # 2021 was not collected; an NA row breaks the line instead of joining across the gap.
  gap <- data.frame(ref_year = 2021, geo_code = c("AB", "CAXT"), pct = NA, pct_lci = NA, pct_uci = NA)
  d <- rbind(d[, names(gap)], gap)
  d$series <- ifelse(d$geo_code == "AB", "Alberta", "Canada (excluding territories)")
  pal <- c("Alberta" = BLUE, "Canada (excluding territories)" = ORANGE)
  p <- ggplot2::ggplot(d, ggplot2::aes(ref_year, pct, colour = series, fill = series)) +
    ggplot2::geom_hline(yintercept = 80, colour = INK, linewidth = 0.5, linetype = "22") +
    ggplot2::annotate("text", x = 2015, y = 80, label = "80% goal, adults 65+", vjust = -0.5, hjust = 0,
                      size = 3, colour = INK) +
    ggplot2::geom_errorbar(ggplot2::aes(ymin = pct_lci, ymax = pct_uci), width = 0, linewidth = 0.8,
                           position = ggplot2::position_dodge(width = 0.25), na.rm = TRUE) +
    ggplot2::geom_line(linewidth = 1, na.rm = TRUE, position = ggplot2::position_dodge(width = 0.25)) +
    ggplot2::geom_point(size = 2.2, shape = 21, fill = "white", stroke = 1.2, na.rm = TRUE,
                        position = ggplot2::position_dodge(width = 0.25)) +
    ggplot2::scale_colour_manual(values = pal) + ggplot2::scale_fill_manual(values = pal) +
    ggplot2::scale_x_continuous(breaks = 2015:2022) +
    ggplot2::scale_y_continuous(limits = c(50, 85), labels = function(x) paste0(x, "%")) +
    ggplot2::labs(x = NULL, y = "Influenza vaccine in past 12 months (95% CI)",
                  title = "Adults 65+: Alberta above Canada but 14 points short of the goal in 2022",
                  caption = paste("Source: Statistics Canada, table 13-10-0096-01 (Canadian Community Health",
                                  "Survey). 2021 not published.")) +
    theme_cio()
  save_fig(p, "alberta_flu_65plus.png")
}

make_figures <- function() {
  fig_scorecard()
  fig_national_trends()
  fig_alberta_flu()
}
