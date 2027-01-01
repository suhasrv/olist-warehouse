{{ config(severity = 'warn') }}

select
    order_id,
    order_purchase_timestamp,
    order_delivered_carrier_date
from {{ ref('stg_orders') }}
where order_delivered_carrier_date is not null
  and order_delivered_carrier_date < order_purchase_timestamp
