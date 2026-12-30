-- Gold: one row per beneficiary per year, with readable labels, age and a count of chronic conditions.
-- Every other Gold table joins to this one.
{{ config(materialized='table', schema='gold') }}

select
    beneficiary_id || '-' || coverage_year              as beneficiary_year_key,
    beneficiary_id,
    coverage_year,
    birth_date,
    death_date,
    datediff(year, birth_date, date_from_parts(coverage_year, 12, 31)) as age_at_year_end,
    case sex_code when '1' then 'Male' when '2' then 'Female' else 'Unknown' end as sex,
    case race_code
        when '1' then 'White'
        when '2' then 'Black'
        when '3' then 'Other'
        when '5' then 'Hispanic'
        else 'Unknown'
    end                                                  as race,
    state_code,
    county_code,
    esrd_flag = 'Y'                                      as has_esrd,
    part_a_coverage_months,
    part_b_coverage_months,
    part_d_coverage_months,
    has_alzheimers,
    has_heart_failure,
    has_kidney_disease,
    has_cancer,
    has_copd,
    has_depression,
    has_diabetes,
    has_ischemic_heart_disease,
    has_osteoporosis,
    has_arthritis,
    has_stroke,
    -- how many of the 11 chronic conditions this person has that year
    iff(has_alzheimers, 1, 0) + iff(has_heart_failure, 1, 0) + iff(has_kidney_disease, 1, 0)
  + iff(has_cancer, 1, 0) + iff(has_copd, 1, 0) + iff(has_depression, 1, 0)
  + iff(has_diabetes, 1, 0) + iff(has_ischemic_heart_disease, 1, 0) + iff(has_osteoporosis, 1, 0)
  + iff(has_arthritis, 1, 0) + iff(has_stroke, 1, 0)   as chronic_condition_count
from {{ ref('stg_beneficiary') }}
