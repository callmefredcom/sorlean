# How it is built

SORlean is a PostgreSQL schema loaded from plain SQL files, a generic gateway that turns HTTP into queries and action calls, and a generated OpenAPI contract that every client renders from.

## The shape of the system

```text
  heads (replaceable, no rules inside)
  ┌────────────────┐ ┌──────────────┐ ┌────────────┐ ┌────────────┐ ┌────────────┐
  │ browser client │ │ storefront   │ │ AI         │ │ agents,    │ │ your next  │
  │ /app/          │ │ storefront/  │ │ assistant  │ │ curl       │ │ app        │
  └───────┬────────┘ └──────┬───────┘ └─────┬──────┘ └─────┬──────┘ └─────┬──────┘
          └─────────────────┴───────┬───────┴──────────────┴──────────────┘
                     HTTP + API key │  /openapi.json (generated)
                  ┌─────────────────▼──────────────────┐
                  │ gateway: server/sorlean_api.py     │
                  │ begin_request -> SET LOCAL ROLE    │
                  │ one query or one action -> COMMIT  │
                  └─────────────────┬──────────────────┘
                                    │ as erp_api (or a profile role)
  ┌─────────────────────────────────▼─────────────────────────────────┐
  │ PostgreSQL: tables · constraints · triggers · @action functions   │
  │ RLS policies · column grants · audit · trash · search · events    │
  └───────────────────────────────────────────────────────────────────┘
```

## The whole schema on one map

Every table and view of the default schema, grouped by domain. Drag to pan, scroll or pinch to zoom, hover a table to see what it references (solid lines) and what references it (dashed lines), click it for its columns, and press **Full screen** to use the whole window. The map is drawn from the public `/openapi.json`, so it is always the schema that is actually running.

:::schema-map
:::

The same schema as text, one page per domain with every table, field and action and the meaning of each: the [schema reference](/docs/schema), rendered from the generated contract.

## The SQL files, in load order

`load.sh` creates the database and runs every `sql/[0-9]*.sql` file in name order, stopping at the first error. Each domain is a PostgreSQL schema of the same name.

| File | What it adds |
|---|---|
| `00_core.sql` | The kernel: `core._base`, parties, companies, users, roles and grants, sequences, custom fields, search fields, field permissions, attachments, audit log, events and hooks, jobs, idempotency keys, trash, units, currency rates, working calendars |
| `01_comms.sql` | Messages, followers, activities, templates, channels, calendar, ratings, for any record |
| `02_catalog.sql` | Products, variants, attributes and options, price lists and price rules, supplier prices |
| `03_accounting.sql` | Accounts, journals, journal entries and lines, taxes, tax regimes, payments, reconciliation, analytics, reports |
| `04_crm.sql` | Sales teams and leads |
| `05_inventory.sql` | Warehouses, locations, transfers, stock movements, stock levels, lots, supply routes and rules, carriers |
| `06_sales.sql` | Quotations and sales orders, quote templates, loyalty and coupons |
| `07_purchasing.sql` | RFQs, purchase orders, agreements |
| `08_mfg.sql` | Bills of materials, production and work orders, repair, maintenance |
| `09_hr.sql` | Employees, contracts, time off, attendance, expenses, recruitment, fleet, lunch |
| `10_project.sql` | Projects, milestones, tasks, timesheets |
| `11_pos.sql` | Registers, sessions, sales and payments, restaurant floors |
| `12_web.sql` | Sites and pages (draft/publish, versions, scheduled publishing), visitor tracking, shop with cart checkout and reminders, blog, forum with enforced karma, courses, surveys |
| `13_marketing.sql` | Campaigns, mailing lists, mailings with A/B subject tests and proofs, tracked links, events with configurable reminders |
| `14_localisation.sql` | Localisation packs, tax regime detection, VAT checks, address formats, API keys, request setup, idempotency |
| `15_reports.sql` | One read-only data function per printable document |
| `16_llm.sql` | Language-model prices and the usage log |
| `17_demo.sql`, `18_demo_wizard.sql` | The demo data generator and the setup wizard's purge |
| `19_workflow.sql` | Workflow definitions, steps, runs and tasks |
| `20_statements_close.sql` | Statutory balance sheet and profit and loss, fiscal years, year-end closing and reopening |
| `21_vat_return.sql` | VAT returns in the official box layouts, filings with a tax lock, Intervat and MTD exports |
| `22_assets_deferrals_budgets.sql` | Fixed assets and depreciation, deferred expenses and revenue, budgets against actuals |
| `23_collections_payments_einvoicing.sql` | Payment reminders, SEPA credit transfers and direct debits, Peppol and Factur-X e-invoices |
| `24_tax_consolidation.sql` | Cash-basis VAT, early-payment discounts, global rounding, One-Stop Shop, group consolidation |
| `25_bank_import.sql` | Bank statements imported from camt.053, CODA, MT940, OFX, CSV and JSON |
| `26_bank_matching.sql` | Structured payment references, explained match suggestions, automatic reconciliation, matching rules |
| `27_bank_feeds.sql` | PSD2 bank feeds: consent, sync and error states |
| `28_signin.sql` | Magic-link sign-in: single-use, hashed, rate-capped tokens exchanged for a session |
| `29_storefront.sql` | The public website's contract: token-gated reads and writes for a public site head (pages, shop, cart, checkout, payment, order status, blog, jobs, contact form to CRM) |
| `30_plant_floor.sql` | The shop floor around manufacturing: plants, lines and shifts, downtime with reasons, output and scrap per operation, OEE and the live floor view |
| `31_barcodes.sql` | Scanning: one lookup for barcodes, SKUs and lots, picking transfers and counting locations by scan, in-store barcodes, label data |
| `32_media.sql` | Attachment slots, public media, storage purge |
| `33_operations.sql` | Webhook deliveries, the mail queue, `ops_status`, `check_invariants` |
| `34_hub.sql` | The pages for companies' enquiry form, landing in CRM |
| `90_reference_data.sql` | Countries, currencies and languages (generated) |
| `99_finalize.sql` | `core.apply_conventions()`, column grants, seed roles, field restrictions, jobs |

