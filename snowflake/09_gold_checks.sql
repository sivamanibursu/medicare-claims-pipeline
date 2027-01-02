-- 09_gold_checks.sql
-- Checks for the Gold tables: row counts against Silver, plus one look at each table's results.
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE CLAIMS_WH;

-- ============================================================
-- 1. dim_beneficiary
-- ============================================================

-- Should be 343,644, the same as stg_beneficiary
SELECT COUNT(*) FROM CLAIMS_DB.GOLD.DIM_BENEFICIARY;

-- People and deaths per year (expect about 1,800 deaths a year)
SELECT coverage_year,
       COUNT(*)          AS beneficiaries,
       COUNT(death_date) AS with_death_date
FROM CLAIMS_DB.GOLD.DIM_BENEFICIARY
GROUP BY coverage_year
ORDER BY coverage_year;

-- ============================================================
-- 2. fct_claims
-- ============================================================

-- Claims per type: expect inpatient 66,773, outpatient 790,790, carrier 4,709,082
SELECT claim_type,
       COUNT(*)         AS claims,
       SUM(paid_amount) AS total_paid
FROM CLAIMS_DB.GOLD.FCT_CLAIMS
GROUP BY claim_type
ORDER BY claims DESC;

-- ============================================================
-- 3. fct_prescriptions
-- ============================================================

-- Should be 5,552,421, the same as stg_rx; patient_paid + plan_paid should equal total_cost
SELECT COUNT(*)                 AS prescriptions,
       SUM(total_drug_cost)     AS total_cost,
       SUM(patient_paid_amount) AS patient_paid,
       SUM(plan_paid_amount)    AS plan_paid
FROM CLAIMS_DB.GOLD.FCT_PRESCRIPTIONS;

-- ============================================================
-- 4. agg_patient_yearly_cost
-- ============================================================

-- Should be 343,644 rows, one per person per year
SELECT COUNT(*) FROM CLAIMS_DB.GOLD.AGG_PATIENT_YEARLY_COST;

-- Average yearly cost by number of chronic conditions
SELECT chronic_condition_count,
       COUNT(*)                  AS people,
       ROUND(AVG(total_paid), 0) AS avg_total_paid
FROM CLAIMS_DB.GOLD.AGG_PATIENT_YEARLY_COST
GROUP BY chronic_condition_count
ORDER BY chronic_condition_count;

-- ============================================================
-- 5. agg_top_diagnoses
-- ============================================================

-- Verify the ICD-9 seed loaded and kept leading zeros (e.g. '0389')
SELECT *
FROM CLAIMS_DB.PUBLIC.ICD9_DIAGNOSIS_LOOKUP
WHERE icd9_code = '0389';

-- The 10 costliest diagnosis codes in 2009 with disease names and categories
SELECT diagnosis_rank,
       primary_diagnosis_code,
       diagnosis_description,
       diagnosis_category,
       claim_count,
       beneficiary_count,
       total_paid
FROM CLAIMS_DB.GOLD.AGG_TOP_DIAGNOSES
WHERE claim_year = 2009
  AND diagnosis_rank <= 10
ORDER BY diagnosis_rank;

-- Top unmapped diagnosis codes across all years (candidates to add to the seed CSV)
SELECT primary_diagnosis_code,
       SUM(total_paid)  AS total_paid_all_years,
       SUM(claim_count) AS total_claims
FROM CLAIMS_DB.GOLD.AGG_TOP_DIAGNOSES
WHERE diagnosis_description LIKE 'Unmapped%'
GROUP BY primary_diagnosis_code
ORDER BY total_paid_all_years DESC
LIMIT 15;

-- ============================================================
-- 6. agg_spending_by_service
-- ============================================================

-- Where the money goes each year; pct_of_year_total should add up to 100 for each year
SELECT service_year, service_type, record_count, total_paid, pct_of_year_total
FROM CLAIMS_DB.GOLD.AGG_SPENDING_BY_SERVICE
ORDER BY service_year, total_paid DESC;

