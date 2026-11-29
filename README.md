# The St. Louis Rams’ Relocation and Property Values

This repository contains the R code, processed data, and figures for a study of how assessed property values and sale prices changed across the City of St. Louis after the Rams’ 2016 relocation. The analysis covers 2010–2019 and compares changes by distance from the Dome at America’s Center.

## Reproduce the analysis

The four Parquet files in `data_export/` are the processed inputs for the analysis. With these files in place, you can start at `code/06_figures.R` and skip the raw-data preparation scripts.

From the repository root, run:

```sh
Rscript code/06_figures.R
```

Install R and any packages loaded by the scripts you plan to run. To reproduce additional analyses, use the subsequent scripts in `code/` as needed.

## Repository structure

```
.                                            # Repository root
├── code/                                    # R scripts for data preparation and analysis
│   └── 06_figures.R                         # Start here with the processed exports
├── data_export/                             # Processed inputs
│   ├── assessment_panel.parquet             # Parcel-year assessment panel
│   ├── sale_transactions.parquet            # Property sale transactions
│   ├── parcel_spatial_attributes.parquet    # Parcel-level spatial attributes
│   └── parcel_locations.parquet             # Parcel location data
├── figures/
│   ├── Exploration/                         # Exploratory figures
│   ├── Parallel Trends/                     # Pre-treatment trend diagnostics
│   ├── Regression Tables/                   # Regression results and robustness tables
│   └── Spatial Autocorrelation/             # Spatial autocorrelation diagnostics
└── SaleType_codebook.csv                    # Codebook for sale-type codes
```

## Data source

The raw data used to construct the processed exports were downloaded from the [City of St. Louis open data portal](https://www.stlouis-mo.gov/data/datasets/dataset.cfm?id=82).

## Empirical approach

The study estimates two difference-in-differences specifications for log assessed values and log sale prices:

- **Continuous distance.** Interacts distance from the stadium with a post-departure indicator to estimate how the pre-to-post change varies per additional mile.
- **Distance bands.** Compares changes for parcels within 2.5 miles and parcels more than 2.5 and up to 5 miles away with changes for parcels more than 5 miles away.

The models include parcel and year fixed effects. The analysis compares parcel-clustered standard errors with Conley spatial standard errors across several bandwidths, including the 2-mile inverted-U-informed and 3.76-mile covariogram-informed cutoffs.

## Main findings

Both continuous-distance estimates lose statistical significance at the 5% level across all Conley bandwidths tested. Distance-band inference varies by outcome and bandwidth. At 3.76 miles, sale prices declined within 2.5 miles and increased in the 2.5–5-mile band relative to the reference group, with both estimates significant at the 1% level. At 2 miles, only the nearer-band sale-price estimate is significant at that level. The rejection of parallel pre-treatment trends (`p < 0.0001`) limits causal interpretation.
