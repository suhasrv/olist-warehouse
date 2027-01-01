with source as (
    select * from {{ source('raw', 'olist_products_dataset') }}
)

select
    nullif(btrim(product_id), '') as product_id,
    nullif(btrim(product_category_name), '') as product_category_name,
    nullif(btrim(product_name_lenght), '')::integer as product_name_length,
    nullif(btrim(product_description_lenght), '')::integer as product_description_length,
    nullif(btrim(product_photos_qty), '')::integer as product_photos_qty,
    nullif(btrim(product_weight_g), '')::numeric as product_weight_g,
    nullif(btrim(product_length_cm), '')::numeric as product_length_cm,
    nullif(btrim(product_height_cm), '')::numeric as product_height_cm,
    nullif(btrim(product_width_cm), '')::numeric as product_width_cm
from source
