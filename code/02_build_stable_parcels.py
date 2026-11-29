"""
STEP 2 — Build the stable parcel universe.

A parcel is retained only if:
1. its HANDLE appears in every geometry year 2010–2019; and
2. it is not involved in a meaningful split, merge, or reconfiguration
   between any consecutive years 2010–2019.

The 2020 geometry is loaded only so the GIS import is complete; it is not
used to define the 2010–2019 stable universe.

Outputs
-------
checkpoints/stable_handles.parquet
checkpoints/parcel_relationships.parquet
checkpoints/gdf_spatial_stable_YYYY.parquet for YYYY=2010,...,2019
"""

from pathlib import Path
import numpy as np
import pandas as pd
import geopandas as gpd



YEARS = range(2010, 2021)
PANEL_YEARS = range(2010, 2020)
OVERLAP_THRESHOLD = 0.95

# ------------------------------------------------------------
# 1. LOAD AND STANDARDIZE PARCEL GEOMETRY
# ------------------------------------------------------------
gdf_parcels = {}

for year in YEARS:
    gdf = gpd.read_file(f"gis_import/stl_parcels_{year}.shp")
    gdf["HANDLE"] = gdf["HANDLE"].astype(str)
    
    rename = {
        "Shape_area": "Shape_Area",
        "Shape_len": "Shape_Leng",
    }
    gdf = gdf.rename(columns=rename)

    keep = [
        c for c in ["HANDLE", "Shape_Area", "Shape_Leng", "geometry"]
        if c in gdf.columns
    ]
    gdf = gdf[keep].copy()

    if gdf.crs is None:
        raise ValueError(f"{year}: geometry has no CRS.")
    if gdf.crs.is_geographic:
        raise ValueError(
            f"{year}: geometry is in a geographic CRS ({gdf.crs}). "
            "Reproject to a projected CRS before using geometry.area."
        )

    if gdf["HANDLE"].duplicated().any():
        dupes = gdf.loc[gdf["HANDLE"].duplicated(), "HANDLE"].nunique()
        raise ValueError(
            f"{year}: {dupes} HANDLEs occur more than once in the parcel geometry."
        )

    gdf_parcels[year] = gdf
# ------------------------------------------------------------
# 2. FIND MEANINGFUL PARCEL-TO-PARCEL CHANGES
# ------------------------------------------------------------
all_relationships = []

for year in PANEL_YEARS:
    old = gdf_parcels[year][["HANDLE", "geometry"]].copy()
    new = gdf_parcels[year + 1][["HANDLE", "geometry"]].copy()

    overlap = gpd.overlay(old, new, how="intersection")
    overlap["overlap_area"] = overlap.geometry.area

    old_area = old[["HANDLE", "geometry"]].copy()
    old_area["area_old"] = old_area.geometry.area
    old_area = old_area.drop(columns="geometry")

    new_area = new[["HANDLE", "geometry"]].copy()
    new_area["area_new"] = new_area.geometry.area
    new_area = new_area.drop(columns="geometry")

    overlap = (
        overlap
        .merge(old_area, left_on="HANDLE_1", right_on="HANDLE", how="left")
        .drop(columns="HANDLE")
        .merge(new_area, left_on="HANDLE_2", right_on="HANDLE", how="left")
        .drop(columns="HANDLE")
    )

    overlap["pct_old"] = overlap["overlap_area"] / overlap["area_old"]
    overlap["pct_new"] = overlap["overlap_area"] / overlap["area_new"]

    meaningful = overlap[
        (overlap["pct_old"] >= OVERLAP_THRESHOLD)
        | (overlap["pct_new"] >= OVERLAP_THRESHOLD)
    ].copy()

    old_n = meaningful.groupby("HANDLE_1")["HANDLE_2"].nunique()
    new_n = meaningful.groupby("HANDLE_2")["HANDLE_1"].nunique()

    meaningful["old_n"] = meaningful["HANDLE_1"].map(old_n)
    meaningful["new_n"] = meaningful["HANDLE_2"].map(new_n)
    meaningful["relationship"] = "1-to-1"

    meaningful.loc[(meaningful["old_n"] > 1) & (meaningful["new_n"] > 1), "relationship"] = "reconfiguration"
    meaningful.loc[(meaningful["old_n"] > 1) & (meaningful["new_n"] == 1), "relationship"] = "split"
    meaningful.loc[(meaningful["old_n"] == 1) & (meaningful["new_n"] > 1), "relationship"] = "merge"

    meaningful["YearFrom"] = year
    meaningful["YearTo"] = year + 1
    all_relationships.append(
        meaningful[[
            "YearFrom", "YearTo", "HANDLE_1", "HANDLE_2",
            "overlap_area", "area_old", "area_new", "pct_old", "pct_new",
            "old_n", "new_n", "relationship",
        ]]
    )

    print(f"{year}->{year + 1}: {meaningful['relationship'].value_counts().to_dict()}")

relationships = pd.concat(all_relationships, ignore_index=True)
relationships.to_parquet("checkpoints/parcel_relationships.parquet", index=False)

# HANDLEs involved in any non-1-to-1 relationship.
changed_handles = set(
    relationships.loc[relationships["relationship"] != "1-to-1", "HANDLE_1"]
).union(
    relationships.loc[relationships["relationship"] != "1-to-1", "HANDLE_2"]
)

# HANDLEs present in every panel year.
common_handles = set.intersection(
    *[set(gdf_parcels[year]["HANDLE"]) for year in PANEL_YEARS]
)

stable_handles = common_handles - changed_handles

pd.DataFrame({"HANDLE": sorted(stable_handles)}).to_parquet(
    "checkpoints/stable_handles.parquet", index=False
)

print("Common HANDLEs:", len(common_handles))
print("Changed HANDLEs:", len(changed_handles))
print("Stable HANDLEs:", len(stable_handles))

# ------------------------------------------------------------
# 3. SAVE STABLE GEOMETRY FOR EACH PANEL YEAR
# ------------------------------------------------------------
for year in PANEL_YEARS:
    stable_gdf = gdf_parcels[year].loc[
        gdf_parcels[year]["HANDLE"].isin(stable_handles)
    ].copy()
    stable_gdf.to_parquet(
        f"checkpoints/gdf_spatial_stable_{year}.parquet", index=False
    )

print("Done: stable parcel universe created.")
