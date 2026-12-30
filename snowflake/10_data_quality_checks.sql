-- 10_data_quality_checks.sql
-- Data quality investigations (Dec 31, 2026). Findings are in SETUP_GUIDE.md, Data Quality Notes.
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE CLAIMS_WH;

-- ============================================================
-- 1. Claims with no start date, by type
-- ============================================================

-- Result: outpatient 11,253, inpatient 68, carrier 0
-- After the fct_claims fix (admission/discharge dates), inpatient here should show 0
SELECT claim_type, COUNT(*) AS claims_without_date
FROM CLAIMS_DB.GOLD.FCT_CLAIMS
WHERE claim_start_date IS NULL
GROUP BY claim_type;

-- ============================================================
-- 2. Other dates on claims with no start date
-- ============================================================

-- Result: the 68 inpatient claims have admission and discharge dates; outpatient have no other date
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

-- ============================================================
-- 3. Raw CMS values for outpatient claims with no date
-- ============================================================

-- Result: both dates null for all 11,253, so they are missing in the source, not a conversion bug
SELECT clm_from_dt, clm_thru_dt, COUNT(*) AS claims
FROM CLAIMS_DB.BRONZE.OUTPATIENT
WHERE TRY_TO_DATE(clm_from_dt, 'YYYYMMDD') IS NULL
GROUP BY clm_from_dt, clm_thru_dt
ORDER BY claims DESC
LIMIT 10;

-- ============================================================
-- 4. Why 2010 has fewer claims: claims per month, 2008-2010
-- ============================================================

-- Result: 2008-2009 steady at ~170,000-190,000 a month; 2010 falls steadily from 171,692 (Jan) to 45,605 (Dec)
-- So 2010 is incompletely captured: its totals are understated and not comparable with 2008-2009
SELECT claim_year,
       MONTH(claim_start_date) AS claim_month,
       COUNT(*)                AS claims
FROM CLAIMS_DB.GOLD.FCT_CLAIMS
WHERE claim_year BETWEEN 2008 AND 2010
GROUP BY claim_year, claim_month
ORDER BY claim_year, claim_month;
