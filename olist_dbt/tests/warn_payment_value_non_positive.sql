{{ config(severity = 'warn') }}

select
    order_id,
    payment_sequential,
    payment_type,
    payment_value
from {{ ref('stg_order_payments') }}
where payment_value is null
   or payment_value <= 0
