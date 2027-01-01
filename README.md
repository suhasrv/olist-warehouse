<div align="center">

<img src="docs/hero-banner.svg" alt="olist-warehouse hero banner" width="100%" />

<br />

<img src="docs/kpi-strip.svg" alt="KPI summary: 1,550,922 raw rows ingested, 112,650 fact line items, 80 pass 3 warn 0 error dbt build, 253x faster indexed query" width="100%" />

<p>
  <a href="#architecture--lineage"><strong>Architecture</strong></a> &nbsp;&middot;&nbsp;
  <a href="#quickstart"><strong>Quickstart</strong></a> &nbsp;&middot;&nbsp;
  <a href="#data-model"><strong>Data Model</strong></a> &nbsp;&middot;&nbsp;
  <a href="#analytics-showcase"><strong>Analytics</strong></a> &nbsp;&middot;&nbsp;
  <a href="#tests--known-data-issues"><strong>Quality &amp; Tests</strong></a> &nbsp;&middot;&nbsp;
  <a href="#performance-note"><strong>Performance</strong></a> &nbsp;&middot;&nbsp;
  <a href="#roadmap"><strong>Roadmap</strong></a>
</p>

</div>

---

## Goal

Transform the 9 raw **Olist Brazilian E-Commerce** CSV files (`1,550,922` rows) into a reproducible, production-style **PostgreSQL + dbt** analytics warehouse with verified ingestion, explicit deduplication, automated quality checks, and indexed query performance.

| Pillar | What It Guarantees |
| :--- | :--- |
| **Faithful Ingestion** | `load_raw.py` loads all 9 CSVs idempotently as `TEXT` via `COPY` (atomic `TRUNCATE` reload keeps `staging` views intact on re-runs), strips the UTF-8 BOM on category translations, verifies row counts, and preserves multiline accented reviews. |
| **Tested Star Schema** | 9 typed &amp; deduplicated `staging` views feed 4 dimensions + `fact_order_items` (`112,650` rows, zero fan-out) backed by **69 dbt tests** (`PASS=80 WARN=3 ERROR=0`). |
| **Measured Performance** | dbt-managed composite B-tree index on `fact_order_items` cuts selective query latency from **24.270 ms to 0.096 ms** (~253x faster) and buffer reads by **97.5%**. |

---

## Architecture & Lineage

<img src="docs/architecture.svg" alt="ELT architecture: 9 Olist CSVs to load_raw.py to raw to staging to marts to sql and dbt docs" width="100%" />

### dbt Docs Lineage Graph

<img src="docs/lineage.png" alt="Interactive dbt docs lineage graph showing 9 raw sources, 9 staging views, 4 dimensions, fact_order_items, and 5 custom tests" width="100%" />

<sub>Notice <code>stg_order_payments</code> terminates at <code>warn_payment_value_non_positive</code> and never joins into <code>fact_order_items</code>, preventing multi-payment revenue fan-out. Run <code>cd olist_dbt &amp;&amp; dbt docs serve</code> after <code>./run_pipeline.sh</code> to explore the interactive DAG.</sub>

<details>
<summary><strong>View Mermaid source diagram</strong></summary>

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

</details>

---

## Stack & Repository Layout

<table>
<tr>
<td width="48%" valign="top">

**Technology Stack**

| Layer | Choice |
| :--- | :--- |
| **Database** | PostgreSQL 18 |
| **Ingestion** | Python 3.10+, `csv` (`utf-8-sig`), `psycopg2-binary==2.9.13` |
| **Transform** | `dbt-core==1.12.8`, `dbt-postgres==1.11.0` |
| **Packages** | `dbt-labs/dbt_utils` (`1.4.2`) |
| **Runner** | `run_pipeline.sh` (Git Bash / WSL / Bash) |

</td>
<td width="52%" valign="top">

**Project Structure**

