# olist-warehouse

Analytics warehouse built on the Olist Brazilian E-Commerce dataset using PostgreSQL and dbt.

## Project Structure

```text
olist-warehouse/
├── data/              # Raw CSV files (gitignored)
├── load_raw.py        # Idempotent raw loader -> PostgreSQL schema `raw`
├── olist_dbt/         # dbt project (`staging` views, `marts` tables)
│   ├── models/staging/
│   ├── models/marts/
│   ├── macros/
│   └── tests/
├── sql/               # Business questions & EXPLAIN queries
├── docs/              # Diagrams & screenshots
├── run_pipeline.sh
└── README.md
```

## Pipeline Layers

1. **`raw`** (loaded by `load_raw.py`): All 9 CSVs loaded unchanged with every column as `TEXT`. UTF-8 BOM on `product_category_name_translation.csv` is stripped on load via `utf-8-sig`.
2. **`staging`** (`olist_dbt/models/staging/`): Views built by dbt. Every model casts data types, uses `snake_case` names, trims whitespace, and converts empty strings to `NULL` via `nullif(btrim(col), '')`. Zip code prefixes stay `TEXT` to preserve leading zeros.
3. **`marts`** (`olist_dbt/models/marts/`): Dimensional/analytics tables (upcoming phase).

## Running the Pipeline

Set PostgreSQL credentials via environment variables (do not hardcode passwords):

```powershell
$env:DB_HOST = "localhost"      # optional default
$env:DB_PORT = "5432"           # optional default
$env:DB_NAME = "olist"          # optional default
$env:DB_USER = "postgres"       # optional default
$env:DB_PASSWORD = "<password>" # required

.\.venv\Scripts\python.exe load_raw.py
Push-Location olist_dbt
..\.venv\Scripts\dbt.exe deps
..\.venv\Scripts\dbt.exe debug
..\.venv\Scripts\dbt.exe build
Pop-Location
```

## Staging Deduplication & Data Quality Rules

| Staging Model | Raw Rows | Staging Rows | Notes |
| :--- | ---: | ---: | :--- |
| `stg_orders` | 99,441 | 99,441 | 1:1 on `order_id`; 5 timestamp columns cast to `timestamp`. |
| `stg_order_items` | 112,650 | 112,650 | 1:1 on `(order_id, order_item_id)`; `price` & `freight_value` cast to `numeric(10, 2)`. |
| `stg_order_payments` | 103,886 | 103,886 | 1:1 on `(order_id, payment_sequential)`; `payment_value` cast to `numeric(10, 2)`. |
| `stg_customers` | 99,441 | 99,441 | Keeps both `customer_id` (per order) and `customer_unique_id` (96,096 distinct people). |
| `stg_products` | 32,951 | 32,951 | Fixes raw typos `product_name_lenght` → `product_name_length` and `product_description_lenght` → `product_description_length`. |
| `stg_sellers` | 3,095 | 3,095 | 1:1 on `seller_id`; zip prefix kept as `TEXT`. |
| `stg_product_category_translation` | 71 | 71 | 1:1 Portuguese → English mapping. |
| `stg_order_reviews` | 99,224 | **98,673** | Deduplicated to 1 latest review per `order_id` (see rule below). |
| `stg_geolocation` | 1,000,163 | **19,015** | Collapsed to 1 row per `geolocation_zip_code_prefix` (see rule below). |

### Order Reviews Deduplication Rule (`stg_order_reviews`)

In `raw.olist_order_reviews_dataset`:
- **547 orders** have more than one review (**551** extra rows).
- **814 duplicate `review_id` rows** repeat across different orders (`98,410` distinct `review_id` values vs. `99,224` total rows).

To guarantee one review per order without double-counting in downstream joins, `stg_order_reviews` keeps the **latest review per `order_id`** using:

```sql
row_number() over (
    partition by order_id
    order by
        review_answer_timestamp desc nulls last,
        review_creation_date desc nulls last,
        review_id desc
) as rn
```

Only rows with `rn = 1` are retained (`99,224 → 98,673` rows). In the raw dataset there are 0 ties on `review_answer_timestamp` within multi-review orders; `review_creation_date` and `review_id` act as deterministic secondary tie-breakers.

### Geolocation Collapse Rule (`stg_geolocation`)

`raw.olist_geolocation_dataset` contains multiple lat/lng samples (and variant city/state spellings across 8,555 zip prefixes) per 5-digit zip code prefix. `stg_geolocation` collapses it to **one row per `geolocation_zip_code_prefix`** (`1,000,163 → 19,015` rows):
- `geolocation_lat` / `geolocation_lng`: `avg()` across all rows for that zip prefix (outliers outside Brazil are kept un-filtered in staging).
- `geolocation_city` / `geolocation_state`: most frequent `(city, state)` pair per zip prefix, breaking ties alphabetically ascending.

