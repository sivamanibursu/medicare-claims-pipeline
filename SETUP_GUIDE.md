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

## 29. Add the Claims Fact Table (fct_claims)
`fct_claims.sql` stacks inpatient, outpatient and carrier claims into one table, one row per claim. Carrier lines are added back up to one row per claim first. `claim_key` (type, claim id and segment) is unique, and `beneficiary_year_key` joins each claim to dim_beneficiary. `_marts_models.yml` now holds 8 tests, 4 of them for fct_claims.

```powershell
# Create the model and replace the tests file, pasting in each file
code claims_dbt\models\marts\fct_claims.sql
code claims_dbt\models\marts\_marts_models.yml

# Save them to GitHub
git add .
git commit -m "Add fct_claims marts model with tests"
git push
```

In Snowflake, run 07_dbt_run_and_test.sql as it is.

Result: 7 models built and 26 tests passed (`PASS=33 WARN=0 ERROR=0`).

---

## 30. Add the Prescriptions Fact Table (fct_prescriptions)
`fct_prescriptions.sql` gives one row per filled prescription. It adds `beneficiary_year_key` to join to dim_beneficiary, `fill_year`, and `plan_paid_amount` (total drug cost minus what the patient paid). `_marts_models.yml` now holds 11 tests, 3 of them for fct_prescriptions.

```powershell
# Create the model and replace the tests file, pasting in each file
code claims_dbt\models\marts\fct_prescriptions.sql
code claims_dbt\models\marts\_marts_models.yml

# Save them to GitHub
git add .
git commit -m "Add fct_prescriptions marts model with tests"
git push
```

In Snowflake, run 07_dbt_run_and_test.sql as it is.

Result: 8 models built and 29 tests passed (`PASS=37 WARN=0 ERROR=0`).

---

## 31. Add the Yearly Patient Cost Summary (agg_patient_yearly_cost)
`agg_patient_yearly_cost.sql` gives one row per beneficiary per year. It totals each person's claims by type from fct_claims and their drug costs from fct_prescriptions, then joins both onto dim_beneficiary, so people with no claims still appear with 0. `total_paid` is everything Medicare paid for that person that year. `_marts_models.yml` now holds 13 tests, 2 of them for this table.

```powershell
# Create the model and replace the tests file, pasting in each file
code claims_dbt\models\marts\agg_patient_yearly_cost.sql
code claims_dbt\models\marts\_marts_models.yml

# Save them to GitHub
git add .
git commit -m "Add agg_patient_yearly_cost summary model with tests"
git push
```

In Snowflake, run 07_dbt_run_and_test.sql as it is.

Result: 9 models built and 31 tests passed (`PASS=40 WARN=0 ERROR=0`).

---

## 32. Add the Top Diagnoses Summary (agg_top_diagnoses) and Fix Missing Claim Dates
`agg_top_diagnoses.sql` gives one row per primary diagnosis code per year, with claim count, people count and total paid. `diagnosis_rank` ranks codes by total paid within each year (RANK() OVER (PARTITION BY claim_year ...)), so the top 10 is `WHERE diagnosis_rank <= 10`. `_marts_models.yml` now holds 15 tests, 2 of them for this table.

The first full build failed one test: `not_null_agg_top_diagnoses_diagnosis_year_key`. The key joins claim year and diagnosis code, so a claim with no year gave an empty key. Checks in 09_gold_checks.sql showed:

```sql
-- Claims whose start date didn't convert to a real date, by type
-- Result: outpatient 11,253, inpatient 68, carrier 0
SELECT claim_type, COUNT(*) AS claims_without_date
FROM CLAIMS_DB.GOLD.FCT_CLAIMS
WHERE claim_start_date IS NULL
GROUP BY claim_type;

-- Raw CMS values for those outpatient claims
-- Result: CLM_FROM_DT and CLM_THRU_DT are both null for all 11,253, so the dates are missing in the source, not a conversion bug
SELECT clm_from_dt, clm_thru_dt, COUNT(*) AS claims
FROM CLAIMS_DB.BRONZE.OUTPATIENT
WHERE TRY_TO_DATE(clm_from_dt, 'YYYYMMDD') IS NULL
GROUP BY clm_from_dt, clm_thru_dt
ORDER BY claims DESC
LIMIT 10;
```

