# The Effect of the Rams’ Departure on St. Louis Real Estate Values

**[Portfolio →](https://MatthewOng01.github.io/stl-re)**

**[Live Map →](https://matthewong01.github.io/stl-re/map)**

This repository contains the Python and R code, processed data, and figures for my Master's Capstone paper, a study of how assessed property values and sale prices changed across the City of St. Louis after the Rams’ 2016 relocation. The analysis covers 2010–2019 and compares changes by distance from the Dome at America’s Center.

## Reproduce the analysis

The four Parquet files in `data_export/` are the processed inputs for the analysis. With these files in place, you can start at `code/06_figures.R` and skip the raw-data preparation scripts.

The scripts cover data cleaning, spatial investigation, building two panel data sets, regressions, and robustness checks for spatial autocorrelation and pre-treatment parallel trends. 

## Repository structure

```
. 
├── code/                                    # Python and R scripts for data preparation and analysis
│                        
├── data_export/                             
│   ├── assessment_panel.parquet             # Clean Assessed Value Panel
│   ├── sale_transactions.parquet            # Clean Property Sale Panel
│   ├── parcel_spatial_attributes.parquet    # Parcel-level spatial attributes
│   └── parcel_locations.parquet             # Parcel location data
│
├── figures/
│   ├── Exploration/                         # Exploratory figures
│   ├── Regression Tables/                   # Regression results and robustness tables
│   ├── Spatial Autocorrelation/             # Spatial autocorrelation diagnostics        
│   └── Parallel Trends/                     # Pre-treatment trend diagnostics
│ 
└── SaleType_codebook.csv                    # Included and Excluded SalesTypes
```

## Data source

The raw data used to construct the processed exports were downloaded from the [City of St. Louis open data portal](https://www.stlouis-mo.gov/data/datasets/dataset.cfm?id=82).

## Why Python and R?
I began my data cleaning in Python. I switched to R for the regression analysis because I use the `SpatialInference` package from [Alexander Lehner](https://github.com/axlehner/SpatialInference) (2026) for Conley Standard Error bandwidth selection. The package only exists in R.

## Empirical approach

The study estimates two difference-in-differences specifications following Ahlfeldt and Kavetsos (2012) for log assessed values and log sale prices:

- **Distance bands.** Compares changes for parcels within 2.5 miles and parcels more than 2.5 and up to 5 miles away with changes for parcels more than 5 miles away.
- **Continuous distance.** Interacts distance from the stadium with a post-departure indicator to estimate how the pre-to-post change varies per additional mile.


The models include parcel and year fixed effects. The analysis compares parcel-clustered standard errors with Conley spatial standard errors across several bandwidths, including the 2-mile inverted-U-informed and 3.76-mile covariogram-informed cutoffs.

## Main findings

Both continuous-distance estimates lose statistical significance at the 5% level across all Conley bandwidths tested. Distance-band inference varies by outcome and bandwidth. At 3.76 miles, sale prices declined within 2.5 miles and increased in the 2.5–5-mile band relative to the reference group, with both estimates significant at the 1% level. At 2 miles, only the nearer-band sale-price estimate is significant at that level. The rejection of parallel pre-treatment trends (`p < 0.0001`) limits causal interpretation.


---

**Matthew Ong · Real Estate & Economic Analysis**

[LinkedIn](https://linkedin.com/in/matthewong01) · [GitHub](https://github.com/matthewong01)
