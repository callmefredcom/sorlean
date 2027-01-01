# Using the API

Everything SORlean does is available over one REST API: rows are resources, business operations are actions, and every error tells you how to recover. The contract is generated from the database, so it never drifts from what the server actually does.

## Base URL and the contract

The server answers at the root of its address, for example `http://127.0.0.1:8090` for a local demo (`./demo.sh` uses port 8080 unless you pass another). Every path also works under the prefix `/api/v1`, which is what the published contract lists as its server URL, so `GET /core/parties` and `GET /api/v1/core/parties` are the same call.

The whole API is described by an OpenAPI 3.1 document generated from the PostgreSQL catalog by `tools/gen_openapi.py`:

| Where | What |
|---|---|
| [/api-spec](/api-spec) | The contract, readable: its guide and every operation by domain, searchable, with a button to copy the JSON. |
| `GET /openapi.json` | The contract as JSON (gzip and ETag supported). No key needed. |
| `GET /openapi.yaml` | The same as YAML. |
| `GET /openapi/domains/<domain>.json` (or `.yaml`) | One self-contained spec per domain (about 80 KB to 1.2 MB instead of the whole contract), for agents that only need one area; the same files are in `openapi/domains/` in the repository. |
| `GET /openapi/actions.md` | A one-line index of every action, by domain (`openapi/ACTIONS.md`). |
| `GET /capabilities.json` | What is implemented, measured from the schema: domains, actions, roles, packs, security mechanisms, limitations. |
| `GET /llms.txt`, `GET /llms-full.txt` | The docs for language models: an index with every page's Markdown address, and every page in one file. |
| [/app/api](/app/api) | The API playground: run any request as the signed-in user. |
| [/app/schema](/app/schema) | The schema explorer: every table, column, relation and row-security policy, rendered from `/openapi.json`. |
| [/docs/schema](/docs/schema) | The schema reference, readable without signing in: every table, field and action per domain with its meaning, from the contract. |

The contract covers 872 paths and 1,673 operations across 14 domains: `core`, `comms`, `catalog`, `crm`, `sales`, `accounting`, `inventory`, `purchasing`, `mfg`, `hr`, `project`, `pos`, `web` and `marketing`. Tables become resources, `CHECK` lists become enums, foreign keys become `x-references`, column comments become descriptions, and `@action` functions become operations.

## Authentication

Send an API key (or a session token, below) as a bearer token on every call except the contract and its per-domain files, `/capabilities.json`, `/llms.txt`, the Help Docs, `/health`, `GET /media/{id}`, `POST /auth/signin` and `POST /auth/sessions`:

```bash
curl -H "Authorization: Bearer $KEY" http://127.0.0.1:8090/me
```

A missing header returns 401 with the detail "send your API key as `Authorization: Bearer <key>`"; an unknown, expired or disabled key returns 401 `unauthorized`. Keys start with `sor_` (shown here as `sor_xxxxxxxx`).

Keys are created by the `api_key_create` action: you can create one for yourself, and an administrator can create one for any user. It returns the key once.

```bash
curl -X POST http://127.0.0.1:8090/core/actions/api_key_create \
  -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
  -d '{"user_id": 42, "name": "Reporting agent", "expires_at": "2027-06-30T00:00:00Z"}'
```

In SQL the same is `select core.api_key_create(<user_id>)`. Give each AI agent its own user of kind `agent` with the narrowest roles that do the job; see [Users, roles and permissions](/docs/security).

> [!NOTE]
> In the local demo, `GET /demo/users` hands out a key for each demo user so the sign-in page works. It exists only when the server runs with `--demo` (loopback only) or as a public demo (`SORLEAN_PUBLIC_DEMO=1`), where those keys are meant to be public.

### Magic-link sign-in

People sign in without a password or key. `POST /auth/signin {"email": ...}` mails a single-use link; following it lands on the sign-in page, where one click posts the link's token to `POST /auth/sessions {"token": ...}` and starts a session (the extra click means a mail scanner that follows links consumes nothing). The answer to `/auth/signin` is the same `{"sent": true}` whatever happens — unknown address, rate cap, provider outage — so addresses cannot be probed.