Decisions:
- **Inpatient (68 claims):** these have admission and discharge dates, so fct_claims now uses `coalesce(claim_start_date, admission_date)` and `coalesce(claim_end_date, discharge_date)`. Admission and discharge are used for start and end separately, not one date for both, so each stay keeps its real length. All 66,773 inpatient claims are now used.
- **Outpatient (11,253 claims, about 1.4%):** no date of any kind, so nothing can place them in a year. They stay in fct_claims and its totals, but are left out of the yearly tables (agg_patient_yearly_cost, agg_top_diagnoses). agg_top_diagnoses filters `claim_year is not null`.

```powershell
# Create the model, replace fct_claims and the tests file, pasting in each file
code claims_dbt\models\marts\agg_top_diagnoses.sql
code claims_dbt\models\marts\fct_claims.sql
code claims_dbt\models\marts\_marts_models.yml

# Save them to GitHub
git add .
git commit -m "Add agg_top_diagnoses and use admission and discharge dates for inpatient claims missing dates"
git push
```

In Snowflake, run 07_dbt_run_and_test.sql with a selector, so only fct_claims and the models built from it are rebuilt:

```sql
-- The + after the name also rebuilds every model that depends on fct_claims
EXECUTE DBT PROJECT CLAIMS_DB.PUBLIC.CLAIMS_DBT
  ARGS = 'build --select fct_claims+';
```

With `build --select fct_claims+` the result is 3 models and 8 tests (`PASS=11`). A full `build` was also run: 10 models built and 33 tests passed (`PASS=43 WARN=0 ERROR=0`).

---

## 33. Add the Spending by Service Summary (agg_spending_by_service) and Finish Gold
`agg_spending_by_service.sql` gives one row per year per service type: inpatient, outpatient, carrier and prescription drugs. It shows records, people served, total paid and `pct_of_year_total`, each service's share of that year's spending. For drugs, paid is the plan's share, so it compares with the medical claims. `_marts_models.yml` now holds 18 tests, 3 of them for this table.

The Snowflake checks were split into two files: `09_gold_checks.sql` (one section per Gold table: counts and one look at the results) and `10_data_quality_checks.sql` (the missing-date investigation, with results as comments).

```powershell
# Create the model and replace the tests file, pasting in each file
code claims_dbt\models\marts\agg_spending_by_service.sql
code claims_dbt\models\marts\_marts_models.yml

# Save the check scripts with the other Snowflake scripts
code snowflake\09_gold_checks.sql
code snowflake\10_data_quality_checks.sql

# Save them to GitHub
git add .
git commit -m "Add agg_spending_by_service summary model and Gold check scripts"
git push
```

In Snowflake, run 07_dbt_run_and_test.sql with a plain `build`.

Result: all 11 models built and 36 tests passed (`PASS=47 WARN=0 ERROR=0`). Gold is complete: dim_beneficiary, fct_claims, fct_prescriptions, agg_patient_yearly_cost, agg_top_diagnoses, agg_spending_by_service.

---

## 34. Check Claim Volumes by Month and Save Everything to GitHub
2010 had clearly fewer claims than 2008-2009, so claims were counted per month (section 4 of `10_data_quality_checks.sql`):

```sql
-- Claims per month, 2008-2010
SELECT claim_year,
       MONTH(claim_start_date) AS claim_month,
       COUNT(*)                AS claims
FROM CLAIMS_DB.GOLD.FCT_CLAIMS
WHERE claim_year BETWEEN 2008 AND 2010
GROUP BY claim_year, claim_month
ORDER BY claim_year, claim_month;
```

Result: 2008-2009 run steadily at about 170,000-190,000 claims a month; 2010 falls every month, from 171,692 in January to 45,605 in December. 2010 is incompletely captured in this sample, so no code change; it is recorded in Data Quality Notes.

Then the guide, the check scripts and the last Gold model were saved to GitHub.

```powershell
# Move the latest guide from Downloads into the repo, replacing the older copy
Move-Item $HOME\Downloads\SETUP_GUIDE.md D:\projects\medicare-claims-pipeline\ -Force

# See everything that changed
git status

# Save it all to GitHub
git add .
git commit -m "Finish Gold layer, add check scripts and data quality notes"
git push
```

---

## 35. Install Docker Desktop (for Airflow)
Airflow will run in Docker containers. On Windows, Docker Desktop runs containers inside WSL 2, a small Linux system built into Windows. Virtualization was checked first in Task Manager > Performance > CPU ("Virtualization: Enabled").

