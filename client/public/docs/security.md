# Users, roles and permissions

Who sees what in SORlean is decided by PostgreSQL: row-level security on every table, column privileges for restricted fields, and actions that check the caller before they act. The client, the assistant and the API all get the same answer.

## Users

> [!TIP]
> To invite people, change their roles or deactivate them, use **Users & access** in the left menu: see [Invite your team and manage access](/docs/users-access). This page explains the rules behind it.

Everyone and everything that signs in is a row of `core.app_user`, with a `kind`:

| Kind | Who |
|---|---|
| `internal` | Staff |
| `portal` | An external customer or supplier contact, limited to their own company's documents |
| `public` | An anonymous website visitor |
| `agent` | An AI agent acting through an API key |
| `system` | The system itself (full access) |

A user's kind is chosen when the user is created and never changes through the API (and no one makes a user `system` through it); their person is one of the administrator's own contacts. A user belongs to a home company and may work in others listed in `core.user_company`. Each request runs for one or several of those companies; asking for a company you are not a member of is refused. An administrator links people to their own companies only.

A **platform administrator** is an administrator who works in every active company: on a single-company installation, every administrator. Only platform administrators change what all companies share: roles and grants, field permissions, hooks, global settings, custom field definitions, notification rules, pipeline stages, value lists, units, banks, activity types, the mailing blocklist and reference data such as countries and currencies. Every other row of a business belongs to a company, by default the company of the request: contacts, files, messages and activities, products, categories, attributes, price lists, vendor prices, payment terms, templates, teams, departments, locations, carriers, calendars, tasks and the rest. A row without a company is shared by every company and is the platform administrators' too, and so is what hangs off it, such as a shared product's variants or a shared calendar's working hours. A company's own card is shared, so the group sees who it trades with, and is kept by that company's people. A person always sees their own card in every company they work in. A party's bank accounts are seen and kept by those who see the party. A translation is changed by whoever may change the row it translates. The administrator of one company among several manages that company: its people, their roles, its settings and its own configuration rows.

## Roles and grants

A role (`core.role`) is a named bundle of rights; a user holds roles through `core.user_role`. A **grant** (`core.role_grant`) gives a role three things in one domain:

- **Domain**: a schema name such as `sales` or `hr`, or `*` for all.
- **Level**: `read` < `write` < `admin`. Admin adds configuration, and in a domain it makes you a workflow designer for that domain's entities.
- **Scope**: which rows. `all` is every row of your companies; `own` is the rows you own (`owner_id`, or your own employee record and the rows linked to it, or your `user_id`), plus rows with no owner; `party` is the rows of your own company as a customer or supplier, for portal users.

A role can combine grants, such as `read/all` plus `write/own` in the same domain: an employee reads every project but edits only their own. When several roles apply, the widest scope wins.

SORlean seeds these roles: `admin`, `employee`, `sales_user`, `sales_manager`, `accountant`, `billing`, `inventory_user`, `purchase_user`, `mfg_user`, `hr_officer`, `project_user`, `pos_user`, `marketing_user`, `portal`, `public` and `agent_readonly`. In the demo, Sam (`sales_user`) sees only their own and unassigned orders, while Maria (`sales_manager`) sees all of them, through the same table and the same query.

## Row-level security on every table

`core.apply_conventions()` enables row-level security on every table and generates its select, insert, update and delete policies from the grants. Nothing is visible by default: without a grant on a domain you see no rows, and listing that domain over the API returns 403.

- **Company scoping.** A row with a `company_id` is visible only in the request's companies; rows without one are shared.
- **Child rows** (order lines, journal lines…) are visible when their parent is.
- **Attached rows.** Messages, attachments, tags, activities, audit entries and events hang on a record through `(entity, entity_id)` and are visible only through that record. A note on a contract is as private as the contract. An activity is the one exception: its owner always sees it, so a task can go to someone the record is hidden from.
- **Configuration and security tables** (users, roles, grants, companies, settings, jobs, webhooks…) are written at admin level only, and those every company shares (roles, grants, field permissions, hooks, global settings, reference data) by platform administrators only.
- **Reference data** (countries, currencies, units, stages, tags, custom field definitions…) is readable by every signed-in user.

Each table's generated predicates are stored in `core.rls_rule`, and the schema explorer (`/app/schema`) shows them per table as "READ predicate" and "WRITE predicate".

## Private tables

Some tables are flagged **private**: they are read with the same scope as they are written. Employment contracts, expenses, time off, allocations, attendance, applicants, skills and résumé lines, lunch orders, activities, message deliveries, credentials and saved filters are private. An employee whose HR grant is `write/own` therefore sees only their own contracts and expenses, while an HR officer with `admin/all` sees everyone's. Confidential personal data lives apart in `hr.employee_private`, readable only at HR admin level.

