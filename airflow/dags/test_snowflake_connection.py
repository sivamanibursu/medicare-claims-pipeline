from airflow.providers.snowflake.hooks.snowflake import SnowflakeHook
from airflow.sdk import dag, task


@dag(schedule=None, catchup=False)
def test_snowflake_connection():

    @task
    def check_snowflake():
        hook = SnowflakeHook(snowflake_conn_id="snowflake_claims")
        row = hook.get_first(
            "SELECT CURRENT_USER(), CURRENT_ROLE(), CURRENT_WAREHOUSE(), CURRENT_DATABASE()"
        )
        print(f"Connected to Snowflake: {row}")

    check_snowflake()


test_snowflake_connection()
