-- Gold: one row per filled prescription, with who paid what.
-- total_drug_cost is the full cost of the fill; the patient pays part and the plan pays the rest.
{{ config(materialized='table', schema='gold') }}

select
    prescription_event_id,
    beneficiary_id,
    -- joins to dim_beneficiary for the person's details in the year of the fill
    beneficiary_id || '-' || year(fill_date)       as beneficiary_year_key,
    fill_date,
    year(fill_date)                                as fill_year,
    drug_ndc_code,
    quantity_dispensed,
    days_supply,
    total_drug_cost,
    patient_paid_amount,
    total_drug_cost - patient_paid_amount          as plan_paid_amount
from {{ ref('stg_rx') }}
