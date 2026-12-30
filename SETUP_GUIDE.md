# Medicare Claims Pipeline — Setup & Infrastructure Guide

Complete Windows PowerShell command log for building an end-to-end Medicare claims pipeline: repository setup, Bronze Parquet ingestion to AWS S3, Snowflake warehouse loading, dbt transformations and tests, and Airflow scheduling.

---

## Tools Needed

| Stage | Tools |
|---|---|
| Project setup | Python 3.15, Git, VS Code + Python extension, GitHub account, Polars, requests, boto3 |
| AWS storage | AWS account (free tier), AWS CLI v2 |
| Data warehouse | Snowflake trial account |
| Transformations | dbt-snowflake |
| Orchestration | Docker Desktop, Astro CLI (Airflow) |
| Dashboard | Power BI Desktop |

---

## 1. Check Installed Tools
```powershell
# Confirm Python, Git and VS Code are installed
python --version      # Python 3.15.2
git --version         # git version 2.56.1
code --version        # VS Code 1.151.1
```

In VS Code, install the **Python** extension by Microsoft (Extensions: `Ctrl+Shift+X`).

---

## 2. Create the GitHub Repository
On github.com: **New repository**
- Name: `medicare-claims-pipeline`
- Description: End-to-end data pipeline for CMS Medicare claims: Python, AWS S3, Snowflake, dbt and Airflow
- Visibility: Public
- Add README: On
- Add .gitignore: Python
- Add license: MIT License

---

## 3. Configure Git & Clone the Repository
```powershell
# Work on the D drive (more free space for data files)
D:

# Configure user identity (once per computer)
git config --global user.name "Your Name"
git config --global user.email "your-email@example.com"

# Create a projects folder and clone the repo into it
mkdir projects
cd projects
git clone https://github.com/<your-username>/medicare-claims-pipeline.git
cd medicare-claims-pipeline
dir
```

---

## 4. Create Virtual Environment & Install Python Libraries
```powershell
# Create an isolated Python environment for this project
python -m venv .venv

# Allow local scripts to run (only needed once, if activation is blocked)
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned

# Activate the environment (prompt shows (.venv) when active)
.\.venv\Scripts\Activate.ps1

# Install ingestion libraries
pip install polars requests boto3
```

---

## 5. Create Project Folder Structure & Save Dependencies
```powershell
# Create project folders
mkdir ingestion, snowflake, dashboard

# Save installed libraries so the setup can be recreated
# (Out-File -Encoding utf8, because ">" in PowerShell 5.1 writes UTF-16)
pip freeze | Out-File -Encoding utf8 requirements.txt

# Exclude heavy data/ files from GitHub
Add-Content .gitignore "`ndata/"

# Commit and push the setup
# (a "LF will be replaced by CRLF" warning is harmless: Windows line endings)
git add .
git commit -m "Project setup: folders, requirements, gitignore"
git push

# Open the project in VS Code
code .
```

---

> **From here on, we use VS Code.** Open the terminal inside VS Code with Ctrl + backtick (the key above Tab). It runs PowerShell and opens in the project folder, so all commands below are typed there. If VS Code asks whether you trust the folder, choose Yes. Activate the environment first:
>
> ```powershell
> .\.venv\Scripts\Activate.ps1
> ```

---

## 6. Install AWS CLI v2 & Check Sign-in
```powershell
# Remove leftover files from an old pip-installed AWS CLI v1 (it was broken: "No module named 'awscli'")
Remove-Item "$env:LOCALAPPDATA\Programs\Python\Python315\Scripts\aws.cmd"
Remove-Item "$env:LOCALAPPDATA\Programs\Python\Python315\Scripts\aws"

# Install the official AWS CLI v2 (winget isn't available, so use Amazon's installer)
msiexec.exe /i https://awscli.amazonaws.com/AWSCLIV2.msi

# Close and reopen VS Code so the terminal picks up the install, then:
.\.venv\Scripts\Activate.ps1

# Confirm the CLI works
aws --version                    # aws-cli/2.44.8

# Confirm which AWS account and IAM user the CLI is signed in as
aws sts get-caller-identity
```

---

## 7. Create the claims-dev IAM User & CLI Profile
In the AWS console (IAM, Users, Create user):
- User name: `claims-dev`, no console access
- Permissions: Attach policies directly, `AmazonS3FullAccess`
- Security credentials, Create access key, Command Line Interface (CLI)
- Download the .csv and keep it outside the repo, in `Documents\aws-keys`

```powershell
# Make a private folder for keys outside the project
mkdir "$env:USERPROFILE\Documents\aws-keys"

