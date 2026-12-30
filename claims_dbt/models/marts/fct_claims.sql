-- Gold: one row per medical claim, whatever kind it is (inpatient, outpatient or carrier).
-- Inpatient and outpatient are already one row per claim segment; carrier lines are added up to one row per claim.
{{ config(materialized='table', schema='gold') }}

with inpatient as (
    select
        'inpatient'          as claim_type,
        claim_id,
        claim_segment,
        beneficiary_id,
        -- a few inpatient claims have no start or end date; the admission and discharge dates stand in for them
        coalesce(claim_start_date, admission_date)  as claim_start_date,
        coalesce(claim_end_date, discharge_date)    as claim_end_date,
        diagnosis_code_1     as primary_diagnosis_code,
        claim_paid_amount    as paid_amount
    from {{ ref('stg_inpatient') }}
),

outpatient as (
    select
        'outpatient'         as claim_type,
        claim_id,
        claim_segment,
        beneficiary_id,
        claim_start_date,
        claim_end_date,
        diagnosis_code_1     as primary_diagnosis_code,
        claim_paid_amount    as paid_amount
    from {{ ref('stg_outpatient') }}
),

-- carrier is one row per line in Silver, so sum the lines back up to the claim
carrier as (
    select
        'carrier'                       as claim_type,
        claim_id,
        1                               as claim_segment,
        beneficiary_id,
        min(claim_start_date)           as claim_start_date,
        max(claim_end_date)             as claim_end_date,
        any_value(claim_diagnosis_code_1) as primary_diagnosis_code,
        sum(line_paid_amount)           as paid_amount
    from {{ ref('stg_carrier') }}
    group by claim_id, beneficiary_id
),

all_claims as (
    select * from inpatient
    union all
    select * from outpatient
    union all
    select * from carrier
)

select
    claim_type || '-' || claim_id || '-' || claim_segment   as claim_key,
    claim_type,
    claim_id,
    claim_segment,
    beneficiary_id,
    -- joins to dim_beneficiary for the person's details in the year the claim started
    beneficiary_id || '-' || year(claim_start_date)          as beneficiary_year_key,
    claim_start_date,
    claim_end_date,
    year(claim_start_date)                                    as claim_year,
    primary_diagnosis_code,
    paid_amount
from all_claims