```powershell
# In PowerShell as administrator: install WSL 2, then restart the laptop
wsl --install

# Check which Docker Desktop download fits this laptop (AMD64 = "Download for Windows (AMD64)")
$env:PROCESSOR_ARCHITECTURE
```

Docker Desktop for Windows was downloaded from https://www.docker.com and installed as a per-user installation with WSL 2 (no admin rights needed). The Docker sign-in screen was skipped. On first start it reported "Virtual Machine Platform is not enabled", so the feature was turned on:

```powershell
# In PowerShell as administrator: turn on Virtual Machine Platform, then answer Y to restart
Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform
```

Note: a normal PowerShell window gives "The requested operation requires elevation"; it has to be opened with "Run as administrator". Shut down and power on doesn't always apply Windows features (Fast Startup), so use Restart.

After the restart, with Docker Desktop running, in a normal PowerShell window:

```powershell
# Check Docker is installed
docker --version

# Download and run Docker's test container
docker run hello-world
```

Result: Docker version 29.10.2, and "Hello from Docker!" printed. Docker works, so scheduling will use Airflow.

---

## 36. Download Airflow's Docker Setup and Initialize It
Airflow is the scheduler that will run the pipeline's steps in order every day. It runs as several Docker containers (scheduler, web page, a postgres database for run history, a redis queue), all listed in Airflow's official docker-compose.yaml. Version used: apache/airflow:3.4.1.

From here on, we use the VS Code terminal.

```powershell
# Go to the project
cd D:\projects\medicare-claims-pipeline

# Make an airflow folder with the 4 subfolders Airflow expects
mkdir airflow\dags, airflow\logs, airflow\plugins, airflow\config
cd airflow

# Download Airflow's official Docker Compose file
Invoke-WebRequest -Uri "https://airflow.apache.org/docs/apache-airflow/stable/docker-compose.yaml" -OutFile docker-compose.yaml

# Check it arrived (docker-compose.yaml next to the 4 folders)
dir

# See which Airflow version the file uses
Select-String -Path docker-compose.yaml -Pattern "AIRFLOW_IMAGE_NAME"

# Tell Airflow which user ID to run as (Windows needs this file to avoid a warning)
Set-Content -Path .env -Value "AIRFLOW_UID=50000"

# Keep Airflow's log files out of GitHub
Add-Content -Path ..\.gitignore -Value "airflow/logs/"

# Download Airflow's images (about 1-2 GB) and set up its database and login (first time only)
docker compose up airflow-init
```

Result: images pulled (postgres:16, redis:7.2-bookworm, apache/airflow:3.4.1) and airflow-init finished.

Note: VS Code may offer to enable "python.terminal.useEnvFile" when the .env file appears; it is harmless either way. The "FERNET_KEY variable is not set" warnings are expected with the default setup; a key will be set before any passwords are stored in Airflow.

---

## 37. Start Airflow and Open Its Web Page
```powershell
# Start all of Airflow's containers in the background
docker compose up -d

# Check they're running (wait about a minute, run again until they say "healthy")
docker compose ps
```

Windows Firewall asked to allow Docker Desktop Backend on networks; allowed, so the browser can reach port 8080. Result: 8 of 8 containers up (postgres, redis, apiserver, scheduler, dag-processor, worker, triggerer; init exits after setup). The init run warned "Not enough memory... at least 4GB, you have 3.7G"; Airflow runs anyway.

Then open http://localhost:8080 in the browser and sign in with the local default login (username airflow, password airflow). The Dashboard shows MetaDatabase, Scheduler, Triggerer and Dag Processor all healthy.

---

## 38. Encrypt Stored Passwords and Keep Airflow Local
A Fernet key lets Airflow encrypt the passwords it stores (AWS and Snowflake logins come next). The key lives in airflow/.env, which is kept out of GitHub. The web page is limited to this laptop, because Windows Firewall was allowed for public networks.

```powershell
# Make a new Fernet key inside the Airflow container and save it straight into .env (it isn't shown on screen)
$key = docker compose exec airflow-scheduler python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"
Add-Content -Path .env -Value "FERNET_KEY=$($key.Trim())"

# Keep .env (which now holds the key) out of GitHub
Add-Content -Path ..\.gitignore -Value "airflow/.env"

# Count the saved FERNET_KEY lines without showing the key (should print 1)
((Get-Content .env) -match "^FERNET_KEY=.{40,}").Count

# Make the web page reachable only from this laptop
(Get-Content docker-compose.yaml) -replace '"8080:8080"', '"127.0.0.1:8080:8080"' | Set-Content docker-compose.yaml
Select-String -Path docker-compose.yaml -Pattern "8080:8080"

# Restart Airflow so it picks up the key and the new port setting
docker compose down
docker compose up -d
```

