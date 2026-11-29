"""
STEP 1 — Clean source assessment/sales data and attach GIS HANDLEs.

Inputs
------
data_import/stl_parcels_accessed2009-2020.csv
data_import/stl_parcel_sales.xlsx
data_import/stl_parcel_crosswalk.csv

Outputs
-------
checkpoints/stl_assessment_handle.parquet
checkpoints/stl_sales_handle.parquet
checkpoints/stl_handle_parcelid_crosswalk.parquet
"""

from pathlib import Path
import numpy as np
import pandas as pd
import geopandas as gpd

# ------------------------------------------------------------
# 1. ASSESSMENT DATA
# ------------------------------------------------------------
df_assessment = pd.read_csv("data_import/stl_parcels_accessed2009-2020.csv")

drop_cols = [
    "TaxAmt", "TaxBal", "ResTaxAmt", "ComTaxAmt", "SurTaxAmt",
    "SBDTaxAmt", "LatSewerAmt", "DemoCharge", "NuisanceTax",
    "TIFAmt", "TIFSplit", "SBDTaxAmt2", "SBDTaxAmt3",
    "AgrTaxAmt", "DemoNuisanceCharge",
]
df_assessment = df_assessment.drop(columns=drop_cols, errors="ignore")

df_assessment["ParcelId"] = (
    df_assessment["AsrParcelId"].astype(str).str.zfill(11)
)

df_assessment = (
    df_assessment
    .sort_values(["ParcelId", "BillYear"])
    .reset_index(drop=True)
)

# ------------------------------------------------------------
# 2. SALES DATA
# ------------------------------------------------------------
df_sales = pd.read_excel("data_import/stl_parcel_sales.xlsx")

df_sales["SaleDate"] = pd.to_datetime(df_sales["SaleDate"], errors="coerce")
df_sales = df_sales[
    df_sales["SaleDate"].between("2010-01-01", "2020-12-31")
    & df_sales["SalePrice"].notna()
    & (df_sales["SalePrice"] > 0)
].copy()


df_sales["SaleYear"] = df_sales["SaleDate"].dt.year
df_sales["ParcelId"] = (
    df_sales["AsrParcelId"].astype(str).str.zfill(11)
)

df_sales = (
    df_sales
    .sort_values(["ParcelId", "SaleDate"])
    .reset_index(drop=True)
)

# ------------------------------------------------------------
# 3. PARCEL ID → GIS HANDLE CROSSWALK
# ------------------------------------------------------------
crosswalk = pd.read_csv("data_import/stl_parcel_crosswalk.csv")
parcel_handle = (
    crosswalk[["ParcelId", "HANDLE"]]
    .drop_duplicates()
    .copy()
)
parcel_handle["ParcelId"] = parcel_handle["ParcelId"].astype(str).str.zfill(11)
parcel_handle["HANDLE"] = parcel_handle["HANDLE"].astype(str)

 
# ------------------------------------------------------------
# 4. ATTACH HANDLE TO ASSESSMENT AND SALES
# ------------------------------------------------------------
df_assessment_handle = df_assessment.merge(
    parcel_handle,
    on="ParcelId",
    how="left"
)

df_sales_handle = df_sales.merge(
    parcel_handle,
    on="ParcelId",
    how="left"
)


# ------------------------------------------------------------
# 5. SAVE
# ------------------------------------------------------------
df_assessment_handle.to_parquet(
    "checkpoints/stl_assessment_handle.parquet", index=False
)
df_sales_handle.to_parquet(
    "checkpoints/stl_sales_handle.parquet", index=False
)
parcel_handle.to_parquet(
    "checkpoints/stl_handle_parcelid_crosswalk.parquet", index=False
)

print("Assessment:", df_assessment_handle.shape)
print("Assessment HANDLE missing:", df_assessment_handle["HANDLE"].isna().sum())
print("Sales:", df_sales_handle.shape)
print("Sales HANDLE missing:", df_sales_handle["HANDLE"].isna().sum())
print("Done: source data cleaned and HANDLEs attached.")
