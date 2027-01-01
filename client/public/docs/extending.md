# Extending SORlean

You extend SORlean in SQL: a table, a function or a row in a configuration table. Follow the conventions below and the security, audit trail, trash, search, API and contract all follow without extra code.

## The workflow in one list

1. Write the change as SQL: a new `sql/NN_*.sql` file, or an addition to the domain file it belongs in.
2. Write the migration that brings an existing database to the same schema: `migrations/NNNN_<what>.sql` ([Upgrade safely](/docs/upgrades#write-a-migration)).
3. Run `select core.apply_conventions();` to attach triggers, indexes, row-level security and grants.
4. Regenerate the contract with `tools/gen_openapi.py`, and check it with `tools/contract_check.py`.
5. Restart the API server: it reads the catalog at start-up.
6. Add tests, then document the feature in these Help Docs.

`core.apply_conventions()` is idempotent; run it after every migration. `load.sh` loads the files in `sql/` in name order, and `sql/99_finalize.sql` runs it at the end of a full load.

## Add a table

Put the table in the schema of its domain (`crm`, `sales`, `inventory` ...): the schema is the domain that row-level security and role grants work with.

```sql
create table crm.competitor (
  like core._base including all,
  name       text not null,
  website    text,
  threat     text not null default 'medium' check (threat in ('low','medium','high')),
  company_id bigint default core.company_id() references core.company,
  owner_id   bigint references core.app_user,
  deleted_at timestamptz
);
comment on table crm.competitor is 'A company we meet in deals, tracked for win/loss analysis. | flags: audited';
comment on column crm.competitor.threat is 'How often we lose deals to them.';
comment on column crm.competitor.deleted_at is 'When the row was moved to the trash (server set). NULL = live.';

insert into core.search_field (entity, field, weight, position) values
  ('crm.competitor', 'name', 'A', 1), ('crm.competitor', 'website', 'C', 2);

select core.apply_conventions();
```

What each convention gives you:

- **`like core._base including all`** adds `id`, `created_at`, `updated_at`, `created_by`, `updated_by` and `extra` (custom fields). The server maintains them.
- **A table comment is required.** `apply_conventions()` refuses tables without one. The text becomes the resource's description in the contract. The suffix `| flags: ...` switches behaviour on: `audited` (changes go to `core.audit_log`), `private` (rows are read with the same scope as they are written, as for employees), `internal` (no API access at all; only definer functions touch it).
- **Column comments** become field descriptions. `[action-only]` makes a column changeable only inside an action (a direct write returns 422 `action_only`, and the comment is the hint). `[no-audit]` keeps a column out of the audit log. A comment containing "server set" or "server computed" makes the field read-only in the API, and "never returned by the API" marks a secret.
- **Enumerations** are `text` with `check (col in (...))`; they become enums in the contract.
- **`company_id`** makes the row belong to one company, filtered by the request's companies. Default it to `core.company_id()`, the active company.
- **`owner_id`** makes the row someone's responsibility, which is what the `own` permission scope filters on.
- **`deleted_at`** turns DELETE into a move to the trash, adds trash and restore to the API, and makes unique indexes leave trashed rows out. Use a unique index, not a `UNIQUE` constraint, on a table with a trash.
- **`core.search_field` rows** become a generated, accent-blind `search_vector` with a GIN index, used by `q` and by the `search` action. The field at the lowest position is the label in search results.
- **References** are plain foreign keys; they become `x-references` and can be expanded with `expand=`. Generic links to any row use the pair `entity` (`'schema.table'`) + `entity_id`, and follow the visibility of the row they point to.
- **Arrays of ids** (`bigint[]`, named `*_ids`) cannot have a foreign key. The generator infers the table from the name (`tax_ids` → `accounting.tax`); when the name does not say it, end the column comment with `[references schema.table]`. Screens then offer a picker with names instead of numbers.
- **Scan boxes**: an action whose arguments are a record's id and a `code` (like `inventory.transfer_scan(p_transfer_id, p_code, p_quantity)`) is shown as a scan box on that record's page, for a barcode scanner and the camera, instead of a menu item. Return `{message}` and the box shows it after each scan. An action ending its comment with `[labels]` and taking `*_ids` of a table returns label data; screens offer **Print labels** for those records (see `catalog.product_labels`).
- **Field labels** come from the column name: `vat_label` reads *VAT label*, `tax_ids` *Taxes*, a flag `is_stocked` *Stocked*. When that reads badly, end the column comment with `[label: …]`, e.g. `comment on column pos.payment.is_change is 'Cash handed back. [label: Change given]';`. The marker becomes `x-label` in the specification and never shows in the description. The same marker names an action whose name would read badly: `[label: E-invoice (Peppol)]` at the end of the comment of `accounting.einvoice_ubl` is what the record's menu and the action dialog show instead of *Einvoice ubl*.

A child table with a `NOT NULL ... ON DELETE CASCADE` reference to its parent, such as order lines, is visible exactly when its parent is.

## Add an action

An action is a PL/pgSQL function whose comment starts with `@action`. It becomes `POST /<schema>/actions/<function name>`, with the parameters (without their `p_` prefix) as the JSON body.

```sql
create function crm.competitor_mark_threat(p_competitor_id bigint, p_threat text) returns text
language plpgsql set app.action = 'on' as $$
declare c crm.competitor;
begin
  perform core.require_row('crm.competitor', p_competitor_id, 'write');
  select * into c from crm.competitor where id = p_competitor_id for update;
  if p_threat not in ('low','medium','high') then
    perform core.fail('threat_invalid', format('unknown threat level %s', p_threat), 'Use low, medium or high.', 'threat');
  end if;
  update crm.competitor set threat = p_threat where id = c.id;
  perform core.emit('crm.competitor.threat_changed', 'crm.competitor', c.id, jsonb_build_object('threat', p_threat), c.company_id);
  return c.name;
end $$;
comment on function crm.competitor_mark_threat(bigint, text) is '@action Change how dangerous a competitor is. Returns its name.';
```

The rules:

- **`set app.action = 'on'`** in the declaration. Only then may `[action-only]` columns change, and the setting is scoped to the call.
- **Check first.** Call `core.require_row(entity, id, level)` for the main row: the same predicate as the row-level security policy, answering `not_found` whether the row is missing or hidden. Use `core.require(domain, level)` for actions without a main row. Then the action does its work with definer rights, so it can reach across domains: `apply_conventions()` makes every data-changing function `security definer` and leaves only `@action` functions callable by the API role.
- **Fail with a code.** `core.fail(code, message, hint, field)` becomes 422 with that `code`, `detail`, `hint` and `field` (404 when the code is `not_found`). Pick a stable snake_case code that names the rule, like `order_not_quotation` or `credit_limit`, and say in the hint how to recover.
- **Calling another action** goes inside `core.trust_begin()` / `core.trust_end()`, so the inner action acts on your caller's behalf without checking again.
- **Read-only actions** are declared `stable`. They run as the caller, so row-level security applies to what they return, and the contract marks them `x-read-only`.

### Say which records an action applies to

End the action's comment with the states it accepts, one clause per column, separated by semicolons:

```sql
comment on function accounting.register_payment(bigint[], bigint, numeric, date, text) is
  '@action Register a payment against posted invoices or bills ... [when state in (posted); payment_status in (not_paid, partial)]';
```

The contract publishes it as `x-when` (and removes it from the description), and the record page only offers the action on records that match, so people never see a button that is bound to fail. The function keeps its own checks: `x-when` is guidance for clients, not security.

### Parameters with a fixed set of values

When a parameter only takes a few values (a format, a report kind, a target state), type it with a domain that lists them. The contract then publishes an `enum`, and every client offers a dropdown instead of a free text box:

```sql
create domain accounting.vat_file_format as text check (value in ('intervat_xml', 'hmrc_json', 'json'));
comment on domain accounting.vat_file_format is 'Export format of a VAT return.';

create function accounting.vat_return_file(p_vat_filing_id bigint, p_format accounting.vat_file_format default null) ...
```

A value outside the list is refused before the function runs (`check_violation`), so the function body can rely on it.

## Events and hooks

`core.emit(topic, entity, entity_id, payload, company_id)` writes a row in `core.event`, runs in-database hooks, starts and advances workflows, and sends a `NOTIFY` on channel `erp_event`, all in the action's transaction. Topics read `domain.entity.verb`, such as `sales.sales_order.confirmed`. Emit with a literal topic: the `event_topics` action finds topics in function sources, and workflow triggers are checked against that list.

To react to an event in another domain without a hard dependency, register a hook. The handler takes `(entity_id bigint, payload jsonb)` and runs inside the trust bracket:

```sql
create function marketing.on_competitor_threat(p_id bigint, p_payload jsonb) returns void language plpgsql as $$
begin
  -- react here
end $$;
insert into core.hook (topic, handler) values ('crm.competitor.threat_changed', 'marketing.on_competitor_threat');
```

Outside the database, consumers poll `GET /core/events`; see [Using the API](/docs/api#companies-idempotency-and-events).

## Private add-ons

Code you keep out of this repository (your own dashboards, integrations or reports) can run inside the gateway as an add-on: a folder `addons/<name>/` with an `addon.py` whose `setup(gateway, api)` returns an object with any of:

- `route(req, parts)`: answer a request, as `(status, body, content type, headers)`, or return `None` to let the gateway carry on. It sees every request first, so it should return `None` quickly for paths that are not its own. A route that reads or writes business data answers through `gateway.api_call(req, parts, fn)`: the gateway authenticates the caller's API key or session token, counts its rate limits and failed keys, takes on the caller's database role (read-only for the demo's showroom seats), then runs `fn(cur, ident)` in the request's transaction as that caller; `fn` returns `(status, body)`, and a database refusal becomes the usual problem response. Never call `core.begin_request` or switch roles yourself.
- `event(kind, actor, ok, detail)`: platform events as they happen: `signin` (who, by key or e-mail link, a demo seat or not), `proposal` (a setup-wizard proposal, with the description the visitor typed), `provision` (a company created or failed) and `ai` (one language-model call, with tokens). A failing add-on is logged and never breaks the request.
- `head`: script URLs the gateway adds to every HTML page it serves.

An add-on's own Python packages go in `addons/<name>/requirements.txt`, which `server/bootstrap.py` installs with pip at start, so they never enter this repository's requirements. An optional `addons/<name>/prepare.sql` runs as the database owner on every start (`server/bootstrap.py`, `demo.sh`); put the add-on's own tables in their own schema, which a demo rebuild leaves alone. `addons/` is ignored by git. On a hosted deployment, `SORLEAN_ADDONS=owner/repo[@ref]` downloads add-ons from GitHub at start, with `SORLEAN_ADDONS_TOKEN` (a fine-grained token that may only read those repositories) for private ones; a failed download is logged and the server starts without it. A repository that holds several add-ons in its own `addons/` folder (the layout of a client's repository) installs each of them.

## Add-ons with their own schema

An add-on that adds business rules keeps them in SQL, in its own schema, with its own versioned migrations in `addons/<name>/migrations/NNNN_<what>.sql`. `server/bootstrap.py` applies them after SORlean's own, all pending ones in one transaction, recorded per add-on in `public.sorlean_addon_migration`, under the same rules: in order, never edited once applied. `demo.sh` applies them too.

To keep working across SORlean upgrades, an add-on uses SORlean only through its public surface and never alters SORlean's objects:

- its own tables, with foreign keys to SORlean's rows;
- SORlean's actions, `core.fail` for refusals, `core.require_row` and `core.perm_scope` for permissions, `core.emit` for its own events;
- rows in `core.hook` to react to SORlean's events, in the same transaction. A hook that raises refuses the action that emitted the event, and rolls it back.

An add-on that altered a SORlean table or function would make the next upgrade refuse: the upgrade compares SORlean's schema with a fresh install's.

`examples/addons/order_approval/` is a complete example: an order above its company's threshold cannot be confirmed until a sales manager approves it (`approval_required`, then `POST /approval/orders/{id}/approve`). `tests/upgrade.py` installs it on the previous release, uses it through that release's gateway, upgrades SORlean, and uses it again through the new one.

### Tables of your own, secured like SORlean's

An add-on's tables are written like SORlean's own, and one call at the end of the migration secures them:

```sql
create schema workshop;
comment on schema workshop is 'Jobs on customers'' machines.';

create table workshop.job (
  like core._base including all,
  company_id  bigint not null default core.company_id() references core.company,
  owner_id    bigint default core.uid() references core.app_user,
  customer_id bigint references core.party,
  title       text not null,
  state       text not null default 'open' check (state in ('open', 'done')),
  deleted_at  timestamptz
);
comment on table workshop.job is 'A job on a customer''s machine. | flags: audited';
comment on column workshop.job.state is 'open, then done (workshop.job_close). [action-only]';

select core.apply_extension_conventions('workshop');
```

`core.apply_extension_conventions('<schema>')` does for that schema what `core.apply_conventions()` does for SORlean's: the `updated_at` and audit triggers, the trash for a table with `deleted_at`, the guard on `[action-only]` columns, custom fields in `extra`, foreign-key indexes, row-level security with its four policies, and the grants. It is idempotent: end every migration of the add-on with it. A deployment runs it again at each start, so the tables follow the conventions of the SORlean version it runs.

**Who reads and writes the rows.** The schema's name is a permission domain of its own:

- A row belongs to the company in `company_id`, and a request sees the rows of its own companies only.
- A role reads or writes the rows once it holds a grant on that domain (`core.role_grant`, domain `workshop`, level `read` or `write`, scope `all`, `own` or `party` as for any domain). Without a grant a role sees nothing: a new extension is the administrators' until they share it.
- A role with a grant on every domain (`*`) has it here too: administrators read and write, the read-only agent role reads.
- Administrators give a role access on the **Custom** screen ("Who may use it") or with `POST /core/role_grants`. Roles are every company's, so this takes an administrator who works in all of them.
- A child table (a `NOT NULL` foreign key with `ON DELETE CASCADE` to a parent, and no `company_id` of its own) is read with its parent row and written by whoever may change it.
- A table without `company_id` and without such a parent is refused, since every company would read it; the flag `shared` says that is intended.

The table flags are SORlean's: `audited`, `append-only` (written by the database alone), `private` (reading takes `write`), `internal` (no API access), plus `shared`, and `manual` for a table whose add-on writes its policies and grants itself (the call leaves it as it is). A column whose comment says "never returned by the API" is not readable. A view is made `security_invoker`, so it shows a caller the rows they may see. A function that changes data runs with definer rights; only those whose comment starts with `@action` are callable, and each checks its caller first with `core.require_row('workshop.job', p_job_id, 'write')`, which applies the same rule as the policies. The name cannot be one of the gateway's own paths (`api`, `app`, `docs` and the like): the call says so.

**What it becomes.** A schema secured this way is a domain like SORlean's own:

| Where | What you get |
|---|---|
| API | `/workshop/jobs` and `/workshop/jobs/{id}` with filters, `fields`, `order`, `expand`, create, change, trash and restore; `POST /workshop/actions/job_close` |
| Contract | A deployment generates its own contract at start: SORlean's, plus the extension as a domain. `/openapi.json` and `/openapi/domains/workshop.json` describe it; the contract in this repository stays SORlean's alone |
| Web client | On **Custom**, click a row or focus it and press **Enter** to open its record when available. Choose **Open** for the full list. The record shows related rows, messages, files, history and available actions. |
| MCP | `describe`, `list`, `get`, `create`, `update` and `action` take it like any domain |

Field permissions (`core.field_permission`) apply to SORlean's own tables; an extension hides a column with "never returned by the API" in its comment. `tests/44_extensions.sql` shows every rule above with its refusals.

### What the gateway serves for it

A schema the API role may use beside SORlean's own is an **extension**, and the gateway serves it without any Python in the add-on:

| Request | What it does |
|---|---|
| `GET /extensions` | Each extension with the actions the caller may run (arguments, which are required, read-only or not) and the tables and views the caller may read (columns with their comments) |
| `POST /extensions/{extension}/actions/{name}` | Runs the action as the caller, in one transaction, with the arguments as the JSON body. Refusals are problems with the action's own code, and `Prefer: dry-run` answers and rolls back |
| `GET /extensions/{extension}/tables/{table}` | The rows the caller may see, newest id first, with `limit` and `offset` |

So the migration is the whole add-on:

- `grant usage on schema <name> to erp_api` makes the schema an extension.
- A function whose comment starts with `@action`, executable by `erp_api`, is one of its actions. It checks its caller first (`core.require`, `core.require_row`), as SORlean's own do.
- A table is served once row-level security is on, with its policy and a `select` grant; a view once it is `security_invoker`. `core.apply_extension_conventions` writes all of that (the section above); an add-on that writes its own policies instead is served here read-only, and its rows are written through its actions.

The same routes are behind the [MCP server](/docs/mcp)'s tools (`domains` names the extensions, `describe`, `action` and `list` take them) and the web client's **Custom** screen, which appears in the sidebar when the installation has an extension: each action opens as a form built from its arguments, each table shows its rows. `GET /extensions` lists an extension the conventions secured for the roles granted it, with `managed: true` and each table's resource `path`.

### A front end of its own

An add-on can ship the interface too. Static files in `addons/<name>/public/`, with an `index.html`, are served at `/heads/<name>/`, from the same origin as the API: the page calls the API directly with the caller's key, under the same content security policy as the web client (scripts, styles and fonts from the installation itself, no CDN). It is a head like any other: it holds no rule, and the database answers it exactly as it answers the web client, an agent or `curl`.

The [showcase on sorlean.com](https://sorlean.com/showcase) runs sample companies built this way, each with its own rules and its own front end; their SQL, tests and pages are in [sorlean-showcase](https://github.com/callmefredcom/sorlean-showcase).

`GET /heads/index.json` lists the front ends an installation serves. An add-on describes itself in `addons/<name>/showcase.json` (`name`, `business`, `tagline`, `rules`, `adds`, `card`, `source`), and that description is what the list returns.

On a demo installation an add-on can also bring a sample company: `addons/<name>/demo.sql` runs as the database owner after the add-on's migrations, on every start, so it is written to add nothing the second time. Such an add-on keeps its tables in the schema of its own name; when the demo is rebuilt, that schema is dropped and its migrations are applied again. The seats `showcase.json` names (`seats`: `login` and `description`) are handed to the front end by `GET /demo/users?showcase=<name>` and stay out of the demo's sign-in list. On a public demo they are showroom seats with one difference: a write sent with `Prefer: dry-run` runs, answers with the real result or the real refusal, and is rolled back. Without the header they are refused like every showroom seat (`403 demo_showroom`).

## Custom fields without DDL

Every row has an `extra` object. An administrator declares a key in `core.custom_field`, and it is accepted and type-checked on every write; undeclared keys are refused with 422 `unknown_custom_field`, and wrong values with 422 `invalid_custom_value`.

```bash
curl -X POST "$BASE/core/custom_fields" -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
  -d '{"entity": "core.party", "key": "tier", "label": "Tier", "data_type": "select", "options": ["bronze", "silver", "gold"]}'
```

Types are `text`, `number`, `boolean`, `date`, `datetime`, `select`, `multiselect`, `reference` (with `{"entity": "schema.table"}` as options) and `json`. A field can be tied to a country, which is how localisation packs add national identifiers. Filter on custom fields with `{"extra": {"contains": {"tier": "gold"}}}`.

When a custom field is filtered, sorted or joined on often, promote it to a real column with `POST /core/actions/custom_field_promote {"entity": "core.party", "key": "tier"}` (administrators). The column is created with the matching type, the table lock gives up after 2 seconds rather than queue, and values move out of `extra` in batches through a job. Running servers pick the column up at once; regenerate the contract afterwards.

## Regenerate the contract

The contract is never written by hand. After any schema change, run the generator against a database that has the change loaded:

```bash
PGHOST=/tmp PGUSER=postgres python3 tools/gen_openapi.py sorlean openapi/
```

It writes `openapi/sorlean.yaml`, one spec per domain in `openapi/domains/`, and `openapi/ACTIONS.md`, and stops if two operations would share an id. Commit the generated files with the SQL that produced them.

## Add tests

- **SQL tests** go in `tests/NN_*.sql`. Each file sets `app.user_id` and `app.company_ids`, defines a small `pg_temp.eq(actual, expected, message)` assertion, and drives the feature through its actions. Copy the header of an existing file. `./test.sh <db> sql` reloads the schema and runs them all; `./test.sh <db>` goes on with every other suite below and fails when any of them does.
- **API tests** go in `tests/e2e_api.py`, which starts the server on a fresh database and checks every response against the generated contract. A new route or status that is not in the contract fails the test.
- **Upgrade tests:** `tests/upgrade.py` migrates the previous release, populated, to this one and compares it with a fresh install ([Upgrade safely](/docs/upgrades)).
- **Contention and failure:** `tests/concurrency.py` runs the demo business under simultaneous requests, retries, failing actions and hostile callers, and checks the invariants after each scenario. Its company-isolation sweep calls every action with another company's ids, so a new action that forgets its row check fails it.
- **Integrations:** `tests/integration.py` runs the example client and webhook receiver against a gateway and the worker.
- **Screens:** `tests/browser.py` loads the demo and clicks through the web client in Playwright's Chromium as the demo users (`pip install playwright && python -m playwright install chromium` once). A changed screen gets a step there: the SQL and API suites cannot see a label that went missing or a switcher that vanished. Set `SORLEAN_SHOTS=<dir>` to keep a screenshot of every step.
- **The docs:** `tools/check_docs.py` (run by `./test.sh`) fails when a link or an anchor in the Help Docs, the README or `AGENTS.md` is broken, when a page is missing from `manifest.json` or the reverse, when a quoted endpoint is not in the contract, or when `AGENTS.md` and the base prompt differ. With a database name it also reports how many columns still have no comment per domain.
- **Continuous integration:** `.github/workflows/test.yml` runs `./test.sh` on every push against a PostgreSQL service, then fails if the figures or the contract the repository quotes differ from what the run measured, so a commit cannot leave them stale.

Run them before you call a change done.

## Naming and documentation

Follow the house grammar so the new parts read like the old ones: singular table names, plural resource paths, `_id` for references and `_ids` for arrays of ids, `_at` for timestamps and `_on` for dates, `is_` for booleans, and actions named `<entity>_<verb>` inside their schema (`sales.order_confirm`, `accounting.journal_entry_post`). Use SORlean's words: party, journal entry, stock movement, transfer, tax regime. The full grammar is in [Vocabulary and naming conventions](/docs/vocabulary).

Working with a coding agent? [Prompts for coding agents](/docs/agent-prompts) gives it these rules in one paste.

> [!NOTE]
> Every new feature is documented in these Help Docs when it ships: add a section to the page it belongs to, or a new page, and add a line to [What's new](/docs/whats-new).
