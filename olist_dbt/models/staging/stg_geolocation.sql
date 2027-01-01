with source as (
    select * from {{ source('raw', 'olist_geolocation_dataset') }}
),

cleaned as (
    select
        nullif(btrim(geolocation_zip_code_prefix), '') as geolocation_zip_code_prefix,
        nullif(btrim(geolocation_lat), '')::double precision as geolocation_lat,
        nullif(btrim(geolocation_lng), '')::double precision as geolocation_lng,
        nullif(btrim(geolocation_city), '') as geolocation_city,
        nullif(btrim(geolocation_state), '') as geolocation_state
    from source
),

coords as (
    select
        geolocation_zip_code_prefix,
        avg(geolocation_lat) as geolocation_lat,
        avg(geolocation_lng) as geolocation_lng
    from cleaned
    group by geolocation_zip_code_prefix
),

city_state_ranked as (
    select
        geolocation_zip_code_prefix,
        geolocation_city,
        geolocation_state,
        row_number() over (
            partition by geolocation_zip_code_prefix
            order by
                count(*) desc,
                geolocation_city asc nulls last,
                geolocation_state asc nulls last
        ) as rn
    from cleaned
    group by
        geolocation_zip_code_prefix,
        geolocation_city,
        geolocation_state
)

select
    c.geolocation_zip_code_prefix,
    c.geolocation_lat,
    c.geolocation_lng,
    cs.geolocation_city,
    cs.geolocation_state
from coords c
left join city_state_ranked cs
    on c.geolocation_zip_code_prefix = cs.geolocation_zip_code_prefix
    and cs.rn = 1
