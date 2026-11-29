# ECON-675: Assessment residual diagnostics and assessment/sales spatial inference
# Run from the thesis project root. SPATIAL_OUTPUT_DIR can override figures/spatial.
# Set SPATIAL_FINAL_ONLY=true to run the four final models without the diagnostics.
# Conley uses a uniform spatial kernel and spherical distances.
# fixest pools score contributions at identical coordinates across ALL years:
# this permits within-parcel and nearby-parcel dependence across years, with no
# temporal cutoff or taper. These are spatial cutoffs, not stadium distances.

# ========================================================================
# 01. Packages and explicit analysis settings
# ========================================================================
library(arrow)
library(dplyr)
library(sf)
library(fixest)
library(ggplot2)
library(gridExtra)

spatial_dir <- Sys.getenv("SPATIAL_OUTPUT_DIR", unset = file.path("figures", "spatial"))
dir.create(spatial_dir, recursive = TRUE, showWarnings = FALSE)
final_only <- identical(tolower(Sys.getenv("SPATIAL_FINAL_ONLY")), "true")

run_covariograms <- FALSE
run_moran <- FALSE 
# ========================================================================
# 02. Baseline sample and stable parcel coordinates
# ========================================================================
assessment <- read_parquet("data_export/assessment_panel.parquet")
reg_data <- assessment %>% filter(is.finite(TotalValue), TotalValue > 0)


parcel_geometry <- st_read(
  "data_export/assessment_panel.gpkg",
  query = '
    SELECT HANDLE, geom
    FROM (
      SELECT HANDLE, geom,
             ROW_NUMBER() OVER (
               PARTITION BY HANDLE ORDER BY Year
             ) AS rn
      FROM parcel_panel
      WHERE geom IS NOT NULL
    ) AS ranked
    WHERE rn = 1
  ',
  quiet = TRUE
) %>%
  mutate(HANDLE = as.character(HANDLE)) %>%
  semi_join(distinct(reg_data, HANDLE), by = "HANDLE") %>%
  arrange(HANDLE)
stopifnot(!anyDuplicated(parcel_geometry$HANDLE),
          all(reg_data$HANDLE %in% parcel_geometry$HANDLE),
          !any(st_is_empty(parcel_geometry)))
parcel_geometry <- st_make_valid(parcel_geometry)
# Compute centroids in the supplied projected CRS, then transform to lon/lat.
# Do not supply State Plane coordinates directly to vcov_conley().
if (is.na(st_crs(parcel_geometry)) || isTRUE(st_is_longlat(parcel_geometry))) {
  stop("Centroid calculation requires a projected parcel CRS.")
}
centroids <- st_centroid(st_geometry(parcel_geometry))
lonlat <- st_coordinates(st_transform(centroids, 4326))



parcel_locations <- data.frame(
  HANDLE = parcel_geometry$HANDLE,
  longitude = lonlat[, 1], latitude = lonlat[, 2]
)
spatial_data <- left_join(reg_data, parcel_locations, by = "HANDLE", relationship = "many-to-one")

stopifnot(nrow(spatial_data) == nrow(reg_data),
          all(is.finite(spatial_data$longitude)),
          all(is.finite(spatial_data$latitude)))


# write_parquet(parcel_locations, "data_export/parcel_locations.parquet")


if (!final_only) {
  main_model <- feols(
    log_TotalValue ~ dist_stadium_mi:post | HANDLE + Year,
    data = spatial_data, cluster = ~ HANDLE)

  if (run_moran || run_covariograms) {
    residual_data <- spatial_data %>%
      mutate(model_resid = residuals(main_model, na.rm = FALSE))
    used_data <- residual_data %>% filter(is.finite(model_resid))
  }
  term <- "dist_stadium_mi:post"
  stopifnot(term %in% names(coef(main_model)))
}

# ========================================================================
# Final assessment and sales models with covariogram-informed Conley SEs
# ========================================================================
# Fit the original samples first, then verify coordinate coverage for each
# estimation sample before changing its covariance estimator.
sales <- read_parquet("data_export/sale_transactions.parquet")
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
sales_locations <- data.frame(
  HANDLE = as.character(sales_geometry$HANDLE),
  longitude = sales_lonlat[, 1], latitude = sales_lonlat[, 2]
)
sales <- left_join(sales, sales_locations, by = "HANDLE", relationship = "many-to-one")
assessment <- left_join(assessment, parcel_locations, by = "HANDLE", relationship = "many-to-one")

final_cutoff_mi <- 3.76
final_conley <- vcov_conley(
  lat = "latitude", lon = "longitude", cutoff = final_cutoff_mi * 1.609344,
  distance = "spherical", pixel = 0, vcov_fix = TRUE
)

