USE ROLE ACCOUNTADMIN;

-- Link Snowflake to the AWS role, limited to the raw folder of the bucket
CREATE STORAGE INTEGRATION IF NOT EXISTS S3_CLAIMS_INT
  TYPE = EXTERNAL_STAGE
  STORAGE_PROVIDER = 'S3'
  ENABLED = TRUE
  STORAGE_AWS_ROLE_ARN = 'arn:aws:iam::012284639410:role/snowflake-claims-role'
  STORAGE_ALLOWED_LOCATIONS = ('s3://medicare-claims-lake-sb2026/raw/');

-- Show the values the role's trust policy needs
DESC INTEGRATION S3_CLAIMS_INT;

-- Show only those two values
SELECT "property", "property_value"
FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
WHERE "property" IN ('STORAGE_AWS_IAM_USER_ARN', 'STORAGE_AWS_EXTERNAL_ID');
