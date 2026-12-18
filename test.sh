#!/bin/sh
# Usage: ./test.sh [dbname] — reloads the schema and runs every smoke test.
DB=${1:-sorlean}; export PGHOST=${PGHOST:-/tmp} PGUSER=${PGUSER:-postgres}
cd "$(dirname "$0")" || exit 1   # tests/10_platform.sql reads packs/be.json
./load.sh "$DB" || exit 1
LOG=$(mktemp); trap 'rm -f "$LOG"' EXIT
for f in "$(dirname "$0")"/tests/[0-9]*.sql; do
  echo "== $f"; psql -q -v ON_ERROR_STOP=1 -d "$DB" -f "$f" 2>&1 | tee -a "$LOG" | grep -vE '^$|^ *\([0-9]+ rows?\)|^[-+]+$|^ *(eq|denied|code|set_config|apply_conventions)? *$|^ *[0-9]+ +\| +[0-9]+ *$|tables secured' || true
done
# a clean pass refreshes the figures the landing page, README and Help Docs quote (on a scratch database: ${DB}_stats)
if grep -q "ERROR:" "$LOG"; then
  echo "== a suite failed: the quoted figures were not refreshed"
else
  PY=.venv/bin/python; [ -x "$PY" ] || PY=python3
  echo "== quoted figures"; "$PY" tools/gen_stats.py "${DB}_stats" "$(grep -c 'NOTICE:  ok' "$LOG")" && dropdb --if-exists "${DB}_stats"
fi
echo "== API end-to-end (needs: pip install 'psycopg[binary]' pyyaml jsonschema): python3 tests/e2e_api.py"