fit_final_model <- function(model, formula, data) {
  message("Fitting ", model, " with 3.76-mile Conley standard errors")
  fit <- feols(formula, data = data, vcov = ~ HANDLE)
  used <- data[fixest::obs(fit), ]
  if (any(!is.finite(used$latitude) | !is.finite(used$longitude))) {
    stop("Missing parcel coordinates in the original estimation sample for ",
         paste(deparse(formula), collapse = " "))
  }
  repaired <- FALSE
  adjusted <- withCallingHandlers(
    summary(fit, vcov = final_conley, vcov_fix = TRUE),
    warning = function(issue) {
      if (grepl("not positive semi-definite|not positive definite",
                conditionMessage(issue), ignore.case = TRUE)) {
        repaired <<- TRUE
      }
    }
  )
  attr(adjusted, "conley_covariance_repaired") <- repaired
  stopifnot(all(is.finite(se(adjusted))), all(se(adjusted) > 0))
  adjusted
}

m1 <- fit_final_model(
  "m1",
  log_TotalValue ~ dist_stadium_mi * post | HANDLE + Year, assessment
)
m2 <- fit_final_model(
  "m2",
  log_TotalValue ~ (within_2.5 + dist_2.5_5) * post | HANDLE + Year, assessment
)
m3 <- fit_final_model(
  "m3",
  log_SalePrice ~ dist_stadium_mi * post | HANDLE + SaleYear, sales
)
m4 <- fit_final_model(
  "m4",
  log_SalePrice ~ (within_2.5 + dist_2.5_5) * post | HANDLE + SaleYear, sales
)

final_models <- list(m1 = m1, m2 = m2, m3 = m3, m4 = m4)
final_results <- bind_rows(lapply(names(final_models), function(model) {
  fit <- final_models[[model]]
  coefficients <- coeftable(fit)
  terms <- rownames(coefficients)
  ci <- confint(fit, level = 0.95)[terms, , drop = FALSE]
  data.frame(
    Model = model, Outcome = all.vars(formula(fit))[1], Term = terms,
    Estimate = coefficients[, 1], Conley_SE = coefficients[, 2],
    Statistic = coefficients[, 3], P_value = coefficients[, 4],
    CI_lower = ci[, 1], CI_upper = ci[, 2],
    Observations = nobs(fit), Cutoff_miles = final_cutoff_mi,
    Covariance_repaired = attr(fit, "conley_covariance_repaired"),
    row.names = NULL
  )
}))
write.csv(final_results, file.path(spatial_dir, "final_conley_results.csv"), row.names = FALSE)
print(final_results)