# Tell Git to always ignore any access key file
Add-Content .gitignore "`n*accessKeys*.csv"

# Save claims-dev's keys as a separate profile named "claims"
# (asks for Access key ID, Secret access key, region, output json)
aws configure --profile claims

# Confirm the profile signs in as claims-dev
aws sts get-caller-identity --profile claims
```

Never paste or screenshot the secret key anywhere else. If it is exposed, create a new access key, run `aws configure --profile claims` again, then deactivate and delete the old key.

---

## 8. Create the S3 Bucket (Sydney)
```powershell
# Use the claims profile for every aws command in this terminal session
$env:AWS_PROFILE = "claims"

# The free plan blocks Mumbai (ap-south-1), so set the profile's region to Sydney
aws configure set region ap-southeast-2 --profile claims

# Make the bucket that holds the raw (Bronze) data
aws s3 mb s3://medicare-claims-lake-sb2026 --region ap-southeast-2

# Confirm the bucket exists
aws s3 ls
```

---

## 9. Ingest Sample 1 to S3 (Bronze)
Save `ingest_synpuf.py` in the `ingestion` folder. For each of the 8 CMS DE-SynPUF sample 1 files it downloads the zip, extracts the CSV, writes Parquet (all columns as text) and uploads to `s3://medicare-claims-lake-sb2026/raw/<file type>/sample_1/`, then writes a row-count manifest.

```powershell
# Use the claims profile for the upload
$env:AWS_PROFILE = "claims"

# Download, convert and upload sample 1 (about 10 minutes; already-downloaded zips are skipped)
python ingestion\ingest_synpuf.py --bucket medicare-claims-lake-sb2026 --sample 1

# If any file fails, show which one and why
(Get-Content data\sample_1\manifest.json | ConvertFrom-Json).files | Where-Object status -eq "failed" | Format-List

# Confirm the files landed in S3
aws s3 ls s3://medicare-claims-lake-sb2026/raw/ --recursive --human-readable
```

Note: the CMS page's 2010 beneficiary link for sample 1 is named `sample_20` but contains `DE1_0_2010_Beneficiary_Summary_File_Sample_1.csv`; the script uses that link.

```powershell
# Commit the ingestion script and the .gitignore change
git add ingestion\ingest_synpuf.py .gitignore
git commit -m "Add SynPUF ingestion script: CMS zips to Bronze Parquet in S3"
git push
```

---

## 10. Snowflake Warehouse, Database and Schemas
Sign up for a Snowflake trial (Standard edition, AWS, Asia Pacific (Sydney), to match the bucket).

From here on, we use a Snowflake SQL worksheet (+ Create > SQL Worksheet).

```sql
-- Use the admin role, which can create everything below
USE ROLE ACCOUNTADMIN;

-- Smallest warehouse; pauses after 60 idle seconds to save credits
CREATE WAREHOUSE IF NOT EXISTS CLAIMS_WH
  WAREHOUSE_SIZE = 'XSMALL'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE;

-- The project database
CREATE DATABASE IF NOT EXISTS CLAIMS_DB;

-- One schema per layer
CREATE SCHEMA IF NOT EXISTS CLAIMS_DB.BRONZE;
CREATE SCHEMA IF NOT EXISTS CLAIMS_DB.SILVER;
CREATE SCHEMA IF NOT EXISTS CLAIMS_DB.GOLD;
```

---

