-- Gold summary: one row per primary diagnosis code per year, with how many claims and people it covers and what it cost.
-- diagnosis_rank ranks codes by total paid within each year, so "top 10" is just: where diagnosis_rank <= 10.
{{ config(materialized='table', schema='gold') }}

select
    claim_year || '-' || primary_diagnosis_code       as diagnosis_year_key,
    claim_year,
    primary_diagnosis_code,
    count(*)                                          as claim_count,
    count(distinct beneficiary_id)                    as beneficiary_count,
    sum(paid_amount)                                  as total_paid,
    round(avg(paid_amount), 2)                        as avg_paid_per_claim,
    rank() over (partition by claim_year order by sum(paid_amount) desc) as diagnosis_rank
from {{ ref('fct_claims') }}
-- claims with no diagnosis code, or no readable start date, can't be placed on a code and year, so they're left out
where primary_diagnosis_code is not null
  and claim_year is not null
group by claim_year, primary_diagnosis_code
