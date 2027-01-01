with source as (
    select * from {{ source('raw', 'olist_order_items_dataset') }}
)

select
    nullif(btrim(order_id), '') as order_id,
    nullif(btrim(order_item_id), '')::integer as order_item_id,
    nullif(btrim(product_id), '') as product_id,
    nullif(btrim(seller_id), '') as seller_id,
    nullif(btrim(shipping_limit_date), '')::timestamp as shipping_limit_date,
    nullif(btrim(price), '')::numeric(10, 2) as price,
    nullif(btrim(freight_value), '')::numeric(10, 2) as freight_value
from source
