# olist-warehouse

End-to-end analytics warehouse built on the **Olist Brazilian E-Commerce** dataset using **PostgreSQL** and **dbt**, transforming 9 raw CSV files (~1.5M rows including 1M geolocation records) into a tested star schema with documented data-quality trade-offs and indexed query performance.

## Goal

Build a reproducible, production-style ELT pipeline that:
- Ingests all 9 raw Olist CSVs idempotently into PostgreSQL (`raw`) as exact `TEXT` columns with zero silent type coercion.
- Cleans, casts, deduplicates, and tests every table in dbt (`staging` views → `marts` star-schema tables).
- Guarantees accurate revenue and delivery metrics (preventing review and payment fan-out) backed by automated tests, explicit documentation of known source-data flaws, and `EXPLAIN (ANALYZE, BUFFERS)` query tuning.

## Architecture Diagram

```mermaid
flowchart LR
    CSV["9 Olist CSVs (data/*.csv)"] --> PY["load_raw.py (Python + psycopg2 COPY)"]
    PY --> RAW["PostgreSQL schema: raw (9 TEXT tables)"]
    RAW --> STG["dbt staging (9 views: typed, trimmed, deduped)"]
    STG --> MART["dbt marts (star schema: 4 dims + 1 fact table)"]
    MART --> SQL["sql/business_questions.sql & explain_performance.sql"]
    STG --> DOCS["dbt docs & lineage graph"]
    MART --> DOCS
```

> **dbt docs lineage graph**: Run `cd olist_dbt && dbt docs serve` after `./run_pipeline.sh` to inspect the interactive DAG and column-level documentation. *(To embed a static screenshot here, save the lineage view as `docs/lineage.png` and link it below.)*

## Stack

- **Database**: PostgreSQL 18
- **Ingestion**: Python 3.10+, `csv` (UTF-8-SIG), `psycopg2-binary==2.9.13` (`COPY ... FROM STDIN`)
- **Transformation & Testing**: `dbt-core==1.12.8`, `dbt-postgres==1.11.0`, `dbt-labs/dbt_utils` (`1.4.2`)
- **Pipeline Runner**: `run_pipeline.sh` (Git Bash on Windows, Bash on Linux/WSL)

## How to Run

### 1. Prerequisites
- PostgreSQL running locally with an empty database named `olist`.
- The 9 Olist CSV files placed in `data/` (run `mkdir -p data` after cloning; CSVs are gitignored).
- Python 3.10+ and Bash (Git Bash on Windows, or WSL/macOS/Linux).

### 2. Clone & Install Dependencies

```bash
git clone <repo-url> olist-warehouse
cd olist-warehouse

python -m venv .venv
# Windows Git Bash:
source .venv/Scripts/activate
# macOS / Linux / WSL:
# source .venv/bin/activate

pip install -r requirements.txt
```

### 3. Configure dbt Profile & Credentials

Create `~/.dbt/profiles.yml` (outside the repo — never commit credentials):

```yaml
olist_dbt:
  target: dev
  outputs:
    dev:
      type: postgres
      host: "{{ env_var('DB_HOST', 'localhost') }}"
      user: "{{ env_var('DB_USER', 'postgres') }}"
      password: "{{ env_var('DB_PASSWORD') }}"
      port: "{{ env_var('DB_PORT', '5432') | as_number }}"
      dbname: "{{ env_var('DB_NAME', 'olist') }}"
      schema: public
      threads: 4
```

Set `DB_PASSWORD` in your environment (or put it in a gitignored `.env` file loaded automatically by `run_pipeline.sh`):

```bash
export DB_PASSWORD="<your-postgres-password>"
# Optional overrides:
# export DB_HOST=localhost DB_PORT=5432 DB_NAME=olist DB_USER=postgres
```

### 4. Run the Full Pipeline

```bash
./run_pipeline.sh
```

This runs:
1. `load_raw.py` — idempotently replaces all 9 `raw` tables as `TEXT`, verifies CSV vs. DB row counts, and spot-checks multiline accented reviews.
2. `dbt deps` — installs `dbt-labs/dbt_utils`.
3. `dbt build` — builds all 9 staging views + 5 mart tables and executes all 69 data tests.
4. `dbt docs generate` — builds static catalog and lineage metadata.

To browse interactive docs and lineage:

```bash
cd olist_dbt
dbt docs serve
```

## Project Structure

```text
olist-warehouse/
├── data/                  # The 9 raw CSVs (gitignored)
├── docs/                  # Diagrams & screenshots
├── load_raw.py            # Idempotent CSV -> PostgreSQL raw loader
├── olist_dbt/
│   ├── dbt_project.yml
│   ├── packages.yml
│   ├── macros/            # generate_schema_name.sql
│   ├── models/staging/    # 9 views + sources.yml + schema.yml
│   ├── models/marts/      # 4 dims + fact_order_items + schema.yml
│   └── tests/             # 2 error + 3 warn custom singular tests
├── sql/
│   ├── business_questions.sql
│   └── explain_performance.sql
├── requirements.txt
├── run_pipeline.sh
└── README.md
```