## 11. AWS Policy and Role for Snowflake
In the AWS console, IAM:
- Policies, Create policy, JSON tab, name `snowflake-claims-read`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["s3:GetObject", "s3:GetObjectVersion"],
      "Resource": "arn:aws:s3:::medicare-claims-lake-sb2026/*"
    },
    {
      "Effect": "Allow",
      "Action": ["s3:ListBucket", "s3:GetBucketLocation"],
      "Resource": "arn:aws:s3:::medicare-claims-lake-sb2026"
    }
  ]
}
```

- Roles, Create role, AWS account, This account, Require external ID `0000` (placeholder), attach `snowflake-claims-read`, name `snowflake-claims-role`.

---

## 12. Snowflake Storage Integration (blocked)
```sql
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
```

The role's trust policy was updated with STORAGE_AWS_IAM_USER_ARN as Principal and STORAGE_AWS_EXTERNAL_ID as sts:ExternalId. Snowflake still got "not authorized to perform: sts:AssumeRole", most likely because the AWS Organization blocks outside accounts from assuming roles. Switched to a read-only access key (step 13).

---

## 13. Read-Only IAM User for Snowflake
In the AWS console, IAM:
- Users, Create user `snowflake-claims-reader`, no console access
- Permissions: Attach policies directly, `snowflake-claims-read`
- Security credentials, Create access key, Third-party service
- Download the .csv

```powershell
# Move the key file into the private keys folder outside the repo
Move-Item "$env:USERPROFILE\Downloads\snowflake-claims-reader_accessKeys.csv" "$env:USERPROFILE\Documents\aws-keys\"
```

---

## 14. Snowflake File Format and Stage
```sql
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
```

Never commit the real key; keep the placeholders in the repo copy.

---

## 15. Bronze Tables and Load
```sql
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE CLAIMS_WH;
USE SCHEMA CLAIMS_DB.BRONZE;

-- Create each Bronze table from its Parquet files' columns
CREATE TABLE IF NOT EXISTS BENEFICIARY USING TEMPLATE (
  SELECT ARRAY_AGG(OBJECT_CONSTRUCT(*)) WITHIN GROUP (ORDER BY ORDER_ID)
  FROM TABLE(INFER_SCHEMA(LOCATION => '@RAW_STAGE/beneficiary/', FILE_FORMAT => 'PARQUET_FMT')));
CREATE TABLE IF NOT EXISTS INPATIENT USING TEMPLATE (
  SELECT ARRAY_AGG(OBJECT_CONSTRUCT(*)) WITHIN GROUP (ORDER BY ORDER_ID)
  FROM TABLE(INFER_SCHEMA(LOCATION => '@RAW_STAGE/inpatient/', FILE_FORMAT => 'PARQUET_FMT')));
CREATE TABLE IF NOT EXISTS OUTPATIENT USING TEMPLATE (
  SELECT ARRAY_AGG(OBJECT_CONSTRUCT(*)) WITHIN GROUP (ORDER BY ORDER_ID)
  FROM TABLE(INFER_SCHEMA(LOCATION => '@RAW_STAGE/outpatient/', FILE_FORMAT => 'PARQUET_FMT')));
CREATE TABLE IF NOT EXISTS CARRIER USING TEMPLATE (
  SELECT ARRAY_AGG(OBJECT_CONSTRUCT(*)) WITHIN GROUP (ORDER BY ORDER_ID)
  FROM TABLE(INFER_SCHEMA(LOCATION => '@RAW_STAGE/carrier/', FILE_FORMAT => 'PARQUET_FMT')));
CREATE TABLE IF NOT EXISTS RX USING TEMPLATE (
  SELECT ARRAY_AGG(OBJECT_CONSTRUCT(*)) WITHIN GROUP (ORDER BY ORDER_ID)
  FROM TABLE(INFER_SCHEMA(LOCATION => '@RAW_STAGE/rx/', FILE_FORMAT => 'PARQUET_FMT')));

-- Load each folder's files into its table
COPY INTO BENEFICIARY FROM @RAW_STAGE/beneficiary/ FILE_FORMAT = (FORMAT_NAME = 'PARQUET_FMT') MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE;
COPY INTO INPATIENT FROM @RAW_STAGE/inpatient/ FILE_FORMAT = (FORMAT_NAME = 'PARQUET_FMT') MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE;
COPY INTO OUTPATIENT FROM @RAW_STAGE/outpatient/ FILE_FORMAT = (FORMAT_NAME = 'PARQUET_FMT') MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE;
COPY INTO CARRIER FROM @RAW_STAGE/carrier/ FILE_FORMAT = (FORMAT_NAME = 'PARQUET_FMT') MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE;
COPY INTO RX FROM @RAW_STAGE/rx/ FILE_FORMAT = (FORMAT_NAME = 'PARQUET_FMT') MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE;

