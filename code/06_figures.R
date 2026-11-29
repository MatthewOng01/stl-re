# ECON-675: Exploratory data summaries and descriptive figures
# Run from the thesis project root. Inputs remain unchanged.
# Outputs: figures/exploration/

# ========================================================================
# 01. Packages, output folder, and reusable export functions
# ========================================================================
library(arrow)
library(dplyr)
library(ggplot2)
library(gridExtra)

exploration_dir <- file.path("figures", "exploration")
dir.create(exploration_dir, recursive = TRUE, showWarnings = FALSE)
plot_theme <- theme_minimal(base_size = 15) +
  theme(legend.position = "bottom", plot.title = element_text(color = "#142D4E"))

export_plot <- function(plot, stem) {
  ggsave(file.path(exploration_dir, paste0(stem, ".png")), plot,
         width = 9, height = 5.5, dpi = 300, bg = "white")
}

format_count <- function(x) {
  ifelse(is.na(x), "Unavailable",
         format(x, big.mark = ",", scientific = FALSE, trim = TRUE))
}
format_percent <- function(x) {
  ifelse(is.na(x), "Unavailable", sprintf("%.1f%%", x))
}
export_table <- function(data, stem, width = 3200) {
  png(file.path(exploration_dir, paste0(stem, ".png")),
      width = width, height = max(800, 180 + 90 * (nrow(data) + 1)), res = 200)
  on.exit(dev.off())
  grid::grid.newpage()
  grid::grid.draw(tableGrob(data, rows = NULL,
                          theme = ttheme_minimal(base_size = 12)))
}

#========================================================================
# 02. Inputs, parcel universe, and assessment changes
#========================================================================
  assessment <- read_parquet("data_export/assessment_panel.parquet")
  assessment <- assessment %>% filter(is.finite(TotalValue), TotalValue > 0)
  sales <- read_parquet("data_export/sale_transactions.parquet")


# Percent sold uses this fixed assessment-parcel universe, not yearly sale counts.
total_parcels <- n_distinct(assessment$HANDLE) #108106
spatial_stable <- 124988


assessment_changes <- assessment %>%
  arrange(HANDLE, Year) %>%
  group_by(HANDLE) %>%
  mutate(
    log_diff = if_else(
      Year == lag(Year) + 1,
      log_TotalValue - lag(log_TotalValue),
      NA_real_
    )
  ) %>%
  ungroup()

valid_sales <- sales %>% filter(is.finite(log_SalePrice))
valid_assessment <- assessment %>% filter(is.finite(log_TotalValue))

#===
# 3. Annual coverage, value changes, and transaction counts
#===
# Percent changed keeps ALL assessment records (after basic filtering done in python) as its denominator.
# Export is a csv -> use AI to make a good table for report. 

assessment_year_counts <- assessment_changes %>%
  group_by(Year) %>%
  summarise(
    Assessment_records = n(),
    Unique_parcels = n_distinct(HANDLE),
    Valid_log_values = sum(is.finite(log_TotalValue)),
    Comparable_pairs = sum(is.finite(log_diff)),
    Parcels_with_value_changes = if (all(!is.finite(log_diff))) NA_integer_
      else sum(is.finite(log_diff) & log_diff != 0),
    Percent_coverage = 100 * Valid_log_values / spatial_stable,
Percent_with_value_changes = 100 * Parcels_with_value_changes / Comparable_pairs,
    .groups = "drop"
  )

write.csv(
  assessment_year_counts,
  "figures/exploration/assessment_year_counts.csv",
  row.names = FALSE
)

sales_year_counts <- sales %>% group_by(SaleYear) %>%
  summarise(
    Valid_sales = sum(is.finite(log_SalePrice)),
    Unique_parcels_sold = n_distinct(HANDLE[is.finite(log_SalePrice)]),
    Percent_parcels_sold = 100 * Unique_parcels_sold / total_parcels,
    .groups = "drop")

write.csv(
  sales_year_counts,
  "figures/exploration/sales_year_counts.csv",
  row.names = FALSE
)


# ========================================================================
# 04. Distance and direction distributions of valid observations
# ========================================================================
# Assessment plots count parcel-year observations, not distinct parcels.
# Sales plots count transactions, not distinct parcels sold.
for (outcome in c("assessment", "sales")) {
  data <- if (outcome == "assessment") valid_assessment else valid_sales
  label <- if (outcome == "assessment") "Valid Assessment Observations" else "Valid Sales"
  distance_distribution <- data %>% filter(is.finite(dist_stadium_mi)) %>% 
    ggplot(aes(x = dist_stadium_mi)) +
    geom_histogram(binwidth = 0.5, boundary = 0,
                   fill = "#142D4E", color = "white") +
    scale_y_continuous(labels = scales::label_comma()) +
    labs(title = paste(label, "by Distance"),
         x = "Distance to Stadium (Miles)", y = "Observations") + plot_theme
  direction_counts <- data %>% filter(!is.na(direction)) %>% count(direction)
  direction_distribution <- ggplot(direction_counts, aes(direction, n)) +
    geom_col(fill = "#142D4E") +
    scale_y_continuous(labels = scales::label_comma()) +
    labs(title = paste(label, "by Direction"),
         x = "Direction from Stadium", y = "Observations") + plot_theme
  export_plot(distance_distribution,
              paste0(outcome, "_2010_2019_valid_observations_distance"))
  export_plot(direction_distribution,
              paste0(outcome, "_2010_2019_valid_observations_direction"))
}

