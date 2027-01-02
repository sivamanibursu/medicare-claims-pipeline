from pathlib import Path
import yaml


def build_schema_context(yml_path: str | Path) -> str:
    """
    Reads dbt's _marts_models.yml file and formats every Gold table, column,
    description, and accepted_values test into plain text for the LLM prompt.
    """
    path = Path(yml_path)
    with path.open("r", encoding="utf-8") as f:
        data = yaml.safe_load(f)

    # Header rules instructing the LLM on database/schema naming
    lines = [
        "Database: CLAIMS_DB",
        "Schema: GOLD",
        "All table references MUST be fully qualified as CLAIMS_DB.GOLD.<table_name>.\n",
        "### Available Gold Tables & Columns:\n",
    ]

    # Loop through each Gold table defined in _marts_models.yml
    for model in data.get("models", []):
        table_name = model.get("name", "")
        table_desc = model.get("description", "").strip()
        lines.append(f"#### Table: CLAIMS_DB.GOLD.{table_name}")
        if table_desc:
            lines.append(f"Description: {table_desc}")
        lines.append("Columns:")

        # Loop through each column and extract its description + valid category values
        for col in model.get("columns", []):
            col_name = col.get("name", "")
            col_desc = col.get("description", "").strip()
            accepted = []
            for test in col.get("tests", []):
                # Extract allowed categorical values (e.g., Male/Female or inpatient/outpatient/carrier)
                if isinstance(test, dict) and "accepted_values" in test:
                    vals = test["accepted_values"].get("values", [])
                    accepted.append(f"Allowed values: {vals}")

            extra = f" ({'; '.join(accepted)})" if accepted else ""
            lines.append(f"- `{col_name}`: {col_desc}{extra}")
        lines.append("")

    return "\n".join(lines)