Note: the FERNET_KEY warnings on the first command are expected, because Docker read .env before the key was in it. `docker compose down` stops and removes the containers (the database and the dags/logs folders keep their contents); `docker compose up -d` creates them again and reads docker-compose.yaml and .env fresh.

Result: after the restart, http://localhost:8080 opens and all health checks are green.

---

## 39. Check Airflow's Providers and Save the AWS Login
The DAG will have 3 tasks, in order: ingest (run ingest_synpuf.py to load CMS files to S3), load Bronze (COPY INTO in Snowflake), and dbt build (FETCH, ADD VERSION, EXECUTE ... 'build'). Airflow talks to AWS and Snowflake through providers, so both were checked first:

```powershell
# List Airflow's installed providers for Amazon and Snowflake
docker compose exec airflow-scheduler airflow providers list | Select-String "amazon|snowflake"
```

Result: apache-airflow-providers-amazon 9.42.0 and apache-airflow-providers-snowflake 6.22.0 are already in the image.

Then the AWS login was saved as an Airflow connection (a named, encrypted login that tasks can use). The claims-dev keys come from the AWS CLI credentials file:

```powershell
# Open the file that holds your AWS CLI keys (look under [claims])
code $HOME\.aws\credentials
```

In the Airflow web page (http://localhost:8080, not the Docker app): Admin (gear icon on the left) > Connections > add (+), then:

| Field | Value |
|---|---|
| Connection ID | aws_claims |
| Connection Type | Amazon Web Services |
| AWS Access Key ID | aws_access_key_id under [claims] |
| AWS Secret Access Key | aws_secret_access_key under [claims] |
| Extra Fields (JSON) | {"region_name": "ap-southeast-2"} |

Save it. The keys are stored encrypted with the Fernet key from step 38.

A quick S3 test from the terminal failed with "NoCredentialsError: Unable to locate credentials": in Airflow 3, connections are meant to be read by DAG tasks, not by one-off commands. This check confirms the connection itself is saved (prints True/False, never the keys):

```powershell
# Check the aws_claims connection has a key ID and secret saved (prints True/False, not the keys)
docker compose exec airflow-scheduler python -c "from airflow.utils.session import create_session; from airflow.models import Connection; s = create_session().__enter__(); c = s.query(Connection).filter_by(conn_id='aws_claims').one(); print(c.conn_type, 'key id saved:', bool(c.login), 'secret saved:', bool(c.password), c.extra)"
```

Result: aws key id saved: True secret saved: True {"region_name": "ap-southeast-2"}.

---

## 40. Test the AWS Connection with a First DAG
A DAG is a Python file in airflow\dags that describes tasks; Airflow (inside Docker) picks it up by itself, so DAG files are not run with VS Code's Run button (that uses the laptop's Python, which has no Airflow, and gives "ModuleNotFoundError: No module named 'airflow'").

`airflow\dags\test_aws_connection.py` has one task, list_s3_files, that lists the files under raw/ in the bucket through the aws_claims connection. It has no schedule, so it only runs when triggered.

In the Airflow web page: Dags > test_aws_connection (appears within about 5 minutes of saving the file) > Trigger (play button) > Single Run, leave Logical Date, Unpause, Run ID empty and Configuration JSON as {} > Trigger. Then open the run, click list_s3_files and open Logs.

Result: the run succeeded. The log shows "credentials retrieved from login and password" for aws_claims and "Found 9 files under raw/" (the 8 Parquet files plus raw/_manifests/sample_1.json), so Airflow can reach S3 with the aws_claims connection.

---

## 41. Stop Airflow and Save to GitHub
The generated airflow/config/airflow.cfg can hold Airflow's own secret settings, so it is kept out of GitHub along with .env and logs.

```powershell
# Stop Airflow's containers (the connection and run history are kept in the database volume)
docker compose down

# Keep Airflow's generated config file out of GitHub
Add-Content -Path ..\.gitignore -Value "airflow/config/airflow.cfg"

# Go back to the project folder
cd ..

# Check what will be saved: airflow/docker-compose.yaml and airflow/dags/ should be listed, but not .env, logs or airflow.cfg
git status

# Save it all to GitHub
git add .
git commit -m "Add Airflow in Docker with AWS connection test DAG"
git push
```

