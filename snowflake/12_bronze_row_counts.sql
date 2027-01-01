-- Bronze row counts: run after the pipeline to check nothing was loaded twice
-- Expected: BENEFICIARY 343644, CARRIER 4741335, INPATIENT 66773, OUTPATIENT 790790, RX 5552421
SELECT table_name, row_count
FROM CLAIMS_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'BRONZE'
ORDER BY table_name;