-- Row counts per table
SELECT table_name, row_count
FROM CLAIMS_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'BRONZE'
ORDER BY table_name;
```

Sample 1 result: BENEFICIARY 343,644; CARRIER 4,741,335; INPATIENT 66,773; OUTPATIENT 790,790; RX 5,552,421.

---

## 16. Save the Snowflake Scripts to GitHub
Save the four worksheets as `01_setup.sql`, `02_storage_integration.sql`, `03_stage.sql` and `04_bronze_tables.sql` in a `snowflake` folder in the repo (Save as type: All files). Keep the key placeholders in `03_stage.sql`.

Note: don't run `03_stage.sql` as saved. CREATE OR REPLACE rebuilds RAW_STAGE with the placeholder keys and LIST fails with "The AWS Access Key Id you provided is not valid". To rebuild the stage, paste the real keys from the CSV for that run only.

```powershell
# Make the snowflake folder in the project
mkdir snowflake

# Move the four scripts from Downloads into it
Move-Item "$env:USERPROFILE\Downloads\0*_*.sql" snowflake\

# Check all four are there
Get-ChildItem snowflake

# Stage the scripts and check only .sql files are listed
git add snowflake
git status

# Commit and upload to GitHub
git commit -m "Add Snowflake setup, stage and Bronze load scripts"
git push
```

---

## 17. Install dbt (Separate Python 3.13 Environment)
dbt-snowflake supports Python up to 3.13, so dbt gets its own environment while the main `.venv` stays on 3.15. winget wasn't available, so Python 3.13 (64-bit) was installed from python.org with "Add python.exe to PATH" left unticked.

```powershell
# List installed Python versions (3.13 should appear)
py -0

# Leave the main environment
deactivate

# Make a separate environment for dbt using Python 3.13
py -3.13 -m venv .venv-dbt

# Turn it on (prompt shows (.venv-dbt))
.\.venv-dbt\Scripts\Activate.ps1

# Install dbt with the Snowflake adapter
pip install dbt-snowflake

# Pin dbt Core to the latest stable release (pip picked a beta)
pip install "dbt-core==1.12.8"

# Windows blocks the dbt.exe launcher, so run dbt through Python
python -m dbt.cli.main --version

# Shortcut so "dbt" works in this terminal
function dbt { python -m dbt.cli.main @args }
dbt --version
```

---

## 18. Create the dbt Project and Connect to Snowflake
`dbt init` asks for the connection details and saves them in `%USERPROFILE%\.dbt\profiles.yml`, outside the repo, so the password never goes to GitHub. Answers: snowflake, account KKGQWSS-DV86108 (Account identifier in Snowflake under your name > Account), user SIVAMANI, password auth, role ACCOUNTADMIN, warehouse CLAIMS_WH, database CLAIMS_DB, schema SILVER, threads 4.

```powershell
# Keep the dbt environment out of GitHub
Add-Content .gitignore ".venv-dbt/"
Get-Content .gitignore -Tail 3

# Create the dbt project (answer the prompts as above)
dbt init claims_dbt

# Fix a typo in the saved settings if needed (warehouse must be CLAIMS_WH)
code $env:USERPROFILE\.dbt\profiles.yml

# Go into the project and test the Snowflake connection
cd claims_dbt
dbt debug
```

Result: "Connection test: OK connection ok" and "All checks passed!"

---

## 19. Set Up the Staging Folder and Bronze Sources
Remove dbt's two demo models, make a `staging` folder for Silver models, and list the Bronze tables in `_sources.yml` so models can refer to them with `{{ source('bronze', '<table>') }}`.

```powershell
# Delete the example models dbt created
Remove-Item models\example -Recurse

# Make a folder for the staging (Silver) models
mkdir models\staging

# Build staging models as views: replace the models: block at the bottom with
#   models:
#     claims_dbt:
#       staging:
#         +materialized: view
code dbt_project.yml

# List the five Bronze tables (database CLAIMS_DB, schema BRONZE) as a source
code models\staging\_sources.yml
```

---

## 20. Write the First Silver Model (stg_beneficiary)
Running dbt on this PC failed: Windows Application Control blocked a dbt dependency file (grpcio's cygrpc), so dbt runs inside Snowflake instead (steps 21-22). The model renames CMS columns to readable names, turns dates and amounts into real types, turns condition flags (1 = yes, 2 = no) into true/false, and takes the year from the source file name.

```powershell
# Create the beneficiary staging model (in the claims_dbt folder)
code models\staging\stg_beneficiary.sql

