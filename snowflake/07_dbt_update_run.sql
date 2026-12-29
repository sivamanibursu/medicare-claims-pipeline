USE ROLE ACCOUNTADMIN;
USE WAREHOUSE CLAIMS_WH;

-- Pull the latest push from GitHub into Snowflake
ALTER GIT REPOSITORY CLAIMS_DB.PUBLIC.CLAIMS_REPO FETCH;

-- Give the dbt project the new files
ALTER DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ADD VERSION FROM '@CLAIMS_DB.PUBLIC.CLAIMS_REPO/branches/main/claims_dbt';

-- Build one model (change the name for each new model)
EXECUTE DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ARGS = 'run --select stg_inpatient';
