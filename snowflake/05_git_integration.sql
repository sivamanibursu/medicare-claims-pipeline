USE ROLE ACCOUNTADMIN;

-- Let Snowflake read repos from your GitHub account
CREATE API INTEGRATION IF NOT EXISTS GITHUB_API_INT
  API_PROVIDER = git_https_api
  API_ALLOWED_PREFIXES = ('https://github.com/sivamanibursu')
  ENABLED = TRUE;

-- Check its settings (allowed prefix should be your GitHub account)
DESCRIBE API INTEGRATION GITHUB_API_INT;

-- Save a link to the public repo in CLAIMS_DB.PUBLIC
CREATE GIT REPOSITORY IF NOT EXISTS CLAIMS_DB.PUBLIC.CLAIMS_REPO
  API_INTEGRATION = GITHUB_API_INT
  ORIGIN = 'https://github.com/sivamanibursu/medicare-claims-pipeline';

-- Fetch the newest commit from GitHub
ALTER GIT REPOSITORY CLAIMS_DB.PUBLIC.CLAIMS_REPO FETCH;

-- Check the repo link exists and list the dbt files
SHOW GIT REPOSITORIES IN SCHEMA CLAIMS_DB.PUBLIC;
LS @CLAIMS_DB.PUBLIC.CLAIMS_REPO/branches/main/claims_dbt/;
