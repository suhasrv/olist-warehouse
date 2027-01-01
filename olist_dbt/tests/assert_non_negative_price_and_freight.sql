select
    order_id,
    order_item_id,
    price,
    freight_value
from {{ ref('stg_order_items') }}
where price is null
   or freight_value is null
   or price < 0
   or freight_value < 0
