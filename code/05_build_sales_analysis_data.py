"""
STEP 4 — Prepare sales data for analysis without collapsing transactions.

The parcel-year panel should not merge raw sales directly because a HANDLE
can have multiple transactions in a year. This script therefore creates:

1. a transaction-level stable sales file; and
2. a HANDLE × SaleYear summary useful for descriptive analysis.

Outputs
-------
checkpoints/stable_sales_transactions.parquet
checkpoints/stable_sales_yearly.parquet
"""

from pathlib import Path
import numpy as np
import pandas as pd
import geopandas as gpd


treatment = pd.read_parquet(
    "data_export/parcel_spatial_attributes.parquet"
)
treatment["HANDLE"] = treatment["HANDLE"].astype("string")

sales = pd.read_parquet("checkpoints/stl_sales_handle.parquet")
stable = pd.read_parquet("checkpoints/stable_handles.parquet")

sales["HANDLE"] = sales["HANDLE"].astype("string")
stable["HANDLE"] = stable["HANDLE"].astype("string")


# Create sale year from SaleDate
sales["SaleDate"] = pd.to_datetime(
    sales["SaleDate"],
    format="%m-%d-%y",
    errors="coerce"
)

sales["SaleYear"] = sales["SaleDate"].dt.year

sales['post'] = (sales['SaleYear'] >= 2016).fillna(False).astype(int)

# Keep only stable parcels between 2010–2019 that are arms length
stable_sales = sales.loc[
    sales["HANDLE"].isin(stable["HANDLE"])
].copy()

stable_sales = stable_sales[
    stable_sales["SaleYear"].between(2010, 2019)
].copy()


ARM_LENGTH_CODES = [10, 11, 22, 25, 30, 35, 67, 37, 50, 51
]

stable_sales = stable_sales[
    stable_sales["SaleType"].isin(ARM_LENGTH_CODES)
].copy()

# merge with distance and direction variables
# Attach spatial attributes.
stable_sales = stable_sales.merge(
    treatment,
    on="HANDLE",
    how="left",
    validate="many_to_one",
    indicator=True,
)


# Create log prices
stable_sales["log_SalePrice"] = np.nan
valid = (
    stable_sales["SalePrice"].gt(0)
    & np.isfinite(stable_sales["SalePrice"])
)

stable_sales.loc[valid, "log_SalePrice"] = np.log(
    stable_sales.loc[valid, "SalePrice"]
)



# Drop unneeded columns
keep_cols = [
    "HANDLE", "SaleNum", "SaleDate", "SaleYear", "SalePrice",
    "log_SalePrice", "NbrOfParcels", "dist_stadium_mi", "bearing_stadium",
    "direction", "within_2.5", "dist_2.5_5", "outside_5", "distance_ring", "post",
]
stable_sales = stable_sales[keep_cols].copy()

# Export
stable_sales.to_parquet(
    "data_export/sale_transactions.parquet",
    index=False,
)

# Add geometry to panel:
geometry_2010 = gpd.read_parquet(
    "checkpoints/gdf_spatial_stable_2010.parquet"
)[["HANDLE", "geometry"]].copy()

stable_sales = stable_sales.merge(
    geometry_2010,
    on="HANDLE",
    how="left",
    validate="many_to_one",
)

stable_sales = gpd.GeoDataFrame(
    stable_sales,
    geometry="geometry",
    crs=geometry_2010.crs,
)

stable_sales.to_file(
    "data_export/sale_transactions.gpkg",
    layer="parcel_panel",
    driver="GPKG",
    index=False,
)


