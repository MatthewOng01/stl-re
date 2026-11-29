# Run from the thesis project root.
# PARALLEL_TRENDS_OUTPUT_DIR overrides figures/parallel_trends.

library(arrow)
library(dplyr)
library(fixest)
library(sf)
library(gridExtra)

assessment <- read_parquet("data_export/assessment_panel.parquet")
assessment <- assessment %>% filter(is.finite(TotalValue), TotalValue > 0)
sales <- read_parquet("data_export/sale_transactions.parquet")
parcel_locations <- read_parquet("data_export/parcel_locations.parquet")

assessment <- assessment %>%
  left_join(
    parcel_locations,
    by = "HANDLE",
    relationship = "many-to-one"
  )

# The assessment lookup does not cover every sold parcel.
sales_geometry <- st_read(
  "data_export/sale_transactions.gpkg",
  query = '
    SELECT HANDLE, geom
    FROM (
      SELECT HANDLE, geom,
             ROW_NUMBER() OVER (PARTITION BY HANDLE ORDER BY SaleYear, fid) AS rn
      FROM parcel_panel
      WHERE geom IS NOT NULL
    ) AS ranked
    WHERE rn = 1
  ',
  quiet = TRUE
)
stopifnot(!is.na(st_crs(sales_geometry)), !isTRUE(st_is_longlat(sales_geometry)),
          !any(st_is_empty(sales_geometry)))
sales_centroids <- st_centroid(st_geometry(st_make_valid(sales_geometry)))
sales_lonlat <- st_coordinates(st_transform(sales_centroids, 4326))
sales <- sales %>%
  left_join(
    data.frame(HANDLE = as.character(sales_geometry$HANDLE),
               longitude = sales_lonlat[, 1], latitude = sales_lonlat[, 2]),
    by = "HANDLE", relationship = "many-to-one"
  )

event_dir <- Sys.getenv(
  "PARALLEL_TRENDS_OUTPUT_DIR", unset = file.path("figures", "parallel_trends")
)
dir.create(event_dir, recursive = TRUE, showWarnings = FALSE)
starts <- c(2010L, 2012L, 2014L)
specs <- list(
  assessment = list(data = assessment, outcome = "TotalValue", year = "Year",
                    label = "Assessments", ylab = "Log assessed value per mile"),
  sales = list(data = sales, outcome = "SalePrice", year = "SaleYear",
               label = "Sales", ylab = "Log sale price per mile")
)

validate_data <- function(sp, name) {
  d <- sp$data
  required <- c(sp$outcome, sp$year, "HANDLE", "dist_stadium_mi", "latitude", "longitude")
  missing <- setdiff(required, names(d))
  if (length(missing)) stop(name, ": missing columns: ", paste(missing, collapse = ", "))
  yr <- d[[sp$year]]
  if (!is.numeric(yr) || any(!is.finite(yr) | yr != floor(yr)))
    stop(name, ": ", sp$year, " must contain nonmissing integer calendar years.")
  d <- d[yr >= 2010 & yr <= 2019, , drop = FALSE]
  if (any(!is.finite(d$latitude) | !is.finite(d$longitude)))
    stop(name, ": missing parcel coordinates in 2010-2019.")
  if (!is.numeric(d[[sp$outcome]]) || !is.numeric(d$dist_stadium_mi))
    stop(name, ": outcome and distance must be numeric.")
  invalid <- !is.finite(d[[sp$outcome]]) | d[[sp$outcome]] <= 0 |
    !is.finite(d$dist_stadium_mi) | d$dist_stadium_mi < 0 | is.na(d$HANDLE)
  if (any(invalid)) stop(name, ": ", sum(invalid),
    " invalid outcome/distance/parcel records in 2010-2019. Resolve explicitly; no extra eligibility filter was assumed.")
  d
}

# Use the same Conley covariance for confidence intervals and Wald tests.
bandwidth_km <- 3.76 * 1.609344

conley_vcov <- vcov_conley(
  lat = "latitude",
  lon = "longitude",
  cutoff = bandwidth_km,
  pixel = 0,
  distance = "spherical"
)

fit_window <- function(d, sp, start, test_pretrends) {
  d <- d[d[[sp$year]] >= start & d[[sp$year]] <= 2019, , drop = FALSE]
  expected <- start:2019
  if (!all(expected %in% d[[sp$year]])) stop("Missing calendar years in ", start, "-2019.")
  f <- as.formula(paste0("log(", sp$outcome, ") ~ i(", sp$year,
    ", dist_stadium_mi, ref = 2015) | HANDLE + ", sp$year))
  est <- feols(f, data = d, cluster = ~ HANDLE, data.save = TRUE)
  terms <- paste0(sp$year, "::", setdiff(expected, 2015), ":dist_stadium_mi")
  if (!all(terms %in% names(coef(est))))
    stop("Missing event coefficients in ", start, "-2019; inspect collinearity/coverage.")
  conley_fit <- summary(est, vcov = conley_vcov)
  ci <- confint(conley_fit, parm = terms, level = 0.95)
  wald_test <- NULL
  if (test_pretrends) {
    pre_years <- start:2014
    wald_test <- wald(conley_fit, keep = "^Year::201[0-4]:dist_stadium_mi$", print = FALSE)
    stopifnot(wald_test$df1 == length(pre_years),
              all(is.finite(c(wald_test$stat, wald_test$p, wald_test$df2))))
  }
  points <- data.frame(year = setdiff(expected, 2015), estimate = unname(coef(est)[terms]),
                       lower = ci[terms, 1], upper = ci[terms, 2])
  points <- rbind(points, data.frame(year = 2015, estimate = 0, lower = NA, upper = NA))
  list(model = est, points = points[order(points$year), ], start = start,
       wald_test = wald_test)
}

