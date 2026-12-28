USE ROLE ACCOUNTADMIN;
USE WAREHOUSE CLAIMS_WH;
USE SCHEMA CLAIMS_DB.BRONZE;

-- How to read the files
CREATE FILE FORMAT IF NOT EXISTS PARQUET_FMT
  TYPE = PARQUET;

-- Pointer to the raw folder, read with the read-only user's key
CREATE OR REPLACE STAGE RAW_STAGE
  URL = 's3://medicare-claims-lake-sb2026/raw/'
  CREDENTIALS = (
    AWS_KEY_ID = 'YOUR_ACCESS_KEY_ID'
    AWS_SECRET_KEY = 'YOUR_SECRET_ACCESS_KEY'
  )
  FILE_FORMAT = PARQUET_FMT;

-- List the files Snowflake can see in S3 (9: 8 data files + manifest)
LIST @RAW_STAGE;
