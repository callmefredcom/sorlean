#!/bin/sh
# Usage: ./load.sh [dbname]  — (re)creates the database and loads the schema. Stops at the first error.
DB=${1:-leanerp}; export PGHOST=${PGHOST:-/tmp} PGUSER=${PGUSER:-postgres}
dropdb --if-exists "$DB" 2>/dev/null
# profile roles (core.request_role) are cluster-wide: drop those left holding no privilege in any database
psql -qAtX -d postgres -c "select format('drop role %I;', rolname) from pg_roles r where rolname like 'erp\_api\_%' and not exists (select 1 from pg_shdepend d where d.refobjid = r.oid)" | psql -qX -d postgres >/dev/null 2>&1
createdb "$DB" || exit 1
for f in "$(dirname "$0")"/sql/[0-9]*.sql; do
  psql -q -v ON_ERROR_STOP=1 -d "$DB" -f "$f" >/tmp/leanerp_load.$$ 2>&1 || { cat /tmp/leanerp_load.$$; rm -f /tmp/leanerp_load.$$; echo "FAILED in $f"; exit 1; }
  grep -E "tables secured" /tmp/leanerp_load.$$; rm -f /tmp/leanerp_load.$$
done
