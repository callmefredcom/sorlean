# SORlean

**Schema first. Interface optional.**
The headless foundation for your business operations.

[![License: MIT](https://img.shields.io/badge/license-MIT-4f46e5.svg)](LICENSE)
[![Live demo](https://img.shields.io/badge/live%20demo-sorlean.com-4f46e5.svg)](https://sorlean.com)
[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/new/template/sorlean?utm_medium=integration&utm_source=button&utm_campaign=sorlean)

https://github.com/user-attachments/assets/36f08e4b-7180-4747-9b75-55569d2b0a62

**The 3-minute walkthrough** ([full quality, 1080p](https://github.com/callmefredcom/sorlean/releases/download/v0.1.0/sorlean-walkthrough.mp4)) · **[Try the live demo](https://sorlean.com)**: describe
your business and get your own company in seconds · Open source under the [MIT License](LICENSE)

**Stay up to date:** choose *Watch → Custom → Releases* at the top of this page and GitHub tells you about each release.
Running a fork? *Sync fork*, then restart: pending migrations apply on start. Every change is listed in
[What's new](https://sorlean.com/docs/whats-new).

SORlean is a schema-first, headless ERP. The PostgreSQL schema *is* the product: every business rule, permission and state
machine lives in the database. Everything else, the API, the web client, the AI assistant and your own agents, is a
replaceable head over a contract generated from that schema.

The name says what it is: a lean **system of record** (SoR + lean).

Multi-company, multi-currency and multi-country from the start. No ORM, no query builder, no rules engine outside the
database.

285 tables · 28 views · 4,324 columns · 257 business actions · 1,112 row-level security policies · 1,603 API operations

---

## The idea

### Schema-first: rules live once, in PostgreSQL

Most business suites keep their rules in application code. Access checks sit in controllers, state machines in model
classes, company filters in an ORM's default scopes, and the database is a storage detail. That holds as long as every
caller goes through that one application. It breaks as soon as a second program arrives: an integration, a report, a
script, an AI agent. Each one either re-implements the rules or goes around them.

SORlean gives every rule one home, and that home is the database:

| Rule | Where it lives |
|---|---|
| Shape of the data | `CHECK` lists, foreign keys, unique indexes, format checks added by convention |
| Everything derivable: totals, tax lines, balances due, stock on hand, statuses | Triggers. No client ever computes a total |
| Business operations: confirm an order, post an invoice, validate a transfer | 184 SQL functions whose comment starts with `@action` |
| State machines | Columns tagged `[action-only]`. A direct `UPDATE` fails with `action_only` and a hint naming the action |
| Who sees which rows | Row-level security on every table, deny by default, generated from role grants |
| Who sees which columns | Column privileges: product costs are invisible to customers *at the database level* |
| Multi-company | `company_id` plus RLS on the request's companies |
| Audit, trash, search | Triggers and generated columns, attached to every table by `core.apply_conventions()` |
| Workflows | Rows in `core.workflow`, advanced by database events in the same transaction |

Because the rules are in the database, they apply to whoever connects. There is no second copy to keep in sync, and no
head can forget one.

### Headless: every head is replaceable

```
   heads: replaceable, no rules inside
   ┌────────────────┐ ┌──────────────┐ ┌──────────────┐ ┌──────────────┐
   │ web client     │ │ AI assistant │ │ agents, curl │ │ your next app│
   │ /app/          │ │ text → SQL   │ │ scripts      │ │              │
   └───────┬────────┘ └──────┬───────┘ └──────┬───────┘ └──────┬───────┘
           └─────────────────┴────────┬───────┴────────────────┘
                   HTTP + key/session │  /openapi.json (generated from the catalog)
                ┌─────────────────────▼──────────────────────┐
                │ gateway: generic, no per-resource code     │ ── Redis: rate limits,
                │ authenticate → SET LOCAL ROLE → one query  │    sessions, caches
                │ or one action → COMMIT                     │    (never business data)
                └─────────────────────┬──────────────────────┘
                                      │ as the caller's database role
   ┌──────────────────────────────────▼──────────────────────────────────┐
   │ PostgreSQL: tables · constraints · triggers · @action functions     │
   │ RLS policies · column grants · audit · trash · search · events      │
   └─────────────────────────────────────────────────────────────────────┘
```

- **The gateway** (`server/sorlean_api.py`) has no code per resource. It reads the catalog at start-up and, per
  request, authenticates, switches to the caller's database role, runs one query or one action, and commits. It
  signs in as `erp_gateway`, a role with no privileges of its own, so a bug in the gateway cannot exceed what the
  caller is allowed.
- **The contract is generated, never written.** Tables become resources, `CHECK` lists become enums, foreign keys
  become `x-references`, comments become descriptions, `@action` functions become operations. Schema and contract
  cannot drift, and the end-to-end tests validate every response against the spec.
- **The storefront is a second head.** `storefront/server.py` renders the public website (shop, checkout, blog, contact)
  server-side with no JavaScript and no database access: just an API key for the company's `public` user. Carts,
  orders and leads open only through actions that check the visitor's token.
- **The web client knows nothing about invoices.** It reads `/openapi.json` and renders lists, forms, action
  buttons, state locks and the actions that apply in each state. Rewrite it in another framework and not one rule
  moves.
- **AI agents are just users.** An agent is a user of kind `agent` with an API key and the narrowest roles that do
  the job. A read-only agent is refused every action by the same functions that refuse a person.
- **The assistant's SQL runs as you.** A question becomes one `SELECT`. It runs on the asking user's connection,
  read-only, under their row-level security, so the same question returns fewer rows for a salesperson than for a
  sales manager.

You can check the seam yourself: throw away a head, write a new one, and every rule holds on its first request.

### One example, end to end

A salesperson's script confirms an order:

```bash
curl -X POST https://erp.example.com/sales/actions/order_confirm \
  -H "Authorization: Bearer $KEY" -H "Idempotency-Key: 7f3a" -d '{"order_id": 148}'
```

The gateway translates this into `select sales.order_confirm(148)`, executed as that salesperson's role. Inside that
one transaction, the database:

1. checks the caller may write *this* order (`core.require_row`, the same predicate as the RLS policy);
2. checks the customer's credit limit, and refuses with 422 `credit_limit` and a hint if it is exceeded;
3. moves the state through the action-only guard;
4. creates and reserves the delivery, inside a trust bracket, though the salesperson has no inventory rights;
5. emits `sales.sales_order.confirmed`, which starts any matching workflow and is published to webhooks and pollers.

The browser's **Confirm** button and an AI agent go through exactly the same function. None of them can skip a step.

---

## Quick start

### Run it locally

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
./demo.sh                      # schema + Northwind demo data + API + web client on http://127.0.0.1:8080/
```

Open `http://127.0.0.1:8080/` for the landing page, then pick a demo user.

**The public website, as a second head.** The admin's **Website** section edits it (pages with a rich editor,
publishing, versions, blog, menu, settings). In another terminal, `./site.sh` starts the demo company's storefront on
`http://127.0.0.1:8091/`: pages, shop, cart, checkout with a test card, blog, jobs and a contact form. It holds no
rules and no database access, only an API key; its orders land in the admin's sales orders, its contact form in CRM
leads, and the admin dashboard links to it. Sam sees only their own orders, the portal
customer sees no product costs, and the read-only agent can look but not act.

```bash
./test.sh mydb                 # load the schema into mydb and run every suite: SQL, units, API, upgrade, contention, integrations, browser
./test.sh mydb sql             # the quick loop: the SQL suites only
```

Requirements: PostgreSQL 15 or newer (tested on 15 and 18) with the contrib extensions `citext`, `pg_trgm`,
`btree_gist`, `pgcrypto` and `unaccent`. The schema owner needs CREATEROLE. Python 3.10 or newer. Redis is
optional. There is no Node: the client's CSS is built by a pinned, checksum-verified Tailwind binary
(`client/build.sh`), and PDFs come from a pinned Typst binary (`tools/get-typst.sh`).

### Deploy on Railway

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/new/template/sorlean?utm_medium=integration&utm_source=button&utm_campaign=sorlean)

One click creates your own SORlean in your Railway account: the gateway with the web client, PostgreSQL and Redis,
with the gateway password, the session secret and your administrator's API key generated for you. You are asked for
two things only, your company's name and its country (`BE`, `FR`, `GB`, `LU` or `NL`, which picks the chart of accounts
and taxes). When it is up, generate a domain for the `sorlean` service, copy `SORLEAN_ADMIN_KEY` from its Variables
tab, and sign in at `https://<your-domain>/app/`.

To manage the same setup as code instead, `.railway/railway.ts` declares the whole thing: the gateway with the web client, PostgreSQL and Redis, wired together,
with the gateway password, the session secret and the first administrator's key generated for you.

```bash
railway init --name sorlean
railway config plan            # review: three services, their variables
railway config apply --yes     # create and deploy
```

On its first start, `server/bootstrap.py` does the setup:

1. loads the schema into the empty database;
2. sets the gateway's password;
3. creates your company (`SORLEAN_COMPANY_NAME`, `SORLEAN_COUNTRY`) with its localisation pack;
4. creates an administrator whose key is the `SORLEAN_ADMIN_KEY` variable;
5. starts gunicorn.

Then sign in with `SORLEAN_ADMIN_KEY`, set a mail provider, and invite your team from **Users & access**: one form per person (name, e-mail, roles, companies), and they get a sign-in link by e-mail. See `/docs/users-access`.

`SORLEAN_SEED_DEMO=1` loads the Northwind demo instead. Add `SORLEAN_PUBLIC_DEMO=1` for a public showcase: visitors
get a company of their own from the setup wizard, the shared demo company is a read-only showroom, and a daily
ceiling caps AI costs. `SORLEAN_STOREFRONT_HOST` serves the public storefront from the same service on a second
domain. While it runs, the service also works through the scheduled jobs (`core.job`). The full walkthrough is at
`/docs/deploy` on any running instance, and in [client/public/docs/deploy.md](client/public/docs/deploy.md).

---

### Production variables in one block

Paste this into your platform's variable editor (Railway: the service's **Variables → Raw Editor**) and fill in the
placeholders. On Railway, `.railway/railway.ts` already generates the three secrets and wires `DATABASE_URL` and
`REDIS_URL` by reference, so there you only add the optional groups.

```bash
# ── Required ────────────────────────────────────────────────────────────────
DATABASE_URL=postgresql://user:password@host:5432/sorlean   # owner connection; the bootstrap loads the schema with it
REDIS_URL=redis://default:password@host:6379                # rate limits, sessions and caches, shared by every worker
SORLEAN_GATEWAY_PASSWORD=<openssl rand -hex 20>             # set on the erp_gateway role at every start (16+ chars)
SORLEAN_SECRET_KEY=<openssl rand -hex 32>                   # encrypts the API key behind each browser session
SORLEAN_ADMIN_KEY=<openssl rand -hex 24>                    # first administrator's API key, registered on first start (32+ chars)
SORLEAN_COMPANY_NAME=My Company                             # first company, read on first start only
SORLEAN_COUNTRY=BE                                          # its localisation pack: BE, FR, GB, LU or NL
SORLEAN_TRUST_PROXY=1                                       # behind a proxy that sets X-Forwarded-For (Railway: yes)
# SORLEAN_TRUST_CLOUDFLARE=1                               # behind Cloudflare's proxy (orange cloud): visitors' addresses from CF-Connecting-IP

# ── Magic-link sign-in (recommended; without it, people sign in with API keys) ─
SORLEAN_BASE_URL=https://erp.example.com                    # public address the links point at (never taken from headers)
SORLEAN_EMAIL_PROVIDER=resend                               # resend | brevo | console (console = link in the server log)
RESEND_API_KEY=                                             # when the provider is resend
BREVO_API_KEY=                                              # when the provider is brevo
SORLEAN_MAIL_FROM=SORlean <signin@erp.example.com>          # From header, a sender your provider has verified

# ── AI assistant and setup wizard (optional; 503 assistant_not_configured without) ─
GROQ_API_KEY=
GROQ_TEXT_MODEL=
HF_API_KEY=
HF_VISION_MODEL=

# ── Bank feeds over PSD2 (optional; see /docs/accounting-bank) ──────────────
ENABLEBANKING_APP_ID=
ENABLEBANKING_PRIVATE_KEY_FILE=
ENABLEBANKING_REDIRECT_URL=

# ── Tuning (optional; sensible defaults) ────────────────────────────────────
WEB_CONCURRENCY=2                                           # gunicorn workers
SORLEAN_THREADS=8                                           # threads per worker
SORLEAN_POOL_SIZE=10                                        # database connections per worker
SORLEAN_SESSION_IDLE=43200                                  # session idle timeout, seconds
SORLEAN_SESSION_MAX=604800                                  # session absolute lifetime, seconds
SORLEAN_JOBS_EVERY=600                                      # seconds between runs of the scheduled jobs (0 = off)
SORLEAN_WORKER_EVERY=5                                      # seconds between webhook and e-mail rounds (0 = off)
# SORLEAN_AUTO_MIGRATE=0                                    # refuse to start while migrations are pending (upgrade by hand)
# SORLEAN_RATE_API=1200/60                                  # override any rate limit as <count>/<seconds>

# ── Files in Cloudflare R2 (optional; without it files stay in the database) ─
# R2_ACCOUNT_ID=                                            # see /docs/files: two buckets, one API token with Object Read & Write
# R2_ACCESS_KEY_ID=
# R2_SECRET_ACCESS_KEY=
# R2_BUCKET=sorlean-files                                   # private files, read through the server
# R2_PUBLIC_BUCKET=sorlean-media                            # public files (product images)
# R2_PUBLIC_URL=https://media.example.com                   # the public bucket's custom domain

# ── Public storefront, served by this same service (optional) ───────────────
# SORLEAN_STOREFRONT_HOST=shop.example.com                  # requests for this host get the storefront; point a domain at the service
# SORLEAN_SITE_ID=1                                         # the web.site it shows

# ── Public demo instead of an empty company (never with real data) ──────────
# SORLEAN_SEED_DEMO=1
# SORLEAN_PUBLIC_DEMO=1
# SORLEAN_RATE_AI_DAILY=1000/86400                          # AI requests per day for the whole server (the demo's default)
# SORLEAN_EMAIL_PROVIDER=console                            # nobody signs in by e-mail on a demo
```

Generate each secret with `openssl rand -hex 32` (or 20/24 as hinted). Full meanings: `/docs/deploy` and
`/docs/demo#environment-variables` on any running instance.

## What is in the box

```
sql/00_core … 13_marketing.sql     the schema, one file per domain, loaded in order
sql/14_localisation.sql            companies, localisation packs, tax regime detection, VAT checks, API keys
sql/15_reports.sql                 one STABLE function per PDF document, run as the caller
sql/16_llm.sql                     AI usage log and prices
sql/17_demo.sql, 18_demo_wizard    demo generator (demo.seed_company) and the visitor-company purge
sql/19_workflow.sql                workflows: definitions, steps, runs and tasks as data
sql/20 … 24_*.sql                  accounting: statements and closing, VAT returns, assets and deferrals,
                                   collections, SEPA and e-invoicing, advanced taxes and consolidation
sql/25 … 27_*.sql                  bank reconciliation: statement import, matching, PSD2 bank feeds
sql/28_signin.sql                  magic-link sign-in
sql/29_storefront.sql              the public website's contract: token-gated shop, cart, checkout, leads
sql/33_operations.sql              business invariants, webhook delivery queue, e-mail claims, operations status
sql/90_reference_data.sql          251 countries, 152 currencies, 126 languages (from Unicode CLDR)
sql/99_finalize.sql                conventions applied to every table: RLS, audit, guards, indexes, grants, roles
migrations/                        one file per schema change since the baseline, the schema a fresh load gives
                                   (schema.json) and the baseline's (baseline.json): see /docs/upgrades
packs/be|fr|gb|lu|nl.json          charts of accounts, taxes and tax regimes, built from official national sources
server/sorlean_api.py              the generic gateway (WSGI)
server/kv.py                       rate limits, browser sessions and caches: Redis, or in-process without it
server/storage.py                  attachment bytes in Cloudflare R2 or another S3-compatible store (rules: sql/32_media.sql)
server/bootstrap.py                start on a hosted platform: schema or migrations, gateway password, company, gunicorn
server/worker.py                   sends what the database queued: webhooks (signed, retried) and e-mail
server/assistant.py, pdf.py, ...   the assistant, PDF rendering, VIES and bank-feed transports (thin, no rules)
openapi/sorlean.yaml               the whole API (835 paths, 1,603 operations), generated
openapi/domains/<domain>.yaml      one self-contained spec per domain, so an agent loads only what it needs
openapi/ACTIONS.md                 one-line index of the 257 business actions
client/                            the web client: HTML, vanilla JS modules, compiled Tailwind, served at /app/
storefront/, site.sh               the public storefront: a second, script-free head on the same API
client/public/vendor/quill/        Quill 2.0.3 (BSD-3-Clause), the Website editor's rich text mode: vendored, its
                                   npm integrity hash verified, served same-origin
client/public/vendor/zxing/        ZXing 0.23.0 (Apache-2.0), the camera's barcode reader where the browser has none
                                   (iPhone, iPad): vendored, npm integrity hash verified, loaded only when needed
client/public/docs/                the Help Docs, served at /docs and inside the app at /app/help
tests/01 … 40_*.sql                SQL suites: accounting, supply chain, manufacturing, people, retail, security,
                                   multi-currency, multi-country, platform, workflows, closing, VAT, assets,
                                   collections, taxes, bank import, matching and feeds, sign-in, website, storefront,
                                   users, plant floor, barcodes, media, key scopes, delivery, blockers, activity,
                                   the Inventory to GL acceptance test, ledgers, hash chains, agents, supply routes
tests/*_unit.py                    the transports without a network: assistant guard, bank feeds, mailer, storage, ...
tests/e2e_api.py                   178 checks over HTTP as AI agents; every response validated against the spec
tests/upgrade.py                   the previous release, populated, migrated to this one and compared with a fresh install
tests/concurrency.py               contention, retries, failing actions, company isolation, escalation, then invariants
tests/integration.py               the example client and webhook receiver against a gateway and the worker
tests/browser.py                   the web client over the demo in Playwright's Chromium, as the demo users
tests/alive.py                     the living company born, worked for 200 steps and reborn without a trace
.github/workflows/test.yml         every suite on every push, then a check that the quoted figures are the measured ones
examples/                          an integration client and webhook receiver; an add-on with its own migrations
tools/gen_openapi.py               regenerates the contract from a loaded database
tools/contract_check.py            lists what would break an existing client between two versions of the contract
tools/bench.py, restore_drill.py   capacity under concurrent users; backup, restore and proof the copy is the business
tools/gen_stats.py                 measures the figures this README, the landing page and the docs quote (run by test.sh)
tools/gen_demo_media.py            draws the demo's product photos and staff portraits (demo/media) with an image model
tools/build_reference_data.py      rebuilds the packs and reference data from official sources
.railway/railway.ts                one-apply deployment on Railway: gateway, PostgreSQL, Redis
```

---

## Design in twelve decisions

1. **The database is the application.** Derived values are maintained by triggers, operations are SQL functions, and
   the API is a thin, generic layer.
2. **One table per real concept, not per module.** Every kind of tag lives in `core.tag`, every pipeline stage in
   `core.stage`. Messages, activities, ratings and attachments are four polymorphic tables linked by
   `(entity, entity_id)`. Such a row is visible only to whoever can see the row it is attached to, so a note on a
   contract is as private as the contract.
3. **PostgreSQL replaces the ORM's metadata.** There are no model registry tables: the catalog and `COMMENT`s
   describe the schema. There are no access-rule tables either: the RLS policies are generated from
   `core.role_grant`.
4. **State machines are action-only.** Columns tagged `[action-only]` change only inside an action. Actions declare
   the states they apply in (`[when state in (...)]`), so the contract and the client offer only what can succeed.
5. **Actions check, then act with definer rights.** Each action verifies the caller's right to its main row, then
   works across domains. When an action calls another one, it brackets the call with
   `core.trust_begin()`/`core.trust_end()`. The bracket lives in a table only definer functions can write, so
   callers cannot fake it.
6. **Events decouple domains.** `core.emit` writes an outbox row, runs in-database hooks and workflows, and NOTIFYs.
   Agents and webhooks consume the same stream.
7. **Extensibility without DDL.** Every row has `extra jsonb`, whose keys are declared in `core.custom_field` with
   types. A field that becomes important is promoted to a real column (`core.custom_field_promote`).
8. **Multi-company by column.** `company_id` plus RLS on the request's `app.company_ids`.
9. **Conventions over repetition.** Tables start with `LIKE core._base`. `core.apply_conventions()` reads names and
   comments, then attaches timestamps, audit, guards, foreign-key indexes, policies and grants. A `deleted_at`
   column turns DELETE into "move to the trash". A table with no rule shows nothing.
10. **The spec is generated, never written.** Schema and contract cannot drift.
11. **Workflows are data.** A run pins one version of a workflow to one record and is advanced by `core.emit`, with
    no engine outside the database. A task is an ordinary activity. Automated steps run inside the trust bracket,
    and a step a person does runs with that person's rights.
12. **Shared state is not business state.** Redis holds rate-limit counters, browser sessions and short caches of
    outside lookups, nothing else. Flush it and people sign in again; no record is lost.

---

## Functional coverage

Every functional area gets a home and its main flow: contacts, accounting, sales, purchasing, inventory,
manufacturing, HR, projects, point of sale, website and marketing. The vocabulary is SORlean's own: party, journal
entry, stock movement, tax regime, price list ([vocabulary](client/public/docs/vocabulary.md)).

**Accounting.** Double-entry books per company, with:
- statutory balance sheet and P&L for BE, FR, LU, NL and GB, with comparatives;
- fiscal years, year-end closing and reopening;
- VAT returns in the official box layouts, with a tax lock, Intervat XML and HMRC MTD exports, and VIES checks;
- fixed assets with depreciation, disposals, deferrals and budgets against actuals;
- payment reminders, SEPA credit transfers and direct debits;
- Peppol BIS 3 and Factur-X e-invoices;
- cash-basis VAT, early-payment discounts, the EU One-Stop Shop and group consolidation.

**Bank reconciliation.** Statements are imported from camt.053, CODA, MT940, OFX, CSV and JSON, all parsed in SQL.
Bank feeds connect over PSD2 through Enable Banking. Each line gets ranked, explained match suggestions, and
unambiguous matches reconcile automatically. Matching rules handle fees and interest. Customer invoices carry
structured payment references (Belgian OGM or ISO 11649 RF).

**Multi-currency.** Each company keeps its books in its own currency, and each document freezes its rate.
Reconciling foreign items posts the realised exchange difference. `accounting.revalue_open_items` restates open
items at the closing rate and reverses the next day.

**Multi-country.** `core.company_open` plus `accounting.load_pack` set up a legal entity with its chart, taxes, tax
regimes and journals. Packs ship for BE, FR, GB, LU and NL, built from official national sources. The tax regime of
each document is detected from the delivery country, the country group and the VAT number. Addresses are laid out
per country.

**Workflows.** Define the steps a record goes through. Five step modes:

| Mode | What happens |
|---|---|
| Manual | A person does the work and marks the step done |
| Action | A person runs a named action from the task |
| Automated | The database runs the action |
| Wait | The step completes when a condition holds |
| Approval | A person approves or rejects, and a rejection can send the run back |

Assignees are chosen by role, owner, manager or initiator. Due dates count working days. Runs are started by events or
by hand. **My work** lists every person's tasks, and the assistant drafts a workflow from a sentence.

**AI assistant.** Plain-language questions become one read-only `SELECT`, run under your own permissions and shown
with a chart, the data and the SQL. A photographed receipt or bill becomes a draft record, created through the
ordinary API with your key. Every provider call is logged with its tokens and cost.

**Security.** Row-level security on every table and column privileges per permission profile. People sign in by
magic link (single-use, 15-minute, hash-at-rest tokens mailed through Resend or Brevo); agents use API keys, and
browsers keep a session token, never a key. Rate limits per user and per address, durable caps on sign-in mail in
the database, a strict Content-Security-Policy on every response, an audit log, and a trash with restore. CSRF is
not applicable: the API takes bearer tokens, never cookies.

**And more.** PDF documents (invoices, quotations, purchase orders, delivery slips) rendered by Typst from SQL. A live
schema map. An API playground. A setup wizard that provisions a real company for each demo visitor. Help Docs with
search and guided onboarding.

---

## The gateway

Per request, on a pooled connection:

1. `select core.begin_request(key, companies)` authenticates the caller and sets the user context. It is pipelined
   with `SET LOCAL ROLE erp_api` in one round trip.
2. If the caller may use restricted columns, the request switches to a profile role.
3. The gateway runs the generic query or `select <action>(...)`.
4. It maps errors and commits.

Errors map as follows:

| Database error | Response |
|---|---|
| `ERP01` (business error) | 422 with `code` and `hint` (404 when the code is `not_found`) |
| `42501` | 403 |
| Unique and foreign-key violations | 409 |
| Anything else | 500 with a reference that matches the server log |

- **Lists:** keyset cursors, nested `and`/`or`/`not` filters, accent-blind full-text search, `expand` for
  references, `count`.
- **Retries:** an `Idempotency-Key` is claimed in the database before the work runs, so concurrent retries replay
  the first response.
- **Key scopes:** a key scoped `"sales:write catalog:read"` can do at most that, enforced by the database.
- **Upgrades:** a start applies pending migrations in one transaction, checked against a fresh install before
  committing ([Upgrade safely](client/public/docs/upgrades.md)).
- **Sessions:** `POST /auth/sessions` exchanges a key for an `sorsess_` token. The key stays on the server,
  encrypted, and the session slides with use until it expires or is revoked.
- **Rate limits:** per user for API calls, the assistant and bank feeds; per address for sign-ins, failed
  authentications and the demo. Responses carry `RateLimit-*` headers, and a 429 comes with `Retry-After`.
- **Shared state:** with `REDIS_URL` set, the counters, sessions and caches are shared by every worker and
  instance. Without it, each process keeps its own. If Redis goes down, limits fail open and the API keeps
  answering.

Development: `python3 server/sorlean_api.py`. Production: `gunicorn 'server.sorlean_api:create_app()'`, or
`python server/bootstrap.py serve`, behind a TLS-terminating proxy.

---

## Build on it with a coding agent

SORlean is meant to be extended with a coding agent (Claude Code, Codex, Cursor ...). Paste the base prompt below into
`CLAUDE.md`, `AGENTS.md`, a Cursor rule or your agent's system prompt: it gives the agent the project's rules, so its
first change keeps the logic in SQL, regenerates the contract, and comes with tests and docs.

<details>
<summary><strong>Base prompt</strong> (copy into your agent's project instructions)</summary>

```text
You are working on SORlean, a schema-first, headless ERP ("Schema first. Interface optional.").
The PostgreSQL schema is the product: every business rule, permission, state machine and derived
value lives in the database. The API gateway, the web client, the AI assistant and any other program
are replaceable heads with no business rules in them.

Read before your first change: README.md, client/public/docs/extending.md,
client/public/docs/vocabulary.md and client/public/docs/architecture.md.

WHERE THINGS LIVE
- sql/NN_*.sql: the schema, one file per domain, loaded in name order by load.sh.
  sql/99_finalize.sql applies the conventions last. New features get a new numbered file before 90_.
- server/sorlean_api.py: the generic WSGI gateway, with no per-resource code.
  Other server/*.py modules are thin transports (assistant, PDF, VIES, bank feeds, kv for Redis).
- tools/gen_openapi.py writes openapi/ (generated: never edit it by hand).
- client/public/: the web client (vanilla JS modules in js/), the Help Docs (Markdown in docs/,
  listed in docs/manifest.json) and compiled Tailwind (run ./build.sh from client/).
- tests/NN_*.sql: SQL suites. tests/e2e_api.py: HTTP tests validated against the contract.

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

DEFINITION OF DONE
1. ./test.sh <scratch_db> passes: every suite, every assertion ok, no ERROR (./test.sh <db> sql is the
   quick loop while you work). Every new rule has assertions in a tests/NN_*.sql file, including the
   refusal paths and a check with a user who lacks the permission.
2. A schema change comes with a migration, migrations/NNNN_<what>.sql, that brings an existing
   database to the same schema; tests/upgrade.py (run by test.sh) passes. Never edit a released migration.
3. The contract is regenerated (a clean ./test.sh does it; by hand: python3 tools/gen_openapi.py <db>
   openapi/), and the generated files are committed with the SQL that produced them. python3 tools/contract_check.py lists no breaking
   change, or the break follows the deprecation rules in client/public/docs/api-compatibility.md.
4. HTTP-visible changes have checks in tests/e2e_api.py. A new action that takes a record id passes
   tests/concurrency.py (company isolation). A changed screen has a step in tests/browser.py.
5. The Help Docs are updated: the page the feature belongs to in client/public/docs/ (or a new page
   registered in manifest.json), plus an entry in whats-new.md.
6. Your report says what you changed, what you ran and the results, and plainly what you did not
   verify.
```

</details>

Then start each task with a task prompt from
[Prompts for coding agents](client/public/docs/agent-prompts.md) (also at `/docs/agent-prompts` on any running instance):

- add a business entity
- add a business rule
- add a screen
- connect an outside service
- add a country
- fix a bug
- a review prompt to run before merging

## Documentation

The Help Docs are Markdown pages in [client/public/docs/](client/public/docs/), served publicly at `/docs` and inside
the app at `/app/help`, with instant search. They cover:

- the approach and how SORlean is built;
- a guided onboarding checklist;
- every functional area;
- the API, with recipes;
- running the demo, deploying on Railway, extending the schema, and prompts for coding agents.

Every feature is documented there in the same change, with an entry in
[What's new](client/public/docs/whats-new.md).

## Extending

Add a table starting with `LIKE core._base INCLUDING ALL` and comment it. Then re-run `select core.apply_conventions()`
and `tools/gen_openapi.py`: the table is secured, audited and in the API. Write a function whose comment starts with
`@action`, and it becomes an operation. See [Extending SORlean](client/public/docs/extending.md).

---

## Simplified or not implemented

Every area has its main flow; not every corner is covered yet. The known gaps, most important first:

**Platform**
- **Migrations** start at the baseline (commit 685159a): databases loaded earlier than that are rebuilt, or adopted
  by hand. Demo databases are rebuilt rather than migrated.
- **Background workers** deliver webhooks and send e-mail. SMS, push and post deliveries stay queued, and exchange
  rates are entered by hand or by your own feed (`core.set_rates`).
- **Translations** are stored but not substituted in lists.
- **Load** has been measured on one laptop with the demo grown to a few thousand orders
  ([Run it in production](client/public/docs/operations.md#capacity)), not on production hardware.

**Accounting**
- **Review before use.** Have an accountant review a localisation pack before keeping statutory books.
- **Exports only.** VAT returns, e-invoices and SEPA files are generated, not transmitted. No EC sales list,
  Belgian annual client listing or Intrastat.
- **Statements.** Each account sits on one fixed statement line, whatever its balance.
- **Depreciation** follows calendar years.
- **Bank feeds** use one PSD2 provider and sync on demand. CODA information records are not parsed.

**Inventory and manufacturing**
- **Costing.** FIFO is valued as average cost.
- **Routes.** Push rules and a purchase order's `dropship_party_id` are declared, but nothing applies or sets them, and
  a dropshipped sale has no delivery of its own, so its delivery status stays at `nothing`. Pull chains, stock-then-order,
  buy-to-order, dropship purchases and make-to-order are tested (`tests/40_routes.sql`).
- **Kits** are not expanded when sold.
- **Planning.** No capacity planning.

**Sales, POS, web**
- **Loyalty** has no buy-X-get-Y.
- **Combo products** have no pricing.
- **POS** has no cash in and out.
- **Website.** Content is stored, but rendering and the page builder are front-end work.
- **Online payments.** Payment provider protocols live outside the database.

**HR**
- **Overtime rules** are simplified.
- **Carry-over** of accruals is not executed.
- **Out of scope:** payroll, helpdesk, subscriptions, shift planning, e-signature and a low-code studio.

---

Nothing is copied: the schema, its conventions, its vocabulary and its security model are SORlean's own.

## License

SORlean is open source under the [MIT License](LICENSE), copyright (c) 2026 Frederick Tubiermont. You may use, copy,
modify, merge, publish, distribute, sublicense and sell it, in commercial products too, as long as the copyright and
permission notice stay with the copies. It comes without warranty.

A few parts carry their own licences, which travel with them:

| Part | Licence | Notice |
|---|---|---|
| Reference data in `packs/` and `sql/90_reference_data.sql` (Unicode CLDR, Google libphonenumber and libaddressinput, official charts of accounts) | Unicode License v3, Apache 2.0, public official texts | [packs/NOTICE](packs/NOTICE) |
| Quill rich-text editor, vendored in `client/public/vendor/quill/` | BSD 3-Clause | [LICENSE](client/public/vendor/quill/LICENSE) |
| ZXing barcode reader, vendored in `client/public/vendor/zxing/` | Apache 2.0 | [LICENSE](client/public/vendor/zxing/LICENSE) |
| Inter typeface in `client/public/assets/fonts/` | SIL Open Font License 1.1 | [LICENSE-Inter.txt](client/public/assets/fonts/LICENSE-Inter.txt) |
| Typst, downloaded at build time for PDF documents (not in the repository) | Apache 2.0 | [typst/typst](https://github.com/typst/typst) |

Contributions are welcome under the same licence: by opening a pull request you agree that your contribution is
released under the MIT License.
