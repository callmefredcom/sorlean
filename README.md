# LeanERP

A lean PostgreSQL schema, an OpenAPI 3.1 contract and a reference API server for running a business, built from the
ground up without an ORM. Multi-company, multi-currency and multi-country from the start.

It is a new design:

- **First principles and what a mature ERP has to cover**: every functional area a business system is expected to
  handle — contacts, accounting, sales, purchasing, inventory, manufacturing, HR, projects, point of sale, website and
  marketing — gets a home and its main flow, from quotation to payment.
- **Platform primitives as data**: soft delete with a trash, search fields declared as data, field-level permissions,
  typed custom fields that can be promoted to columns.
- **The AI agent that wrote the schema** brought its own knowledge of accounting, inventory, HR and the other domains.

Nothing is copied: the schema, its conventions, its vocabulary and its security model are LeanERP's own.

For scale: 257 tables and 22 views, 3,913 columns, 162 business actions (SQL functions, no wizards) and conventions
applied to every table instead of mixins.

## What is in the box

```
sql/00_core.sql … 13_marketing.sql   the schema, one file per domain, loaded in order
sql/14_localisation.sql              multi-country: packs, tax regime detection, VAT checks, address formats, API keys
sql/17_demo.sql                      demo data generator: demo.seed_company(blueprint) and one function per module
sql/18_demo_wizard.sql               setup wizard: purge of expired visitor companies through the foreign-key graph
sql/19_workflow.sql                  workflows: definitions, steps, runs and tasks as data, advanced by the database on events
sql/90_reference_data.sql            251 countries, 152 currencies, 126 languages (generated)
sql/99_finalize.sql                  conventions applied to every table (RLS, audit, guards, indexes) + seed roles
packs/gb|be|fr|lu|nl.json            localisation packs: chart of accounts, taxes, tax regimes, defaults
server/leanerp_api.py                reference API gateway (WSGI, about 800 lines, generic, no per-resource code)
openapi/leanerp.yaml                 the whole API (1,379 operations)
openapi/domains/<domain>.yaml        the same, one self-contained spec per domain (load only what an agent needs)
openapi/ACTIONS.md                   one-line index of the 162 business actions
tests/01…11_*.sql                    396 assertions: accounting, supply chain, manufacturing, HR/projects, POS/web,
                                     security, multi-currency, multi-country, platform conventions, workflows
tests/e2e_api.py                     at least 84 checks driving the server over HTTP as AI agents; every response is
                                     validated against the OpenAPI spec
client/                              browser client (HTML, compiled Tailwind, vanilla JS) served at /app/; the workflow
                                     views are views/workflow_panel.js (the stepper on a record), views/work.js (My work),
                                     views/workflows.js and views/workflow_editor.js (the designer)
demo/seed.sql, demo.sh               a demo business (three companies, nine users) and a one-command local demo
tools/gen_openapi.py                 regenerates the spec from a loaded database
tools/build_reference_data.py        rebuilds the packs and the reference data from the snapshots in tools/refdata/
load.sh, test.sh                     (re)create a database; run the SQL tests
```

Requirements: PostgreSQL 15+ with the contrib extensions `citext`, `pg_trgm`, `btree_gist`, `pgcrypto`, `unaccent`;
the schema owner needs CREATEROLE (field permissions use one database role per permission profile, created on first
use);
Python 3.10+ with `pip install -r requirements.txt` (psycopg with its pool, plus `pyyaml`, `jsonschema` for the
generators and e2e test, `gunicorn` for production); no Node: `client/build.sh` fetches the pinned, checksum-verified Tailwind standalone binary to build the client's CSS.

```
./test.sh mydb                                   # load the schema, run the SQL tests
python3 tests/e2e_api.py                         # start the server on a fresh database and exercise it
./demo.sh                                        # demo data + API + browser client on http://127.0.0.1:8080/app/
psql mydb -c "alter role erp_gateway password '...'"
LEANERP_DSN="host=... dbname=mydb user=erp_gateway password=..." gunicorn -w 4 --threads 8 'server.leanerp_api:create_app()'
```

## Multi-currency

- Every company keeps its books in its own currency; every document carries its currency and the rate frozen on it.
- `core.set_rates` stores dated rates (per company or shared). Feeding it daily from a rate source is yours to schedule.
- Reconciling items in the same foreign currency matches them in that currency and posts the realised
  exchange gain or loss automatically; unreconciling reverses it.