# Create a profile Snowflake can use (no password; account and user are ignored there)
code profiles.yml

# Save the dbt project to GitHub
git add .
git status
git commit -m "Add Bronze sources, stg_beneficiary and Snowflake profile"
git push
```

The model (`claims_dbt/models/staging/stg_beneficiary.sql`), which holds the transformation:

```sql
-- Silver: one row per beneficiary per year, with readable names and real types
select
    desynpuf_id                                        as beneficiary_id,
    to_number(regexp_substr("_source_file", '20(08|09|10)')) as coverage_year,
    try_to_date(bene_birth_dt, 'YYYYMMDD')             as birth_date,
    try_to_date(nullif(bene_death_dt, ''), 'YYYYMMDD') as death_date,
    bene_sex_ident_cd                                  as sex_code,
    bene_race_cd                                       as race_code,
    bene_esrd_ind                                      as esrd_flag,
    sp_state_code                                      as state_code,
    bene_county_cd                                     as county_code,
    try_to_number(bene_hi_cvrage_tot_mons)             as part_a_coverage_months,
    try_to_number(bene_smi_cvrage_tot_mons)            as part_b_coverage_months,
    try_to_number(bene_hmo_cvrage_tot_mons)            as hmo_coverage_months,
    try_to_number(plan_cvrg_mos_num)                   as part_d_coverage_months,
    sp_alzhdmta = '1'                                  as has_alzheimers,
    sp_chf = '1'                                       as has_heart_failure,
    sp_chrnkidn = '1'                                  as has_kidney_disease,
    sp_cncr = '1'                                      as has_cancer,
    sp_copd = '1'                                      as has_copd,
    sp_depressn = '1'                                  as has_depression,
    sp_diabetes = '1'                                  as has_diabetes,
    sp_ischmcht = '1'                                  as has_ischemic_heart_disease,
    sp_osteoprs = '1'                                  as has_osteoporosis,
    sp_ra_oa = '1'                                     as has_arthritis,
    sp_strketia = '1'                                  as has_stroke,
    try_to_decimal(medreimb_ip, 12, 2)                 as inpatient_medicare_paid,
    try_to_decimal(benres_ip, 12, 2)                   as inpatient_beneficiary_paid,
    try_to_decimal(pppymt_ip, 12, 2)                   as inpatient_primary_payer_paid,
    try_to_decimal(medreimb_op, 12, 2)                 as outpatient_medicare_paid,
    try_to_decimal(benres_op, 12, 2)                   as outpatient_beneficiary_paid,
    try_to_decimal(pppymt_op, 12, 2)                   as outpatient_primary_payer_paid,
    try_to_decimal(medreimb_car, 12, 2)                as carrier_medicare_paid,
    try_to_decimal(benres_car, 12, 2)                  as carrier_beneficiary_paid,
    try_to_decimal(pppymt_car, 12, 2)                  as carrier_primary_payer_paid,
    "_source_file"                                     as source_file
from {{ source('bronze', 'beneficiary') }}
```

---

## 21. Connect Snowflake to the GitHub Repo
Saved as `snowflake/05_git_integration.sql`. The API integration lets Snowflake read from the GitHub account; the Git repository object is the link to this repo.

```sql
USE ROLE ACCOUNTADMIN;

-- Let Snowflake read repos from your GitHub account
CREATE API INTEGRATION IF NOT EXISTS GITHUB_API_INT
  API_PROVIDER = git_https_api
  API_ALLOWED_PREFIXES = ('https://github.com/sivamanibursu')
  ENABLED = TRUE;

-- Save a link to the public repo in CLAIMS_DB.PUBLIC
CREATE GIT REPOSITORY IF NOT EXISTS CLAIMS_DB.PUBLIC.CLAIMS_REPO
  API_INTEGRATION = GITHUB_API_INT
  ORIGIN = 'https://github.com/sivamanibursu/medicare-claims-pipeline';

