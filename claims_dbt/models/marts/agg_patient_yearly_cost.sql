-- Gold summary: one row per beneficiary per year, with their total medical and drug spending.
-- Starts from dim_beneficiary so people with no claims that year still appear, with 0 spending.
{{ config(materialized='table', schema='gold') }}

with claims as (
    select
        beneficiary_year_key,
        count(*)                                              as claim_count,
        sum(iff(claim_type = 'inpatient',  paid_amount, 0))   as inpatient_paid,
        sum(iff(claim_type = 'outpatient', paid_amount, 0))   as outpatient_paid,
        sum(iff(claim_type = 'carrier',    paid_amount, 0))   as carrier_paid
    from {{ ref('fct_claims') }}
    group by beneficiary_year_key
),

prescriptions as (
    select
        beneficiary_year_key,
        count(*)                   as prescription_count,
        sum(plan_paid_amount)      as drug_plan_paid,
        sum(patient_paid_amount)   as drug_patient_paid
    from {{ ref('fct_prescriptions') }}
    group by beneficiary_year_key
)

select
    b.beneficiary_year_key,
    b.beneficiary_id,
    b.coverage_year,
    b.age_at_year_end,
    b.sex,
    b.chronic_condition_count,
    coalesce(c.claim_count, 0)            as claim_count,
    coalesce(c.inpatient_paid, 0)         as inpatient_paid,
    coalesce(c.outpatient_paid, 0)        as outpatient_paid,
    coalesce(c.carrier_paid, 0)           as carrier_paid,
    coalesce(p.prescription_count, 0)     as prescription_count,
    coalesce(p.drug_plan_paid, 0)         as drug_plan_paid,
    coalesce(p.drug_patient_paid, 0)      as drug_patient_paid,
    -- everything Medicare paid for this person this year: medical claims plus the plan's share of drugs
    coalesce(c.inpatient_paid, 0) + coalesce(c.outpatient_paid, 0)
  + coalesce(c.carrier_paid, 0) + coalesce(p.drug_plan_paid, 0)   as total_paid
from {{ ref('dim_beneficiary') }} b
left join claims c        on c.beneficiary_year_key = b.beneficiary_year_key
left join prescriptions p on p.beneficiary_year_key = b.beneficiary_year_key