plot_panel <- function(result, ylim, sp) {
  p <- result$points
  plot(NA, xlim = c(2009.5, 2019.5), ylim = ylim, xaxs = "i", yaxs = "i",
       xaxt = "n", xlab = "", ylab = sp$ylab,
       main = paste0(result$start, "-2019"), bty = "l")
  abline(h = axTicks(2), col = "gray90", lty = 3)
  abline(h = 0, col = "gray50")
  abline(v = 2016, col = "#ed3939", lty = 2, lwd = 2)
  axis(1, at = 2010:2019, labels = 2010:2019)
  # The 2015 reference is normalized to zero, with no estimated uncertainty.
  lower <- ifelse(p$year == 2015, 0, p$lower)
  upper <- ifelse(p$year == 2015, 0, p$upper)

  polygon(
    x = c(p$year, rev(p$year)),
    y = c(lower, rev(upper)),
    col = adjustcolor("#142D4E", alpha.f = 0.18),
    border = NA
  )

  # Draw the estimate over the confidence band.
  lines(p$year, p$estimate, col = "#142D4E", lwd = 1.5)
  points(p$year, p$estimate, pch = ifelse(p$year == 2015, 1, 16), col = "#142D4E")
  mtext("Rams Depart", side = 3, at = 2016, line = 0.2,
        col = "#ed3939", cex = 0.75)
}

export_figure <- function(results, ylim, sp, geography, path) {
  n <- length(results)
  png(path, width = 2400, height = 1450 * n, res = 240, pointsize = 12)
  on.exit(dev.off())
  par(mfrow = c(n, 1), mar = c(3.6, 5, 2.7, 1.2), oma = c(2.5, 0, 2.2, 0),
      mgp = c(2.8, 0.7, 0), col.lab = "#142D4E", col.axis = "#465365")
  for (r in results) plot_panel(r, ylim, sp)
  geo_label <- if (geography == "citywide") "Citywide" else "Within 3 miles"
  figure_title <- if (n == 1L) "Parallel trends" else "Window sensitivity"

  mtext(
    paste(sp$label, geo_label, figure_title, sep = " | "),
    outer = TRUE, side = 3, line = 0.5,
    font = 2, cex = 1.15
  )
  mtext("2015 reference - Shaded Band: 95% CIs - Conley SEs (3.76-mile cutoff)",
        outer = TRUE, side = 1, line = 0.8, cex = 0.8)
}

# Re-estimate all 12 models; never crop a full-window model to mimic sensitivity.
event_models <- list()
plot_groups <- list()
for (outcome in names(specs)) {
  sp <- specs[[outcome]]
  d <- validate_data(sp, outcome)
  for (geography in c("citywide", "within_3mi")) {
    geo <- if (geography == "citywide") d else d[d$dist_stadium_mi <= 3, , drop = FALSE]
    message("Fitting ", outcome, " models for ", geography)
    test_pretrends <- outcome == "assessment" && geography == "citywide"
    results <- lapply(starts, function(start) fit_window(geo, sp, start, test_pretrends))
    key <- paste(outcome, geography, sep = "_")
    plot_groups[[key]] <- list(results = results, sp = sp, geography = geography)
    for (i in seq_along(starts))
      event_models[[paste0(key, "_", starts[i], "_2019")]] <- results[[i]]$model
  }
}
for (key in names(plot_groups)) {
  g <- plot_groups[[key]]

  bounds <- unlist(lapply(g$results, function(r) {
    c(r$points$lower, r$points$upper, 0)
  }))

  limits <- range(bounds, finite = TRUE)
  pad <- max(diff(limits) * 0.06, 0.001)
  ylim <- limits + c(-pad, pad)

  export_figure(
    g$results, ylim, g$sp, g$geography,
    file.path(event_dir, paste0(key, "_window_sensitivity.png"))
  )

  export_figure(
    g$results[1], ylim, g$sp, g$geography,
    file.path(event_dir, paste0(key, "_2010_2019_event_study.png"))
  )
}

message("Saved four stacked and four standalone figures to ", event_dir)


# Export the pre-treatment tests for the three citywide assessment windows.
wald_results <- bind_rows(lapply(plot_groups$assessment_citywide$results, function(result) {
  start <- result$start
  test <- result$wald_test
  data.frame(
    Window = paste0(start, "-2019"),
    Pre_treatment_years = if (start == 2014) "2014" else paste0(start, "-2014"),
    F_statistic = test$stat,
    P_value = test$p,
    df1 = test$df1,
    df2 = test$df2
  )
}))
print(wald_results, row.names = FALSE)

wald_table <- wald_results %>% transmute(
  Window,
  `Pre-Treatment Coefficients` = Pre_treatment_years,
  `Wald/F-Statistic` = sprintf("%.4f", F_statistic),
  `P-Value` = if_else(P_value < 0.0001, "< 0.0001", sprintf("%.4f", P_value)),
  df1 = format(df1, big.mark = ",", trim = TRUE),
  df2 = format(df2, big.mark = ",", trim = TRUE)
)

export_wald_table <- function(table, path) {
  table_grob <- tableGrob(
    table,
    rows = NULL,
    theme = ttheme_minimal(
      base_size = 13,
      core = list(fg_params = list(col = "#000000")),
      colhead = list(fg_params = list(col = "#142D4E", fontface = "bold"))
    )
  )
  png(path, width = 3200, height = 1100, res = 220, bg = "white")
  on.exit(dev.off())
  grid::grid.newpage()
  grid::grid.draw(table_grob)
}
export_wald_table(wald_table, file.path(event_dir, "wald_conley_parallel_trends_table.png"))