-- Fetch the newest commit, then list the dbt files
ALTER GIT REPOSITORY CLAIMS_DB.PUBLIC.CLAIMS_REPO FETCH;
LS @CLAIMS_DB.PUBLIC.CLAIMS_REPO/branches/main/claims_dbt/;
```

Note: profiles.yml must sit next to dbt_project.yml. It was first created one folder too deep and moved with:

```powershell
# Move profiles.yml up next to dbt_project.yml and push
git mv claims_dbt\profiles.yml profiles.yml
Remove-Item claims_dbt
git commit -m "Move profiles.yml to the dbt project root"
git push
```

---

## 22. Create the dbt Project in Snowflake and Run the Model
Saved as `snowflake/06_dbt_project.sql`. EXECUTE DBT PROJECT is the Snowflake version of `dbt run`.

```sql
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE CLAIMS_WH;

-- Create a dbt project in Snowflake from the claims_dbt folder in GitHub
CREATE DBT PROJECT IF NOT EXISTS CLAIMS_DB.PUBLIC.CLAIMS_DBT
  FROM '@CLAIMS_DB.PUBLIC.CLAIMS_REPO/branches/main/claims_dbt'
  COMMENT = 'Medicare claims Silver and Gold models';

-- Build the beneficiary staging model
EXECUTE DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ARGS = 'run --select stg_beneficiary';
```

Result: SUCCESS = TRUE.

---

## 23. Add the Inpatient Model (stg_inpatient)
Model file `claims_dbt/models/staging/stg_inpatient.sql`: renames the CMS inpatient columns, casts dates and amounts, keeps 10 diagnosis and 6 procedure codes (HCPCS_CD_1..45 left out, empty in this file).

```powershell
# Create the model and paste in the SQL
code claims_dbt\models\staging\stg_inpatient.sql

# Save the model and the update script to GitHub
git add claims_dbt snowflake
git status
git commit -m "Add stg_inpatient model and dbt update script"
git push
```

Then in Snowflake, the update-and-run script (pull from GitHub, give the dbt project the new files, build one model):

```sql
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
```

Check it (Silver checks script):

```sql
-- Row counts for every Silver model, in one result
SELECT 'stg_beneficiary' AS model, COUNT(*) AS row_count FROM CLAIMS_DB.SILVER.STG_BENEFICIARY
UNION ALL
SELECT 'stg_inpatient', COUNT(*) FROM CLAIMS_DB.SILVER.STG_INPATIENT;
```

Note: SUCCESS = TRUE with no view means dbt found no model to build, so check the file was pushed.

---

## 24. Add the Outpatient Model (stg_outpatient)
Model file `claims_dbt/models/staging/stg_outpatient.sql`: same pattern as inpatient, but keeps HCPCS_CD_1..45 as hcpcs_code_1..45, since outpatient claims fill them with the services billed. Snowflake scripts renamed so laptop and Snowflake match: 07_dbt_update_run.sql, 08_silver_checks.sql.

```powershell
# Create the model and paste in the SQL
code claims_dbt\models\staging\stg_outpatient.sql

# Save the model and the renamed scripts to GitHub
git add claims_dbt snowflake
git status
git commit -m "Add stg_outpatient model and rename Snowflake scripts"
git push
```

In Snowflake, run 07_dbt_update_run.sql with the last line set to:

```sql
-- Build the outpatient model
EXECUTE DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ARGS = 'run --select stg_outpatient';
```

Check it in 08_silver_checks.sql:

```sql
--Outpatient
-- Should match Bronze's 790,790 rows
SELECT COUNT(*) AS claims FROM CLAIMS_DB.SILVER.STG_OUTPATIENT;

-- A few rows with the new column names
SELECT * FROM CLAIMS_DB.SILVER.STG_OUTPATIENT LIMIT 10;
```

Result: 790,790 rows.

---

## 25. Add the Carrier Model (stg_carrier)
Model file `claims_dbt/models/staging/stg_carrier.sql`: one row per claim line. CMS stores up to 13 lines side by side (HCPCS_CD_1..13, LINE_NCH_PMT_AMT_1..13, ...); a Jinja `{% for n in range(1, 14) %}` loop writes one SELECT per line and stacks them with UNION ALL, dropping empty lines. Built as a table (`config(materialized='table')`) because of its size.

```powershell
# Create the model and paste in the SQL
code claims_dbt\models\staging\stg_carrier.sql

