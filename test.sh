#!/bin/sh
# Usage: ./test.sh [dbname] [suites] — runs every suite, exiting non-zero when any of them fails: the SQL suites on a
# reloaded schema, then the unit tests of the transports, the API end to end, the upgrade from the previous release,
# contention and failure, the integration examples, the living company and the web client in a browser. The second
# argument names the suites to run, comma-separated, out of sql, units, e2e, upgrade, concurrency, integration, alive
# and browser (default: all); "sql" alone is the quick loop, and CI runs four such subsets at once. Each Python suite
# takes a scratch database of its own, named after the first argument. Needs the venv (requirements.txt) plus, for the
# browser: pip install playwright && python -m playwright install chromium
DB=${1:-sorlean}; SCOPE=${2:-all}; export PGHOST=${PGHOST:-/tmp} PGUSER=${PGUSER:-postgres}
want() { case ",$SCOPE," in *,all,*|*,"$1",*) return 0;; esac; return 1; }
cd "$(dirname "$0")" || exit 1   # tests/10_platform.sql reads packs/be.json
PY=.venv/bin/python; [ -x "$PY" ] || PY=python3
FAILED=""
LOG=$(mktemp); trap 'rm -f "$LOG" "$LOG.run"' EXIT
# the other suites: each one's last line on success, all of its output on failure
run() { name=$1; shift; echo "== $name"; if "$@" >"$LOG.run" 2>&1; then tail -n 1 "$LOG.run"; else cat "$LOG.run"; FAILED="$FAILED |$name"; fi; }
if want sql; then
./load.sh "$DB" || exit 1
# what a fresh load gives, before the suites add to it: an upgrade must arrive at exactly this (server/bootstrap.py migrate)
DATABASE_URL="host=$PGHOST dbname=$DB user=$PGUSER" "$PY" server/bootstrap.py manifest migrations/schema.json || exit 1
git diff --quiet -- migrations/schema.json 2>/dev/null || echo "== migrations/schema.json changed: add a migration (migrations/NNNN_<what>.sql) and run tests/upgrade.py"
# the security model the schema grants, one line per object (migrations/privileges.json): what a change widened is printed for review
"$PY" tools/privilege_check.py "$DB" --allow-widening || exit 1
for f in tests/[0-9]*.sql; do
  echo "== $f"; psql -q -v ON_ERROR_STOP=1 -d "$DB" -f "$f" 2>&1 | tee -a "$LOG" | grep -vE '^$|^ *\([0-9]+ rows?\)|^[-+]+$|^ *(eq|denied|code|set_config|apply_conventions)? *$|^ *[0-9]+ +\| +[0-9]+ *$|tables secured' || true
done
# the docs are part of the product: links, anchors, quoted endpoints, the base prompt (tools/check_docs.py)
echo "== docs"; if "$PY" tools/check_docs.py "$DB" >"$LOG.run" 2>&1; then tail -n 1 "$LOG.run"; else cat "$LOG.run"; FAILED="$FAILED docs"; fi
# a clean pass refreshes the figures the landing page, README and Help Docs quote, and openapi/ (on a scratch database: ${DB}_stats)
if grep -q "ERROR:" "$LOG"; then
  FAILED="$FAILED sql"; echo "== a SQL suite failed: the quoted figures were not refreshed"
else
  echo "== quoted figures"
  if "$PY" tools/gen_stats.py "${DB}_stats" "$(grep -c 'NOTICE:  ok' "$LOG")"; then
    dropdb --if-exists "${DB}_stats"
    # the figures the repository quotes must be the measured ones: CI fails on this diff (.github/workflows/test.yml)
    git diff --quiet -- README.md client/public/landing.html client/public/docs client/public/hub client/public/js/stats.js client/public/capabilities.json openapi 2>/dev/null \
      || echo "== quoted figures or the contract changed: commit them with the change that moved them (python3 tools/contract_check.py first)"
  else FAILED="$FAILED stats"; fi
fi
fi
if want units; then for u in assistant bank_feeds bootstrap client_ip insights mailer mcp storage storefront vies webhook; do run "unit $u" "$PY" "tests/${u}_unit.py"; done; fi
want e2e && run "API end to end" "$PY" tests/e2e_api.py "${DB}_e2e"
want upgrade && run "upgrade from the previous release" "$PY" tests/upgrade.py
want concurrency && run "contention and failure" "$PY" tests/concurrency.py "${DB}_conc"
want integration && run "integration examples" "$PY" tests/integration.py "${DB}_integ"
want alive && run "living company" "$PY" tests/alive.py "${DB}_alive"
want browser && run "web client in a browser" "$PY" tests/browser.py "${DB}_browser"
[ -z "$FAILED" ] || { echo "== FAILED:$FAILED"; exit 1; }
if [ "$SCOPE" = all ]; then echo "== every suite passed"; else echo "== $SCOPE passed (./test.sh $DB runs every suite)"; fi
