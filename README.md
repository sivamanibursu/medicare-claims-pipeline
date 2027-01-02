# Medicare Claims Data Pipeline

An end-to-end data engineering pipeline on CMS DE-SynPUF (synthetic Medicare claims, sample 1): files are ingested to Amazon S3, loaded into Snowflake, modelled and tested with dbt, orchestrated with Apache Airflow, and queried through a Streamlit + Google Gemini text-to-SQL assistant.

## Architecture

```mermaid
flowchart LR
    CMS[CMS zip files] -->|Python + Polars| S3[(Amazon S3<br>Parquet)]
    IAM[AWS IAM<br>access control] -.-> S3
    S3 -->|COPY INTO| B
    subgraph SF[Snowflake]
        B[(Bronze)] -->|dbt| SI[(Silver)]
        SI -->|dbt| G[(Gold)]
    end
    GH[GitHub<br>dbt code] -->|Git integration| SF
    subgraph DK[Docker]
        AF[Apache Airflow]
        LLM[LLM SQL assistant<br>Streamlit + Gemini]
    end
    AF -.ingest.-> S3
    AF -.load_bronze.-> B
    AF -.dbt_build.-> SF
    U[Question in English] --> LLM
    LLM -->|SQL query| G
```

The `claims_pipeline` DAG has three tasks: `ingest`, `load_bronze` and `dbt_build`. It is scheduled daily and kept paused because the source data is static. Reruns do not duplicate data: files already in S3 are skipped, and `COPY INTO` skips files it has loaded.

## Text-to-SQL Assistant

A Streamlit web app (`assistant/app.py`) grounded in dbt's Gold layer metadata (`claims_dbt/models/marts/_marts_models.yml`):

- Translates plain-English questions into Snowflake SQL via Google Gemini (`gemini-3.5-flash-lite`)
- Enforces `SELECT`/`WITH`-only guardrails, blocks multi-statement or write/DDL queries, and caps output rows (`LIMIT 500`)
- Executes validated queries against `CLAIMS_DB.GOLD` and renders interactive result tables and bar charts

![CMS Medicare Claims SQL Assistant](docs/assistant_demo.png)

![CMS Medicare Claims SQL Assistant — Results and Chart](docs/assistant_results.png)

```powershell
docker build -t medicare-sql-assistant -f assistant/Dockerfile .
docker run --rm -p 8501:8501 --env-file assistant/.env medicare-sql-assistant
```

## Tech Stack

Python, Polars, Amazon S3, IAM, Snowflake, dbt, SQL, Apache Airflow 3.4.1, Docker, Streamlit, Google Gemini, Git

## Data

| Bronze table | Rows |
|---|---|
| beneficiary | 343,644 |
| inpatient | 66,773 |
| outpatient | 790,790 |
| carrier | 4,741,335 |
| rx | 5,552,421 |

## Models

- **Silver (5 + 1 seed):** `stg_beneficiary`, `stg_inpatient`, `stg_outpatient`, `stg_carrier` (one row per claim line), `stg_rx`, plus `icd9_diagnosis_lookup` (44 high-cost ICD-9 diagnosis descriptions and body-system categories). Readable column names and real data types.
- **Gold (6):**
  - `dim_beneficiary`: one row per person per year, with age and chronic conditions
  - `fct_claims`: all medical claims in one table
  - `fct_prescriptions`: filled prescriptions and who paid
  - `agg_patient_yearly_cost`: yearly spending per person
  - `agg_top_diagnoses`: diagnoses ranked by payments per year, enriched with clinical descriptions and body-system categories
  - `agg_spending_by_service`: share of spending by service type

Quality is checked with 41 dbt tests (not null, unique, accepted values, relationships). Every Silver and Gold column is described in the model `.yml` files.

## Data Quality Findings

- 68 inpatient claims had no claim start or end date; admission and discharge dates are used instead.
- 11,253 outpatient claims (about 1.4%) have no dates in the raw file. They stay in `fct_claims` but are left out of yearly summaries.
- 2010 looks incomplete: monthly claims fall from 171,692 in January to 45,605 in December, so 2010 totals are not comparable with 2008-2009.
- 538 claims started in late 2007 and appear as a partial year in two summaries.

## Repository Layout

| Folder | Contents |
|---|---|
| `ingestion/` | CMS download, Parquet conversion and S3 upload |
| `snowflake/` | Setup, load and check scripts |
| `claims_dbt/` | dbt models, seeds and tests |
| `airflow/` | Docker setup and DAGs |
| `assistant/` | Streamlit text-to-SQL app, dbt YAML schema loader, SQL guardrails and Dockerfile |
| `docs/` | Application and demo screenshots |

## Setup

The full step-by-step command log is in [SETUP_GUIDE.md](SETUP_GUIDE.md).