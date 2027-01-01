with source as (
    select * from {{ source('raw', 'olist_orders_dataset') }}
)

select
    nullif(btrim(order_id), '') as order_id,
    nullif(btrim(customer_id), '') as customer_id,
    nullif(btrim(order_status), '') as order_status,
    nullif(btrim(order_purchase_timestamp), '')::timestamp as order_purchase_timestamp,
    nullif(btrim(order_approved_at), '')::timestamp as order_approved_at,
    nullif(btrim(order_delivered_carrier_date), '')::timestamp as order_delivered_carrier_date,
    nullif(btrim(order_delivered_customer_date), '')::timestamp as order_delivered_customer_date,
    nullif(btrim(order_estimated_delivery_date), '')::timestamp as order_estimated_delivery_date
from source