---

## 42. Create a Private Folder for the Snowflake Key
Snowflake blocks plain password logins from programs, so Airflow will sign in with a key pair. The key folder is outside the repo, so it can't reach GitHub.

```powershell
# Make a private folder for the Snowflake key
mkdir "$env:USERPROFILE\Documents\snowflake-keys"

# Check that OpenSSL is available (it comes with Git)
& "C:\Program Files\Git\usr\bin\openssl.exe" version
```

Result: folder created; OpenSSL 3.5.9.

---

## 43. Create the Key Pair & Register the Public Key
Result: key pair created and public key registered; RSA_PUBLIC_KEY_FP shows a SHA256 fingerprint.

Note: "Verify failure" means the two passphrases did not match, so run the command again. In a new terminal, set $openssl and $keys again first.

```powershell
# Short names for OpenSSL and the key folder
$openssl = "C:\Program Files\Git\usr\bin\openssl.exe"
$keys = "$env:USERPROFILE\Documents\snowflake-keys"

# Create the private key (asks for a passphrase, twice)
& $openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -aes-256-cbc -out "$keys\rsa_key.p8"

# Create the matching public key (asks for the same passphrase)
& $openssl pkey -in "$keys\rsa_key.p8" -pubout -out "$keys\rsa_key.pub"

# Copy the public key as one line, without the BEGIN/END lines
(Get-Content "$keys\rsa_key.pub" | Where-Object { $_ -notmatch "PUBLIC KEY" }) -join "" | Set-Clipboard
```

In a Snowflake worksheet (saved in the project as snowflake\11_airflow_key_pair.sql):

```sql
USE ROLE ACCOUNTADMIN;

-- Find your username
SELECT CURRENT_USER();

-- Replace the two placeholders
ALTER USER <your_username> SET RSA_PUBLIC_KEY='<paste_public_key>';

-- Check it was saved: RSA_PUBLIC_KEY_FP should have a value
DESC USER <your_username>;
```

To see only the fingerprint row, run these two together:

```sql
DESC USER <your_username>;
SELECT "property", "value" FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
WHERE "property" = 'RSA_PUBLIC_KEY_FP';
```

Keep the passphrase and rsa_key.p8 private.

---

## 44. Save the Snowflake Login in Airflow
Result: snowflake_claims appears in the Connections list.

```powershell
# Open Docker Desktop first, then start Airflow
cd D:\projects\medicare-claims-pipeline\airflow
docker compose up -d

# Copy the encrypted private key, base64 encoded, to the clipboard
[Convert]::ToBase64String([IO.File]::ReadAllBytes("$env:USERPROFILE\Documents\snowflake-keys\rsa_key.p8")) | Set-Clipboard
```

In a Snowflake worksheet, get the account identifier:

```sql
SELECT CURRENT_ORGANIZATION_NAME() || '-' || CURRENT_ACCOUNT_NAME();
```

