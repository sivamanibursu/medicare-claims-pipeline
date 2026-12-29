-- Rows per year (should add up to 343,644)
SELECT coverage_year, COUNT(*) AS beneficiaries
FROM CLAIMS_DB.SILVER.STG_BENEFICIARY
GROUP BY coverage_year
ORDER BY coverage_year;

-- A few rows with the new column names
SELECT * FROM CLAIMS_DB.SILVER.STG_BENEFICIARY LIMIT 10;