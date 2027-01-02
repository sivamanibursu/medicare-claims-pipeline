FROM python:3.11-slim

WORKDIR /app

COPY assistant/requirements.txt /app/assistant/requirements.txt
RUN pip install --no-cache-dir -r /app/assistant/requirements.txt

COPY assistant /app/assistant
COPY claims_dbt/models/marts/_marts_models.yml /app/claims_dbt/models/marts/_marts_models.yml

EXPOSE 8501

CMD ["streamlit", "run", "assistant/app.py", "--server.address=0.0.0.0", "--server.port=8501"]