if (!final_only) {
  # ========================================================================
  # 03. Compare standard errors for the same fitted model
  # ========================================================================
  conley_cutoffs_km <- c(
    "Conley (0.5 miles)" = 0.5 * 1.609344,
    "Conley (1 mile)" = 1.609344,
    "Conley (2 miles)" = 2 * 1.609344,
    "Conley (3 miles)" = 3 * 1.609344,
    "Informed Conley (3.76 miles)" = 3.76 * 1.609344,
    "Conley (4 miles)" = 4 * 1.609344
  )
  cutoffs <- c("Parcel clustering" = NA_real_, conley_cutoffs_km)

  spatial_comparison <- bind_rows(lapply(names(cutoffs), function(method) {
    cutoff <- cutoffs[[method]]
    covariance <- if (is.na(cutoff)) {
      ~ HANDLE
    } else {
      vcov_conley(lat = "latitude", lon = "longitude",
                  cutoff = cutoff, pixel = 0, distance = "spherical", vcov_fix = FALSE)
    }

    inference <- summary(main_model, vcov = covariance, vcov_fix = FALSE)
    stats <- coeftable(inference)[term, ]
    ci <- confint(inference, parm = term, level = 0.95)[term, ]
    data.frame(
      Method = method,
      Cutoff_km = cutoff,
      Estimate = unname(stats[1]),
      Standard_error = unname(stats[2]),
      P_value = unname(stats[4]),
      CI_lower = unname(ci[1]),
      CI_upper = unname(ci[2]),
      Observations = nobs(main_model)
    )
  }))

  # ========================================================================
  # 04. Export the numeric results and presentation table
  # ========================================================================
  export_comparison <- function(data, stem) {
    display <- data %>% transmute(
      Method, `Distance x Post` = sprintf("%.5f", Estimate),
      `Standard error` = sprintf("%.5f", Standard_error),
      `p-value` = format.pval(P_value, digits = 3, eps = 0.001),
      `95% CI` = sprintf("[%.4f, %.4f]", CI_lower, CI_upper))
    png(file.path(spatial_dir, paste0(stem, ".png")), width = 2800,
        height = max(750, 250 + 130 * nrow(display)), res = 200, bg = "white")
    on.exit(dev.off())
    grid::grid.newpage()
    grid::grid.draw(tableGrob(display, rows = NULL, theme = ttheme_minimal(
      base_size = 15, core = list(fg_params = list(col = "#142D4E")),
      colhead = list(fg_params = list(col = "#142D4E", fontface = "bold")))))
  }
  export_comparison(spatial_comparison, "assessment_citywide_2010_2019_conley_se_comparison")
  print(spatial_comparison)

  #Inverse U
  informed_cutoff_mi <-
    conley_cutoffs_km[["Informed Conley (3.76 miles)"]] / 1.609344

  cutoff_curve <- spatial_comparison %>%
    filter(is.finite(Cutoff_km)) %>%
    transmute(cutoff_km = Cutoff_km, conley_se = Standard_error)

  print(ggplot2::ggplot(
    cutoff_curve,
    ggplot2::aes(x = cutoff_km / 1.609344, y = conley_se)
  ) +
    ggplot2::geom_vline(
      xintercept = informed_cutoff_mi, linetype = "dashed", color = "#B22222"
    ) +
    ggplot2::geom_line(color = "#142D4E") +
    ggplot2::geom_point(color = "#142D4E") +
    ggplot2::scale_y_continuous(
      limits = c(0, NA),
      expand = ggplot2::expansion(mult = c(0, 0.05))
    ) +
    ggplot2::scale_x_continuous(breaks = c(0.5, 1, 2, 3, 4)) +
  ggplot2::labs(
    x = "Conley Cutoff (Miles)",
    y = "Standard Error",
    caption = "Dashed line marks the covariogram-informed cutoff (3.76 miles)."
  ) +
  ggplot2::theme_bw())

  # ==================
  # Infomred cut-off (if run_covariogram is TRUE)
  # ==================

  # Step 1: yearly residual covariograms:
  if (run_covariograms) {
    covariogram_dir <- file.path(spatial_dir, "covariograms")
    dir.create(covariogram_dir, recursive = TRUE, showWarnings = FALSE)

    years <- 2010:2019  # Use 2010:2011 for a two-year preview.
    maxdist_m <- 8000
    spacing_m <- 200
    km_per_mile <- 1.609344
    year_span <- sprintf("%d_%d", min(years), max(years))

    annual_curves <- dplyr::bind_rows(lapply(years, function(year) {
      message("Computing residual covariogram for ", year)

      points <- used_data |>
        dplyr::filter(Year == year) |>
        sf::st_as_sf(coords = c("longitude", "latitude"), crs = 4326) |>
        sf::st_transform(26915)

      curve <- SpatialInference::covgm_range(
        points,
        depvar = "model_resid",
        single.variable = TRUE,
        maxdist = maxdist_m,
        spacing = spacing_m
      )$data

      dplyr::transmute(
        curve,
        Year = year,
        bin = ceiling(dist / spacing_m),
        mean_distance_km = dist / 1000,
        covariance = gamma,
        pairs = np
      )
    }))

    write.csv(
      annual_curves,
      file.path(
        covariogram_dir,
        paste0("assessment_residual_covariogram_bins_", year_span, ".csv")
      ),
      row.names = FALSE
    )

    plot_data <- annual_curves |>
      dplyr::mutate(distance_mi = mean_distance_km / km_per_mile) |>
      dplyr::arrange(Year, distance_mi)

    crossings <- plot_data |>
      dplyr::group_by(Year) |>
      dplyr::mutate(
        next_distance = dplyr::lead(distance_mi),
        next_covariance = dplyr::lead(covariance)
      ) |>
      dplyr::filter(covariance > 0, next_covariance <= 0) |>
      dplyr::slice_head(n = 1) |>
      dplyr::ungroup() |>
      dplyr::transmute(
        Year,
        crossing_mi = distance_mi +
          covariance / (covariance - next_covariance) *
          (next_distance - distance_mi),
        label = sprintf("%.2f mi", crossing_mi)
      )

    appendix_plot <- ggplot2::ggplot(
      plot_data,
      ggplot2::aes(x = distance_mi, y = covariance)
    ) +
      ggplot2::geom_hline(yintercept = 0, linetype = "dashed", color = "grey55") +
      ggplot2::geom_vline(
        data = crossings,
        ggplot2::aes(xintercept = crossing_mi),
        linetype = "dashed", color = "#B22222"
      ) +
      ggplot2::geom_point(size = 1.2, color = "#142D4E") +
      ggplot2::geom_point(
        data = crossings,
        ggplot2::aes(x = crossing_mi, y = 0),
        inherit.aes = FALSE, color = "#B22222", size = 2.4
      ) +
      ggplot2::geom_label(
        data = crossings,
        ggplot2::aes(x = crossing_mi, y = 0, label = label),
        inherit.aes = FALSE, hjust = "inward", vjust = -0.5,
        color = "#B22222", size = 2.8
      ) +
      ggplot2::facet_wrap(ggplot2::vars(Year), ncol = 2) +
      ggplot2::scale_x_continuous(breaks = 0:5) +
      ggplot2::coord_cartesian(xlim = c(0, maxdist_m / 1000 / km_per_mile)) +
      ggplot2::labs(
        title = "Annual covariograms of assessment model residuals",
        x = "Distance between parcels (miles)",
        y = "Residual covariance"
      ) +
      ggplot2::theme_bw(base_size = 11)

    ggplot2::ggsave(
      file.path(
        covariogram_dir,
        paste0("assessment_residual_covariograms_", year_span, "_miles.png")
      ),
      plot = appendix_plot,
      width = 7.5,
      height = 2 * ceiling(dplyr::n_distinct(plot_data$Year) / 2) + 0.6,
      units = "in", dpi = 300, bg = "white"
    )
  }


  # Step 2: averaging yearly covariograms to select panel cut-off point
  covariogram_bins <- file.path(
    if (run_covariograms) covariogram_dir else file.path("figures", "spatial", "covariograms"),
    "assessment_residual_covariogram_bins_2010_2019.csv"
  )
  if (file.exists(covariogram_bins)) {
    annual_curves <- read.csv(covariogram_bins)

    years <- 2010:2019
    curves <- annual_curves |>
      filter(Year %in% years, is.finite(covariance))

    # Check that every requested year is present and contributes at most once per bin.
    stopifnot(
      setequal(unique(curves$Year), years),
      !anyDuplicated(curves[c("Year", "bin")])
    )

    # Average bin 29 across years, then bin 30 across years, and so on.
    average_curve <- curves |>
      group_by(bin) |>
      summarise(
        mean_covariance = mean(covariance),
        n_years = n(),
        .groups = "drop"
      ) |>
      filter(n_years == length(years)) |>
      mutate(
        # Bin 29 covers 5.6–5.8 km, so its midpoint is 5.7 km.
        distance_mi = pmax(0, bin - 0.5) * 0.2 / 1.609344
      ) |>
      arrange(bin)

    # Find the first pair of adjacent bins that crosses downward through zero.
    crossing <- average_curve |>
      mutate(
        next_bin = lead(bin),
        next_distance = lead(distance_mi),
        next_covariance = lead(mean_covariance)
      ) |>
      filter(
        next_bin == bin + 1,
        mean_covariance > 0,
        next_covariance <= 0
      ) |>
      slice_head(n = 1) |>
      transmute(
        crossing_mi = distance_mi +
          mean_covariance / (mean_covariance - next_covariance) *
          (next_distance - distance_mi),
        label = sprintf("%.2f mi", crossing_mi)
      )

    average_plot <- ggplot(average_curve, aes(distance_mi, mean_covariance)) +
      geom_hline(yintercept = 0, linetype = "dashed", color = "grey55") +
      geom_line(color = "#142D4E") +
      geom_point(color = "#142D4E", size = 1.5) +
      geom_vline(
        data = crossing, aes(xintercept = crossing_mi),
        linetype = "dashed", color = "#B22222"
      ) +
      geom_point(
        data = crossing, aes(x = crossing_mi, y = 0),
        inherit.aes = FALSE, color = "#B22222", size = 2.5
      ) +
      geom_label(
        data = crossing, aes(x = crossing_mi, y = 0, label = label),
        inherit.aes = FALSE, hjust = 0, nudge_x = 0.08, vjust = -0.5,
        color = "#B22222"
      ) +
      labs(
        x = "Distance Between Parcels (Miles)",
        y = "Mean Residual Covariance"
      ) +
      theme_bw()

    print(crossing)
    print(average_plot)
  } else {
    message("Skipping the average covariogram. Missing ", covariogram_bins)
  }


  # ========================================================================
  # 05. Moran's I: queen-contiguity diagnostic
  # ========================================================================
  if (run_moran) {
    library(spdep)
    message("Building queen-contiguity neighbors for annual residual diagnostics...")
    nb_queen <- poly2nb(parcel_geometry, queen = TRUE,
                       row.names = parcel_geometry$HANDLE)
    lw_queen <- nb2listw(nb_queen, style = "W", zero.policy = TRUE)
    weight_handles <- attr(lw_queen$neighbours, "region.id")
    stopifnot(!is.null(weight_handles))
    moran_results <- bind_rows(lapply(2010:2019, function(yr) {
      year_data <- residual_data %>% filter(Year == yr)
      residual_vector <- year_data$model_resid[match(weight_handles, year_data$HANDLE)]
      keep <- is.finite(residual_vector)
      year_weights <- subset(lw_queen, keep, zero.policy = TRUE)
      stopifnot(sum(keep) > 2, sum(card(year_weights$neighbours)) > 0)
      test <- moran.test(residual_vector[keep], year_weights,
                         zero.policy = TRUE, alternative = "two.sided")
      data.frame(Year = yr, Parcels = sum(keep),
                 Islands = sum(card(year_weights$neighbours) == 0),
                 Moran_I = unname(test$estimate["Moran I statistic"]),
                 p_value = test$p.value)
    }))
    write.csv(moran_results,
              file.path(spatial_dir, "assessment_citywide_2010_2019_residual_moran_by_year.csv"),
              row.names = FALSE)
    print(moran_results)
  }

  # ========================================================================
  # Full-panel versus same-year Conley sensitivity
  # ========================================================================
  # Both curves use the full model's scores and bread. Only the eligible
  # observation pairs change. Disable the finite-sample correction on both.
  cutoffs_mi <- unname(conley_cutoffs_km) / 1.609344
  ssc_raw <- fixest::ssc(K.adj = FALSE, G.adj = FALSE)

  used <- spatial_data[fixest::obs(main_model), ]
  bread <- main_model$cov.iid / main_model$sigma2
  score <- main_model$scores %*% bread[, term, drop = FALSE]
  stopifnot(nrow(used) == nrow(score), !anyNA(used$Year))
  by_year <- split(seq_len(nrow(used)), used$Year)
  all_rows <- seq_len(nrow(used))

  # Use the same fixest distance and kernel implementation for both curves.
  # This internal API can change between fixest releases.
  conley_meat <- function(rows, cutoff_km) {
    fixest:::vcov_conley_internal(
      bread = NULL, scores = score[rows, , drop = FALSE],
      vars = list(lat = used$latitude[rows], lng = used$longitude[rows]),
      ssc = ssc_raw, n = length(rows), K = 0, sandwich = FALSE,
      nthreads = fixest::getFixest_nthreads(),
      cutoff = cutoff_km, pixel = 0, distance = "spherical"
    )[1, 1]
  }

  variance <- t(vapply(cutoffs_mi * 1.609344, function(cutoff_km) {
    message("Computing cutoff ", signif(cutoff_km / 1.609344, 4), " miles")
    full <- conley_meat(all_rows, cutoff_km)
    within <- sum(vapply(by_year, conley_meat, numeric(1), cutoff_km = cutoff_km))
    c(Full_panel = full, Same_year = within)
  }, c(Full_panel = 0, Same_year = 0)))

  # Verify score alignment and scaling against the public API at one cutoff.
  reference <- stats::vcov(
    main_model, vcov = fixest::vcov_conley(
      lat = "latitude", lon = "longitude", cutoff = 2 * 1.609344,
      distance = "spherical", pixel = 0, vcov_fix = FALSE, ssc = ssc_raw
    )
  )[term, term]
  stopifnot(isTRUE(all.equal(unname(variance[abs(cutoffs_mi - 2) < 1e-8, "Full_panel"]),
                             unname(reference), tolerance = 1e-7)))

  results <- data.frame(
    cutoff_mi = cutoffs_mi,
    full_panel_variance = variance[, "Full_panel"],
    same_year_variance = variance[, "Same_year"],
    cross_year_contribution = variance[, "Full_panel"] - variance[, "Same_year"]
  )
  plot_data <- data.frame(
    cutoff_mi = rep(cutoffs_mi, 2),
    standard_error = as.vector(sqrt(ifelse(variance >= 0, variance, NA_real_))),
    pairs = rep(c("Full panel", "Same year only"), each = length(cutoffs_mi))
  )
  print(results)
  print(ggplot2::ggplot(plot_data, ggplot2::aes(cutoff_mi, standard_error, color = pairs)) +
    ggplot2::geom_vline(xintercept = informed_cutoff_mi, linetype = "dashed") +
    ggplot2::geom_line() +
    ggplot2::geom_point() +
    ggplot2::labs(x = "Conley cutoff (miles)", y = "Standard error", color = NULL) +
    ggplot2::theme_bw())
}
