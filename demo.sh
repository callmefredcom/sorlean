#!/bin/sh
# Usage: ./demo.sh [dbname] [port] — (re)creates a database with the demo business (demo/seed.sql), gives each demo
# user an API key and serves the API with the browser client on http://127.0.0.1:<port>/ (landing page) and /app/. Local demos only:
# the keys are written to demo/.keys.json (mode 600) and handed out by GET /demo/users. The setup wizard (/app/setup) provisions
# visitor companies on SORLEAN_PROVISION_DSN, a privileged connection the gateway uses for nothing else (default: the database owner).
DB=${1:-sorlean_demo}; PORT=${2:-8080}; export PGHOST=${PGHOST:-/tmp} PGUSER=${PGUSER:-postgres}
HERE=$(cd "$(dirname "$0")" && pwd)
cd "$HERE" || exit 1
PY="$HERE/.venv/bin/python"; [ -x "$PY" ] || PY=python3

"$HERE"/load.sh "$DB" || exit 1
psql -q -v ON_ERROR_STOP=1 -d "$DB" -f "$HERE"/demo/seed.sql >/dev/null || { echo "FAILED in demo/seed.sql"; exit 1; }
DATABASE_URL="host=$PGHOST dbname=$DB user=$PGUSER" "$PY" "$HERE"/server/bootstrap.py demo-media || exit 1   # product and staff photos (demo/media)
DATABASE_URL="host=$PGHOST dbname=$DB user=$PGUSER" "$PY" "$HERE"/server/bootstrap.py addons || exit 1   # add-ons' migrations and demo data
for f in "$HERE"/addons/*/prepare.sql; do   # private add-ons' own tables, when any are installed
  [ -f "$f" ] && { psql -q -v ON_ERROR_STOP=1 -d "$DB" -f "$f" >/dev/null || { echo "FAILED in $f"; exit 1; }; }
done

umask 077
psql -AtX -v ON_ERROR_STOP=1 -d "$DB" >"$HERE"/demo/.keys.json <<'SQL' || exit 1
select json_agg(json_build_object('login', u.login, 'name', p.name, 'kind', u.kind, 'description', d.description,
         'roles', (select json_agg(r.code order by r.code) from core.user_role ur join core.role r on r.id = ur.role_id where ur.user_id = u.id),
         'key', core.api_key_create(u.id, 'demo')) order by d.ord)
  from (values ('admin',  1, 'Administrator: every company and every domain.'),
               ('maria',  2, 'Sales manager: all leads and orders, price lists, and the shop till.'),
               ('sam',    3, 'Salesperson: only their own leads and orders.'),
               ('sue',    4, 'Salesperson: only their own leads and orders.'),
               ('alex',   5, 'Accountant: the books, plus read access to sales and purchases.'),
               ('hana',   6, 'HR officer: employees, contracts and salaries.'),
               ('will',   7, 'Warehouse operator: transfers and stock.'),
               ('robo',   8, 'AI agent: reads everything, changes nothing.'),
               ('globex', 9, 'Portal customer: their own orders and invoices, no product costs.')) d(login, ord, description)
  join core.app_user u on u.login = d.login join core.party p on p.id = u.party_id;
SQL
DATABASE_URL="host=$PGHOST dbname=$DB user=$PGUSER" "$PY" "$HERE"/server/bootstrap.py showcase-seats "$HERE"/demo/.keys.json || exit 1   # installed examples' seats

if [ ! -f "$HERE"/client/public/assets/app.css ]; then
  "$HERE"/client/build.sh || exit 1
fi
echo "Demo data loaded into $DB. Open http://127.0.0.1:$PORT/ to see what to try."
export SORLEAN_PROVISION_DSN="${SORLEAN_PROVISION_DSN:-host=$PGHOST dbname=$DB user=$PGUSER}"
export SORLEAN_ALIVE="${SORLEAN_ALIVE:-1}"   # It Is Alive: a living company next to Northwind (SORLEAN_ALIVE=0 to leave it out)
# scheduled jobs, and webhook and e-mail delivery (the webhook inspector posts back to this local server, hence private addresses)
export SORLEAN_JOBS_DSN="${SORLEAN_JOBS_DSN:-$SORLEAN_PROVISION_DSN}" SORLEAN_WEBHOOK_ALLOW_PRIVATE="${SORLEAN_WEBHOOK_ALLOW_PRIVATE:-1}"
exec "$PY" "$HERE"/server/sorlean_api.py --port "$PORT" --dsn "${SORLEAN_DSN:-host=$PGHOST dbname=$DB user=erp_gateway}" --demo "$HERE"/demo/.keys.json