# Save it to GitHub
git add claims_dbt
git commit -m "Add stg_carrier model, one row per claim line"
git push
```

In Snowflake, run 07_dbt_update_run.sql with `ARGS = 'run --select stg_carrier'`, then check in 08_silver_checks.sql:

```sql
--Carrier (one row per line, so more rows than Bronze's claims)
SELECT COUNT(*) AS lines, COUNT(DISTINCT claim_id) AS claims
FROM CLAIMS_DB.SILVER.STG_CARRIER;
```

Result: 8,845,926 lines from 4,709,082 claims. Verified against Bronze by counting every filled HCPCS slot (SUM of IFF(NULLIF(HCPCS_CD_n, '') IS NOT NULL, 1, 0) for n = 1..13): 8,845,926, an exact match.

---

## 26. Add the Prescription Model (stg_rx) and Finish Silver
Model file `claims_dbt/models/staging/stg_rx.sql`: one row per filled prescription (Medicare Part D), built as a table because of its size. With all five staging models done, 07_dbt_update_run.sql now builds them together and 08_silver_checks.sql holds every check.

```powershell
# Create the model and paste in the SQL
code claims_dbt\models\staging\stg_rx.sql

# Save it to GitHub
git add claims_dbt
git commit -m "Add stg_rx model"
git push
```

In Snowflake, run 07_dbt_update_run.sql, now ending with:

```sql
-- Build all five staging models
EXECUTE DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ARGS = 'run --select staging';
```

Result: stg_rx 5,552,421 rows, matching Bronze. Silver totals: beneficiary 343,644; inpatient 66,773; outpatient 790,790; carrier 8,845,926 lines; rx 5,552,421.

```powershell
# Save the final Snowflake scripts to GitHub
git add snowflake
git commit -m "Update dbt run and Silver check scripts for all staging models"
git push
```

---

## 27. Add Tests for the Silver Models
Tests file `claims_dbt/models/staging/_staging_models.yml`: 18 checks on the five staging models. not_null on IDs, unique on prescription_event_id, relationships so every claim's and prescription's beneficiary_id exists in stg_beneficiary, and accepted_values so coverage_year is only 2008, 2009 or 2010. claim_id gets no unique test, because some carrier claim IDs repeat. 07 is renamed to 07_dbt_run_and_test.sql and now uses `build`, which builds each model and tests it straight after, in one statement.

```powershell
# Create the tests file and paste in the YAML
code claims_dbt\models\staging\_staging_models.yml

# Rename 07 and keep its Git history
git mv snowflake\07_dbt_update_run.sql snowflake\07_dbt_run_and_test.sql

# Save both to GitHub
git add .
git commit -m "Add Silver tests and rename 07 to dbt_run_and_test"
git push
```

In Snowflake, run 07_dbt_run_and_test.sql, now ending with:

```sql
-- Build all five staging models, then run their tests, in one statement
EXECUTE DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ARGS = 'build --select staging';
```

Result: 5 models built and all 18 tests passed (`PASS=23 WARN=0 ERROR=0`).

---

## 28. Add the First Gold Model (dim_beneficiary)
Gold models live in `claims_dbt/models/marts` (dbt's standard name for this layer) and build into the GOLD schema. `claims_dbt/macros/generate_schema_name.sql` makes a model with `schema='gold'` land in GOLD instead of dbt's default SILVER_GOLD. `dim_beneficiary.sql` gives one row per beneficiary per year, with sex and race labels, age at year end and a chronic condition count. `_marts_models.yml` holds its 4 tests. 07 now ends with plain `build`, which builds and tests every model, Silver first, then Gold.

```powershell
# Create the macro, the model and its tests, pasting in each file
code claims_dbt\macros\generate_schema_name.sql
code claims_dbt\models\marts\dim_beneficiary.sql
code claims_dbt\models\marts\_marts_models.yml

# Save them to GitHub
git add .
git commit -m "Add dim_beneficiary marts model with tests and schema macro"
git push
```

In Snowflake, run 07_dbt_run_and_test.sql, now ending with:

```sql
-- Build every model (Silver, then Gold), testing each one right after it's built
EXECUTE DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ARGS = 'build';
```

Result: 6 models built and 22 tests passed (`PASS=28 WARN=0 ERROR=0`).

---

## Each New Session
```powershell
# Open the project in VS Code, then in its terminal:
cd D:\projects\medicare-claims-pipeline
.\.venv\Scripts\Activate.ps1
$env:AWS_PROFILE = "claims"

# For dbt work, use the dbt environment and shortcut instead
.\.venv-dbt\Scripts\Activate.ps1
function dbt { python -m dbt.cli.main @args }
```
