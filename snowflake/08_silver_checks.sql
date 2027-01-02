-- Row counts for every Silver model, in one result
SELECT 'stg_beneficiary' AS model, COUNT(*) AS row_count
FROM CLAIMS_DB.SILVER.STG_BENEFICIARY        -- expect 343,644
UNION ALL
SELECT 'stg_inpatient', COUNT(*)
FROM CLAIMS_DB.SILVER.STG_INPATIENT          -- expect 66,773
UNION ALL
SELECT 'stg_outpatient', COUNT(*)
FROM CLAIMS_DB.SILVER.STG_OUTPATIENT         -- expect 790,790
UNION ALL
SELECT 'stg_carrier (lines)', COUNT(*)
FROM CLAIMS_DB.SILVER.STG_CARRIER            -- expect 8,845,926
UNION ALL
SELECT 'stg_rx', COUNT(*)
FROM CLAIMS_DB.SILVER.STG_RX;                -- expect 5,552,421

--Beneficiary
-- Rows per year (should add up to 343,644)
SELECT coverage_year, COUNT(*) AS beneficiaries
FROM CLAIMS_DB.SILVER.STG_BENEFICIARY
GROUP BY coverage_year
ORDER BY coverage_year;

-- A few rows with the new column names
SELECT * FROM CLAIMS_DB.SILVER.STG_BENEFICIARY LIMIT 10;

--Inpatient
-- Should match Bronze's 66,773 rows
SELECT COUNT(*) AS claims FROM CLAIMS_DB.SILVER.STG_INPATIENT;

-- A few rows with the new column names
SELECT * FROM CLAIMS_DB.SILVER.STG_INPATIENT LIMIT 10;

--Outpatient
-- Should match Bronze's 790,790 rows
SELECT COUNT(*) AS claims FROM CLAIMS_DB.SILVER.STG_OUTPATIENT;

-- A few rows with the new column names
SELECT * FROM CLAIMS_DB.SILVER.STG_OUTPATIENT LIMIT 10;

--Carrier (one row per line, so more rows than Bronze's claims)
SELECT COUNT(*) AS lines, COUNT(DISTINCT claim_id) AS claims
FROM CLAIMS_DB.SILVER.STG_CARRIER;

-- Expected lines: count every filled HCPCS slot in Bronze (should be 8,845,926)
SELECT SUM(
    IFF(NULLIF(HCPCS_CD_1, '') IS NOT NULL, 1, 0) + IFF(NULLIF(HCPCS_CD_2, '') IS NOT NULL, 1, 0)
  + IFF(NULLIF(HCPCS_CD_3, '') IS NOT NULL, 1, 0) + IFF(NULLIF(HCPCS_CD_4, '') IS NOT NULL, 1, 0)
  + IFF(NULLIF(HCPCS_CD_5, '') IS NOT NULL, 1, 0) + IFF(NULLIF(HCPCS_CD_6, '') IS NOT NULL, 1, 0)
  + IFF(NULLIF(HCPCS_CD_7, '') IS NOT NULL, 1, 0) + IFF(NULLIF(HCPCS_CD_8, '') IS NOT NULL, 1, 0)
  + IFF(NULLIF(HCPCS_CD_9, '') IS NOT NULL, 1, 0) + IFF(NULLIF(HCPCS_CD_10, '') IS NOT NULL, 1, 0)
  + IFF(NULLIF(HCPCS_CD_11, '') IS NOT NULL, 1, 0) + IFF(NULLIF(HCPCS_CD_12, '') IS NOT NULL, 1, 0)
  + IFF(NULLIF(HCPCS_CD_13, '') IS NOT NULL, 1, 0)
) AS expected_lines
FROM CLAIMS_DB.BRONZE.CARRIER;

--Rx
-- Should match Bronze's 5,552,421 rows
SELECT COUNT(*) AS prescriptions FROM CLAIMS_DB.SILVER.STG_RX;

-- A few rows with the new column names
SELECT * FROM CLAIMS_DB.SILVER.STG_RX LIMIT 10;

--ICD-9 Diagnosis Lookup Seed (verify 29 rows loaded and leading zeros like '0389' preserved)
SELECT COUNT(*) AS lookup_codes FROM CLAIMS_DB.SILVER.ICD9_DIAGNOSIS_LOOKUP;
SELECT * FROM CLAIMS_DB.SILVER.ICD9_DIAGNOSIS_LOOKUP WHERE icd9_code = '0389';
