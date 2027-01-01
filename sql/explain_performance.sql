-- Phase 6: Selective query benchmark on marts.fact_order_items (112,650 rows, 33 MB).
-- Returns 117 / 112,650 rows (0.10% selectivity): one active seller in November 2017.

-- Verify dbt-managed index exists after `dbt build --select fact_order_items`:
select indexname, indexdef
from pg_indexes
where schemaname = 'marts'
  and tablename = 'fact_order_items';

-- Refresh planner statistics after building the table and index:
analyze marts.fact_order_items;

-- Benchmark query:
explain (analyze, buffers)
select
    order_id,
    order_item_id,
    price,
    freight_value,
    delivery_days
from marts.fact_order_items
where seller_key = '67667b45733c659f754561e6beade8a7'
  and order_purchase_timestamp >= '2017-11-01'
  and order_purchase_timestamp < '2017-12-01';

/*
==============================================================================
BEFORE (no index on marts.fact_order_items)
Timed runs (after 1 warmup of 25.481 ms): 23.568 ms, 24.270 ms, 139.172 ms
Median: 24.270 ms
==============================================================================
Gather  (cost=1000.00..6057.81 rows=124 width=55) (actual time=0.548..24.247 rows=117.00 loops=1)
  Workers Planned: 2
  Workers Launched: 2
  Buffers: shared hit=4015 read=209
  ->  Parallel Seq Scan on fact_order_items  (cost=0.00..5045.41 rows=52 width=55) (actual time=0.118..4.840 rows=39.00 loops=3)
        Filter: ((order_purchase_timestamp >= '2017-11-01 00:00:00'::timestamp without time zone) AND (order_purchase_timestamp < '2017-12-01 00:00:00'::timestamp without time zone) AND (seller_key = '67667b45733c659f754561e6beade8a7'::text))
        Rows Removed by Filter: 37511
        Buffers: shared hit=4015 read=209
Planning Time: 0.060 ms
Execution Time: 24.270 ms

==============================================================================
AFTER (dbt-managed btree index on (seller_key, order_purchase_timestamp), 6848 kB)
Index name: d6ec152cc17e448d1537dff126af4c35
Timed runs (after 1 warmup of 0.470 ms): 0.101 ms, 0.093 ms, 0.096 ms
Median: 0.096 ms
==============================================================================
Bitmap Heap Scan on fact_order_items  (cost=5.85..397.82 rows=112 width=55) (actual time=0.037..0.083 rows=117.00 loops=1)
  Recheck Cond: ((seller_key = '67667b45733c659f754561e6beade8a7'::text) AND (order_purchase_timestamp >= '2017-11-01 00:00:00'::timestamp without time zone) AND (order_purchase_timestamp < '2017-12-01 00:00:00'::timestamp without time zone))
  Heap Blocks: exact=100
  Buffers: shared hit=104
  ->  Bitmap Index Scan on d6ec152cc17e448d1537dff126af4c35  (cost=0.00..5.82 rows=112 width=0) (actual time=0.022..0.023 rows=117.00 loops=1)
        Index Cond: ((seller_key = '67667b45733c659f754561e6beade8a7'::text) AND (order_purchase_timestamp >= '2017-11-01 00:00:00'::timestamp without time zone) AND (order_purchase_timestamp < '2017-12-01 00:00:00'::timestamp without time zone))
        Index Searches: 1
        Buffers: shared hit=4
Planning Time: 0.073 ms
Execution Time: 0.096 ms
*/
