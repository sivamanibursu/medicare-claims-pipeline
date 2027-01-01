import sys                # lets Python look for files in extra folders
from pathlib import Path  # handles file and folder paths

# Hooks use the connections you saved in Airflow
from airflow.providers.amazon.aws.hooks.s3 import S3Hook
from airflow.providers.snowflake.hooks.snowflake import SnowflakeHook
from airflow.sdk import dag, task

# Settings used by the tasks
BUCKET = "medicare-claims-lake-sb2026"            # your S3 bucket
SAMPLE = 1                                        # CMS sample number
TABLES = ["beneficiary", "inpatient", "outpatient", "carrier", "rx"]
REPO = "CLAIMS_DB.PUBLIC.CLAIMS_REPO"             # GitHub repo inside Snowflake
PROJECT = "CLAIMS_DB.PUBLIC.CLAIMS_DBT"           # dbt project inside Snowflake


# Run daily, skip past dates, and allow only one run at a time
@dag(schedule="@daily", catchup=False, max_active_runs=1)
def claims_pipeline():

    # Task 1: CMS website -> S3
    @task
    def ingest():
        """Upload only the CMS files that are not in S3 yet."""
        # Reuse the functions from your ingestion script
        sys.path.append("/opt/airflow/ingestion")
        import ingest_synpuf as ing

        s3 = S3Hook(aws_conn_id="aws_claims")
        # Temporary folder inside the container
        work = Path("/tmp/synpuf")
        work.mkdir(parents=True, exist_ok=True)

        for f in ing.file_list(SAMPLE):
            name = f"{f['type']}_{f['year']}_sample_{SAMPLE}"
            key = f"raw/{f['type']}/sample_{SAMPLE}/{name}.parquet"
            # Skip files already in S3
            if s3.check_for_key(key, bucket_name=BUCKET):
                print(f"Already in S3: {key}")
                continue

            # Download, unzip, convert to Parquet, upload
            zip_path = ing.download(f["url"], work / f"{name}.zip")
            csv_path = ing.extract_csv(zip_path, work)
            parquet_path = work / f"{name}.parquet"
            ing.csv_to_parquet(csv_path, parquet_path)
            s3.load_file(str(parquet_path), key, bucket_name=BUCKET)
            print(f"Uploaded: {key}")

    # Task 2: S3 -> Snowflake Bronze tables
    @task
    def load_bronze():
        """COPY INTO skips files it has already loaded."""
        hook = SnowflakeHook(snowflake_conn_id="snowflake_claims")
        for table in TABLES:
            # Load this table's files, matching columns by name
            result = hook.run(
                f"COPY INTO CLAIMS_DB.BRONZE.{table.upper()} "
                f"FROM @CLAIMS_DB.BRONZE.RAW_STAGE/{table}/ "
                "FILE_FORMAT = (FORMAT_NAME = 'CLAIMS_DB.BRONZE.PARQUET_FMT') "
                "MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE",
                autocommit=True,
                handler=lambda cursor: cursor.fetchall(),
            )
            print(table, result)

    # Task 3: Bronze -> Silver and Gold with dbt
    @task
    def dbt_build():
        """Pull the latest dbt code from GitHub, then build and test."""
        hook = SnowflakeHook(snowflake_conn_id="snowflake_claims")
        # Get the newest code from GitHub
        hook.run(f"ALTER GIT REPOSITORY {REPO} FETCH", autocommit=True)
        # Update the dbt project with that code
        hook.run(
            f"ALTER DBT PROJECT {PROJECT} ADD VERSION FROM '@{REPO}/branches/main/claims_dbt'",
            autocommit=True,
        )
        # Build the models and run the tests
        row = hook.get_first(f"EXECUTE DBT PROJECT {PROJECT} ARGS = 'build'")
        print(row)
        # Mark the task failed if dbt reports failure
        if row[0] is False:
            raise ValueError("dbt build failed, see the output above")

    # Order in which the tasks run
    ingest() >> load_bronze() >> dbt_build()


claims_pipeline()