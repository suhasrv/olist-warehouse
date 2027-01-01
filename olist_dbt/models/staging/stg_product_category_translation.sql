with source as (
    select * from {{ source('raw', 'product_category_name_translation') }}
)

select
    nullif(btrim(product_category_name), '') as product_category_name,
    nullif(btrim(product_category_name_english), '') as product_category_name_english
from source
