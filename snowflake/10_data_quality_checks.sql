-- 10_data_quality_checks.sql
-- Investigation of missing claim dates (Dec 31, 2026). Findings are in SETUP_GUIDE.md, Data Quality Notes.
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE CLAIMS_WH;

-- 1. Claims with no start date, by type
-- Result: outpatient 11,253, inpatient 68, carrier 0
SELECT claim_type, COUNT(*) AS claims_without_date
FROM CLAIMS_DB.GOLD.FCT_CLAIMS
WHERE claim_start_date IS NULL
GROUP BY claim_type;
-- Note: after the fix in fct_claims, inpatient here should show 0

-- 2. For claims with no start date, how many have each other date
-- Result: inpatient 68 have admission and discharge dates; outpatient have no other date
SELECT 'inpatient' AS claim_type,
       COUNT(*)                AS no_start_date,
       COUNT(claim_end_date)   AS has_end_date,
       COUNT(admission_date)   AS has_admission_date,
       COUNT(discharge_date)   AS has_discharge_date
FROM CLAIMS_DB.SILVER.STG_INPATIENT
WHERE claim_start_date IS NULL
UNION ALL
SELECT 'outpatient', COUNT(*), COUNT(claim_end_date), NULL, NULL
FROM CLAIMS_DB.SILVER.STG_OUTPATIENT
WHERE claim_start_date IS NULL;

-- 3. Raw CMS values for outpatient claims whose start date couldn't be read
-- Result: both dates null for all 11,253, so they are missing in the source
SELECT clm_from_dt, clm_thru_dt, COUNT(*) AS claims
FROM CLAIMS_DB.BRONZE.OUTPATIENT
WHERE TRY_TO_DATE(clm_from_dt, 'YYYYMMDD') IS NULL
GROUP BY clm_from_dt, clm_thru_dt
ORDER BY claims DESC
LIMIT 10;