Even a user who may read everything, such as the read-only agent, does not see private rows it has no write scope on.

## Field permissions

`core.field_permission` restricts one column of one entity for a role: `can_read` false hides it, `can_update` false makes it read-only. A user is restricted only when every role that gives them access to the entity's domain restricts the field.

The restriction is enforced by PostgreSQL. The API role holds no privilege on a restricted column; each request runs as a **profile role** that adds exactly the restricted columns this user may read or write, so not even a hand-written query can read the rest. The gateway also leaves hidden fields out of responses and refuses to filter or sort on them. The seeded rules include:

- product costs, unit costs on order lines and stock movements, and margins hidden from portal customers, visitors and cashiers;
- colleagues' hourly cost and timesheet costs hidden from employees;
- win probability readable but not settable by salespeople;
- who created, changed or handles a row (staff references) hidden from portal users and visitors.

Secret columns (password and key hashes, private keys, mail server and payment provider secrets, PINs, visitor, survey and file access tokens) are never granted to the API role at all and never enter the audit log. A flow that needs a token gets it from its action: `web.survey_invite` returns a participant's token once, `web.survey_link` gives a survey's link to those who may change the survey. Your account menu in the client lists the field restrictions that apply to you.

## Actions run with the caller's rights

Business operations are `@action` SQL functions. Each one first checks the caller: `core.require(domain, level)` for a domain right, or `core.require_row(entity, id, level)`, which evaluates the very predicate of the table's RLS policy for that row. A row you cannot see answers `not_found`, the same as a missing one; a row you can see but not change answers "you can read … but not change it" (403).

Having passed the check, the action works with definer rights across domains. Sam confirming an order creates and reserves the delivery without holding inventory write access, because the action, not Sam, writes the transfer. Columns tagged `[action-only]`, such as document states, can only change inside an action: a direct write fails with `action_only` and a hint naming the action.

### Trusted calls

When an action calls another action, it brackets the call with `core.trust_begin()` and `core.trust_end()`, and the inner action skips its own caller check. The bracket is stored in a table only definer functions can write, keyed by the current transaction, so no caller can fake it, and an error rolls it back. Event hooks and automated workflow steps run inside the same bracket, with the initiator recorded; a workflow step a person does runs with that person's rights.

## API keys

Every API call authenticates with a key in `Authorization: Bearer sor_xxxxxxxx`. Keys belong to one user and act exactly as that user.

- `core.api_key_create` (`POST /core/actions/api_key_create`) creates a key for yourself, or, if you are an administrator, for the people and agents of your companies. Administrators list and revoke (`DELETE /core/credentials/{id}`) the keys of those people too, and nobody else's. The key is shown once; only its SHA-256 hash is stored, with an optional name and expiry.
- An unknown, expired or disabled key, or a key of an inactive user, gets 401.
- A key may carry a **scope**: `domain:level` pairs such as `"sales:write catalog:read"` (`write` includes `read`, `*` means every domain). The key can then do at most that, and never more than its user's roles: a salesperson's key scoped `sales:admin` still sees only their own orders. The scope applies in the database, to row-level security and to every action's check, and `GET /me` reports it with the permissions it leaves (`key_scope`). A scoped key can only create keys within its own scope. Give each integration its own user and a scoped key; see [API compatibility](/docs/api-compatibility#scope-a-key-to-what-an-integration-needs).

## Sign-in and sessions

