{{ config(materialized='table', schema='gold') }}

with ranked_diagnoses as (
    select
        concat(claim_year, '-', primary_diagnosis_code) as diagnosis_year_key,
        claim_year,
        primary_diagnosis_code,
        count(*) as claim_count,
        count(distinct beneficiary_id) as beneficiary_count,
        sum(paid_amount) as total_paid,
        round(avg(paid_amount), 2) as avg_paid_per_claim,
        row_number() over (
            partition by claim_year
            order by sum(paid_amount) desc
        ) as diagnosis_rank
    from {{ ref('fct_claims') }}
    where claim_year is not null
      and primary_diagnosis_code is not null
    group by claim_year, primary_diagnosis_code
)

select
    r.diagnosis_year_key,
    r.claim_year,
    r.primary_diagnosis_code,
    coalesce(d.diagnosis_description, concat('Unmapped ICD-9 (', r.primary_diagnosis_code, ')')) as diagnosis_description,
    coalesce(d.diagnosis_category, 'Other / Unmapped') as diagnosis_category,
    r.claim_count,
    r.beneficiary_count,
    r.total_paid,
    r.avg_paid_per_claim,
    r.diagnosis_rank
from ranked_diagnoses r
left join {{ ref('icd9_diagnosis_lookup') }} d
    on trim(r.primary_diagnosis_code) = d.icd9_code
