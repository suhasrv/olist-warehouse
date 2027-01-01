with source as (
    select * from {{ source('raw', 'olist_customers_dataset') }}
)

select
    nullif(btrim(customer_id), '') as customer_id,
    nullif(btrim(customer_unique_id), '') as customer_unique_id,
    nullif(btrim(customer_zip_code_prefix), '') as customer_zip_code_prefix,
    nullif(btrim(customer_city), '') as customer_city,
    nullif(btrim(customer_state), '') as customer_state
from source