People sign in with a **magic link**: a single-use, 15-minute token mailed to their address, stored only as a SHA-256 hash, exchanged for a browser session on one extra click (see [Magic-link sign-in](/docs/api#magic-link-sign-in)). Agents and scripts use API keys. Browsers keep a session token, never a key.

## What the platform enforces

- **CSRF:** not applicable by construction. The API authenticates with a bearer header and sets no cookies, so a cross-site request carries no credential. The magic-link endpoints take JSON bodies and the link's token works once.
- **SQL injection:** the gateway builds every statement from the catalog with psycopg's composition (identifiers validated against the schema, values always bound); unknown fields, filters and sort columns are refused by name. The assistant's generated SQL runs read-only under the asking user's own rights, inside a savepoint with a statement timeout.
- **XSS:** the client renders through a DOM helper that never uses `innerHTML`, drops `javascript:`/`data:` script URLs from attributes, and sanitises the one place external HTML appears (e-mail message bodies) through an allowlist.
- **Headers:** every response carries a strict `Content-Security-Policy` (same-origin scripts only, no embedding), `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: strict-origin-when-cross-origin` and a restrictive `Permissions-Policy` (no microphone or location; the camera only for SORlean's own pages, to read barcodes, and the browser still asks).
- **Secrets at rest:** API keys and sign-in tokens are stored as SHA-256 hashes; the key behind a browser session is encrypted with `SORLEAN_SECRET_KEY`. Nothing secret is ever logged or returned by the API.
- **Rate limits** cover sign-ins, failed authentications, magic-link requests, the assistant and the demo (see [Rate limits](/docs/api#rate-limits)); the magic-link caps are also enforced in the database, so they survive restarts and are shared by replicas. A server-wide daily allowance (`SORLEAN_RATE_AI_DAILY`) caps all AI requests together.
- **Scheduled jobs run fixed commands.** `core.job.command` can only be set by a maintenance session (the SQL files, an operator in psql) or by schema code in a trust bracket; through the API an administrator can pause a job or move its next run, never change what it runs, since jobs run with the owner's privileges.
- **Workflow SQL conditions read with the user's rights.** An administrator's raw SQL condition runs read-only, as a role holding only the API's rights, for the person whose request is running and within the workflow's company; its errors give a code, never a value.
- **Identity settings are the owner's.** `set_config` is revoked from the API roles: every function that sets `app.user_id` or `app.company_ids` runs as definer, so no SELECT run on a caller's behalf (the assistant's read-only sandbox included) can switch identity.
- **One's own companies only.** Whatever their read level, a user lists only the companies they belong to and the people of those companies; the catalogue's supplier prices are a supplier's own to see.
- **Strict transport.** With a public `https://` base address the gateway and the storefront send `Strict-Transport-Security`; authenticated answers are `no-store`; a public address with no mail provider refuses to pretend a sign-in link was sent.
- **Public demos are a showroom.** With `SORLEAN_PUBLIC_DEMO=1`, the shared demo seats' requests that could change data run in a read-only transaction, so PostgreSQL refuses every write (`403 demo_showroom`) whatever the endpoint; visitors edit only the company the setup wizard made for them. See [A public demo](/docs/deploy#a-public-demo).
- **Magic-link hygiene:** identical responses for known and unknown addresses; links built only from `SORLEAN_BASE_URL`, never from the request's Host header; the confirm click keeps mail scanners from consuming tokens; superseded and consumed links die immediately.

The gateway itself logs in as `erp_gateway`, a role with no privileges of its own, and switches to the API role for each request, so a bug in the gateway cannot exceed what the caller's key allows. Set its password before you deploy, and run it behind a TLS-terminating proxy. The gateway rate-limits requests per user and sign-ins and failed authentications per address, and browsers sign in with sessions instead of keeping the key; see [Rate limits](/docs/api#rate-limits) and [Browser sessions](/docs/api#browser-sessions).

**Demo keys.** `./demo.sh` creates one key per demo user and writes them to `demo/.keys.json` (readable by the owner only). The sign-in screen gets them from `GET /demo/users`, which exists only when the server runs with `--demo`, and `--demo` refuses to start on anything but a loopback address.

## AI agents are users

An AI agent is an `app_user` of kind `agent` with its own roles and its own key. Give each agent a dedicated user with narrow roles. The demo's Robo Assistant holds `agent_readonly`: it reads orders, invoices and stock across the three companies, every action it attempts is refused, and it still cannot read employment contracts.

An agent can also have a **principal**: the member of staff who answers for it, set by an administrator with the `user_set_principal` action. The agent keeps its own roles. From then on every change it makes records three things: the agent (`user_id`), its principal at the time (`principal_id`), and the API key it used (`credential_id`). A journal entry also records who posted it (`posted_by`) and, when an agent did, that agent's principal (`posted_principal_id`). An auditor can then tell entries an agent drafted or posted from those a person did, and see who was accountable at the time. The record keeps the principal of the time even if the principal later changes, and customers never see these columns.

The assistant built into the client is not a separate identity: its SQL runs as the person asking, read-only, under their row-level security and column privileges. See [The AI assistant](/docs/assistant).

## The audit log

Tables flagged *audited* (parties, companies, users, journal entries, orders, workflows and others) get a trigger that writes every insert, update and delete to `core.audit_log`: who (and, for an agent, its principal), with which API key, when, which row, and each changed field as `[old, new]`. Secret and `[no-audit]` columns are left out. The log is append-only: no one inserts, changes or deletes entries over the API, a trigger refuses changes from anywhere else, and only `core.purge_activity` removes entries once they are older than the retention period, which is never less than 365 days; administrators read all of it, and everyone else reads the entries of the records they can see, on the record's *History* tab. The history never shows a field its reader may not see: a change to a restricted field (an employee's hourly cost, say) is recorded in an entry of its own that only people allowed to read that field see, and restricting a field later also hides what the history already holds of it.