# Just total parcels
obs_counts <- read_parquet("checkpoints/parcel_spatial_attributes.parquet")

plot_theme <- theme_minimal(base_size = 10) +
  theme(
    legend.position = "bottom",
    plot.title = element_text(color = "#142D4E")
  )

distance_distribution <- obs_counts %>%
  filter(is.finite(dist_stadium_mi)) %>%
  ggplot(aes(x = dist_stadium_mi)) +
  geom_histogram(
    binwidth = 0.5, boundary = 0,
    fill = "#142D4E", color = "white"
  ) +
  scale_y_continuous(labels = scales::label_comma()) +
  labs(
    title = "Parcels by Distance",
    x = "Distance to Stadium (Miles)",
    y = "Parcels"
  ) +
  plot_theme

direction_distribution <- obs_counts %>%
  filter(!is.na(direction)) %>%
  ggplot(aes(x = direction)) +
  geom_bar(fill = "#142D4E") +
  scale_y_continuous(labels = scales::label_comma()) +
  labs(
    title = "Parcels by Direction",
    x = "Direction from Stadium",
    y = "Parcels"
  ) +
  plot_theme

distance_band_distribution <- obs_counts |>
  mutate(
    band = factor(
      distance_ring,
      levels = c("0_2.5", "2.5_5", "5_plus"),
      labels = c("0–2.5 miles", "2.5–5 miles", "5+ miles")
    )
  ) |>
  count(band, name = "parcels") |>
  ggplot(aes(x = band, y = parcels)) +
  geom_col(fill = "#142D4E", width = 0.65) +
  scale_y_continuous(
    labels = scales::label_comma(),
    expand = expansion(mult = c(0, 0.05))
  ) +
  labs(
    title = "Parcels by Distance Band",
    x = "Distance from Stadium",
    y = "Parcels"
  ) +
  plot_theme

export_plot(distance_distribution, "parcel_distance")
export_plot(direction_distribution, "parcel_direction")
export_plot(distance_band_distribution, "parcel_distance_bands")


# ========================================================================
# 05. Descriptive pre/post distance profiles with annual bin counts
# ========================================================================
# Preserve the original weighting: first average within year and distance bin,
# then average those annual means equally within each period.
# Periods are 2010-2015 and 2016-2019. Sparse bins may have missing years.
# These profiles are descriptive, not estimates of causal departure effects.
for (outcome in c("assessment", "sales")) {
  if (outcome == "assessment") {
    data <- valid_assessment %>% transmute(Year, dist_stadium_mi,
                                           log_value = log_TotalValue)
    y_label <- "Mean Log Assessed Value"
    title <- "Assessed Values by Distance: Before and After Departure"
  } else {
    data <- valid_sales %>% transmute(Year = SaleYear, dist_stadium_mi,
                                      log_value = log_SalePrice)
    y_label <- "Mean Log Sale Price"
    title <- "Sale Prices by Distance: Before and After Departure"
  }
  annual_bins <- data %>% filter(is.finite(dist_stadium_mi)) %>%
    mutate(distance_midpoint = floor(dist_stadium_mi / 0.5) * 0.5 + 0.25,
           period = if_else(Year < 2016, "Pre (2010-2015)", "Post (2016-2019)")) %>%
    group_by(Year, period, distance_midpoint) %>%
    summarise(mean_log_value = mean(log_value), observations = n(), .groups = "drop")
  period_bins <- annual_bins %>% group_by(period, distance_midpoint) %>%
    summarise(mean_log_value = mean(mean_log_value),
              Years_observed = n(), Total_observations = sum(observations),
              .groups = "drop")
  plot <- ggplot(period_bins, aes(distance_midpoint, mean_log_value, color = period)) +
    geom_point(size = 2) + geom_line() +
    scale_color_manual(
        values = c(
          "Pre (2010-2015)" = "#E9A23B",
          "Post (2016-2019)" = "#142D4E"),
        breaks = c("Pre (2010-2015)", "Post (2016-2019)")) +
    labs(title = title, x = "Distance to Stadium (Miles; 0.5-Mile Bins)",
         y = y_label, color = NULL,
         caption = "Period means give equal weight to annual bin means") +
    plot_theme
  stem <- paste0(outcome, "_2010_2019_distance_pre_post_equal_year_weight")
  export_plot(plot, stem)
}

  