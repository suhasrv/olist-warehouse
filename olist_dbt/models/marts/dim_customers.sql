with ranked_customers as (
    select
        c.customer_unique_id,
        c.customer_zip_code_prefix,
        c.customer_city,
        c.customer_state,
        row_number() over (
            partition by c.customer_unique_id
            order by
                o.order_purchase_timestamp desc nulls last,
                c.customer_id desc
        ) as rn
    from {{ ref('stg_customers') }} c
    left join {{ ref('stg_orders') }} o
        on c.customer_id = o.customer_id
),

deduped as (
    select
        customer_unique_id,
        customer_zip_code_prefix,
        customer_city,
        customer_state
    from ranked_customers
    where rn = 1
)

select
    {{ dbt_utils.generate_surrogate_key(['d.customer_unique_id']) }} as customer_key,
    d.customer_unique_id,
    d.customer_zip_code_prefix,
    d.customer_city,
    d.customer_state,
    g.geolocation_lat as customer_lat,
    g.geolocation_lng as customer_lng
from deduped d
left join {{ ref('stg_geolocation') }} g
    on d.customer_zip_code_prefix = g.geolocation_zip_code_prefix
