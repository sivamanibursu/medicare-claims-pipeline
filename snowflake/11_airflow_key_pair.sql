-- Register the public key so Airflow can sign in with key-pair login
USE ROLE ACCOUNTADMIN;

-- Find your username
SELECT CURRENT_USER();

-- Paste the public key between the quotes (keep the placeholder in GitHub)
ALTER USER SIVAMANI SET RSA_PUBLIC_KEY='<paste_public_key>';

-- Check it was saved: RSA_PUBLIC_KEY_FP should have a value
DESC USER SIVAMANI;

-- Show only the fingerprint row (run both statements together)
DESC USER SIVAMANI;
SELECT "property", "value" FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
WHERE "property" = 'RSA_PUBLIC_KEY_FP';

-- Account name for the Airflow Snowflake connection
SELECT CURRENT_ORGANIZATION_NAME() || '-' || CURRENT_ACCOUNT_NAME();