- `accounting.revalue_open_items` restates open foreign receivables/payables and foreign bank balances at the
  closing rate, with automatic reversal the next day.
- Bank journals and price lists can be in any currency; statement lines settle invoices across currencies.

## Multi-country

- `core.company_open(name, country)` creates a legal entity; `accounting.load_pack(company, pack)` installs its
  chart of accounts, taxes with tax-report tags, tax regimes, journals, default accounts and default taxes.
- Packs ship for the United Kingdom, Belgium, France, Luxembourg and the Netherlands. They are built from official
  national sources by `tools/build_reference_data.py`: charts of accounts from the official legal texts, taxes and
  tax regimes from the national VAT rules. Countries, currencies and languages come from Unicode CLDR. Adding a
  country = adding its chart and taxes to the builder, or writing a pack by hand.
- The tax regime of an order, invoice or bill is detected from the delivery country, country group
  (EU ...), and VAT number (intra-EU B2B needs one), then maps taxes and accounts.
- Product lines take the product's taxes, else the company's default tax, mapped by the tax regime.
- VAT numbers are normalised and checked (check digits for BE and LU; format for NL, FR, GB, DE).
- Addresses are laid out per country (`core.format_address`); 251 countries with EU/SEPA groups are preloaded.
- `accounting.financial_report('tax_grids_<cc>', ...)` gives the totals per VAT-return grid.

## Design in eleven decisions

1. **The database is the application.** Derived values (totals, tax lines, receivable lines, residuals, on-hand
   stock, delivered/invoiced quantities, statuses) are maintained by triggers. Business operations are SQL
   functions. The API is a thin, generic layer.
2. **One table per real concept, not per module.** Every kind of tag lives in `core.tag` (not one tag table
   per module), every pipeline stage in `core.stage`, tiny value lists in `core.lookup`; messages,
   activities, ratings and attachments are four polymorphic tables linked by `(entity, entity_id)`. Such a row is visible only to whoever can see the row
   it is attached to (`core.can_see` in its RLS policy), so a note on a contract is as private as the contract. The one
   exception is an activity, which its owner always sees: a task can be given to someone the record is hidden from.
3. **PostgreSQL replaces the ORM's metadata.** No model registry tables: the catalog and `COMMENT`s describe the
   schema. No access-rule tables: row-level security policies generated from `core.role_grant`.
4. **State machines are action-only.** Columns tagged `[action-only]` (document states) can change only inside an
   action function; a direct write fails with `action_only` and a hint naming the action.
5. **Actions check, then act with definer rights.** Each action verifies the caller's right to its main row
   (`core.require_row`, the same predicate as the RLS policy) and then runs across domains — a salesperson
   confirming an order creates the delivery without having inventory write access. When an action calls another
   action it brackets the call with `core.trust_begin()` / `core.trust_end()`, and the inner action skips its own
   check; the bracket lives in a table only definer functions can write, so callers cannot fake it.
6. **Events decouple domains.** `core.emit` writes an outbox row (`core.event`), runs in-database hooks
   (`core.hook`: project creates tasks, events register attendees when an order is confirmed) and NOTIFYs.
   Agents and webhooks consume the same stream.
7. **Extensibility without DDL.** Every row has `extra jsonb`; `core.custom_field` declares its keys, including
   country-specific fields such as national company identifiers. A trigger refuses undeclared keys and values of the
   wrong type; a field that becomes important is promoted to a real column (`core.custom_field_promote`), with a
   brief table lock that gives up after 2 seconds, and its values moving in batches through a job.
8. **Multi-company by column.** `company_id` + RLS on the request's `app.company_ids`.
9. **Conventions over repetition.** Tables start with `LIKE core._base`; `core.apply_conventions()` attaches
   touch/audit/guard triggers, FK indexes, policies and grants by reading names and comments. A `deleted_at` column
   turns DELETE into "move to the trash"; rows of `core.search_field` become a generated, accent-blind `search_vector`
   with a GIN index; secret and `[no-audit]` columns are kept out of the audit log; e-mail columns get a format
   check; unique indexes of tables with a trash leave trashed rows out.
10. **The spec is generated, never written.** Tables → resources, CHECK lists → enums, FKs → `x-references`,
    comments → descriptions, `@action` functions → operations. Schema and contract cannot drift.
11. **Workflows are data.** A workflow is rows in `core.workflow` and `core.workflow_step`; a run pins one version to
    one record and is advanced by `core.emit`, so there is no engine outside the database. A task is an ordinary
    `comms.activity`. Designers are the administrators of the entity's domain. Conditions are structured filters in the
    API's own grammar, compiled in SQL, with a raw-SQL escape hatch for core administrators only. Automated steps run
    inside the trust bracket, the initiator recorded for audit; a step a person does runs with that person's rights.