### Known Dataset Quirks
- `pc_gamer` and `portateis_cozinha_e_preparadores_de_alimentos` appear in `stg_products.product_category_name` but have no entry in `stg_product_category_translation`.
- Raw geolocation coordinates include outliers outside Brazil (`lat` `-36.61` to `45.07`, `lng` `-101.47` to `121.11`).

## Marts (Star Schema)

All mart models are materialized as PostgreSQL `TABLE`s in schema `marts`, with surrogate keys generated via `dbt_utils.generate_surrogate_key`.

| Mart Table | Rows | Grain |
| :--- | ---: | :--- |
| `dim_customers` | 96,096 | One row per real customer (`customer_unique_id`), using their most recent order's location when multiple addresses exist. |
| `dim_products` | 32,951 | One row per product (`product_id`), with English category names falling back to Portuguese and then `'unknown'`. |
| `dim_sellers` | 3,095 | One row per seller (`seller_id`). |
| `dim_date` | 800 | One row per calendar day covering every purchase, delivered, and estimated delivery date (`2016-09-04` to `2018-11-12`). |
| `fact_order_items` | 112,650 | One row per line item within an order (`order_id`, `order_item_id`). |

### Mart Design Notes
- **`dim_customers`**: 252 `customer_unique_id` values appear with more than one address across orders; `row_number()` keeps the latest order's zip/city/state so joins stay 1:1.
- **`dim_products`**: `coalesce(english, portuguese, 'unknown')` handles 610 NULL categories (`'unknown'`) and 13 untranslated categories (`pc_gamer`: 3, `portateis_cozinha_e_preparadores_de_alimentos`: 10).
- **`fact_order_items`**: Joins `stg_order_items` → `stg_orders` → `stg_customers` → `stg_order_reviews` (latest review per order) and joins `dim_date` on **purchase date only** (`purchase_date_key`). `delivery_delay_days > 0` indicates late delivery; `< 0` indicates early delivery.
- **Why payments are excluded**: An order can have multiple payment rows, so joining `stg_order_payments` row-by-row to items would fan out rows and double-count revenue. Payments are intentionally omitted from `fact_order_items`.
- **Business queries**: Run `sql/business_questions.sql` (uses `marts.*` tables only).

## Known Data Issues

Real-world quirks found in the Olist dataset and how this warehouse handles them. Verified against `information_schema.columns`: **zero** columns in `marts.*` reference `order_delivered_carrier_date` or `stg_order_payments`.

| Issue | Plain-English Meaning | Count | What We Did | Impact on Marts |
| :--- | :--- | ---: | :--- | :--- |
| Carrier before purchase | Seller handoff to carrier is timestamped earlier than the recorded order purchase time. | 166 orders | Kept rows in `staging`; flagged with `warn_carrier_before_purchase` (`severity: warn`). | **No impact on marts** (`order_delivered_carrier_date` is never referenced in `marts.*`). |
| Delivered before carrier | Customer delivery timestamp is earlier than the carrier handoff timestamp. | 23 orders | Kept rows in `staging`; flagged with `warn_delivered_before_carrier` (`severity: warn`). | **No impact on marts** (`order_delivered_carrier_date` is never referenced in `marts.*`). |
| Non-positive payments | Payment rows with `payment_value = 0.00`: **6 `voucher`** rows (4 `delivered`, 1 `shipped` order `fa65dad1b0e818e3ccc5cb0e39231352`) and **3 `not_defined`** rows (all `canceled`). | 9 rows | Kept rows in `staging`; flagged with `warn_payment_value_non_positive` (`severity: warn`). | **No impact on marts** (`stg_order_payments` is excluded from `fact_order_items`). |
| `delivered` status with `NULL` delivery date | Orders labeled `delivered` that are missing `order_delivered_customer_date`. | 8 orders | Kept rows unchanged in `staging` and `fact_order_items`. | `delivery_days` / `delivery_delay_days` are `NULL`; excluded from averages via `is not null`. |
| Non-`delivered` status with delivery date | Orders not labeled `delivered` (e.g., `canceled`) that still carry a delivery timestamp. | 6 orders | Kept rows unchanged in `staging` and `fact_order_items`. | Excluded from revenue/delivery KPIs by `order_status = 'delivered'` in `sql/business_questions.sql`. |
| `payment_type = 'not_defined'` | Canceled orders with placeholder payment type `'not_defined'` and `0.00` value. | 3 rows | Included `'not_defined'` in `accepted_values` for `stg_order_payments.payment_type`. | **No impact on marts** (payments excluded from `fact_order_items`). |
| Repeated `review_id` across orders | Even after keeping one latest review per order, some `review_id`s appear on multiple orders. | 1,139 rows | Deduplicated and tested PK uniqueness on `order_id` (`98,673` unique), not `review_id`. | Prevented review join fan-out; `fact_order_items` matches `stg_order_items` (`112,650` rows). |
| Missing or untranslated product category | 610 products have `NULL` category; 13 have Portuguese names (`pc_gamer`: 3, `portateis_cozinha_e_preparadores_de_alimentos`: 10) missing from translation CSV. | 623 products | Applied `coalesce(english, portuguese, 'unknown')` in `dim_products`. | Zero `NULL` values in `dim_products.product_category_name_english`. |
| Geolocation coordinate outliers | Some raw GPS points fall outside Brazil (`lat` `-36.61`..`45.07`, `lng` `-101.47`..`121.11`). | outliers | Averaged all points unfiltered per zip prefix in `stg_geolocation`. | Minor skew possible on lat/lng averages for affected zip prefixes; no impact on revenue or delivery metrics. |
| Orders with zero items | Orders present in `stg_orders` with no matching rows in `stg_order_items`. | 775 orders | Excluded naturally from `fact_order_items` (line-item grain). | Expected by design; `fact_order_items` represents sold line items only. |
| Missing geolocation for zip prefix | Customer or seller zip prefixes absent from `stg_geolocation`. | 269 customers / 7 sellers | Used `LEFT JOIN` to `stg_geolocation` in `dim_customers` and `dim_sellers`. | All dimension rows preserved; `lat`/`lng` are `NULL` for those rows. |

