with all_dates as (
    select order_purchase_timestamp::date as dt from {{ ref('stg_orders') }}
    union all
    select order_delivered_customer_date::date as dt from {{ ref('stg_orders') }}
    union all
    select order_estimated_delivery_date::date as dt from {{ ref('stg_orders') }}
),

bounds as (
    select
        min(dt) as min_date,
        max(dt) as max_date
    from all_dates
    where dt is not null
),

spine as (
    select generate_series(min_date, max_date, interval '1 day')::date as date_day
    from bounds
)

select
    {{ dbt_utils.generate_surrogate_key(['date_day']) }} as date_key,
    date_day,
    extract(year from date_day)::integer as year,
    extract(quarter from date_day)::integer as quarter,
    extract(month from date_day)::integer as month,
    to_char(date_day, 'FMMonth') as month_name,
    to_char(date_day, 'YYYY-MM') as year_month,
    extract(day from date_day)::integer as day_of_month,
    extract(isodow from date_day)::integer as day_of_week,
    to_char(date_day, 'FMDay') as day_name,
    extract(isodow from date_day) in (6, 7) as is_weekend
from spine
order by date_day
