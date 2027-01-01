{{
    config(
        indexes=[
            {
                'columns': ['seller_key', 'order_purchase_timestamp'],
                'type': 'btree'
            }
        ]
    )
}}

-- Sign convention:
--   delivery_delay_days > 0 means delivered AFTER estimated date (late).
--   delivery_delay_days < 0 means delivered BEFORE estimated date (early).
-- Payments are intentionally excluded to avoid multi-payment row fan-out.

select
    {{ dbt_utils.generate_surrogate_key(['i.order_id', 'i.order_item_id']) }} as order_item_key,
    i.order_id,
    i.order_item_id,
    dc.customer_key,
    dp.product_key,
    ds.seller_key,
    dd.date_key as purchase_date_key,
    o.order_status,
    o.order_purchase_timestamp,
    o.order_delivered_customer_date,
    o.order_estimated_delivery_date,
    i.price,
    i.freight_value,
    round(
        (extract(epoch from (o.order_delivered_customer_date - o.order_purchase_timestamp)) / 86400.0)::numeric,
        2
    ) as delivery_days,
    round(
        (extract(epoch from (o.order_delivered_customer_date - o.order_estimated_delivery_date)) / 86400.0)::numeric,
        2
    ) as delivery_delay_days,
    r.review_score
from {{ ref('stg_order_items') }} i
inner join {{ ref('stg_orders') }} o
    on i.order_id = o.order_id
inner join {{ ref('stg_customers') }} c
    on o.customer_id = c.customer_id
left join {{ ref('stg_order_reviews') }} r
    on i.order_id = r.order_id
left join {{ ref('dim_customers') }} dc
    on c.customer_unique_id = dc.customer_unique_id
left join {{ ref('dim_products') }} dp
    on i.product_id = dp.product_id
left join {{ ref('dim_sellers') }} ds
    on i.seller_id = ds.seller_id
left join {{ ref('dim_date') }} dd
    on o.order_purchase_timestamp::date = dd.date_day