## Custom Data Tests

Rule of thumb: **`error`** if a violation would corrupt mart metrics; **`warn`** if it is a known source-data flaw that does not affect reported mart metrics (and should not skip downstream models during `dbt build`).

| Test | Severity | What It Catches & Why That Severity |
| :--- | :---: | :--- |
| `assert_delivery_not_before_purchase` | `error` | Catches orders recorded as delivered before they were purchased (ignoring undelivered `NULL`s), and is `error` because a negative delivery duration would corrupt `delivery_days` averages in `fact_order_items`. |
| `assert_non_negative_price_and_freight` | `error` | Catches negative or missing item prices or freight charges, and is `error` because invalid amounts would corrupt revenue totals in `fact_order_items`. |
| `warn_carrier_before_purchase` | `warn` | Catches 166 orders handed to the carrier before the recorded purchase timestamp, and is `warn` because it is a known source-data flaw with no impact on `marts.*` (carrier date is unused). |
| `warn_delivered_before_carrier` | `warn` | Catches 23 orders marked delivered before the recorded carrier handoff timestamp, and is `warn` because it is a known source-data flaw with no impact on `marts.*` (carrier date is unused). |
| `warn_payment_value_non_positive` | `warn` | Catches 9 zero-value payment rows (6 `voucher` lines and 3 canceled `not_defined` orders), and is `warn` because payments are excluded from `fact_order_items` so no mart metric is affected. |

### Verifying the Error Tests Can Fail (Flipped Conditions)

Inverting both `error` test filters matches 100% of their in-scope rows, confirming neither test checks the wrong column nor mishandles `NULL`s:
- `order_delivered_customer_date is not null and order_delivered_customer_date >= order_purchase_timestamp`: **96,476 / 96,476** non-null delivered orders (`2,965` NULLs properly ignored out of `99,441` total orders).
- `price is not null and freight_value is not null and price >= 0 and freight_value >= 0`: **112,650 / 112,650** order items.

## Performance Note (`EXPLAIN ANALYZE` + dbt-Managed Index)

Benchmark query (saved with full raw plans in `sql/explain_performance.sql`): one active seller's items in November 2017 on `marts.fact_order_items` (`112,650` rows, `33 MB`), returning **117 rows (`0.10%` selectivity)**. Each timing below is the median of 3 warm runs after 1 warm-up run.

| Metric | Before (no index) | After (dbt B-tree index) | Change |
| :--- | :--- | :--- | :--- |
| **Plan type** | `Gather` → `Parallel Seq Scan` (2 workers) | `Bitmap Heap Scan` ← `Bitmap Index Scan` | Eliminated full table scan |
| **Execution time** (median) | `24.270 ms` (range `23.568`–`139.172 ms`) | `0.096 ms` (range `0.093`–`0.101 ms`) | **~253× faster** |
| **Rows scanned** | `112,650` (`112,533` removed by filter) | `117` (`0` removed by filter) | **99.9% fewer rows** |
| **Buffers (8 KB pages)** | `4,224` (`shared hit=4015 read=209`) | `104` (`4` index + `100` heap, all `hit`) | **97.5% fewer pages** |
| **Index** | None | `btree (seller_key, order_purchase_timestamp)` (`6,848 kB`) | Managed by dbt |

The composite B-tree index puts the equality predicate (`seller_key`) before the range predicate (`order_purchase_timestamp`), letting PostgreSQL jump directly to the 117 matching entries via a `Bitmap Index Scan` + `Bitmap Heap Scan` instead of scanning all 4,224 pages across parallel workers. It is declared in `olist_dbt/models/marts/fact_order_items.sql`'s `indexes` config rather than created manually, so dbt recreates it automatically every time the table is rebuilt. Even though ~24 ms is already fast on 112k rows (33 MB), cutting buffer reads by 97.5% prevents query latency from scaling linearly as a fact table grows into millions of rows — whereas full-table aggregations still rightly rely on a sequential scan.
