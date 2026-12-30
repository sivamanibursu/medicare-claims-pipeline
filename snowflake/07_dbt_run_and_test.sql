USE ROLE ACCOUNTADMIN;
USE WAREHOUSE CLAIMS_WH;

-- Pull the latest push from GitHub into Snowflake
ALTER GIT REPOSITORY CLAIMS_DB.PUBLIC.CLAIMS_REPO FETCH;

-- Give the dbt project the new files
ALTER DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ADD VERSION FROM '@CLAIMS_DB.PUBLIC.CLAIMS_REPO/branches/main/claims_dbt';

-- Build every model (Silver, then Gold), testing each one right after it's built.
-- 'build' runs each model and tests it straight after; a failing test stops the models that depend on it.
EXECUTE DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ARGS = 'build';