# Matthew Ong
# Step 4: Final assessment panel

# 0. Set up Library

from pathlib import Path
import numpy as np
import pandas as pd
import geopandas as gpd
import pyarrow

# 1. import datasets

treatment = pd.read_parquet(
    "data_export/parcel_spatial_attributes.parquet"
)
treatment["HANDLE"] = treatment["HANDLE"].astype("string")

geometry_2010 = gpd.read_parquet(
    "checkpoints/gdf_spatial_stable_2010.parquet"
)[["HANDLE", "geometry"]].copy()

geometry_2010["HANDLE"] = geometry_2010["HANDLE"].astype("string")

df_assessment = pd.read_parquet("checkpoints/stl_assessment_handle.parquet")
df_assessment["HANDLE"] = df_assessment["HANDLE"].astype("string")

# Annual assessment totals at the HANDLE level.
assessment_yearly = (
    df_assessment.loc[
        df_assessment["BillYear"].between(2010, 2019)
        & df_assessment["HANDLE"].notna()
    ]
    .groupby(["HANDLE", "BillYear"], as_index=False)
    .agg(
        TotalValue=("TotalValue", "sum"),
        LandValue=("LandValue", "sum"),
        ImproveValue=("ImproveValue", "sum"),
    )
    .rename(columns={"BillYear": "Year"})
)

#2. build panel

YEARS = range(2010, 2020)

stable = pd.read_parquet(
    "checkpoints/stable_handles.parquet"
)[["HANDLE"]].copy()

stable["HANDLE"] = stable["HANDLE"].astype("string")

panel = stable.merge(
    pd.DataFrame({"Year": list(YEARS)}),
    how="cross",
)
panel = panel.merge(
    assessment_yearly,
    on=["HANDLE", "Year"],
    how="left",
    validate="one_to_one",
)

panel = panel.merge(
    treatment,
    on="HANDLE",
    how="left",
    validate="many_to_one",
)

# 3. Log change and treatment dummy

panel["log_TotalValue"] = np.nan

valid = (
    panel["TotalValue"].gt(0)
    & np.isfinite(panel["TotalValue"])
)

panel.loc[valid, "log_TotalValue"] = np.log(
    panel.loc[valid, "TotalValue"]
)

panel["post"] = (panel["Year"] >= 2016).astype(int)


# Final cleanings

panel = panel[panel['TotalValue'].notna() & (panel['TotalValue'] > 0)]

# 6. Export Parquet
panel.to_parquet(
    "data_export/assessment_panel.parquet", index=False
)

# 7. Export as geojson
panel = panel.drop(columns="geometry", errors="ignore")

panel = panel.merge(
    geometry_2010,
    on="HANDLE",
    how="left",
    validate="many_to_one",
    indicator=True,
)

panel = gpd.GeoDataFrame(
    panel.drop(columns="_merge"),
    geometry="geometry",
    crs=geometry_2010.crs,
)

panel.to_file(
    "data_export/assessment_panel.gpkg",
    layer="parcel_panel",
    driver="GPKG",
    index=False,
)