## Data Model

### Staging Layer (`staging`, materialized as `VIEW`s)

Every staging model casts types, uses `snake_case` names, trims whitespace, and converts empty strings to `NULL` via `nullif(btrim(col), '')`. All `*_zip_code_prefix` columns stay `TEXT` to preserve leading zeros.

| Staging Model | Raw Rows | Staging Rows | Notes |
| :--- | ---: | ---: | :--- |
| `stg_orders` | 99,441 | 99,441 | 1:1 on `order_id`; 5 timestamp columns cast to `timestamp`. |
| `stg_order_items` | 112,650 | 112,650 | 1:1 on `(order_id, order_item_id)`; `price` & `freight_value` cast to `numeric(10, 2)`. |
| `stg_order_payments` | 103,886 | 103,886 | 1:1 on `(order_id, payment_sequential)`; `payment_value` cast to `numeric(10, 2)`. |
| `stg_customers` | 99,441 | 99,441 | Keeps both `customer_id` (per order) and `customer_unique_id` (96,096 distinct people). |
| `stg_products` | 32,951 | 32,951 | Fixes raw typos `product_name_lenght` → `product_name_length` and `product_description_lenght` → `product_description_length`. |
| `stg_sellers` | 3,095 | 3,095 | 1:1 on `seller_id`; zip prefix kept as `TEXT`. |
| `stg_product_category_translation` | 71 | 71 | 1:1 Portuguese → English mapping (UTF-8 BOM stripped on raw load). |
| `stg_order_reviews` | 99,224 | **98,673** | Deduplicated to 1 latest review per `order_id` (see rule below). |
| `stg_geolocation` | 1,000,163 | **19,015** | Collapsed to 1 row per `geolocation_zip_code_prefix` (see rule below). |

**Order reviews deduplication rule (`stg_order_reviews`)**: In raw data, 547 orders have multiple reviews (551 extra rows) and 814 duplicate `review_id` rows span different orders. To prevent join fan-out, `stg_order_reviews` keeps the **latest review per `order_id`**:

```sql
row_number() over (
    partition by order_id
    order by
        review_answer_timestamp desc nulls last,
        review_creation_date desc nulls last,
        review_id desc
) as rn
```

Only `rn = 1` is kept (`99,224 → 98,673`). There are 0 ties on `review_answer_timestamp` within multi-review orders; `review_creation_date` and `review_id` serve as deterministic tie-breakers.

**Geolocation collapse rule (`stg_geolocation`)**: Collapses multiple GPS samples and variant city spellings per 5-digit zip prefix (`1,000,163 → 19,015`): `avg()` latitude/longitude across all rows for the prefix, plus the most frequent `(city, state)` pair (ties broken alphabetically).

### Marts Layer (`marts`, star schema `TABLE`s)

Surrogate keys are generated with `dbt_utils.generate_surrogate_key`.

| Mart Table | Rows | Grain |
| :--- | ---: | :--- |
| `dim_customers` | 96,096 | One row per real customer (`customer_unique_id`), using their most recent order's location when multiple addresses exist. |
| `dim_products` | 32,951 | One row per product (`product_id`), with English category names falling back to Portuguese and then `'unknown'`. |
| `dim_sellers` | 3,095 | One row per seller (`seller_id`). |
| `dim_date` | 800 | One row per calendar day covering every purchase, delivered, and estimated delivery date (`2016-09-04` to `2018-11-12`). |
| `fact_order_items` | 112,650 | One row per line item within an order (`order_id`, `order_item_id`). |

**Design notes**:
- `dim_customers` resolves 252 `customer_unique_id` values with multiple addresses by taking the latest order's location.
- `dim_products` uses `coalesce(english, portuguese, 'unknown')` for 610 `NULL` categories and 13 untranslated categories (`pc_gamer`: 3, `portateis_cozinha_e_preparadores_de_alimentos`: 10).
- `fact_order_items` joins `stg_order_items` → `stg_orders` → `stg_customers` → `stg_order_reviews` (latest review per order) and joins `dim_date` on **purchase date only** (`purchase_date_key`). `delivery_delay_days > 0` means late; `< 0` means early.
- **Payments are intentionally excluded** from `fact_order_items`: an order can have multiple payment rows, so joining row-by-row would duplicate items and double-count revenue.
- Business queries live in `sql/business_questions.sql` and read exclusively from `marts.*` (revenue by month, top 10 categories by revenue, average delivery days by customer state).

## Tests & Known Data Issues

