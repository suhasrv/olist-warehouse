with source as (
    select * from {{ source('raw', 'olist_order_reviews_dataset') }}
),

typed as (
    select
        nullif(btrim(review_id), '') as review_id,
        nullif(btrim(order_id), '') as order_id,
        nullif(btrim(review_score), '')::integer as review_score,
        nullif(btrim(review_comment_title), '') as review_comment_title,
        nullif(btrim(review_comment_message), '') as review_comment_message,
        nullif(btrim(review_creation_date), '')::timestamp as review_creation_date,
        nullif(btrim(review_answer_timestamp), '')::timestamp as review_answer_timestamp
    from source
),

deduped as (
    select
        *,
        row_number() over (
            partition by order_id
            order by
                review_answer_timestamp desc nulls last,
                review_creation_date desc nulls last,
                review_id desc
        ) as rn
    from typed
)

select
    review_id,
    order_id,
    review_score,
    review_comment_title,
    review_comment_message,
    review_creation_date,
    review_answer_timestamp
from deduped
where rn = 1
