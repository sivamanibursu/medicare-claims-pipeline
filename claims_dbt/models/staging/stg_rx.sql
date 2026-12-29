-- Silver: one row per prescription drug event (a filled prescription), readable names and real types
-- Built as a table, not a view, because it is large (about 5.5M rows)
{{ config(materialized='table') }}

select
    desynpuf_id                                   as beneficiary_id,
    pde_id                                        as prescription_event_id,
    try_to_date(srvc_dt, 'YYYYMMDD')              as fill_date,
    nullif(prod_srvc_id, '')                      as drug_ndc_code,
    try_to_decimal(qty_dspnsd_num, 12, 3)         as quantity_dispensed,
    try_to_number(days_suply_num)                 as days_supply,
    try_to_decimal(ptnt_pay_amt, 12, 2)           as patient_paid_amount,
    try_to_decimal(tot_rx_cst_amt, 12, 2)         as total_drug_cost,
    "_source_file"                                as source_file
from {{ source('bronze', 'rx') }}
