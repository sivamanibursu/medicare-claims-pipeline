import os
from pathlib import Path
from google import genai
from google.genai import types
import snowflake.connector
from snowflake.connector import DictCursor
import streamlit as st
from dotenv import load_dotenv

from schema_loader import build_schema_context
from sql_guardrails import validate_and_sanitize_sql

# Load Gemini and Snowflake credentials from assistant/.env
load_dotenv(Path(__file__).resolve().parent / ".env", override=True)

# Configure Streamlit page title and wide layout
st.set_page_config(page_title="Medicare Claims SQL Assistant", layout="wide")
st.title("CMS Medicare Claims SQL Assistant")
st.caption("Natural-Language Analytics over Snowflake • Powered by Google Gemini & dbt")

# Locate the dbt marts YAML file dynamically relative to this script
YML_PATH = Path(__file__).resolve().parents[1] / "claims_dbt" / "models" / "marts" / "_marts_models.yml"

@st.cache_data
def get_schema_prompt() -> str:
    """Cache the parsed YAML schema so we don't re-read the file on every button click."""
    return build_schema_context(YML_PATH)

def generate_sql_with_gemini(question: str, schema_context: str) -> str:
    """
    Use Google Gemini (free tier) to translate an English question
    into Snowflake SQL grounded in our dbt _marts_models.yml schema.
    """
    client = genai.Client(api_key=os.environ["GEMINI_API_KEY"])

    system_prompt = f"""You are a senior healthcare data analyst writing Snowflake SQL for CMS Medicare synthetic claims.
Use ONLY the tables and columns defined in the schema below.

{schema_context}

Rules:
1. Return ONLY valid Snowflake SQL. Do not include explanations or markdown formatting.
2. Always qualify table names with CLAIMS_DB.GOLD.<table_name>.
3. Join dimensions and facts using beneficiary_year_key (not beneficiary_id alone) when matching year-specific attributes.
4. Note that 2010 claims data is partial (declines sharply across the year) and 538 claims carry late-2007 start dates; filter to years 2008 and 2009 when comparing full annual totals unless the user asks for all years.
5. Prefer pre-aggregated tables (agg_patient_yearly_cost, agg_top_diagnoses, agg_spending_by_service) when they answer the question directly.
"""
    model_name = os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite")
    response = client.models.generate_content(
        model=model_name,
        contents=question,
        config=types.GenerateContentConfig(
            system_instruction=system_prompt,
            temperature=0,
        ),
    )
    return response.text or ""

def run_snowflake_query(sql: str) -> list[dict]:
    """Run the validated SELECT query in Snowflake and return rows as a list of dictionaries."""
    conn = snowflake.connector.connect(
        account=os.environ["SNOWFLAKE_ACCOUNT"],
        user=os.environ["SNOWFLAKE_USER"],
        password=os.environ["SNOWFLAKE_PASSWORD"],
        warehouse=os.getenv("SNOWFLAKE_WAREHOUSE", "CLAIMS_WH"),
        database="CLAIMS_DB",
        schema="GOLD",
        role=os.getenv("SNOWFLAKE_ROLE", "ACCOUNTADMIN"),
    )
    try:
        # DictCursor returns pure Python dicts without needing pandas or pyarrow
        cur = conn.cursor(DictCursor)
        cur.execute(sql)
        return cur.fetchall()
    finally:
        conn.close()

# Sidebar: One-click example questions + expandable view of the loaded dbt schema
with st.sidebar:
    st.subheader("Sample Questions")
    samples = [
        "What is the total spending and share by service type in 2009?",
        "Show the top 10 diagnoses by disease name and Medicare payment in 2009.",
        "Compare average total medical cost for beneficiaries with diabetes vs without diabetes in 2009.",
        "Which 5 states had the highest total inpatient payments in 2008?",
    ]
    for s in samples:
        if st.button(s, use_container_width=True):
            st.session_state["question"] = s

    with st.expander("View Loaded dbt Gold Schema"):
        st.text(get_schema_prompt())

# Main input box for typing custom questions
question = st.text_input(
    "Ask a question about Medicare claims, prescriptions, diagnoses, or patient costs:",
    value=st.session_state.get("question", ""),
    placeholder="e.g., What were the top 5 diagnoses by Medicare payment in 2009?",
)

# Execute pipeline: English -> Gemini SQL -> Guardrails -> Snowflake -> Table & Chart
if st.button("Run Query", type="primary") and question.strip():
    try:
        with st.spinner("Generating Snowflake SQL via Gemini..."):
            raw_sql = generate_sql_with_gemini(question, get_schema_prompt())
            safe_sql = validate_and_sanitize_sql(raw_sql)

        st.subheader("Generated Snowflake SQL")
        st.code(safe_sql, language="sql")

        with st.spinner("Querying CLAIMS_DB.GOLD..."):
            rows = run_snowflake_query(safe_sql)

        st.subheader(f"Results ({len(rows)} rows)")
        st.dataframe(rows, use_container_width=True)

        # Automatically draw a bar chart if the result has at least 1 text column and 1 numeric column
        if 1 < len(rows) <= 30:
            first_row = rows[0]
            cat_cols = [k for k, v in first_row.items() if isinstance(v, str)]
            num_cols = [k for k, v in first_row.items() if isinstance(v, (int, float)) and not isinstance(v, bool)]
            if cat_cols and num_cols:
                st.bar_chart(rows, x=cat_cols[0], y=num_cols[0])
    except Exception as e:
        st.error(f"Error: {e}")
