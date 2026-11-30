# Matthew Ong
# Step 7: baseline regression

# Set up library
library(ggplot2)
library(tidyr)
library(dplyr)
library(arrow)
library(fixest)


#### themes for plots and tables ####
plot_theme <- theme_minimal(base_size = 15) +
  theme(legend.position = "bottom", plot.title = element_text(color = "#142D4E"))


analysis_dir <- file.path("figures", "models")
dir.create(analysis_dir, recursive = TRUE, showWarnings = FALSE)
export_plot <- function(plot, stem) {
  ggsave(file.path(analysis_dir, paste0(stem, ".png")), plot,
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
  png(file.path(analysis_dir, paste0(stem, ".png")),
      width = width, height = max(800, 180 + 90 * (nrow(data) + 1)), res = 200)
  on.exit(dev.off())
  grid::grid.newpage()
  grid::grid.draw(tableGrob(data, rows = NULL,
                          theme = ttheme_minimal(base_size = 12)))
}

# 1. import data

assessment <- read_parquet("data_export/assessment_panel.parquet")
sales <- read_parquet("data_export/sale_transactions.parquet")



# Regression models


# Assessments 
  # (m1: contunious)
m1 <- feols(
  log_TotalValue ~ dist_stadium_mi * post | HANDLE + Year,
  data = assessment,
  vcov = ~ HANDLE
)
summary(m1)

  # (m2: distance-band)
m2 <- feols(
  log_TotalValue ~ (within_2.5 + dist_2.5_5) * post | HANDLE + Year,
  data = assessment,
  vcov = ~ HANDLE
)

  # table for Assessments
etable(
  m1, m2,
  headers = c("Continuous distance", "Distance bands"),
  keep = "%:post",
  digits = 4
)


# Sales
  # m3: contunious
m3 <- feols(
  log_SalePrice ~ dist_stadium_mi * post | HANDLE + SaleYear,
  data = sales,
  vcov = ~ HANDLE
)

  # m4: distance-band
m4 <- feols(
  log_SalePrice ~ (within_2.5 + dist_2.5_5) * post | HANDLE + SaleYear,
  data = sales,
  vcov = ~ HANDLE
)

  # Table for sales
etable(
  m3, m4,
  headers = c("Continuous distance", "Distance bands"),
  keep = "%:post",
  digits = 4
)

#===
#  Export Tables
#===
etable(
  m1, m2,
  tex = TRUE,
  file = "figures/models/assessment_results_table.tex",
  replace = TRUE
)

etable(
  m3, m4,
  tex = TRUE,
  file = "figures/models/sales_results_table.tex",
  replace = TRUE
)

# table for contunious
etable(
  m1, m3,
  tex = TRUE,
  file = "figures/models/contunious_results_table.tex",
  replace = TRUE
)

# Table for distance bands
etable(
  m2, m4,
  tex = TRUE,
  file = "figures/models/band_results_table.tex",
  replace = TRUE
)

#### Band Regression Only

etable(
  m2,
  headers = c("Assessed Value: Distance Bands"),
  keep = "%:post",
  digits = 4
)

etable(
  m2,
  tex = TRUE,
  file = "figures/models/assessment_bands.tex",
  replace = TRUE
)

etable(
  m4,
  headers = c("Sales Price: Distance Bands"),
  keep = "%:post",
  digits = 4
)

etable(
  m4,
  tex = TRUE,
  file = "figures/models/sales_bands.tex",
  replace = TRUE
)