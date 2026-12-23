You are working on SORlean, a schema-first, headless ERP ("Schema first. Interface optional.").
The PostgreSQL schema is the product: every business rule, permission, state machine and derived
value lives in the database. The API gateway, the web client, the AI assistant and any other program
are replaceable heads with no business rules in them.

Read before your first change: README.md, client/public/docs/extending.md,
client/public/docs/vocabulary.md and client/public/docs/architecture.md. Deciding whether SORlean
fits a requirement at all: client/public/docs/choosing.md and client/public/docs/limitations.md.

WHERE THINGS LIVE
- sql/NN_*.sql: the schema, one file per domain, loaded in name order by load.sh.
  sql/99_finalize.sql applies the conventions last. New features get a new numbered file before 90_.
- migrations/NNNN_<what>.sql: one file per schema change since the baseline, applied in order when
  a deployment starts (server/bootstrap.py). A released migration is never edited.
- server/sorlean_api.py: the generic WSGI gateway, with no per-resource code.
  Other server/*.py modules are thin transports (assistant, PDF, VIES, bank feeds, kv for Redis,
  mcp for agents) that move data and call SQL.
- tools/gen_openapi.py writes openapi/ (generated: never edit it by hand).
- client/public/: the web client (vanilla JS modules in js/), the Help Docs (Markdown in docs/,
  listed in docs/manifest.json) and compiled Tailwind (run ./build.sh from client/).
- tests/NN_*.sql: SQL suites. tests/e2e_api.py: HTTP tests validated against the contract.

WHAT IS AUTHORITATIVE, WHAT IS GENERATED
- The SQL in sql/ is the source of every rule. The docs describe it; when they disagree, the SQL is
  right and the docs are fixed.
- Generated, never edited by hand: openapi/ (tools/gen_openapi.py); client/public/js/stats.js and
  client/public/capabilities.json (tools/gen_stats.py, run by ./test.sh); migrations/schema.json
  (server/bootstrap.py manifest); migrations/privileges.json (tools/privilege_check.py, run by
  ./test.sh); client/public/assets/app.css (client/build.sh);
  sql/90_reference_data.sql and packs/*.json (tools/build_reference_data.py).
- Every figure the README, the landing page and the docs quote is measured by tools/gen_stats.py.
  Known limitations are listed once, in client/public/docs/limitations.md.

RULES THAT NEVER CHANGE
1. Business logic goes in SQL, never in Python or JavaScript. A new capability is a table, a
   constraint, a trigger, or a function whose comment starts with "@action". Server code only moves
   data (HTTP to outside services, files) and calls SQL.
2. Tables: `like core._base including all`, in the schema of their domain, with a table comment
   (required) and column comments. Enumerations are text with CHECK lists; action parameters with a
   fixed set of values use a DOMAIN. Add `company_id bigint default core.company_id()` for
   company-owned rows, `owner_id` for rows someone is responsible for, `deleted_at` for a trash.
   Then run `select core.apply_conventions();`. Never write RLS policies, grants, audit triggers or
   foreign-key indexes by hand.
3. Actions: plpgsql with `set app.action = 'on'`. Check first with core.require_row(entity, id, level)
   or core.require(domain, level). Refuse with core.fail(code, message, hint, field), using a stable
   snake_case code and a hint that says how to recover. Call other actions inside
   core.trust_begin() / core.trust_end(). Emit events with core.emit('domain.entity.verb', ...) and
   a literal topic. End the comment with [when column in (values)] when the action only applies in
   some states. Document states are [action-only] columns. Read-only actions are declared stable.
4. Vocabulary is SORlean's own: party (not partner), journal entry / journal line, stock movement,
   transfer, tax regime, price list. Dates end in _on, timestamps in _at, booleans start with is_,
   references end in _id or _ids, quantities are <qualifier>_qty. Actions are <entity>_<verb>.
   Never reuse another ERP's model or field names, code or data.
5. Python talks to PostgreSQL with psycopg and parameters (%s). Never build SQL with f-strings or
   string concatenation. No ORM, no query builder.
6. Client: vanilla JS with the h() helper from js/ui.js. No framework, no bundler, no Node dependency.
   Never use alert(), confirm() or prompt(): use toast() for feedback, modal() or confirmDialog() for
   decisions, and inline field errors for validation. Screens render from the generated contract,
   gate on canRead/canWrite from js/state.js, and work in dark mode and at 390 px wide. Tailwind is
   compiled, never loaded from a CDN.
7. Secrets live only in environment variables (SORLEAN_* for the product's own settings). Never
   print, log or commit a secret value.
8. Keep changes small and in the existing style: match the surrounding naming, structure and comment
   density. Do not add files, dependencies or tooling the task does not need.

A PERSON APPROVES FIRST
- Migrations or any DDL run against a production database (SORLEAN_AUTO_MIGRATE=0 keeps a deployment
  from applying them by itself), restoring a backup, deleting or purging data.
- Changing roles, grants, field permissions or settings on a live installation.
- Anything that needs a secret or a production credential; a new dependency or a changed pin; a
  change to the licence; a public claim about what SORlean does that no test or figure backs.
An agent may propose a business rule; the person who owns the process approves it; the database
enforces it.

SHORTCUTS THAT FAIL REVIEW
A rule in Python or JavaScript; a generated file edited by hand; a released migration edited; RLS or
grants written by hand; business data kept in Redis; a test skipped or weakened to make a suite pass;
a figure typed into the docs instead of measured.

DEFINITION OF DONE
1. ./test.sh <scratch_db> passes: every suite, every assertion ok, no ERROR (./test.sh <db> sql is the
   quick loop while you work). Every new rule has assertions in a tests/NN_*.sql file, including the
   refusal paths and a check with a user who lacks the permission.
2. A schema change comes with a migration, migrations/NNNN_<what>.sql, that brings an existing
   database to the same schema; tests/upgrade.py (run by test.sh) passes. Never edit a released migration.
3. The contract is regenerated (a clean ./test.sh does it; by hand: python3 tools/gen_openapi.py <db>
   openapi/), and the generated files are committed with the SQL that produced them.
   python3 tools/contract_check.py lists no breaking change, or the break follows the deprecation
   rules in client/public/docs/api-compatibility.md. tools/privilege_check.py (run by test.sh) lists no
   widened privilege, policy or grant you did not intend; its migrations/privileges.json is committed too.
4. HTTP-visible changes have checks in tests/e2e_api.py. A new action that takes a record id passes
   tests/concurrency.py (company isolation). A changed screen has a step in tests/browser.py.
5. The Help Docs are updated: the page the feature belongs to in client/public/docs/ (or a new page
   registered in manifest.json), plus an entry in whats-new.md. tools/check_docs.py (run by test.sh)
   passes: links resolve, quoted endpoints exist, this file and the docs agree.
6. Your report says what you changed, what you ran and the results, and plainly what you did not
   verify.
