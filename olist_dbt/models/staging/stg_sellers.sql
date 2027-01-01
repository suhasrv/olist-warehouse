with source as (
    select * from {{ source('raw', 'olist_sellers_dataset') }}
)

select
    nullif(btrim(seller_id), '') as seller_id,
    nullif(btrim(seller_zip_code_prefix), '') as seller_zip_code_prefix,
    nullif(btrim(seller_city), '') as seller_city,
    nullif(btrim(seller_state), '') as seller_state
from source
