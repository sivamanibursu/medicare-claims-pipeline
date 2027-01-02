import re

# Regex pattern matching any SQL keyword that modifies data, tables, or permissions
FORBIDDEN_KEYWORDS = re.compile(
    r"\b(INSERT|UPDATE|DELETE|DROP|ALTER|TRUNCATE|CREATE|MERGE|GRANT|REVOKE|COPY|PUT|GET|CALL)\b",
    re.IGNORECASE,
)


def validate_and_sanitize_sql(raw_sql: str, max_rows: int = 500) -> str:
    """
    Cleans LLM output, blocks destructive or multi-statement SQL,
    and appends a LIMIT clause if one is missing to protect Snowflake compute.
    """
    cleaned = raw_sql.strip()

    # Strip ```sql ... ``` markdown code fences if the LLM wrapped its answer
    cleaned = re.sub(r"^```(?:sql)?\s*", "", cleaned, flags=re.IGNORECASE)
    cleaned = re.sub(r"\s*```$", "", cleaned).strip()

    # Remove trailing semicolons and block stacked queries (e.g., "SELECT ...; DROP TABLE ...")
    cleaned = cleaned.rstrip(";").strip()
    if ";" in cleaned:
        raise ValueError("Multiple SQL statements are not allowed.")

    # Enforce that the query starts with SELECT or a WITH (Common Table Expression)
    if not re.match(r"^(SELECT|WITH)\b", cleaned, flags=re.IGNORECASE):
        raise ValueError("Only SELECT or WITH (CTE) queries are permitted.")

    # Reject any write, delete, or DDL commands anywhere inside the query
    if FORBIDDEN_KEYWORDS.search(cleaned):
        raise ValueError("Query contains forbidden write or DDL keywords.")

    # Automatically cap output rows so huge tables (like 5.5M prescriptions) don't overload the UI
    if not re.search(r"\bLIMIT\s+\d+\b", cleaned, flags=re.IGNORECASE):
        cleaned = f"{cleaned}\nLIMIT {max_rows}"

    return cleaned
