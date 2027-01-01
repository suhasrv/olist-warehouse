"""Load the 9 Olist CSV files into the PostgreSQL `raw` schema unchanged as TEXT.

Environment variables:
    DB_HOST     (default: localhost)
    DB_PORT     (default: 5432)
    DB_NAME     (default: olist)
    DB_USER     (default: postgres)
    DB_PASSWORD (required)
"""

from __future__ import annotations

import csv
import os
import sys
from pathlib import Path

import psycopg2
from psycopg2 import sql

# Ensure UTF-8 accented review text prints cleanly on Windows consoles.
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")

DATA_DIR = Path(__file__).resolve().parent / "data"
RAW_SCHEMA = "raw"

CSV_FILES = [
    "olist_customers_dataset.csv",
    "olist_geolocation_dataset.csv",
    "olist_order_items_dataset.csv",
    "olist_order_payments_dataset.csv",
    "olist_order_reviews_dataset.csv",
    "olist_orders_dataset.csv",
    "olist_products_dataset.csv",
    "olist_sellers_dataset.csv",
    "product_category_name_translation.csv",
]


def get_connection():
    """Open a PostgreSQL connection using environment variables."""
    password = os.environ.get("DB_PASSWORD")
    if not password:
        raise RuntimeError(
            "Environment variable DB_PASSWORD is not set. "
            "Set DB_PASSWORD in your shell before running load_raw.py."
        )

    return psycopg2.connect(
        host=os.environ.get("DB_HOST", "localhost"),
        port=int(os.environ.get("DB_PORT", "5432")),
        dbname=os.environ.get("DB_NAME", "olist"),
        user=os.environ.get("DB_USER", "postgres"),
        password=password,
    )


def inspect_csv(csv_path: Path) -> tuple[list[str], int]:
    """Return header column names and data row count (handles embedded newlines & BOM)."""
    with csv_path.open("r", encoding="utf-8-sig", newline="") as f:
        reader = csv.reader(f)
        columns = next(reader)
        row_count = sum(1 for _ in reader)
    return columns, row_count


def load_csv(conn, csv_path: Path) -> tuple[str, int, int]:
    """Atomically reload raw.<table> with the exact contents of csv_path as TEXT columns.

    Uses TRUNCATE when the table already exists with identical TEXT columns so
    dependent dbt staging views stay intact; falls back to DROP ... CASCADE +
    CREATE TABLE on first load or if CSV headers changed.
    """
    table_name = csv_path.stem
    columns, csv_count = inspect_csv(csv_path)
    expected_schema = [(col, "text") for col in columns]

    with conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT column_name, data_type
                FROM information_schema.columns
                WHERE table_schema = %s
                  AND table_name = %s
                ORDER BY ordinal_position
                """,
                (RAW_SCHEMA, table_name),
            )
            existing_schema = cur.fetchall()

            if existing_schema == expected_schema:
                cur.execute(
                    sql.SQL("TRUNCATE TABLE {}.{}").format(
                        sql.Identifier(RAW_SCHEMA), sql.Identifier(table_name)
                    )
                )
            else:
                cur.execute(
                    sql.SQL("DROP TABLE IF EXISTS {}.{} CASCADE").format(
                        sql.Identifier(RAW_SCHEMA), sql.Identifier(table_name)
                    )
                )
                col_defs = sql.SQL(", ").join(
                    sql.SQL("{} TEXT").format(sql.Identifier(col)) for col in columns
                )
                cur.execute(
                    sql.SQL("CREATE TABLE {}.{} ({})").format(
                        sql.Identifier(RAW_SCHEMA), sql.Identifier(table_name), col_defs
                    )
                )
            copy_sql = sql.SQL(
                "COPY {}.{} ({}) FROM STDIN WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')"
            ).format(
                sql.Identifier(RAW_SCHEMA),
                sql.Identifier(table_name),
                sql.SQL(", ").join(sql.Identifier(col) for col in columns),
            )
            with csv_path.open("r", encoding="utf-8-sig", newline="") as f:
                cur.copy_expert(copy_sql.as_string(conn), f)

            cur.execute(
                sql.SQL("SELECT COUNT(*) FROM {}.{}").format(
                    sql.Identifier(RAW_SCHEMA), sql.Identifier(table_name)
                )
            )
            db_count = cur.fetchone()[0]

    return table_name, csv_count, db_count


def spot_check_reviews(conn, limit: int = 3) -> None:
    """Print sample review comments containing both line breaks and non-ASCII accents."""
    print("\nSpot-check: raw.olist_order_reviews_dataset (line breaks + accents)")
    print("-" * 72)
    with conn.cursor() as cur:
        cur.execute(
            """
            SELECT review_id, review_comment_message
            FROM raw.olist_order_reviews_dataset
            WHERE review_comment_message LIKE %s
              AND octet_length(review_comment_message) > char_length(review_comment_message)
            LIMIT %s
            """,
            ("%\n%", limit),
        )
        rows = cur.fetchall()

    if not rows:
        print("No matching rows found for spot-check.")
        return

    for review_id, message in rows:
        print(f"review_id={review_id}")
        print(f"  repr   : {message[:140]!r}")
        print(f"  preview: {message[:140]}")


def main() -> int:
    missing = [name for name in CSV_FILES if not (DATA_DIR / name).is_file()]
    if missing:
        print(f"Missing CSV files in {DATA_DIR}: {missing}", file=sys.stderr)
        return 1

    conn = get_connection()
    mismatches = 0
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute(
                    sql.SQL("CREATE SCHEMA IF NOT EXISTS {}").format(
                        sql.Identifier(RAW_SCHEMA)
                    )
                )

        print(f"{'Table':<40} {'CSV Rows':>10} {'DB Rows':>10} {'Status':>8}")
        print("-" * 72)
        for filename in CSV_FILES:
            table_name, csv_count, db_count = load_csv(conn, DATA_DIR / filename)
            ok = csv_count == db_count
            if not ok:
                mismatches += 1
            status = "OK" if ok else "MISMATCH"
            print(f"{table_name:<40} {csv_count:>10,} {db_count:>10,} {status:>8}")

        spot_check_reviews(conn)
    finally:
        conn.close()

    if mismatches:
        print(f"\nERROR: {mismatches} table(s) had row count mismatches.", file=sys.stderr)
        return 1

    print(f"\nDone: {len(CSV_FILES)} tables loaded into '{RAW_SCHEMA}', all counts match.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
