USE ROLE ACCOUNTADMIN;
USE WAREHOUSE CLAIMS_WH;

-- Create a dbt project in Snowflake from the claims_dbt folder in GitHub
CREATE DBT PROJECT IF NOT EXISTS CLAIMS_DB.PUBLIC.CLAIMS_DBT
  FROM '@CLAIMS_DB.PUBLIC.CLAIMS_REPO/branches/main/claims_dbt'
  COMMENT = 'Medicare claims Silver and Gold models';

-- Build the beneficiary staging model
EXECUTE DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ARGS = 'run --select stg_beneficiary';