`dbt build` runs **83 total nodes** (14 models + 69 tests) and completes cleanly with **`PASS=80 WARN=3 ERROR=0 SKIP=0`**.

### Known Data Issues

Verified against `information_schema.columns`: **zero** columns in `marts.*` reference `order_delivered_carrier_date` or `stg_order_payments`.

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

### Custom Data Tests

Rule of thumb: **`error`** if a violation would corrupt mart metrics; **`warn`** if it is a known source-data flaw that does not affect reported mart metrics (and should not skip downstream models during `dbt build`).

| Test | Severity | What It Catches & Why That Severity |
| :--- | :---: | :--- |
| `assert_delivery_not_before_purchase` | `error` | Catches orders recorded as delivered before they were purchased (ignoring undelivered `NULL`s), and is `error` because a negative delivery duration would corrupt `delivery_days` averages in `fact_order_items`. |
| `assert_non_negative_price_and_freight` | `error` | Catches negative or missing item prices or freight charges, and is `error` because invalid amounts would corrupt revenue totals in `fact_order_items`. |
| `warn_carrier_before_purchase` | `warn` | Catches 166 orders handed to the carrier before the recorded purchase timestamp, and is `warn` because it is a known source-data flaw with no impact on `marts.*` (carrier date is unused). |
| `warn_delivered_before_carrier` | `warn` | Catches 23 orders marked delivered before the recorded carrier handoff timestamp, and is `warn` because it is a known source-data flaw with no impact on `marts.*` (carrier date is unused). |
| `warn_payment_value_non_positive` | `warn` | Catches 9 zero-value payment rows (6 `voucher` lines and 3 canceled `not_defined` orders), and is `warn` because payments are excluded from `fact_order_items` so no mart metric is affected. |

**Flipped-condition check**: Inverting both `error` tests matches 100% of their in-scope rows, proving neither checks the wrong column nor mishandles `NULL`s:
- `order_delivered_customer_date is not null and order_delivered_customer_date >= order_purchase_timestamp`: **96,476 / 96,476** non-null delivered orders (`2,965` NULLs ignored out of `99,441` total orders).
- `price is not null and freight_value is not null and price >= 0 and freight_value >= 0`: **112,650 / 112,650** order items.

## Performance Note

Benchmark query (full raw plans saved in `sql/explain_performance.sql`): one active seller's items in November 2017 on `marts.fact_order_items` (`112,650` rows, `33 MB`), returning **117 rows (`0.10%` selectivity)**. Each timing is the median of 3 warm runs after 1 warm-up run.

| Metric | Before (no index) | After (dbt B-tree index) | Change |
| :--- | :--- | :--- | :--- |
| **Plan type** | `Gather` → `Parallel Seq Scan` (2 workers) | `Bitmap Heap Scan` ← `Bitmap Index Scan` | Eliminated full table scan |
| **Execution time** (median) | `24.270 ms` (range `23.568`–`139.172 ms`) | `0.096 ms` (range `0.093`–`0.101 ms`) | **~253× faster** |
| **Rows scanned** | `112,650` (`112,533` removed by filter) | `117` (`0` removed by filter) | **99.9% fewer rows** |
| **Buffers (8 KB pages)** | `4,224` (`shared hit=4015 read=209`) | `104` (`4` index + `100` heap, all `hit`) | **97.5% fewer pages** |
| **Index** | None | `btree (seller_key, order_purchase_timestamp)` (`6,848 kB`) | Managed by dbt |

The composite B-tree index puts the equality predicate (`seller_key`) before the range predicate (`order_purchase_timestamp`), letting PostgreSQL jump directly to the 117 matching entries via a `Bitmap Index Scan` + `Bitmap Heap Scan` instead of scanning all 4,224 pages across parallel workers. It is declared in `olist_dbt/models/marts/fact_order_items.sql`'s `indexes` config rather than created manually, so dbt recreates it automatically every time the table is rebuilt. Even though ~24 ms is already fast on 112k rows (33 MB), cutting buffer reads by 97.5% prevents query latency from scaling linearly as a fact table grows into millions of rows — whereas full-table aggregations still rightly rely on a sequential scan.

## Next Steps

- **Orchestration (Airflow / Prefect)**: Schedule daily ingestion + `dbt build` + `dbt docs generate` with retries, SLA monitoring, and Slack/email alerts on `warn` or `error` tests.
- **Incremental models**: Convert `fact_order_items` (and staging snapshots for mutable `order_status` updates) to dbt incremental models with lookback windows once data volume grows beyond full-refresh budgets.
- **Cloud warehouse & CI/CD**: Port the dbt project to BigQuery, Snowflake, or DuckDB/MotherDuck with minimal SQL changes, add GitHub Actions CI running `dbt build --select state:modified+` on PRs, and publish a lightweight BI dashboard (Metabase / Looker Studio / Power BI) on top of `marts.*`.
