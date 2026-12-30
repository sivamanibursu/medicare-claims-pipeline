-- Gold summary: one row per year per type of service, showing where Medicare's money goes.
-- Service types: inpatient (hospital stays), outpatient (hospital visits), carrier (doctors and suppliers), prescription drugs.
-- For drugs, paid is the plan's share, to match the medical claims, which are what Medicare paid.
{{ config(materialized='table', schema='gold') }}

with medical as (
    select
        claim_year                       as service_year,
        claim_type                       as service_type,
        count(*)                         as record_count,
        count(distinct beneficiary_id)   as beneficiary_count,
        sum(paid_amount)                 as total_paid
    from {{ ref('fct_claims') }}
    where claim_year is not null
    group by claim_year, claim_type
),

drugs as (
    select
        fill_year                        as service_year,
        'prescription drugs'             as service_type,
        count(*)                         as record_count,
        count(distinct beneficiary_id)   as beneficiary_count,
        sum(plan_paid_amount)            as total_paid
    from {{ ref('fct_prescriptions') }}
    where fill_year is not null
    group by fill_year
),

all_services as (
    select * from medical
    union all
    select * from drugs
)

select
    service_year || '-' || service_type                         as service_year_key,
    service_year,
    service_type,
    record_count,
    beneficiary_count,
    total_paid,
    round(total_paid / nullif(record_count, 0), 2)              as avg_paid_per_record,
    -- this service's share of everything paid that year
    round(100 * total_paid / sum(total_paid) over (partition by service_year), 1) as pct_of_year_total
from all_services
