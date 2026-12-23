# Prompts for coding agents

SORlean is built to be extended with a coding agent: Claude Code, Codex, Cursor or any assistant that can read the repository and run commands. These prompts give the agent the project's rules up front, so its first change already looks like the rest of the code: logic in SQL, contract regenerated, tests and docs updated.

> [!TIP]
> Starting from scratch? The [prompt builder](/prompt-builder) asks a few questions about your business and writes the first prompt for you: it copies SORlean into your own repository, installs the base prompt below, plans your schema with you, builds a first Flask app for your team and ends with the steps to put it online.
>
> Made a company with the [setup wizard](/app/setup)? **Build it yourself**, in the app's top bar, writes the same prompt from that company: its description, modules, country, products and plant floor.

> [!NOTE]
> Working in a regulated industry? The [extension prompts](/docs/extensions) turn compliance frameworks (GMP, ISO 13485, GDPR, NIS2, ISO 27001, the EU AI Act, SOX, IFRS 15 and more) into prompts that build them as tested add-ons.

## How to use them

1. **The base prompt is already installed.** It is `AGENTS.md` at the repository root (`CLAUDE.md` imports it), so Claude Code, Codex and other agents that read those files start with the project's rules. For a Cursor rule or your own agent's system prompt, copy the block below: it is the same text, and `tools/check_docs.py` keeps the two identical.
2. **Start each task with a task prompt.** Pick the one below that matches the job, fill in the parts in `<angle brackets>`, and send it as your first message.
3. **Finish with the review prompt.** Run it in a fresh session, or with a second agent, before you merge.

Every block on this page has a **Copy** button.

## The base prompt

The contents of `AGENTS.md`: the project, where things live, what is generated, the rules that never change, what needs a person's approval, and the definition of done.

```text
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
```

## Task prompts

### Add a business entity

```text
Task: add <entity name> to the <domain> domain.
It records <what it is, in one sentence>.
Fields: <field: meaning>, <field: meaning>, ...
States, if any: <draft -> confirmed -> done, or cancelled>.
Who may read it / change it: <roles>.

- Create the table in a new sql/NN_<feature>.sql (or the domain's file) following the base rules.
  Add core.search_field rows if people look it up by name or reference.
- Add one @action per state change, each with its [when ...] clause, refusing invalid transitions
  with core.fail and a clear code.
- Add demo data in the matching demo.seed_<module> function only if the demo should show it.
- Tests: create, every transition, every refusal (wrong state, missing permission), and that a user
  of another company cannot see the rows.
Then regenerate the contract, document it, and report.
```

### Add a business rule

```text
Task: enforce this rule: "<the rule, in one sentence>".
Example that must be refused: <example>. Example that must pass: <example>.

Find where the behaviour lives (search sql/ for the entity, its triggers and its @action functions)
and enforce the rule there, in SQL:
- If it refuses something, call core.fail with a new stable code and a hint that names the fix.
- If it derives a value, compute it in a trigger, mark the column "server computed" in its comment,
  and never compute it in a client.
Tests: the passing case, the refused case (assert the code), and over HTTP a 422 carrying that code
if the rule is reachable through the API.
```

### Add a screen

```text
Task: add a screen "<name>" at /app/<path> so that <who> can <job to be done>.

- Build it in client/public/js/views/<name>.js with h() and the helpers in js/ui.js, js/forms.js and
  js/fields.js. Register the route in js/app.js and, if it belongs in the sidebar, in WORKSPACE in
  js/views/shell.js.
- Read and write only through the API (js/api.js) and the generated contract (js/spec.js). Put no
  business rule in the screen: if it needs a computation, add a read-only (stable) SQL action first.
- Gate on canRead/canWrite, show forbiddenState() on 403, never use a native dialog, keep everything
  reachable by keyboard, support dark mode and 390 px.
- If you use Tailwind classes that are new to the project, rebuild the CSS from client/ with
  ./build.sh.
- Check it in Playwright's bundled Chromium: light, dark, 390 px, no console errors.
Document the screen in the Help Docs page it belongs to.
```

### Connect an outside service

```text
Task: connect SORlean to <service> in order to <purpose>.

Split the work:
- In SQL: a table for the connection's state and @action functions that receive plain JSON and do
  all the record keeping (import, match, record errors). All decisions happen here.
- In server/<service>.py: a thin transport that only talks HTTP to the service, converts its answers
  to that JSON, and calls the actions. Route it from server/sorlean_api.py and describe the routes in
  the clearly marked block of tools/gen_openapi.py.
- Credentials come only from environment variables: document their names, never print their values.
  Without them, the endpoints answer 503 <service>_not_configured with a hint.
- Unit-test the transport with fake HTTP responses. Tests never call the real service.
Document the setup step by step in the Help Docs, including where to get the credentials.
```

### Add a country

```text
Task: add localisation for <country> (ISO code <CC>).

Build packs/<cc>.json the way the existing packs are built, through tools/build_reference_data.py:
the chart of accounts from the official legal text, taxes and tax regimes from the national VAT
rules, and the defaults. Cite every official source in the builder. Never take data from another
product's localisation. Add statutory statement lines and VAT return boxes only from the official
forms.
Tests: load the pack into a new company, post a domestic sale, an intra-EU sale and a purchase, then
check the VAT return boxes and that the books balance.
Document the country in client/public/docs/localisation.md.
```

### Fix a bug

```text
Task: fix this bug: <what happens instead of what should happen>.
To reproduce: <steps, user, record>.

First reproduce it with a failing assertion in the matching tests/NN_*.sql (or tests/e2e_api.py for
HTTP behaviour). Look for the cause in SQL before touching the gateway or the client, and fix it
where the rule lives. Keep the new test, run the full suites, and explain the cause in one
paragraph.
```

## The review prompt

```text
Review the current change as a SORlean maintainer. Do not rewrite the code: report findings, most
severe first, each with file:line and a one-sentence fix.

Check:
- Business logic outside SQL (Python or JavaScript deciding what is allowed or computing values).
- SQL built from strings in Python, or any ORM or query builder.
- New tables: core._base, table and column comments, company_id / owner_id / deleted_at where they
  apply, enumerations as CHECK lists, core.apply_conventions() run.
- New actions: set app.action = 'on', require_row or require before any work, core.fail codes with
  hints, [when ...] clauses, events with literal topics, trust brackets around nested actions.
- Naming grammar and vocabulary; any other ERP's names, code or data.
- Contract regenerated and committed; tests for the refusal paths; Help Docs and whats-new updated.
- Client: native dialogs, framework or CDN imports, business rules in screens, missing permission
  gating, dark mode or 390 px.
- Secrets printed, logged or committed.
```