## The API server

`server/leanerp_api.py` implements the spec generically as a WSGI application. Per request, on a pooled connection:
`select core.begin_request(key, companies)` (authenticates, sets `app.user_id` / `app.company_ids`, returns the
caller's field restrictions) and `SET LOCAL ROLE erp_api`, pipelined in one round trip → run the generic query or
`select <function>(...)` → map errors → `COMMIT`. It logs in as `erp_gateway`, a role with no privileges of its
own, so a bug in the gateway cannot exceed what the caller's key allows.
SQLSTATE `ERP01` → 422 with `code` and `hint` (`not_found` → 404); `42501` → 403; `23505`/`23503` → 409;
`23514`/`23502` → 422; anything else → 500 with a reference, details only in the server log.
Create a key with the `core_api_key_create` action (or `select core.api_key_create(user_id)`).

Lists are keyset-paginated (the cursor holds the last row's sort values plus its id), filter with nested
`and` / `or` / `not`, search with `q` (full text where the table has search fields), embed references with
`expand=party_id`, and return `total` with `count=true`. An `Idempotency-Key` is claimed before the work runs,
so concurrent retries wait for the first and replay its response. Listing a domain the caller has no read grant on
returns 403.

Column restrictions (`core.field_permission`: product costs and their copies hidden from customers and staff, staff
user references hidden from customers, ...) are enforced by PostgreSQL. `erp_api` holds no privilege on a restricted
column; each request runs as a profile role (`core.request_role`, cached per user until permissions change) that adds
exactly the restricted columns this user may read or write. The gateway also leaves hidden fields out of responses
and refuses to filter or sort on them.

`python3 server/leanerp_api.py` runs it with the standard library's threaded server for development; use gunicorn
(`create_app()`) behind a TLS-terminating proxy in production. There is no rate limiting.

## AI assistant

The client has an assistant at `/app/assistant` (`server/assistant.py` behind `POST /assistant/query` and
`POST /assistant/ingest`): plain-language questions become one SQL SELECT, run and presented as a card with a chart,
the data and the SQL itself (rows naming identifiable records link straight to their record pages); a photographed
receipt, vendor bill or purchase-order confirmation becomes an extraction the client turns into a draft record
through the ordinary REST endpoints. Three fictional sample documents sit under `client/public/assets/samples/`,
linked from the chat's attach area, so the flow can be tried without hunting for a real receipt.

- **Providers.** Text goes to an OpenAI-compatible chat endpoint at Groq (vision to the Hugging Face router).
  Configure with environment variables, or `.env` at the project root: `GROQ_API_KEY`, `GROQ_TEXT_MODEL`,
  `HF_API_KEY`, `HF_VISION_MODEL`, and optionally `GROQ_BASE_URL` / `HF_BASE_URL`. Key values are never logged or
  returned; provider errors reach clients only as the stable codes `assistant_not_configured`, `llm_unavailable`
  and `llm_bad_output`.
- **How the SQL is confined.** The model sees a schema digest, not the data. Its SQL executes on the caller's
  already-authenticated connection — their database role, row-level security and column grants — inside a savepoint
  with `set local transaction_read_only = on` and a 5-second statement timeout, wrapped in a jsonb aggregation
  capped at 500 rows. Anything that is not a single SELECT/WITH is refused before reaching the database, so the
  assistant can never show more than its user could query by hand, and can never write.
- **Record creation stays client-side.** Ingestion only returns an extraction plus proposed REST calls
  (`POST /hr/expenses`, `POST /accounting/journal_entries` + journal lines, or `POST /purchasing/purchase_orders` + order
  lines); the browser runs them with the user's key and an `Idempotency-Key`, through the same permissions as
  any other screen.
- **AI usage.** Every provider call (SQL generation, answer summary, document ingestion; retries included) is
  logged in `core.llm_call` with the provider-reported token usage, latency and outcome. The gateway writes it
  through `core.llm_log` on a separate pooled connection in its own short transaction, so it survives the
  read-only savepoint and failed requests, and a logging failure never breaks the answer. A trigger prices each
  row from `core.llm_price` (per million input/output tokens; NULL cost when the price is unknown). The seeded
  prices were read from the providers' official pages — Groq's model page for `openai/gpt-oss-120b`, and
  OpenRouter's page for Llama 4 Scout, the provider the Hugging Face router actually used (Hugging Face passes
  provider rates through) — with `source_url` and `checked_on` on each row; administrators update them. Users see
  their own calls, administrators everyone's, on `/app/ai-usage`, which also shows the configured model names
  from `GET /assistant/config` (names only, never keys).

## Workflows

A workflow (`sql/19_workflow.sql`) says that a record of one entity goes through these steps, by these people, in this
order. It is started by hand from the record (`core.workflow_start`) or by an event (`trigger_topic`, e.g.
`sales.sales_order.confirmed`, with a condition on the record); `core.emit` starts and advances runs in the same
transaction as the business action, so nothing is polled.

- **Five step modes.** *manual*: a person does something and marks it done, optionally filling in `capture` fields
  (the type rules of custom fields). *action*: a person runs a named `@action` from the task, with the designer's
  parameter mapping (`$record.<col>`, `$record_id`, `$initiator`, `$feedback`, `$result.<step>`) completed by their own
  input; doing the action anywhere else completes the step too, through its event and condition. *automated*: the
  database runs the action, trusted. *wait*: the run pauses until a condition holds, re-checked on every event about the
  record, on a `wait_topic` from any record, on "Check now" and daily. *approval*: approve or reject with a comment;
  rejecting runs the `reject_action` and ends the run or goes back to an earlier step.
- **Assignees.** A role (the least-loaded holder in the run's company), the record's owner, that owner's manager, the
  manager of the record's employee, the initiator, or a named user; falling back to the initiator, the record owner and
  the workflow owner. `show_fields` are copied into the task when it is created, so an approver who may not read the
  record (private HR rows) still sees the facts. Due dates count working days on the assignee's calendar
  (`core.add_work_days`); overdue steps are flagged once a day and can escalate to the manager.
- **Attention and retry.** An automated step that raises is rolled back on its own; the run goes to *attention* with a
  task for the initiator, who retries it or completes it by hand. Deleting the record cancels its runs.
- **My work** (`/app/work`) lists the signed-in user's open activities, workflow tasks with their step and progress
  (`core.workflow_task`); the record page shows every run as a stepper with the current step's one affordance.
- **Designer.** `/app/workflows` is open to users with admin level in a domain, for that domain's entities. Steps are
  frozen while runs are active; `core.workflow_new_version` copies the definition and running runs keep their version.
  The assistant drafts a workflow from a sentence ("when an expense over 500 is submitted, the manager approves, then
  accounting posts it within two days") as a proposal the designer reviews before anything is created.
- **In the demo.** Northwind has four: *Large order approval* (orders above 10,000: stock reserved → sales manager →
  invoice created automatically → posted by accounting → paid → thank-you note), *Expense approval* (manager → accounting →
  reimbursed), *New-hire onboarding* (contract → IT equipment and access → first-week review) and *Month-end close*
  (reconcile → approved expenses posted → revalue open items → sign-off). Maria's My work holds an overdue order approval
  and an expense approval, Alex's the invoice and expense postings and the bank reconciliation, Hana's two contracts to
  prepare (one overdue), Sue's a failed "Create invoice" to retry; one order is already approved and waiting to be paid.
  The subsidiaries carry the definitions and start their own runs.

## Demo

`./demo.sh [db] [port]` loads the schema and `demo/seed.sql` — Northwind Trading with Belgian, French and UK
companies — creates an API key for each demo user and serves a landing page at `http://127.0.0.1:8080/` (the context, what the project sets
out to prove, and ten scenarios that each sign you in as the right user) and the browser client at `/app/`. Pick a
user to see the same data through their roles: Sam sees only their own orders, the portal customer sees no product
costs, the read-only agent can look but not act. `--demo` (which hands out those keys) refuses to start on anything
but a loopback address.
The content itself comes from `sql/17_demo.sql`: `demo.seed_company(blueprint)` provisions one company (legal entity,
localisation pack, users, modules, chatter, a year of back-dated history) from composable modules — `demo.seed_contacts`,
`seed_catalog`, `seed_people`, `seed_inventory`, `seed_crm`, `seed_sales`, `seed_purchasing`, `seed_accounting`,
`seed_hr_ops`, `seed_projects`, `seed_mfg`, `seed_pos`, `seed_web`, `seed_marketing`, `seed_workflows` — run in the dependency order
`demo.modules()` declares, every state change going through the action functions. The blueprint picks the country,
domains, scale, login prefix and optionally the product, customer and employee names, so a setup wizard can provision
a demo company for any sector in a couple of seconds (`demo` is not an API domain). The client includes an API playground at `/app/api` that runs requests as the signed-in user, and a live schema
explorer at `/app/schema` that renders every table, column, relation and row-security policy purely from
`/openapi.json` and the readable `core` tables.
Rebuild the client's CSS with `client/build.sh`.

## Bank reconciliation

Statements come in as files (`accounting.bank_statement_import`: camt.053, CODA, MT940, OFX, CSV, JSON, all parsed in
SQL) or from a PSD2 bank feed (`server/bank_feeds.py` only moves data; `accounting.bank_feed_record_sync` imports it).
`accounting.bank_match_suggestions` ranks the invoices, payments and matching rules each line could settle and explains
why; `accounting.bank_auto_reconcile` applies the unambiguous ones (also as a daily job); customer invoices get a
structured payment reference (Belgian OGM or ISO 11649 RF) when posted. The workspace's **Bank** screen is a thin head
over these actions.

## Help Docs

The product's documentation (the approach, how it is built, a guided onboarding checklist, guides for every area,
running the demo and the API) is served publicly at `/docs` (linked from the landing page footer) and inside the
workspace at `/app/help`, both rendered from the same Markdown pages in `client/public/docs/` (listed in
`manifest.json`) by `client/public/js/docs.js`, with instant search over every section. Every new feature is
documented there in the same change, with an entry in `client/public/docs/whats-new.md`.

## Setup wizard

`/app/setup` (the landing page's "Open the demo") lets a visitor describe their business; Groq (`GROQ_*`, JSON mode,
temperature 0) proposes a blueprint — company name, country among the packs, currency, the demo modules it needs with a
one-sentence rationale and, optionally, products, customers, suppliers and staff named for the sector — which the visitor
edits (domain chips resolve their prerequisites) before a **real** company is provisioned for them: `demo.seed_open`,
one `demo.seed_module` per module, `demo.seed_close`, then an API key per seat, each in its own transaction so the loader
shows real counts and timings. They pick a seat, sign in and land on a workspace scoped to their setup (sidebar,
dashboard tiles, a "Your setup" chip; "Show everything" lifts the scope), isolated from Northwind and every other visitor
by the same row-level policies. The company's blueprint and `expires_at` (24 h) sit in `core.company.settings -> 'demo'`;
the daily job `demo.purge_expired` deletes expired companies children-first through the foreign-key graph
(`sql/18_demo_wizard.sql`), or deactivates the company and its users (their keys stop working) if something cannot go.

The endpoints exist only with `--demo` (loopback only) and are deliberately not in the OpenAPI spec:
`GET /demo/setup` (modules, countries), `POST /demo/setup {description ≤ 1,000 chars, naming}` → validated blueprint,
`POST /demo/provision {blueprint}` → `{job_id}` (3 jobs at a time, one per address per minute),
`GET /demo/provision/{job_id}` → `{status, steps: [{code, label, count, ms, done}], result?}`. Model output is data: every
field is checked against `demo.modules()`, the packs and plain-text limits, and odd lists fall back to the Northwind
defaults (`naming_applied: false`). Provisioning uses `LEANERP_PROVISION_DSN` — a privileged connection (the demo
functions run in maintenance mode and write every schema) the gateway uses for nothing else; `demo.sh` sets it to the
database owner, and the default is the main DSN's host and database as the operating-system user. Logins get a random
prefix (`xyz_sam`), so visitors never clash. A failed job leaves the company deactivated.

## Simplified or not implemented

Matching everything a mature ERP suite does is not a claim this first pass can make. What it does is give
every functional area a home and implement the main flow of each. Known gaps, most important first:

**Accounting**
- Localisation packs exist for five countries (be, fr, lu, nl, gb); have an accountant review a pack before keeping
  statutory books. Taxes a tax regime does not map are kept as they are.
- VAT returns are computed in the official box layouts and exported (Intervat XML, the HMRC MTD return body, JSON
  for FR/LU/NL), but nothing is transmitted: filing is a manual upload or a connector outside the database. No EC
  sales list, Belgian annual client listing or Intrastat. The VIES check needs the EC service to be reachable.
- Statements place each account on one fixed line whatever its balance (an overdrawn bank account is not moved to
  liabilities). Depreciation follows calendar years; assets cannot be split, revalued or paused.
- E-invoices (Peppol BIS 3 UBL, Factur-X CII XML) and SEPA files (pain.001, pain.008, EUR only) are generated and
  queued, not sent: an access point or bank connection lives outside the database. The Factur-X XML is not embedded
  in the PDF. Reminder e-mails are queued as deliveries.
- OSS skips taxes included in the price; the EUR 10,000 threshold is checked daily, so the sale that crosses it keeps
  the seller's VAT. Sales and purchase order lines round tax per line; global rounding applies on invoices.
- Consolidation matches accounts by code and needs the parent's rates for every subsidiary currency.
- Bank feeds go through one PSD2 provider (Enable Banking) and need its credentials on the server
  (`ENABLEBANKING_*`); they sync on demand or from an external scheduler calling the sync endpoint. Statement import
  reads camt.053, CODA, MT940, OFX, CSV and JSON; CODA information records and MT940's uncommon `:86:` layouts are not
  parsed. Suggestions scan every open item of the company, which slows down on very large ledgers.

**Inventory and manufacturing**
- FIFO costing is valued as average cost. Perpetual valuation posts a single valuation/variation entry per stock movement
  (no interim received-not-billed accounts, no price-difference entries on bills).
- Push rules, multi-step warehouse routes (2/3-step receipt and delivery), dropshipping and inter-warehouse
  resupply have tables and a rule engine for pull/buy/manufacture, but warehouses are created with one-step
  routes only; other routes must be configured as rule rows and are untested.
- Kits are expanded inside BoMs but not when a kit is sold. Subcontracting has columns only.
- Packages are recorded on stock levels and movement lines; there is no "put in pack" operation or package-level reservation.
- No capacity planning/scheduling of work orders against calendars.

**Sales, POS, web**
- Loyalty: codes, discounts, free products, gift cards and point accrual work; buy-X-get-Y and
  multi-reward selection do not.
- Combo products and optional products have structure but no pricing logic.
- POS has no cash in/out during a session and no kitchen-display routing beyond `prep_state`.
- The website stores content; rendering, the page builder, themes and SEO tooling are front-end work.
- Online payment providers are a configuration table; provider protocols are outside the database.

**HR**
- Overtime is "hours beyond schedule per day"; configurable overtime rules are not implemented.
- Accrual plans are simplified; carry-over at year end is stored but not executed.
- Payroll is out of scope, as are helpdesk, subscriptions, shift planning, e-signature, document management, a
  low-code studio.

**Platform**
- Column restrictions cover the columns they name. Values derived from a restricted column by an action — a price
  from a cost-based price-list rule, a BoM cost for someone allowed to compute it — are the action's to give; a test
  checks that no action returns a column under a restriction. Cost copies are listed explicitly in
  `99_finalize.sql`; a new table that copies a cost needs its own rule.
- Sending e-mail/SMS, rendering PDFs, fetching mail, delivering webhooks, fetching exchange rates and running
  `core.job` on a timer are worker processes that read the queue tables; they are not included.
- API key scopes are stored but not enforced by the gateway; the first company and administrator are created in SQL.
- Translations are stored (`core.translation`) but list endpoints do not yet substitute them.
- Lead scoring (predictive probability) and record merging are absent. Search fields are configured for the main
  entities only (`core.search_field`).
- Tested at smoke-test level only (396 SQL assertions and some 84 API checks on small datasets): no load,
  concurrency or data-migration testing has been done.

## Extending

Add a table starting with `LIKE core._base INCLUDING ALL`, comment it, re-run `select core.apply_conventions()`,
re-run `tools/gen_openapi.py`. Add a `deleted_at timestamptz` column to give it a trash, and `core.search_field`
rows to make it searchable. Add an operation by writing a function whose comment starts with `@action`.

## PDF documents

Customer invoices, credit notes and vendor bills (`accounting.journal_entry`), quotations / order confirmations
(`sales.sales_order`), purchase orders (`purchasing.purchase_order`) and delivery slips (`inventory.transfer`,
quantities only — never prices) download as A4 PDFs from `GET /{domain}/{resources}/{id}/pdf` and from the
record page's download button. Rendering is a pinned standalone [Typst](https://typst.app) binary — no pip or
npm dependency; fetch it once with `tools/get-typst.sh` (sha256-verified, like the client's Tailwind binary;
without it the endpoints answer 503 `pdf_unavailable`). Templates live in `reports/*.typ`; the data each one
receives comes from one STABLE SQL function per entity (`sql/15_reports.sql`) that runs as the caller, so
row-level security decides who can download what and restricted columns (costs) are never read.
