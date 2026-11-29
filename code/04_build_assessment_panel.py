"""
STEP 4 — Build the final 2010–2019 parcel-year panel.

Unit of observation: HANDLE × Year.

Each row contains stable parcel geometry plus annual assessment values.
Sales are kept separate at the transaction level; this avoids silently
choosing one transaction when a parcel has multiple sales in a year.

Outputs
-------
checkpoints/parcel_panel_2010_2019.parquet
outputs/stl_parcel_panel.gpkg
outputs/annual_assessment_changes.csv
"""

from pathlib import Path
import numpy as np
import pandas as pd
import geopandas as gpd
import pyarrow

treatment = pd.read_parquet(
    "data_export/parcel_spatial_attributes.parquet"
)
treatment["HANDLE"] = treatment["HANDLE"].astype("string")

geometry_2010 = gpd.read_parquet(
    "checkpoints/gdf_spatial_stable_2010.parquet"
)[["HANDLE", "geometry"]].copy()

geometry_2010["HANDLE"] = geometry_2010["HANDLE"].astype("string")
# ------------------------------------------------------------
# 1. LOAD CLEANED ASSESSMENT DATA
# ------------------------------------------------------------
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

# ------------------------------------------------------------
# 2. BUILD ONE LONG PANEL
# ------------------------------------------------------------
YEARS = range(2010, 2020)

stable = pd.read_parquet(
    "checkpoints/stable_handles.parquet"
)[["HANDLE"]].copy()

stable["HANDLE"] = stable["HANDLE"].astype("string")

# Create every stable parcel × year combination.
panel = stable.merge(
    pd.DataFrame({"Year": list(YEARS)}),
    how="cross",
)

# Attach the assessment, leaving missing values where none matched.
panel = panel.merge(
    assessment_yearly,
    on=["HANDLE", "Year"],
    how="left",
    validate="one_to_one",
)

# Attach the same fixed spatial attributes used for sales.
panel = panel.merge(
    treatment,
    on="HANDLE",
    how="left",
    validate="many_to_one",
)

# ------------------------------------------------------------
# 3. CREATE LAGGED ASSESSMENT VARIABLES
# ------------------------------------------------------------
panel["log_TotalValue"] = np.nan

valid = (
    panel["TotalValue"].gt(0)
    & np.isfinite(panel["TotalValue"])
)

panel.loc[valid, "log_TotalValue"] = np.log(
    panel.loc[valid, "TotalValue"]
)

# ------------------------------------------------------------
# 6. create treatment dummy
# ------------------------------------------------------------

panel["post"] = (panel["Year"] >= 2016).astype(int)

# ------------------------------------------------------------
# 6. Remove missing values
# ------------------------------------------------------------


panel = panel[panel['TotalValue'].notna() & (panel['TotalValue'] > 0)]



# ------------------------------------------------------------
# 6. SAVE FINAL PANEL
# ------------------------------------------------------------
panel.to_parquet(
    "data_export/assessment_panel.parquet", index=False
)

# Add geomotery to final assessment panel and export as geojson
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