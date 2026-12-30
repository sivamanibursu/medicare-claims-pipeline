USE ROLE ACCOUNTADMIN;
USE WAREHOUSE CLAIMS_WH;

-- Pull the latest push from GitHub into Snowflake
ALTER GIT REPOSITORY CLAIMS_DB.PUBLIC.CLAIMS_REPO FETCH;

-- Give the dbt project the new files
ALTER DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ADD VERSION FROM '@CLAIMS_DB.PUBLIC.CLAIMS_REPO/branches/main/claims_dbt';

-- Build all five staging models (to build one, use e.g. 'run --select stg_rx')
EXECUTE DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ARGS = 'run --select staging';

-- Test the staging models (checks in models/staging/_staging_models.yml)
EXECUTE DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ARGS = 'test --select staging';
