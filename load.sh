#!/bin/sh
# Usage: ./load.sh [dbname]  — (re)creates the database and loads the schema. Stops at the first error.
DB=${1:-sorlean}; export PGHOST=${PGHOST:-/tmp} PGUSER=${PGUSER:-postgres}
# preflight: a reachable server, a role allowed to create roles, and the five contrib extensions, each named when missing
if ! psql -qAtX -d postgres -c "select 1" >/dev/null 2>/tmp/sorlean_pre.$$; then
  echo "Cannot connect to PostgreSQL at PGHOST=$PGHOST as PGUSER=$PGUSER:"; sed 's/^/  /' /tmp/sorlean_pre.$$; rm -f /tmp/sorlean_pre.$$
  echo "Set PGHOST to the socket directory or host name and PGUSER to a superuser or a role with CREATEROLE, e.g. PGUSER=\$(whoami) ./load.sh $DB"
  exit 1
fi
rm -f /tmp/sorlean_pre.$$
MISSING=$(psql -qAtX -d postgres -v ON_ERROR_STOP=1 <<'SQL'
select string_agg(what, ', ') from (
  select 'a role with CREATEROLE (' || current_user || ' has neither CREATEROLE nor SUPERUSER)' as what
    from pg_roles where rolname = current_user and not rolcreaterole and not rolsuper
  union all
  select 'the ' || e || ' extension (install the postgresql-contrib package)'
    from unnest(array['citext', 'pg_trgm', 'btree_gist', 'pgcrypto', 'unaccent']) e
   where not exists (select 1 from pg_available_extensions a where a.name = e)
  union all
  select 'PostgreSQL 15 or later (this server is ' || current_setting('server_version') || ')'
   where current_setting('server_version_num')::int < 150000) m
SQL
) || exit 1
[ -z "$MISSING" ] || { echo "PostgreSQL at $PGHOST is missing what the schema needs: $MISSING"; exit 1; }
dropdb --if-exists "$DB" 2>/dev/null
# profile roles (core.request_role) are cluster-wide: drop those left holding no privilege in any database
psql -qAtX -d postgres -c "select format('drop role %I;', rolname) from pg_roles r where rolname like 'erp\_api\_%' and not exists (select 1 from pg_shdepend d where d.refobjid = r.oid)" | psql -qX -d postgres >/dev/null 2>&1
createdb "$DB" || exit 1
for f in "$(dirname "$0")"/sql/[0-9]*.sql; do
  psql -q -v ON_ERROR_STOP=1 -d "$DB" -f "$f" >/tmp/sorlean_load.$$ 2>&1 || { cat /tmp/sorlean_load.$$; rm -f /tmp/sorlean_load.$$; echo "FAILED in $f"; exit 1; }
  grep -E "tables secured" /tmp/sorlean_load.$$; rm -f /tmp/sorlean_load.$$
done
