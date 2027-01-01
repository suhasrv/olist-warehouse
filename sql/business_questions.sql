-- Business questions answered using ONLY marts.* tables.
-- Realized revenue queries filter to order_status = 'delivered'.

-- 1. Revenue by month (purchase date)
select
    d.year_month,
    count(distinct f.order_id) as order_count,
    count(*) as item_count,
    round(sum(f.price), 2) as item_revenue,
    round(sum(f.freight_value), 2) as freight_revenue,
    round(sum(f.price + f.freight_value), 2) as gross_revenue
from marts.fact_order_items f
inner join marts.dim_date d
    on f.purchase_date_key = d.date_key
where f.order_status = 'delivered'
group by d.year_month
order by d.year_month;

-- 2. Top 10 product categories by revenue
select
    p.product_category_name_english as category,
    count(distinct f.order_id) as order_count,
    count(*) as item_count,
    round(sum(f.price), 2) as item_revenue,
    round(sum(f.freight_value), 2) as freight_revenue,
    round(sum(f.price + f.freight_value), 2) as gross_revenue
from marts.fact_order_items f
inner join marts.dim_products p
    on f.product_key = p.product_key
where f.order_status = 'delivered'
group by p.product_category_name_english
order by item_revenue desc
limit 10;

-- 3. Average delivery days by customer state
-- Note: computed at the fact_order_items (item-weighted) grain.
select
    c.customer_state,
    count(*) as item_count,
    count(distinct f.order_id) as order_count,
    round(avg(f.delivery_days), 2) as avg_delivery_days,
    round(avg(f.delivery_delay_days), 2) as avg_delay_days
from marts.fact_order_items f
inner join marts.dim_customers c
    on f.customer_key = c.customer_key
where f.order_status = 'delivered'
  and f.delivery_days is not null
group by c.customer_state
order by avg_delivery_days desc;
