-- Silver: one row per carrier claim LINE (doctor and supplier services), readable names and real types
-- CMS stores up to 13 lines side by side (HCPCS_CD_1..13, LINE_NCH_PMT_AMT_1..13, ...).
-- The loop below stacks them into rows, and empty lines are dropped.
-- Built as a table, not a view, because it is large (about 4.7M claims).
{{ config(materialized='table') }}

{% for n in range(1, 14) %}
select
    desynpuf_id                                                      as beneficiary_id,
    clm_id                                                           as claim_id,
    {{ n }}                                                          as line_number,
    try_to_date(clm_from_dt, 'YYYYMMDD')                             as claim_start_date,
    try_to_date(clm_thru_dt, 'YYYYMMDD')                             as claim_end_date,
    nullif(icd9_dgns_cd_1, '')                                       as claim_diagnosis_code_1,
    nullif(icd9_dgns_cd_2, '')                                       as claim_diagnosis_code_2,
    nullif(icd9_dgns_cd_3, '')                                       as claim_diagnosis_code_3,
    nullif(icd9_dgns_cd_4, '')                                       as claim_diagnosis_code_4,
    nullif(icd9_dgns_cd_5, '')                                       as claim_diagnosis_code_5,
    nullif(icd9_dgns_cd_6, '')                                       as claim_diagnosis_code_6,
    nullif(icd9_dgns_cd_7, '')                                       as claim_diagnosis_code_7,
    nullif(icd9_dgns_cd_8, '')                                       as claim_diagnosis_code_8,
    nullif(prf_physn_npi_{{ n }}, '')                                as performing_physician_npi,
    nullif(tax_num_{{ n }}, '')                                      as provider_tax_number,
    nullif(hcpcs_cd_{{ n }}, '')                                     as hcpcs_code,
    nullif(line_icd9_dgns_cd_{{ n }}, '')                            as line_diagnosis_code,
    nullif(line_prcsg_ind_cd_{{ n }}, '')                            as line_processing_code,
    try_to_decimal(line_nch_pmt_amt_{{ n }}, 12, 2)                  as line_paid_amount,
    try_to_decimal(line_bene_ptb_ddctbl_amt_{{ n }}, 12, 2)          as line_deductible_amount,
    try_to_decimal(line_bene_prmry_pyr_pd_amt_{{ n }}, 12, 2)        as line_primary_payer_paid_amount,
    try_to_decimal(line_coinsrnc_amt_{{ n }}, 12, 2)                 as line_coinsurance_amount,
    try_to_decimal(line_alowd_chrg_amt_{{ n }}, 12, 2)               as line_allowed_amount,
    "_source_file"                                                   as source_file
from {{ source('bronze', 'carrier') }}
where nullif(hcpcs_cd_{{ n }}, '') is not null
{% if not loop.last %}union all{% endif %}
{% endfor %}