- A link works **once** and expires after **15 minutes**; requesting a new one supersedes the old.
- A link is only issued when the address belongs to **exactly one active internal or portal user** (agents authenticate with API keys).
- Caps live in the database and survive restarts: one link per address per 60 seconds (the live link stays valid, so a stranger cannot invalidate it), 5 per address and 20 per requesting IP per hour; the gateway adds its own per-IP limit on top.
- Only the SHA-256 of the token is stored, like API keys. Behind the session, consuming the link mints an ordinary 7-day API key that is kept encrypted on the server and never shown.
- Delivery goes through Resend, Brevo or any SMTP server (`SORLEAN_EMAIL_PROVIDER`); without a provider key the link is printed to the server log — the development flow. See [Run and configure the demo](/docs/demo#environment-variables).

### Invitations

Administrators bring people in with `POST /auth/invitations`. One call creates the person in the contacts (or reuses the one with that address), a user of kind `internal` or `portal`, their roles and the companies they work in, then mails the first sign-in link:

```json
{"name": "Ada Lovelace", "email": "ada@example.com", "kind": "internal", "roles": ["employee", "sales_user"], "company_ids": [1]}
```

The answer is `201` with the new `user` and `link_sent`; when no mail went out (no provider or public address configured, a rate cap), `note` says why. The link itself never appears in an answer. Refusals carry the field at fault: `already_a_user` (`email`), `unknown_role` and `roles_required` (`role_codes`), `company_not_yours` (`company_ids`), `kind_invalid` (`kind`). Afterwards, `core.user_set_roles {user_id, role_codes}` replaces someone's roles and `core.user_set_active {user_id, active}` deactivates or reactivates them. All three are for administrators, within their own companies. The screen behind them is described in [Invite your team and manage access](/docs/users-access).

### Browser sessions

A browser should not keep an API key. `POST /auth/sessions` exchanges an API key — or a magic link's token — for a session token; the web client does this when you sign in, and keeps only the token, in that tab:

```bash
curl -X POST http://127.0.0.1:8090/auth/sessions -H "Content-Type: application/json" -d '{"key": "sor_xxxxxxxx"}'
# {"token": "sorsess_...", "session": {"id": "3f9c...", "expires_at": 1797465600, "idle_seconds": 43200, ...}, "user": {"id": 3, "login": "sam"}}
```

- The token works wherever a key does: `Authorization: Bearer sorsess_...`. Your rights are exactly the key's.
- The key stays on the server, encrypted with `SORLEAN_SECRET_KEY`. Only a hash of the token is stored.
- A session ends after 12 hours without use (`SORLEAN_SESSION_IDLE`) and at the latest 7 days after sign-in (`SORLEAN_SESSION_MAX`). Revoking the API key ends its sessions.
- `GET /auth/sessions` lists your live sessions (address, browser, last use; `current` marks this one). `DELETE /auth/sessions/{id}` ends one, and `DELETE /auth/sessions/current` signs out.
- Sign-ins are rate-limited per address, and so are failed authentications: repeated wrong keys or dead tokens get 429.

Agents and scripts keep sending the API key itself.

### Who am I

`GET /me` returns the authenticated user, their role codes, their permissions per domain (level `read`, `write` or `admin`, scope `all`, `own` or `party`), the companies of this request, and the fields hidden from them. Call it first to learn what a key may do.

```json
{"user": {"id": 3, "login": "sam", "kind": "internal"},
 "roles": ["employee", "sales_user"],
 "permissions": [{"domain": "sales", "level": "write", "scope": "own"}],
 "company_ids": [1],
 "field_restrictions": {}}
```

## Resources

Every table is a resource at `/<domain>/<plural>`: `/core/parties`, `/sales/sales_orders`, `/sales/sales_order_lines`, `/accounting/journal_entries`, `/accounting/journal_lines`, `/inventory/transfers`, `/purchasing/purchase_orders`.

| Method and path | Does |
|---|---|
| `GET /<domain>/<plural>` | List rows (paginated) |
| `GET /<domain>/<plural>/{id}` | One row |
| `POST /<domain>/<plural>` | Create; returns 201 with the full row |
| `PATCH /<domain>/<plural>/{id}` | Change some fields; returns the full row |
| `DELETE /<domain>/<plural>/{id}` | Delete, or move to the trash; returns 204 |
| `POST /<domain>/<plural>/{id}/restore` | Take a row out of the trash |

You write facts and the server derives the rest. Create a sales order with a `party_id`, add lines with a `variant_id` and a `quantity`, and prices, taxes, totals and the document number fill in. Fields marked `readOnly` in the contract (totals, numbers, statuses) are refused with 422 `read_only_field`. Document states such as `state` change only through actions: writing one returns 422 `action_only` with a hint naming the action.

On a PATCH, the `extra` object (custom fields) is merged key by key, and sending a key with `null` removes it.

### Trash

Tables with a `deleted_at` column (parties, products, leads, projects, tasks, workflows and others) have a trash. `DELETE` moves the row to the trash; `GET ...?trash=only` lists the trash; `POST .../{id}/restore` brings it back; `DELETE .../{id}?permanent=true` on a row already in the trash removes it for good. A permanent delete of a live row returns 422 `not_in_trash`.

## Listing and querying

| Parameter | Meaning |
|---|---|
| `fields=id,name,gross_total` | Return only these columns. Unknown names return 400 `unknown_field`. |
| `order=-gross_total,id` | Sort; prefix `-` for descending. The id is always added as a tiebreaker. |
| `limit=100` | Page size, 1 to 500 (default 50). |
| `cursor=...` | The `next_cursor` of the previous page, with the same `order`. |
| `count=true` | Also return `total`, the number of matching rows. |
| `q=acme bru` | Search (see below). |
| `trash=exclude\|only\|include` | Rows in the trash; default `exclude`. |
| `expand=party_id,currency_id` | Embed referenced rows (up to 10). |
| `filter={...}` | Structured filter as URL-encoded JSON. |
| `<column>=<value>` | Equality on any column, e.g. `state=confirmed&party_id=12`. |

A list returns `{"data": [...], "next_cursor": "..." | null}` plus `total` when you asked for it. Pagination is keyset: the cursor holds the last row's sort values and id, so rows inserted between pages are never skipped or repeated.

**Search.** On tables with search fields (parties, products, leads, orders, invoices and other main entities), `q` is full text: every word must match the start of a word in the row's search fields, ignoring case and accents, so `acme bru` finds Acme Brussels. On other tables `q` is a case-insensitive substring match on `name`, `code`, `ref`, `title`, `email`, `login`, `sku` or `barcode`. The `search` action searches every searchable entity at once: `POST /core/actions/search {"query": "acme"}`.

**Expand.** `expand=party_id` adds a key named after the column without its `_id` suffix: the response gets `"party": {...}`, the referenced row as you may see it (null when hidden). If the table already has a column with that shorter name, the key is `<column>_expanded` instead. Only foreign-key columns expand; anything else returns 400 `bad_expand` with the expandable columns in the hint.

```bash
curl -G "$BASE/sales/sales_orders/148" -H "Authorization: Bearer $KEY" \
  --data-urlencode "expand=party_id,currency_id" --data-urlencode "fields=id,name,party_id"
# {"id": 148, "name": "S00116", "party_id": 1113, "party": {"id": 1113, "name": "Acme Offices SRL", ...}, "currency": {...}}
```

## Filters

Equality parameters cover simple cases. For anything else, pass `filter` as JSON. Keys are column names, combined with AND. A value is either a literal (equals; `null` means is null) or an object of operators:

| Operator | Meaning |
|---|---|
| `eq`, `ne`, `gt`, `gte`, `lt`, `lte` | Comparisons |
| `in` | Value in an array |
| `like`, `ilike` | SQL patterns with `%` (`ilike` ignores case) |
| `is_null` | `true` or `false` |
| `contains` | Array or JSON containment, e.g. on `extra` |
| `overlaps` | Ranges and arrays |

Combine with `and` and `or` (arrays of filters) and `not` (one filter); they nest.

```json
{"state": "confirmed", "gross_total": {"gte": 1000}, "party_id": {"in": [10, 12]}}
```

```json
{"or": [{"email": {"ilike": "%@acme.example"}}, {"name": {"ilike": "acme%"}}]}
```

```json
{"not": {"state": {"in": ["cancelled", "draft"]}}, "extra": {"contains": {"tier": "gold"}}}
```

```bash
curl -G "$BASE/sales/sales_orders" -H "Authorization: Bearer $KEY" \
  --data-urlencode 'filter={"state": {"in": ["confirmed"]}, "gross_total": {"gte": 1000}}' \
  --data-urlencode "fields=id,name,gross_total" --data-urlencode "count=true"
```

An unknown operator returns 400 `bad_filter` listing the valid ones; an unknown column returns 400 `unknown_field`. Fields hidden from you cannot be filtered or sorted on.

## Actions

Business operations are actions: `POST /<domain>/actions/<name>` with the arguments as a JSON object. Argument names are the SQL parameter names without their `p_` prefix. Each action runs in one transaction: everything happens or nothing does.

| Action | Arguments |
|---|---|
| `POST /sales/actions/order_confirm` | `order_id` |
| `POST /sales/actions/order_create_invoice` | `order_id`, optional `downpayment_percent`, `post` |
| `POST /accounting/actions/journal_entry_post` | `journal_entry_id` |
| `POST /accounting/actions/register_payment` | `journal_entry_ids`, `journal_id`, optional `amount`, `date`, `memo`, `payment_method_id`, `currency_id` |
| `POST /purchasing/actions/order_confirm` | `order_id` |
| `POST /inventory/actions/transfer_validate` | `transfer_id`, optional `create_backorder` |
| `POST /core/actions/workflow_start` | `workflow_id`, `entity_id` |

The response is always `{"result": ...}`: a value (an order number, a new id), an array of rows for table-returning actions such as `trial_balance`, or `null` for actions that return nothing.

```bash
curl -X POST "$BASE/sales/actions/order_confirm" -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" -H "Idempotency-Key: confirm-148" -d '{"order_id": 148}'
# {"result": "S00116"}
```

Actions marked `x-read-only: true` in the contract change nothing and are safe to repeat: `available`, `search`, `trial_balance`, `aged_balance`, `price`, `event_topics` and others. They are still called with POST. An unknown argument returns 400 `unknown_field` with the accepted arguments in the hint; a missing one returns 400 `missing_argument`. The full list of 265 actions is in `openapi/ACTIONS.md`. An agent that speaks MCP gets these same calls as tools, at `/mcp` or through the local file: [Connect an MCP client](/docs/mcp).

## Companies, idempotency and events

**X-Company-Ids.** A user may belong to several companies. Send `X-Company-Ids: 1` (or `1,3`) to work in those companies only; the first is the active company used for new records. Rows of other companies are invisible. Without the header you work in all of your companies, with your own company first, so new records land there. Naming a company you are not a member of returns 403 `permission_denied`.

**Prefer: dry-run.** Send `Prefer: dry-run` on a create, an update, a delete or an action to see what would happen without it happening: the request runs in its transaction, you get the answer it would give (the row with its derived totals, the action's result, or the refusal), and the gateway rolls everything back instead of committing. The response carries `Preference-Applied: dry-run`. Routes whose effects leave the database (sign-in, the assistant, VIES checks, bank feeds, file contents, the setup wizard, promoting a custom field) answer 400 `dry_run_unsupported`.

**Idempotency-Key.** Send any unique string on creates, updates, deletes and actions. A retry with the same key returns the first response instead of repeating the change, even when the retries arrive at the same time. Reusing a key for a different request returns 422 `idempotency_key_reused`.

**Events.** Every business action writes an event (`sales.sales_order.confirmed`, `accounting.journal_entry.posted`, `accounting.journal_entry.paid` ...). React to change by polling `GET /core/events?filter={"id":{"gt":<last id>}}`; `POST /core/actions/event_topics` lists every topic. Administrators can register webhooks in `/core/webhooks` (`topic_pattern`, `url`, `secret`): each event of their company is queued in the transaction that emits it, signed, and delivered at least once with retries; deliveries can be replayed. See [Webhooks](/docs/api-compatibility#webhooks), and [API compatibility](/docs/api-compatibility) for what stays stable between releases.

## Errors

Every error is `application/problem+json` with a stable `code`, a human `detail`, and where the server knows them a `hint` (what to do next) and a `field` (the offending field):

```json
{"type": "https://sorlean.com/problems/action_only", "title": "Unprocessable", "status": 422,
 "code": "action_only", "detail": "state can only be changed by an action",
 "hint": "draft -> sent -> confirmed, or cancelled. Use sales.order_confirm / order_cancel / order_send.",
 "field": "state"}
```

| Status | Common codes | Meaning |
|---|---|---|
| 400 | `bad_request`, `bad_json`, `bad_filter`, `bad_cursor`, `bad_expand`, `unknown_field`, `unknown_parameter`, `missing_argument` | The request itself is malformed |
| 401 | `unauthorized` | No key, or an unknown, expired or disabled key |
| 403 | `permission_denied`, `read_only_resource`, `demo_showroom` | Your roles do not allow it, the resource cannot be written, or you are on a public demo's read-only showroom seat |
| 404 | `not_found`, `no_such_route`, `no_such_action` | Missing, or not visible to you (the same answer on purpose) |
| 409 | `conflict`, `busy` | Duplicate key, row still referenced, or a table briefly locked |
| 413 | `payload_too_large` | JSON body over 10 MB, or a file upload over 20 MB |
| 429 | `rate_limited`, `ai_daily_limit` | Too many requests, or the server's daily AI allowance is spent; wait the seconds in `Retry-After` |
| 422 | `action_only`, `read_only_field`, `validation_failed`, `invalid_format`, `idempotency_key_reused`, and business codes such as `order_not_quotation`, `order_empty`, `credit_limit`, `vat_invalid`, `invalid_custom_value` | A rule refused the request; fix the data or call the hinted action |
| 500 | `server_error` | Unexpected; the detail carries a reference that matches the server log |

Listing a domain you have no read grant on returns 403 rather than an empty list, with the domains you can read in the hint.

For complete walkthroughs, see [API recipes](/docs/api-recipes).

## Rate limits

The gateway counts requests in fixed windows. The counters live in Redis when `REDIS_URL` is set, so every worker and every instance shares them. Without Redis they are kept in each server process.

| Limit | Default | Counted per |
|---|---|---|
| `api`: every authenticated request | 600 per minute | user (session), or key |
| `assistant`: assistant and workflow drafting calls | 30 per minute | user |
| `bank_feed`: connect, sync and revoke calls to the bank feed provider | 30 per 10 minutes | user |
| `vies`: VAT number checks against the EU's VIES service | 30 per 10 minutes | user |
| `storefront`: the storefront's own API calls, when it runs inside the gateway | 300 per minute | shop visitor's address |
| `session_create`: sign-ins | 10 per minute | address |
| `signin`: magic-link requests | 20 per hour | address |
| `auth_fail`: unknown keys and ended sessions | 20 per 10 minutes | address |
| `demo`: the demo's sign-in list and setup wizard | 60 per minute | address |
| `provision`: provisioning a visitor company | 5 per hour | address |
| `assistant_answer`: the summary of an answer already counted above | 30 per minute | user |
| `alive`: the living company's page and office, polled | 240 per minute | address |
| `alive_hand`: writable seats and webhook inspectors on the living company | 6 per hour | address |
| `media`: public files (`GET /media/{id}`) | 600 per minute | address |
| `invite`: invitations sent | 30 per hour | administrator |
| `contact`: the pages for companies' contact form | 5 per hour | address |
| `ai_daily`: assistant calls and setup-wizard proposals, all callers together | practically unlimited (1,000 per day in a public demo) | server |

Limits are checked before any database work, so a limited client costs nothing. Every authenticated response carries `RateLimit-Limit`, `RateLimit-Remaining` and `RateLimit-Reset` (seconds). Past a limit you get 429 `rate_limited` with `Retry-After`; wait that long, then retry. Change a limit with `SORLEAN_RATE_<NAME>=<count>/<seconds>`, for example `SORLEAN_RATE_API=1200/60`. Behind a proxy (a load balancer, a reverse proxy), set `SORLEAN_TRUST_PROXY=1` so the client address comes from `X-Forwarded-For`; on Railway the bootstrap sets it for you, and elsewhere it stays off unless you set it, since without a proxy in front a client could write that header itself. Behind Cloudflare's proxy as well, add `SORLEAN_TRUST_CLOUDFLARE=1`: the address then comes from `CF-Connecting-IP`, trusted only on requests from Cloudflare's own address ranges.

If Redis cannot be reached, requests still go through. Limits fail open and caches miss, and the server logs the problem once a minute. `GET /health` reports the backend: `{"status": "ok", "kv": {"backend": "redis", "ok": true}}`.
