#!/bin/sh
# Usage: ./test.sh [dbname] — reloads the schema and runs every smoke test.
DB=${1:-leanerp}; export PGHOST=${PGHOST:-/tmp} PGUSER=${PGUSER:-postgres}
cd "$(dirname "$0")" || exit 1   # tests/10_platform.sql reads packs/be.json
./load.sh "$DB" || exit 1
for f in "$(dirname "$0")"/tests/[0-9]*.sql; do
  echo "== $f"; psql -q -v ON_ERROR_STOP=1 -d "$DB" -f "$f" 2>&1 | grep -vE '^$|^ *\([0-9]+ rows?\)|^[-+]+$|^ *(eq|denied|code|set_config|apply_conventions)? *$|^ *[0-9]+ +\| +[0-9]+ *$|tables secured' || true
done
echo "== API end-to-end (needs: pip install 'psycopg[binary]' pyyaml jsonschema): python3 tests/e2e_api.py"
