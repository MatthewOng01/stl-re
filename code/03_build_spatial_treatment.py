"""
Step 3:
In script 2 (02_build_stable_parcels.py), we identified parcel stability of ~97% at the 2010 parcel geometry
In this script, we take the 2010 parcels and calssify directions and distance rings 
based on analysis done in qGIS.
"""

from pathlib import Path
import numpy as np
import pandas as pd
import geopandas as gpd
import matplotlib.pyplot as plt



spatial_2010 = gpd.read_file(
    "gis_export/stable_parcels_2010_treatment.gpkg"
)

spatial_2010 = spatial_2010[['HANDLE', 'geometry', 'distance_m', 'bearing_st']]
spatial_2010 = spatial_2010.rename(columns={'distance_m': 'dist_stadium_mi', 'bearing_st': 'bearing_stadium'})
spatial_2010["HANDLE"] = spatial_2010["HANDLE"].astype(str)

print("Stable parcels:", len(spatial_2010))
print("Unique HANDLEs:", spatial_2010["HANDLE"].nunique())
print(spatial_2010[["HANDLE", "dist_stadium_mi", "bearing_stadium"]].head())

# ------------------------------------------------------------
# DISTANCE TREATMENT VARIABLES
# ------------------------------------------------------------

spatial_2010["within_2.5"] = (
    spatial_2010["dist_stadium_mi"] <= 2.5
).astype(int)

spatial_2010["dist_2.5_5"] = (
    spatial_2010["dist_stadium_mi"] <= 5
).astype(int)

spatial_2010["outside_5"] = (
    spatial_2010["dist_stadium_mi"] > 5
).astype(int)

# Mutually exclusive distance rings
spatial_2010["distance_ring"] = pd.cut(
    spatial_2010["dist_stadium_mi"],
    bins=[0, 3.0, 5.0, np.inf],
    labels=[
        "0_2.5",
        "2.5_5",
        "5_plus",
    ],
    include_lowest=True,
)

# Check the treatment distribution
print(spatial_2010["distance_ring"].value_counts().sort_index())

spatial_2010["dist_stadium_mi"].describe(
    percentiles=[0.01, 0.05, 0.10, 0.25, 0.50, 0.75, 0.90, 0.95, 0.99]
)

plt.hist(spatial_2010["dist_stadium_mi"], bins=30)
plt.xlabel("Distance from Stadium (miles)")
plt.ylabel("Number of Parcels")
plt.title("Distribution of Parcel Distance from Rams Stadium")
plt.show()


# ------------------------------------------------------------
# Direction TREATMENT VARIABLES
# ------------------------------------------------------------
def compass_direction_4(bearing):
    if bearing >= 315 or bearing < 45:
        return "N"
    elif bearing < 135:
        return "E"
    elif bearing < 225:
        return "S"
    else:
        return "W"

spatial_2010["direction"] = spatial_2010["bearing_stadium"].apply(compass_direction_4)

direction_counts = spatial_2010["direction"].value_counts().reindex(["N", "E", "S", "W"])

print(direction_counts)
print(direction_counts / len(spatial_2010) * 100)



direction_counts.plot(kind="bar")

plt.xlabel("Direction from Stadium")
plt.ylabel("Number of Parcels")
plt.title("Distribution of Parcels by Direction from Rams Stadium")
plt.xticks(rotation=0)
plt.show()


print(spatial_2010.shape)
print(spatial_2010["HANDLE"].nunique())
print(spatial_2010.columns.tolist())
print(spatial_2010["direction"].value_counts())


spatial_2010.to_parquet(
    "checkpoints/spatial_treatment_2010.parquet",
    index=False
)

spatial_columns = [
    "HANDLE",
    "dist_stadium_mi",
    "bearing_stadium",
    "direction",
    "within_2.5",
    "dist_2.5_5",
    "outside_5",
    "distance_ring",
]

treatment = pd.DataFrame(spatial_2010[spatial_columns]).copy()
treatment["HANDLE"] = treatment["HANDLE"].astype("string")

assert treatment["HANDLE"].notna().all()
assert treatment["HANDLE"].is_unique

treatment.to_parquet(
    "data_export/parcel_spatial_attributes.parquet",
    index=False,
)