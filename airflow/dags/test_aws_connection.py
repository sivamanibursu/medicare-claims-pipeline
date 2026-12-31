"""
Test DAG: checks that Airflow can reach the S3 bucket through the aws_claims connection.
Run it by hand from the Airflow web page; it has no schedule.
"""
from datetime import datetime

from airflow.sdk import dag, task


@dag(
    dag_id="test_aws_connection",
    schedule=None,                      # only runs when you trigger it
    start_date=datetime(2026, 12, 1),
    catchup=False,
    tags=["test"],
)
def test_aws_connection():

    @task
    def list_s3_files():
        from airflow.providers.amazon.aws.hooks.s3 import S3Hook

        hook = S3Hook(aws_conn_id="aws_claims")
        keys = hook.list_keys(bucket_name="medicare-claims-lake-sb2026", prefix="raw/")
        print(f"Found {len(keys)} files under raw/. First 5:")
        for k in keys[:5]:
            print(" ", k)
        return len(keys)

    list_s3_files()


test_aws_connection()