In Airflow (http://localhost:8080): Admin > Connections > add (+).

| Field | Value |
|---|---|
| Connection ID | snowflake_claims |
| Connection Type | Snowflake |
| Login | SIVAMANI |
| Password | the key passphrase |
| Account | result of the account query |
| Warehouse | CLAIMS_WH |
| Database | CLAIMS_DB |
| Role | ACCOUNTADMIN |
| Private key (Text) | the base64 private key |

Leave Schema, Region, the proxy boxes and all other fields empty. Extra Fields JSON is filled from these boxes, so nothing needs typing there.

---

## 45. Test the Snowflake Connection with a DAG
Result: the run succeeded (check_snowflake green), so Airflow can sign in to Snowflake.

`airflow\dags\test_snowflake_connection.py` has one task, check_snowflake, that signs in through snowflake_claims and prints the user, role, warehouse and database. It has no schedule, so it only runs when triggered.

In the Airflow web page: Dags > test_snowflake_connection > Trigger > Single Run > Trigger. Then open the run, click check_snowflake and open Logs.

---

## 46. Save the Snowflake Connection Test to GitHub
Result: git status shows a clean working tree.

```powershell
# Go to the project folder
cd D:\projects\medicare-claims-pipeline

# Check what will be saved: no key files or .env should be listed
git status

# Commit and push
git add .
git commit -m "Add Snowflake key-pair setup and connection test DAG"
git push
```

---

## 47. Add Polars to the Airflow Image
The ingestion script needs Polars, which the Airflow image doesn't include ("ModuleNotFoundError: No module named 'polars'"), so a small custom image is built.

Result: the image built and the worker has Polars 2.2.0.

```powershell
# Go to the Airflow folder
cd D:\projects\medicare-claims-pipeline\airflow

# Create a Dockerfile that adds Polars to the Airflow image
Set-Content -Path Dockerfile -Encoding ascii -Value "FROM apache/airflow:3.4.1", "RUN pip install --no-cache-dir polars"

# Give the custom image its own name
Add-Content -Path .env -Value "`nAIRFLOW_IMAGE_NAME=claims-airflow:3.4.1"

# Tell Docker Compose to build from the Dockerfile
(Get-Content docker-compose.yaml) -replace '# build: \.', 'build: .' | Set-Content docker-compose.yaml

# Build the image, then restart Airflow with it
docker compose build
docker compose up -d

# Confirm Polars is there
docker compose exec airflow-worker python -c "import polars; print(polars.__version__)"
```

---

## 48. Add the Three-Task Pipeline DAG
`airflow\dags\claims_pipeline.py` runs ingest, load_bronze and dbt_build in order. It reuses the functions in ingest_synpuf.py, uploads only files missing from S3, and has no schedule yet.

Result: ingest, load_bronze and dbt_build succeeded, and the Bronze row counts were unchanged (no duplicate loads).

```powershell
# Go to the Airflow folder
cd D:\projects\medicare-claims-pipeline\airflow

# Let the containers see the ingestion folder (run once)
(Get-Content docker-compose.yaml) | ForEach-Object { $_; if ($_ -match '/dags:/opt/airflow/dags') { $_ -replace '\$\{AIRFLOW_PROJ_DIR:-\.\}/dags:/opt/airflow/dags', '../ingestion:/opt/airflow/ingestion' } } | Set-Content docker-compose.yaml
Select-String -Path docker-compose.yaml -Pattern "ingestion"

# Restart Airflow and check the script is visible
docker compose up -d
docker compose exec airflow-worker ls /opt/airflow/ingestion
```

In Airflow: Dags > claims_pipeline > Trigger > Single Run > Trigger.

After the run, check the Bronze row counts with snowflake\12_bronze_row_counts.sql:

```sql
SELECT table_name, row_count
FROM CLAIMS_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'BRONZE'
ORDER BY table_name;
```

---

## 49. Schedule the Pipeline & Save to GitHub
claims_pipeline.py now has schedule="@daily". Keep the DAG paused (toggle off) so it doesn't use Snowflake trial credits, as the data is static.

Result: pushed to GitHub; claims_pipeline is scheduled daily and paused.

```powershell
# Go to the project folder
cd D:\projects\medicare-claims-pipeline

# Check what will be saved: no key files or .env should be listed
git status

# Commit and push
git add .
git commit -m "Add three-task claims pipeline DAG and daily schedule"
git push
```

---

## 50. Add the Data Dictionary
Every Silver and Gold column now has a description in claims_dbt\models\staging\_staging_models.yml and claims_dbt\models\marts\_marts_models.yml. The tests are unchanged.

Result: pushed, and 07_dbt_run_and_test.sql returned SUCCESS = TRUE.

```powershell
# Replace the two YML files with the new copies from Downloads
cd D:\projects\medicare-claims-pipeline
Copy-Item "$env:USERPROFILE\Downloads\_staging_models.yml" claims_dbt\models\staging\ -Force
Copy-Item "$env:USERPROFILE\Downloads\_marts_models.yml" claims_dbt\models\marts\ -Force

# Commit and push
git add claims_dbt SETUP_GUIDE.md
git commit -m "Add data dictionary for Silver and Gold models"
git push
```

Then run snowflake\07_dbt_run_and_test.sql to confirm the build still passes.

---

## 51. Write the README
README.md gives the project overview: architecture, tools, data, models, tests and data quality findings.

Status: not yet confirmed.

```powershell
# Replace the old README with the new one and push
cd D:\projects\medicare-claims-pipeline
Copy-Item "$env:USERPROFILE\Downloads\README.md" . -Force
git add README.md SETUP_GUIDE.md
git commit -m "Add project README"
git push
```

---

## 52. Save the Data Dictionary PDF
medicare_claims_data_dictionary.pdf explains the Gold and Silver columns for analysts and data scientists.

Status: not yet confirmed.

```powershell
# Create a docs folder, copy the PDF in and push
cd D:\projects\medicare-claims-pipeline
mkdir docs -Force
Copy-Item "$env:USERPROFILE\Downloads\medicare_claims_data_dictionary.pdf" docs\ -Force
git add docs SETUP_GUIDE.md
git commit -m "Add data dictionary PDF"
git push
```

---

## Next Steps
Still to do:

1. **Deploy Assistant to Streamlit Community Cloud:** Push the repository to GitHub (`assistant/app.py` and `assistant/requirements.txt`), sign in at https://streamlit.io, select `medicare-claims-pipeline`, set the main file path to `assistant/app.py`, and add the variables from `assistant/.env.example` (`GEMINI_API_KEY`, `GEMINI_MODEL`, `SNOWFLAKE_ACCOUNT`, `SNOWFLAKE_USER`, `SNOWFLAKE_PASSWORD`, `SNOWFLAKE_WAREHOUSE`) under **App Settings -> Secrets** in TOML format.

---

## Data Quality Notes
Known gaps in the source data, found while building Gold (Dec 31, 2026). All counts are from CMS DE-SynPUF sample 1.

| Claim type | Claims | Dates in the data | Missing | How it's handled |
|---|---|---|---|---|
| Inpatient (hospital stays) | 66,773 | claim start, claim end, admission, discharge | 68 claims have no claim start or claim end date, but do have admission and discharge dates | fct_claims uses admission date as start and discharge date as end, so all 66,773 are used |
| Outpatient (hospital visits) | 790,790 | claim start, claim end only (no admission or discharge, since visits are same-day) | 11,253 claims (about 1.4%) have no start and no end date; both are null in the raw CMS file | Kept in fct_claims and its totals; left out of agg_patient_yearly_cost and agg_top_diagnoses, which need a year |
| Carrier (doctor services) | 4,709,082 | claim start, claim end | None | Nothing needed |

Other notes:
- **dim_beneficiary.death_date:** null means the person was alive that year, not missing data (about 1,800 deaths a year).
- **Outpatient visits:** where dates exist, start and end are the same day.
- **2007 claims:** 538 claims (226 inpatient, 312 outpatient) started in late 2007, before the 2008-2010 coverage years. They appear as a partial 2007 year in agg_spending_by_service and agg_top_diagnoses (so 2007 shares, like inpatient at 91%, are not comparable), and are not in agg_patient_yearly_cost, which has no 2007 rows.
- **2010 claims fade out:** 2008-2009 run at about 170,000-190,000 claims a month, but 2010 falls steadily from 171,692 in January to 45,605 in December, while the number of people drops only slightly. 2010 looks incompletely captured in this sample, so 2010 totals are understated and 2010 is not directly comparable with 2008-2009. Query: 10_data_quality_checks.sql, section 4.
- **January 2008 is low (76,719 claims):** claims that began before 2008 aren't in the data, so the first months ramp up.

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

# For Airflow: open Docker Desktop first, then start Airflow and open http://localhost:8080
cd D:\projects\medicare-claims-pipeline\airflow
docker compose up -d
```

---

## ICD-9 Seed & Text-to-SQL Assistant (Jan 2, 2027)
- **ICD-9 Diagnosis Seed:** Added `claims_dbt/seeds/icd9_diagnosis_lookup.csv` (44 top ICD-9 codes configured as `VARCHAR` in `dbt_project.yml` so leading zeros like `'0389'` stay intact) and joined it into `agg_top_diagnoses` (`diagnosis_description`, `diagnosis_category`). Total dbt suite is now **11 models, 1 seed, 41 data tests**.
- **Text-to-SQL Assistant:** Built `assistant/` (`schema_loader.py`, `sql_guardrails.py`, `app.py`, `Dockerfile`, `.env.example`) reading `_marts_models.yml` and querying `CLAIMS_DB.GOLD` via Google Gemini (`gemini-3.5-flash-lite`) + Streamlit.

```powershell
# Run the Text-to-SQL Assistant in Docker (open http://localhost:8501)
cd D:\projects\medicare-claims-pipeline
docker build -t medicare-sql-assistant -f assistant/Dockerfile .
docker run --rm -p 8501:8501 --env-file assistant/.env medicare-sql-assistant
```