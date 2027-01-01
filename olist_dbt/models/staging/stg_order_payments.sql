with source as (
    select * from {{ source('raw', 'olist_order_payments_dataset') }}
)

select
    nullif(btrim(order_id), '') as order_id,
    nullif(btrim(payment_sequential), '')::integer as payment_sequential,
    nullif(btrim(payment_type), '') as payment_type,
    nullif(btrim(payment_installments), '')::integer as payment_installments,
    nullif(btrim(payment_value), '')::numeric(10, 2) as payment_value
from source