```text
olist-warehouse/
├── data/                  # 9 raw CSVs (gitignored)
├── docs/                  # SVG visuals & lineage.png
├── load_raw.py            # Idempotent CSV -> raw loader
├── olist_dbt/
│   ├── dbt_project.yml
│   ├── packages.yml
│   ├── macros/            # generate_schema_name.sql
│   ├── models/staging/    # 9 views + sources + tests
│   ├── models/marts/      # 4 dims + fact + descriptions
│   └── tests/             # 2 error + 3 warn custom tests
├── sql/
│   ├── business_questions.sql
│   └── explain_performance.sql
├── requirements.txt
├── run_pipeline.sh
└── README.md
```

</td>
</tr>
</table>

---

## Quickstart

**Prerequisites**: PostgreSQL running locally with an empty database named `olist`, Python 3.10+, Bash (Git Bash on Windows or WSL/macOS/Linux), and the 9 Olist CSVs placed in `data/`.

### 1. Clone & Install

```bash
git clone <repo-url> olist-warehouse
cd olist-warehouse
mkdir -p data   # place the 9 Olist CSV files here (gitignored)

python -m venv .venv
source .venv/Scripts/activate   # macOS/Linux/WSL: source .venv/bin/activate
pip install -r requirements.txt
```

### 2. Configure Credentials

Set `DB_PASSWORD` in your environment (or inside a gitignored `.env` file loaded automatically by `run_pipeline.sh`):

```bash
export DB_PASSWORD="<your-postgres-password>"
# Optional overrides: DB_HOST=localhost DB_PORT=5432 DB_NAME=olist DB_USER=postgres
```

