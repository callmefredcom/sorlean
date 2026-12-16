#!/bin/sh
# Usage: ./site.sh [port] [api_url] [db] [site_id] — the public storefront, an optional add-on to the demo.
# It runs as its own process (storefront/server.py) next to the API started by ./demo.sh, signs in as the site
# company's `public` user with a fresh API key (passed through the environment, never printed), and points
# the site's address (web.site.domain) at itself so the admin dashboard can link to it.
PORT=${1:-8091}; API=${2:-http://127.0.0.1:8090}; DB=${3:-sorlean_demo}; SITE=${4:-1}
export PGHOST=${PGHOST:-/tmp} PGUSER=${PGUSER:-postgres}
HERE=$(cd "$(dirname "$0")" && pwd)
PY="$HERE/.venv/bin/python"; [ -x "$PY" ] || PY=python3

curl -fsS "$API/health" >/dev/null 2>&1 || { echo "The API is not answering at $API: start the demo first (./demo.sh $DB 8090)."; exit 1; }
# a fresh key for the public user of the site's company; earlier storefront keys are revoked
KEY=$(psql -qAtX -v ON_ERROR_STOP=1 -d "$DB" <<SQL
delete from core.credential c using core.app_user u, web.site s
 where c.user_id = u.id and c.name = 'storefront head' and u.kind = 'public' and u.company_id = s.company_id and s.id = $SITE;
select core.api_key_create(u.id, 'storefront head')
  from core.app_user u join web.site s on s.company_id = u.company_id and s.id = $SITE and s.active
 where u.kind = 'public' and u.active order by u.id limit 1;
update web.site set domain = 'http://127.0.0.1:$PORT' where id = $SITE;
SQL
) || exit 1
[ -n "$KEY" ] || { echo "Site $SITE has no active public user: load the demo with the web module (./demo.sh)."; exit 1; }
echo "Storefront of site $SITE: http://127.0.0.1:$PORT/  (also linked from the admin dashboard)"
SORLEAN_SITE_KEY="$KEY" SORLEAN_API_URL="$API" SORLEAN_SITE_ID="$SITE" exec "$PY" "$HERE"/storefront/server.py --port "$PORT"
