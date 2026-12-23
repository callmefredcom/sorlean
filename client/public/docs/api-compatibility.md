# API compatibility and integrations

What an integration can rely on from one release to the next, how changes are announced, how webhooks are delivered, and how to write a client that recovers from errors on its own.

## What stays stable

The contract is generated from the schema (`/openapi.yaml`), so it changes when the schema does. Within a major version these do not break:

- operations, their `operationId`, and the paths and parameters they take;
- the fields a response carries, their types, and whether they are always present;
- the fields and values a request may send;
- error `code`s (`credit_limit`, `entry_not_draft`, `approval_required` ...): the `detail` text may change, the code does not;
- event topics (`sales.sales_order.confirmed` ...) and the payload fields they carry;
- the webhook headers and signature below.

These may change at any time, and clients must accept them: new operations, new optional parameters, new response fields, and new values in response enums (a client that switches over `state` needs a default branch).

## How changes are announced

A breaking change only comes after a deprecation:

1. The column or action gets `[deprecated: <what to use instead>; removed after <date>]` in its SQL comment. The contract then marks it `deprecated: true` with the text in `x-deprecation`, and it keeps working.
2. It stays for at least six months, and is listed in [What's new](/docs/whats-new) when it is deprecated.
3. It is removed in a release that raises the contract's major version (`info.version`), never in a minor one.

The one exception is a security fix. When a field lets a caller get around a control, keeping it for six months would keep the hole open for six months. So the fix makes it read-only at once. It is listed in [What's new](/docs/whats-new) as a security fix, the contract's version goes up, and `tools/contract_check.py` lists it in `SECURITY_FIXES` with its reason, so it is reported as `SECURITY` rather than failing the check.

`tools/contract_check.py` compares two versions of the contract and lists what would break an existing client: an operation removed or renamed, a parameter removed or now required, a request field removed or now required, an accepted value refused, a response field removed, no longer always present or of a new type. It exits 1 when something breaks:

```bash
python3 tools/contract_check.py                  # the working copy against the last commit
python3 tools/contract_check.py --base v1.4      # against a release
```

Run it before every release; `tests/upgrade.py` runs it against the previous release.

## Scope a key to what an integration needs

An integration gets its own user, of kind `agent`, with the narrowest roles that do its job, and a key with a scope on top. A scope narrows a key below its user's roles, never above them:

```bash
curl -X POST "$BASE/core/actions/api_key_create" -H "Authorization: Bearer $ADMIN_KEY" -H "Content-Type: application/json" \
  -d '{"user_id": 42, "name": "webshop sync", "scope": "sales:write catalog:read"}'
```

See [Security](/docs/security#api-keys).

## Webhooks

Register a webhook in `/core/webhooks` (administrators): a `topic_pattern` in SQL `LIKE` form (`sales.sales_order.%`), a `url` and a `secret`. It receives its company's events only, and the secret cannot be read back.

Each event is queued for each matching webhook in the same transaction that emits it, so an event is delivered if, and only if, the change it reports was committed. The worker POSTs it as JSON:

```json
{"id": 18342, "topic": "sales.sales_order.confirmed", "entity": "sales.sales_order", "entity_id": 912,
 "company_id": 1, "occurred_at": "2026-12-18T10:14:03Z", "payload": {"name": "S00912", "party_id": 14, "gross_total": 1210.00}}
```

| Header | |
|---|---|
| `X-Sorlean-Event` | The topic |
| `X-Sorlean-Event-Id` | The event id. Deduplicate on it |
| `X-Sorlean-Delivery` | The delivery id, the same across retries |
| `X-Sorlean-Timestamp` | Unix seconds when it was signed |
| `X-Sorlean-Signature` | `sha256=` and the hex HMAC-SHA256 of `<timestamp>.<body>` with the secret |

The rules a receiver follows:

- **Verify the signature** in constant time, and refuse timestamps older than five minutes. Answer 401 to a bad signature.
- **Deduplicate.** Delivery is at least once: a lost answer or a replay sends an event again.
- **Answer 2xx within 10 seconds**, then do slow work. Anything else (redirects included) is a failed attempt, retried after 1, 2, 4 ... minutes. After 10 attempts the delivery is dead.
- **Do not rely on arrival order.** Use the event id, which increases, or the record itself.

Every attempt is in `/core/webhook_deliveries` (status, attempts, last status code and error, the last 20 attempts). After an outage, `core.webhook_replay` (`webhook_id`) sends every dead delivery again; with `from_event_id` and `to_event_id`, it sends a range of events, delivered or not, including events from before the webhook existed. `core.webhook_delivery_retry` sends one again now. A receiver can also catch up without webhooks by reading `/core/events` after the last id it processed.

## Build an integration that recovers

`examples/integration/client.py` (a client) and `examples/integration/receiver.py` (a webhook receiver) are standard-library Python you can copy. `tests/integration.py` runs them against a real gateway and worker through a lost answer, a receiver outage, a 503, a forged signature, a dead letter, a replay and a catch-up.

The rules the client follows:

| Answer | Retry? | Why |
|---|---|---|
| No answer (timeout, reset) | Only with an `Idempotency-Key` | The server may have done the work. The same key replays its first answer |
| 429 | Yes, after `Retry-After` seconds | Rate limited |
| 502, 503, 504 | Yes, with backoff | The service is restarting or busy |
| 500 | Only with an `Idempotency-Key` | Something broke. The `reference` in `detail` matches the server log |
| 422 | No | A business rule said no. `code` is stable and `hint` says what to do |
| 409 | No | A conflict (a duplicate, a row in use). Read, then decide |
| 403, 404 | No | A permission, or a row missing or not visible to you |
| 401 | No | The key is unknown, expired or disabled |

Every write carries an `Idempotency-Key`. Keys are per user and kept for two days. To retry across a restart of your own process, store the key with the job that makes the call.

## Extensions

An add-on keeps its own schema and its own migrations, and uses SORlean only through this contract: tables, actions, events and `core.hook`. It then keeps working across SORlean upgrades. See [Extending SORlean](/docs/extending#add-ons-with-their-own-schema).