Every business table starts with `LIKE core._base INCLUDING ALL`, which gives it `id`, `created_at`, `updated_at`, `created_by`, `updated_by` and an `extra jsonb` column for custom fields.

## Conventions applied by core.apply_conventions

`99_finalize.sql` ends by calling `core.apply_conventions()`. It reads table and column names, flags in table comments (`| flags: audited, private, internal`) and tags in column comments, and attaches the cross-cutting behaviour to every table. It is idempotent: run it again after every migration.

- **Touch.** `updated_at` and `updated_by` are maintained by a trigger.
- **Audit.** Tables flagged `audited` get a trigger writing `{column: [old, new]}` into `core.audit_log`. Secret columns and columns tagged `[no-audit]` are never logged.
- **Action-only guards.** A column tagged `[action-only]` gets a trigger that refuses any change made outside an action function (`action_only`).
- **Custom fields.** Keys written to `extra` must be declared in `core.custom_field` with a type; undeclared keys and wrong types are refused.
- **Trash.** A `deleted_at` column turns `DELETE` into "move to the trash"; unique indexes are rebuilt to ignore trashed rows; `core.purge_trash()` removes rows older than `trash_retention_days` (30 by default).
- **Search.** Rows of `core.search_field` become a generated, accent-blind `search_vector` column with a GIN index.
- **Polymorphic links.** Tables with `(entity, entity_id)` are checked against real tables, and deleting a record removes its messages, activities, attachments, tags and translations.
- **Indexes** on foreign keys that cascade or are commonly filtered.
- **RLS policies.** Row-level security is enabled on every table, with select, insert, update and delete policies generated from `core.role_grant`: company scoping on `company_id`, the `own` scope on `owner_id` (or the employee), the `party` scope for portal users, child tables visible through their parent, attached rows visible only through the record they hang on. The same predicates are stored in `core.rls_rule`.
- **Function rights.** Functions that change data run with definer rights and a pinned `search_path`; only functions documented as `@action` stay executable by the API role.

A table without a comment makes the function fail, so nothing reaches the API undocumented.

## Actions, trust brackets and the guard

An action is a SQL function whose comment starts with `@action`. It is declared with `SET app.action = 'on'`, which is what lets it change action-only columns. Its first move is a check against the caller: `core.require(domain, level)` for a domain right, or `core.require_row(entity, id, level)`, which evaluates the very predicate of the table's RLS policy for that one row. Then it works with definer rights across domains: confirming a sales order creates and reserves the delivery even when the salesperson has no inventory write access.

When an action calls another action, it brackets the call with `core.trust_begin()` and `core.trust_end()`. The inner action sees `core.is_trusted()` and skips its own caller check. The bracket lives in an unlogged table only definer functions can write, keyed by the current transaction, so a caller cannot fake it, and an exception rolls it back with everything else.

## Events, hooks and jobs

`core.emit(topic, entity, id, payload)` is how domains talk without hard dependencies. In one call, inside the business transaction, it:

1. writes an outbox row in `core.event` (topics read `schema.table.event`, such as `sales.sales_order.confirmed`);
2. runs the in-database hooks registered in `core.hook` for that topic, trusted (project creates tasks and marketing registers attendees when an order is confirmed; HR marks an expense paid when its bill is paid);
3. starts and advances workflows (`core.workflow_on_event`);
4. sends `pg_notify` on the channel `erp_event` for listeners outside the database.

`core.event_topics()` lists every topic the system emits. Scheduled work lives in `core.job` (replenishment, leave accrual, scheduled posting, contract expiry, trash and idempotency-key purges, workflow escalation). `core.run_due_jobs()` runs whatever is due. A service started by `server/bootstrap.py` (Railway) calls it every `SORLEAN_JOBS_EVERY` seconds on the owner connection, one worker at a time under an advisory lock; anywhere else, call it from pg_cron or any external ticker.