<sub><strong>WSL note:</strong> When running Windows <code>.venv/Scripts/*.exe</code> from WSL, <code>run_pipeline.sh</code> automatically forwards <code>DB_PASSWORD</code> (and any set <code>DB_*</code> vars) via <code>WSLENV</code>. For an already-open WSL shell, run <code>read -rsp "DB_PASSWORD: " DB_PASSWORD &amp;&amp; echo &amp;&amp; export DB_PASSWORD</code> and <code>export WSLENV="DB_PASSWORD${WSLENV:+:$WSLENV}"</code>.</sub>

<details>
<summary><strong>Create <code>~/.dbt/profiles.yml</code> (outside the repository)</strong></summary>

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

</details>

### 3. Run the Entire Pipeline

```bash
./run_pipeline.sh
```

Executes four stages in sequence: **`load_raw.py`** (atomic `TRUNCATE` + `COPY` `TEXT` reload preserving `staging` views; falls back to `DROP ... CASCADE` + `CREATE TABLE` only if CSV headers change) &rarr; **`dbt deps`** &rarr; **`dbt build`** (14 models + 69 tests) &rarr; **`dbt docs generate`**.

To launch interactive docs locally:

```bash
cd olist_dbt && dbt docs serve
```

<details>
<summary><strong>Verified back-to-back WSL run summary (<code>./run_pipeline.sh</code> &times; 2, sanitized)</strong></summary>

Both consecutive runs completed with zero errors and identical row/test counts (Run 2 timings shown):

- **`[1/4] load_raw.py`**: **9 / 9 tables `OK`** (`1,550,922` rows, including `1,000,163` geolocation, `112,650` order items, `99,441` orders; multiline accented review comments verified intact).
- **`[2/4] dbt deps`**: `dbt-labs/dbt_utils 1.4.2` — up to date.
- **`[3/4] dbt build`**: **`PASS=80 WARN=3 ERROR=0 SKIP=0 NO-OP=0 REUSED=0 TOTAL=83`** in **`18.69s`** (`9` staging views + `5` mart tables + `69` tests).
  - `assert_delivery_not_before_purchase`: `PASS` (`0.44s`)
  - `assert_non_negative_price_and_freight`: `PASS` (`0.42s`)
  - `warn_carrier_before_purchase`: `WARN 166` (`0.39s`)
  - `warn_delivered_before_carrier`: `WARN 23` (`0.59s`)
  - `warn_payment_value_non_positive`: `WARN 9` (`0.15s`)
- **`[4/4] dbt docs generate`**: `catalog.json` written cleanly.

> **Harmless `dbt-state` log note**: With `dbt-state v2.71.1` installed and PostgreSQL's `track_commit_timestamp` disabled, `dbt build` logs `could not get commit timestamp data ... Continuing without state` before executing tests normally. It does not affect any model or test result.

</details>

---

## Data Model

### Staging Layer (`staging`, materialized as `VIEW`s)

Every staging model casts types, enforces `snake_case`, trims whitespace, and converts empty strings to `NULL` via `nullif(btrim(col), '')`. All `*_zip_code_prefix` columns remain `TEXT` to preserve leading zeros (`23,995` customer, `1,027` seller, and `4,354` distinct geolocation prefixes start with `'0'`).

| Staging Model | Raw Rows | Staging Rows | Delta | Transformation Notes |
| :--- | ---: | ---: | ---: | :--- |
| `stg_orders` | 99,441 | 99,441 | 0 | 1:1 on `order_id`; 5 timestamp columns cast to `timestamp`. |
| `stg_order_items` | 112,650 | 112,650 | 0 | 1:1 on `(order_id, order_item_id)`; `price` &amp; `freight_value` cast to `numeric(10, 2)`. |
| `stg_order_payments` | 103,886 | 103,886 | 0 | 1:1 on `(order_id, payment_sequential)`; `payment_value` cast to `numeric(10, 2)`. |
| `stg_customers` | 99,441 | 99,441 | 0 | Keeps both `customer_id` (per order) and `customer_unique_id` (`96,096` distinct people). |
| `stg_products` | 32,951 | 32,951 | 0 | Fixes raw typos `product_name_lenght` &rarr; `product_name_length`, `product_description_lenght` &rarr; `product_description_length`. |
| `stg_sellers` | 3,095 | 3,095 | 0 | 1:1 on `seller_id`; zip prefix kept as `TEXT`. |
| `stg_product_category_translation` | 71 | 71 | 0 | 1:1 Portuguese &rarr; English mapping (UTF-8 BOM stripped on raw load). |
| `stg_order_reviews` | 99,224 | **98,673** | **-551** | Deduplicated to latest review per `order_id` (`547` multi-review orders). |
| `stg_geolocation` | 1,000,163 | **19,015** | **-981,148** | Collapsed to 1 row per `geolocation_zip_code_prefix` (`avg` lat/lng + modal city/state). |

<details>
<summary><strong>Deduplication rules: <code>stg_order_reviews</code> &amp; <code>stg_geolocation</code></strong></summary>

**Order reviews (`stg_order_reviews`)**: In raw data, **547 orders** have multiple reviews (`551` extra rows) and **814 duplicate `review_id` rows** span different orders. To prevent join fan-out, only `rn = 1` per `order_id` is retained (`99,224` &rarr; `98,673`). There are **0 ties** on `review_answer_timestamp` within multi-review orders; `review_creation_date` and `review_id` act as deterministic tie-breakers.

```sql
row_number() over (
    partition by order_id
    order by
        review_answer_timestamp desc nulls last,
        review_creation_date desc nulls last,
        review_id desc
) as rn
```

**Geolocation (`stg_geolocation`)**: Collapses multiple GPS samples and variant city spellings (`8,555` zips have &gt;1 spelling) to 1 row per 5-digit zip prefix (`1,000,163` &rarr; `19,015`): `avg()` latitude/longitude across all rows for the prefix, plus the most frequent `(city, state)` pair with alphabetical tie-breaking.

</details>

### Marts Layer (`marts`, star schema `TABLE`s)

Surrogate keys are generated with `dbt_utils.generate_surrogate_key`.

| Mart Table | Rows | Grain |
| :--- | ---: | :--- |
| `dim_customers` | 96,096 | One row per real customer (`customer_unique_id`), using their most recent order's location when multiple addresses exist. |
| `dim_products` | 32,951 | One row per product (`product_id`), with English category names falling back to Portuguese and then `'unknown'`. |
| `dim_sellers` | 3,095 | One row per seller (`seller_id`). |
| `dim_date` | 800 | One row per calendar day covering every purchase, delivered, and estimated delivery date (`2016-09-04` to `2018-11-12`). |
| `fact_order_items` | 112,650 | One row per line item within an order (`order_id`, `order_item_id`). |

**Key modeling choices**:
- **`dim_customers`** resolves `252` `customer_unique_id` values with multiple addresses by selecting the latest order's location.
- **`dim_products`** applies `coalesce(english, portuguese, 'unknown')` for `610` `NULL` categories and `13` untranslated rows (`pc_gamer`: 3, `portateis_cozinha_e_preparadores_de_alimentos`: 10).
- **`fact_order_items`** joins `stg_order_items` &rarr; `stg_orders` &rarr; `stg_customers` &rarr; `stg_order_reviews` (latest review per order) and joins `dim_date` on **purchase date only** (`purchase_date_key`). `delivery_delay_days > 0` means late; `< 0` means early.
- **Why payments are excluded**: An order can have multiple payment rows, so joining `stg_order_payments` row-by-row to items would fan out rows and double-count revenue.

---

## Analytics Showcase

All three business questions live in [`sql/business_questions.sql`](sql/business_questions.sql) and query **only `marts.*` tables** (`order_status = 'delivered'`).

<img src="docs/revenue-categories.svg" alt="Monthly delivered revenue peaking at R$988k in November 2017 and top 10 product categories led by health_beauty at R$1.23M" width="100%" />

<details>
<summary><strong>Accessible data tables: Top 10 categories &amp; delivery speed by state</strong></summary>

**Top 10 Categories (Delivered Item Revenue)**

| Rank | Category | Orders | Items | Item Revenue (BRL) | Gross Revenue (BRL) |
| ---: | :--- | ---: | ---: | ---: | ---: |
| 1 | `health_beauty` | 8,647 | 9,465 | 1,233,131.72 | 1,412,089.53 |
| 2 | `watches_gifts` | 5,495 | 5,859 | 1,166,176.98 | 1,264,333.12 |
| 3 | `bed_bath_table` | 9,272 | 10,953 | 1,023,434.76 | 1,225,209.26 |
| 4 | `sports_leisure` | 7,530 | 8,431 | 954,852.55 | 1,118,256.91 |
| 5 | `computers_accessories` | 6,530 | 7,644 | 888,724.61 | 1,032,723.77 |
| 6 | `furniture_decor` | 6,307 | 8,160 | 711,927.69 | 880,329.92 |
| 7 | `housewares` | 5,743 | 6,795 | 615,628.69 | 758,392.25 |
| 8 | `cool_stuff` | 3,559 | 3,718 | 610,204.10 | 691,680.89 |
| 9 | `auto` | 3,810 | 4,140 | 578,966.65 | 669,454.75 |
| 10 | `toys` | 3,804 | 4,030 | 471,286.48 | 547,061.06 |

**Average Delivery Days by Customer State (Fastest vs. Slowest of 27 States)**

| Group | State | Orders | Avg Delivery Days | Avg Delay vs. Estimate |
| :--- | :---: | ---: | ---: | ---: |
| Fastest | `SP` | 40,499 | 8.73 | -10.51 |
| Fastest | `PR` | 4,921 | 11.95 | -12.79 |
| Fastest | `MG` | 11,351 | 11.98 | -12.64 |
| Slowest | `AM` | 145 | 26.39 | -19.23 |
| Slowest | `AP` | 67 | 28.21 | -17.77 |
| Slowest | `RR` | 41 | 28.23 | -17.62 |

<sub>All 27 states average ahead of Olist's conservative delivery estimates (negative <code>avg_delay_days</code>). Computed at the item-weighted grain of <code>fact_order_items</code>.</sub>

</details>

---

## Tests & Known Data Issues

`dbt build` runs **83 total nodes** (14 models + 69 tests) and completes cleanly with **`PASS=80 WARN=3 ERROR=0 SKIP=0`**.

### Custom Data Tests

Rule of thumb: **`ERROR`** if a violation would corrupt mart metrics; **`WARN`** if it is a known source-data flaw with no impact on `marts.*` (so `dbt build` never skips downstream models).

| Test | Severity | What It Catches &amp; Why That Severity |
| :--- | :---: | :--- |
| `assert_delivery_not_before_purchase` | `ERROR` | Catches orders recorded as delivered before they were purchased (ignoring undelivered `NULL`s), and is `error` because a negative delivery duration would corrupt `delivery_days` averages in `fact_order_items`. |
| `assert_non_negative_price_and_freight` | `ERROR` | Catches negative or missing item prices or freight charges, and is `error` because invalid amounts would corrupt revenue totals in `fact_order_items`. |
| `warn_carrier_before_purchase` | `WARN` | Catches 166 orders handed to the carrier before the recorded purchase timestamp, and is `warn` because it is a known source-data flaw with no impact on `marts.*` (carrier date is unused). |
| `warn_delivered_before_carrier` | `WARN` | Catches 23 orders marked delivered before the recorded carrier handoff timestamp, and is `warn` because it is a known source-data flaw with no impact on `marts.*` (carrier date is unused). |
| `warn_payment_value_non_positive` | `WARN` | Catches 9 zero-value payment rows (6 `voucher` lines and 3 canceled `not_defined` orders), and is `warn` because payments are excluded from `fact_order_items` so no mart metric is affected. |

<details>
<summary><strong>Flipped-condition verification proof (both <code>ERROR</code> tests can fail)</strong></summary>

Inverting both `ERROR` test filters matches 100% of their in-scope rows, confirming neither checks the wrong column nor mishandles `NULL`s:
- `order_delivered_customer_date is not null and order_delivered_customer_date >= order_purchase_timestamp`: **96,476 / 96,476** non-null delivered orders (`2,965` NULLs properly ignored out of `99,441` total orders).
- `price is not null and freight_value is not null and price >= 0 and freight_value >= 0`: **112,650 / 112,650** order items.

</details>

### Known Data Issues

Verified against `information_schema.columns`: **zero** columns in `marts.*` reference `order_delivered_carrier_date` or `stg_order_payments`.

| Issue | Plain-English Meaning | Count | What We Did | Impact on Marts |
| :--- | :--- | ---: | :--- | :--- |
| Carrier before purchase | Seller handoff to carrier is timestamped earlier than the recorded order purchase time. | 166 orders | Kept rows in `staging`; flagged with `warn_carrier_before_purchase` (`WARN`). | **No impact on marts** (carrier date unused). |
| Delivered before carrier | Customer delivery timestamp is earlier than the carrier handoff timestamp. | 23 orders | Kept rows in `staging`; flagged with `warn_delivered_before_carrier` (`WARN`). | **No impact on marts** (carrier date unused). |
| Non-positive payments | Payment rows with `payment_value = 0.00`: **6 `voucher`** rows (4 `delivered`, 1 `shipped` order `fa65dad1b0e818e3ccc5cb0e39231352`) and **3 `not_defined`** rows (all `canceled`). | 9 rows | Kept rows in `staging`; flagged with `warn_payment_value_non_positive` (`WARN`). | **No impact on marts** (payments excluded). |
| `delivered` with `NULL` delivery date | Orders labeled `delivered` missing `order_delivered_customer_date`. | 8 orders | Kept rows unchanged in `staging` and `fact_order_items`. | `delivery_days` is `NULL`; excluded from averages via `is not null`. |
| Non-`delivered` with delivery date | Orders not labeled `delivered` (e.g., `canceled`) carrying a delivery timestamp. | 6 orders | Kept rows unchanged in `staging` and `fact_order_items`. | Excluded from KPIs by `order_status = 'delivered'`. |
| `payment_type = 'not_defined'` | Canceled orders with placeholder payment type `'not_defined'` and `0.00` value. | 3 rows | Included `'not_defined'` in `accepted_values` for `stg_order_payments`. | **No impact on marts** (payments excluded). |
| Repeated `review_id` across orders | After keeping 1 latest review per order, some `review_id`s still repeat across orders. | 1,139 rows | Tested PK uniqueness on `order_id` (`98,673` unique), not `review_id`. | Zero fan-out; `fact_order_items` = `112,650`. |
| Missing/untranslated category | `610` `NULL` categories; `13` Portuguese (`pc_gamer`: 3, `portateis_cozinha_e_preparadores_de_alimentos`: 10) missing from translation CSV. | 623 products | Applied `coalesce(english, portuguese, 'unknown')` in `dim_products`. | Zero `NULL` English categories. |
| Geolocation coordinate outliers | Raw GPS points outside Brazil (`lat` `-36.61`..`45.07`, `lng` `-101.47`..`121.11`). | outliers | Averaged unfiltered per zip prefix in `stg_geolocation`. | Minor lat/lng skew possible; no impact on KPIs. |
| Orders with zero items | Orders in `stg_orders` with no matching rows in `stg_order_items`. | 775 orders | Excluded naturally from `fact_order_items`. | Expected by design (line-item grain). |
| Missing geolocation zip prefix | Customer/seller zip prefixes absent from `stg_geolocation`. | 269 / 7 | Used `LEFT JOIN` in `dim_customers` and `dim_sellers`. | All dimension rows kept (`lat`/`lng` are `NULL`). |

---

## Performance Note

Full raw `EXPLAIN (ANALYZE, BUFFERS)` plans are saved in [`sql/explain_performance.sql`](sql/explain_performance.sql). Benchmark filter: one active seller's items in November 2017 on `marts.fact_order_items` (`112,650` rows, `33 MB`), returning **117 rows (`0.10%` selectivity)**.

<img src="docs/performance-comparison.svg" alt="EXPLAIN ANALYZE before vs after chart: 24.270ms to 0.096ms, 4224 to 104 buffer pages, 112650 to 117 rows scanned" width="100%" />

| Metric | Before (no index) | After (dbt B-tree index) | Change |
| :--- | :--- | :--- | :--- |
| **Plan type** | `Gather` &rarr; `Parallel Seq Scan` (2 workers) | `Bitmap Heap Scan` &larr; `Bitmap Index Scan` | Eliminated full table scan |
| **Execution time** (median of 3 warm runs) | `24.270 ms` (range `23.568`–`139.172 ms`) | `0.096 ms` (range `0.093`–`0.101 ms`) | **~253x faster** |
| **Rows scanned** | `112,650` (`112,533` discarded) | `117` (`0` discarded) | **99.9% fewer rows** |
| **Buffers (8 KB pages)** | `4,224` (`hit=4015 read=209`) | `104` (`4` index + `100` heap, all `hit`) | **97.5% fewer pages** |
| **Index** | None | `btree (seller_key, order_purchase_timestamp)` (`6,848 kB`) | Managed by dbt |

The composite B-tree index puts the equality predicate (`seller_key`) before the range predicate (`order_purchase_timestamp`), letting PostgreSQL jump directly to the 117 matching entries via a `Bitmap Index Scan` + `Bitmap Heap Scan` instead of scanning all 4,224 pages across parallel workers. It is declared in `olist_dbt/models/marts/fact_order_items.sql`'s `indexes` config rather than created manually, so dbt recreates it automatically every time the table is rebuilt. Even though ~24 ms is already fast on 112k rows (33 MB), cutting buffer reads by 97.5% prevents query latency from scaling linearly as a fact table grows into millions of rows — whereas full-table aggregations still rightly rely on a sequential scan.

---

## Roadmap

<table>
<tr>
<td width="33%" valign="top">

**01 &middot; Orchestration**

Schedule daily ingestion, `dbt build`, and `dbt docs generate` with **Airflow** or **Prefect**, adding retries, SLA monitoring, and Slack/email alerts on `WARN` or `ERROR` tests.

</td>
<td width="33%" valign="top">

**02 &middot; Incremental Models**

Convert `fact_order_items` and mutable order-status history to **dbt incremental models &amp; snapshots** with lookback windows as data volume grows past full-refresh budgets.

</td>
<td width="33%" valign="top">

**03 &middot; Cloud &amp; CI/CD**

Port to **BigQuery / Snowflake / MotherDuck**, add GitHub Actions CI running `dbt build --select state:modified+` on PRs, and connect **Metabase / Power BI** to `marts.*`.

</td>
</tr>
</table>
