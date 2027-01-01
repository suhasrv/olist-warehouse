#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Load local .env if present (gitignored)
if [[ -f ".env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source ".env"
  set +a
fi

if [[ -z "${DB_PASSWORD:-}" ]]; then
  echo "ERROR: DB_PASSWORD is not set. Export DB_PASSWORD (or add it to .env) and re-run." >&2
  exit 1
fi

# Forward DB env vars across WSL <-> Windows .exe boundary when running under WSL
if [[ -n "${WSL_DISTRO_NAME:-}" || -n "${WSL_INTEROP:-}" ]]; then
  for var in DB_PASSWORD DB_HOST DB_PORT DB_NAME DB_USER; do
    if [[ -n "${!var:-}" && ":${WSLENV:-}:" != *":${var}:"* && ":${WSLENV:-}:" != *":${var}/"* ]]; then
      export WSLENV="${WSLENV:+${WSLENV}:}${var}"
    fi
  done
fi

# Resolve Python and dbt (Windows Git Bash .venv/Scripts, POSIX .venv/bin, or PATH)
if [[ -x ".venv/Scripts/python.exe" ]]; then
  PYTHON_BIN="$SCRIPT_DIR/.venv/Scripts/python.exe"
elif [[ -x ".venv/bin/python" ]]; then
  PYTHON_BIN="$SCRIPT_DIR/.venv/bin/python"
elif command -v python3 >/dev/null 2>&1; then
  PYTHON_BIN="$(command -v python3)"
else
  PYTHON_BIN="$(command -v python)"
fi

if [[ -x ".venv/Scripts/dbt.exe" ]]; then
  DBT_BIN="$SCRIPT_DIR/.venv/Scripts/dbt.exe"
elif [[ -x ".venv/bin/dbt" ]]; then
  DBT_BIN="$SCRIPT_DIR/.venv/bin/dbt"
else
  DBT_BIN="$(command -v dbt)"
fi

echo "==> [1/4] Loading raw CSVs into PostgreSQL schema 'raw'..."
"$PYTHON_BIN" load_raw.py

echo "==> [2/4] Installing dbt packages (dbt deps)..."
(cd olist_dbt && "$DBT_BIN" deps)

echo "==> [3/4] Running dbt build (models + tests)..."
(cd olist_dbt && "$DBT_BIN" build)

echo "==> [4/4] Generating dbt docs..."
(cd olist_dbt && "$DBT_BIN" docs generate)

echo "==> Pipeline complete. Run 'cd olist_dbt && dbt docs serve' to view docs and lineage."