## The gateway

`server/sorlean_api.py` is a WSGI application with no per-resource code. At start-up it reads the catalog the same way the spec generator does. Per request, on a pooled connection:

1. `select core.begin_request(key, companies)` authenticates the API key, checks the requested companies (`X-Company-Ids`), sets `app.user_id` and `app.company_ids`, and returns the user's field restrictions and database role. It is pipelined with `SET LOCAL ROLE erp_api` in one round trip.
2. If the user may use restricted columns, the request switches to a **profile role** that holds exactly those column privileges.
3. It runs the generic query or `select schema.action(...)`, maps errors to problem responses (`ERP01` business errors to 422 or 404, `42501` to 403, unique and foreign-key violations to 409), and commits.

**Shared state, never business data.** `server/kv.py` holds what the gateway's processes must share and what must expire on its own: rate-limit counters, browser sessions (an `sorsess_` token standing for an encrypted API key), and short caches of slow outside lookups (the bank feed provider's bank list for an hour, VIES answers for 15 minutes). It uses Redis when `REDIS_URL` is set, and an in-process store otherwise. Nothing in it is a record: flush Redis and users sign in again, but no data is lost. Rules, permissions and history stay in PostgreSQL.

The gateway logs in as `erp_gateway`, a role with no privileges of its own. Lists use **keyset cursors** (the last row's sort values plus its id), so pages stay stable while data changes. Filters use one JSON grammar (`eq ne gt gte lt lte in like ilike is_null contains overlaps`, nested with `and`, `or`, `not`), the same grammar workflow conditions compile in SQL. An `Idempotency-Key` is claimed in the database before the work runs, so a concurrent retry waits for the first call and replays its response. Details are in [Using the API](/docs/api).

## The generated contract and the generic client

`tools/gen_openapi.py` reads the live catalog and writes `openapi/sorlean.yaml` (every domain), `openapi/domains/<domain>.yaml` (one self-contained spec per domain) and `openapi/ACTIONS.md` (a one-line index of the actions). Tables become resources, views become read-only resources, `CHECK` lists become enums, comments become descriptions, foreign keys become `x-references`, action-only columns are marked `x-changed-by: action`, and each `@action` becomes `POST /{domain}/actions/{name}` with `x-sql-function`.

The browser client fetches `/openapi.json` once and builds its whole model from it: resources, labels, field kinds, references to expand, which columns are locked, which actions exist. It is vanilla JavaScript modules with no build step, styled with Tailwind compiled by a pinned standalone binary (`client/build.sh`). Its colour tokens, type scale and components are shown live, with their code, on the [design system](/design-system) page.

## PDF documents

Invoices and bills, quotations and orders, purchase orders, delivery slips and payment reminder letters download from `GET /{domain}/{resources}/{id}/pdf`. Each comes from one `STABLE` SQL function in `15_reports.sql` (`accounting.document_data`, `sales.document_data`, `purchasing.document_data`, `inventory.document_data`) that runs as the caller, so RLS decides who may print what and restricted columns are never read. The JSON goes to a pinned Typst binary (`tools/get-typst.sh`) with the templates in `reports/*.typ`. Without the binary the endpoint answers 503 `pdf_unavailable`.

## Tests

`./test.sh mydb` runs every suite and fails when any of them does; `./test.sh mydb sql` is the quick loop, and `./test.sh mydb upgrade,browser` runs the suites named (sql, units, e2e, upgrade, concurrency, integration, alive, browser). On every push the same suites run in four jobs at once (`.github/workflows/test.yml`), so a push is judged in the time of the longest, followed by a check that the figures and the contract the repository quotes are the ones the run measured.

- **SQL assertions.** `tests/01…41_*.sql`, on a freshly loaded schema: accounting, supply chain, manufacturing, HR and projects, retail and web, security, multi-currency, multi-country, platform conventions, workflows, closing, VAT, assets, collections, taxes, banking, sign-in, website, storefront, users, plant floor, barcodes, media, key scopes, delivery, blockers, activity, the Inventory to GL acceptance test, ledgers, hash chains, agents, stock journals and supply routes.
- **End-to-end.** `tests/e2e_api.py` loads a fresh database, starts the gateway as `erp_gateway` and drives quote-to-cash over HTTP as AI agents with API keys. Every response is validated against `openapi/sorlean.yaml` with a JSON Schema validator, so the contract and the server cannot disagree unnoticed.
- **The client in a browser.** `tests/browser.py` loads the demo, starts the gateway with the demo's seats and clicks through it in Playwright's Chromium as the demo users: company labels and the company switcher, edits that survive a reload, read-only screens with their locks. Any console error or response of 400 or above fails it.
- **Upgrades, contention, integrations, the living company.** `tests/upgrade.py`, `tests/concurrency.py`, `tests/integration.py` and `tests/alive.py`, described in [Extending](/docs/extending#add-tests); `tests/*_unit.py` test the transports without a network.
