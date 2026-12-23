# Run it in production

What runs in the background, how to see what failed and whether a retry is safe, how to check that the business state is sound, and how to restore a backup.

## Background work

The database queues work; a worker sends it. `server/bootstrap.py serve` starts both in the gateway's process on the owner connection (`SORLEAN_JOBS_DSN`), so a single service needs nothing else. Several gateway workers or replicas can run them at once: each claims different rows.

| What | Queue | Runs | On failure |
|---|---|---|---|
| Scheduled jobs (replenishment, accruals, posting schedules, purges, the daily invariant check) | `core.job` | `core.run_due_jobs()` every `SORLEAN_JOBS_EVERY` seconds (600) | The failed run changed nothing (each job is its own transaction); it runs again at `next_run_at` |
| Webhooks | `core.webhook_delivery` | `server/worker.py` every `SORLEAN_WORKER_EVERY` seconds (5) | Retried after 1, 2, 4 ... minutes; dead after 10 attempts (about eight and a half hours) |
| E-mail | `comms.delivery` (channel `email`) | the same worker, through `SORLEAN_EMAIL_PROVIDER` | `failed` with the provider's reason; not retried by itself |

To run the worker as its own service instead, set `SORLEAN_WORKER_EVERY=0` on the gateway and start `python server/worker.py` with `DATABASE_URL`. `python server/worker.py once` runs one round and exits (for cron).

Webhook endpoints are called only on the public internet: a host name that resolves to any private, loopback, link-local, shared (`100.64.0.0/10`), unique local IPv6 (`fc00::/7`) or otherwise reserved address is refused, so a webhook cannot reach the database, the cloud metadata service, a private service on the same network or an internal panel. The name is resolved once per delivery and the request goes to the address that was checked; the `Host` header and the TLS certificate check still use the name. `SORLEAN_WEBHOOK_ALLOW_PRIVATE=1` lifts this for a receiver on your own network.

E-mails to reserved domains (`.example`, `.test`, `.invalid`, `.localhost`, which the demo uses) are cancelled, never sent. SMS, push and post deliveries stay queued: no transport is included. Exchange rates are entered with `core.set_rates`; no rate feed is included.

## See what failed, and whether a retry is safe

`core.ops_status` (administrators, `POST /core/actions/ops_status`) returns the queues, the failed and overdue jobs, the last event, and a list of problems. Each problem says whether retrying is safe and what to do:

```bash
curl -s -X POST "$BASE/core/actions/ops_status" -H "Authorization: Bearer $ADMIN_KEY" -H "Content-Type: application/json" -d '{"with_invariants": true}'
```

On the server, `python server/worker.py status` prints the same for every company and exits 0 (ok), 2 (degraded) or 1 (failing), for a cron or uptime check.

| Problem | Retry safe | Why, and what to do |
|---|---|---|
| `webhook_dead` | Yes | Receivers deduplicate by event id. Fix the endpoint (`last_error` on `core.webhook_delivery`), then `core.webhook_replay` |
| `webhook_backlog` | Yes | The worker is not running, or endpoints answer slowly. Check the log for `[worker]` lines |
| `mail_failed` | Yes | The provider refused it, so nothing was sent. Fix the cause, then `comms.delivery_retry` |
| `mail_outcome_unknown` | **No** | A worker handed the e-mail over and never reported back. Look it up in the provider's log and retry only those it never received, or the recipient gets it twice |
| `mail_backlog` | Yes | The worker is not running, or no provider is configured |
| `job_failed` | Yes | The failed run changed nothing. Read `last_error`, fix, or move `next_run_at` to now |
| `jobs_not_running` | Yes | Nothing calls `core.run_due_jobs()`: set `SORLEAN_JOBS_DSN`, or call it from pg_cron |
| `invariant_violated` | **No** | See below. Stop writes to the rows concerned before anything else |

`status` is `ok`, `degraded` (warnings only) or `failing`. For API calls, a 500 carries a reference that matches the server log; a call sent with an `Idempotency-Key` is safe to retry after any error, the others only after a 4xx or 429 ([API compatibility](/docs/api-compatibility#build-an-integration-that-recovers)).

## Keep the history to a size

Business events and the audit trail grow with every change. By default they are kept for ever. To keep a bounded window, set the global setting `activity_retention_days`; the daily job `core.purge_activity` then deletes events and audit entries older than that. The window is at least 365 days: a smaller number counts as 365, so the history of the last year is always there.

```sql
insert into core.setting (key, value) values ('activity_retention_days', '400')
on conflict (key) do update set value = excluded.value;
```

## Check that the business state is sound

`core.check_invariants()` returns one row per broken invariant, and nothing when all is well:

- every posted entry balances;
- no line is reconciled beyond its amount, and matched groups are settled;
- stock on hand equals the stock movements done, and reservations equal what open movements hold;
- a done transfer has nothing left to move, and a cancelled order ships nothing;
- a credit transfer on its way pays only accounts a second person confirmed;
- every note, follower, activity, rating, attachment, tag and translation hangs on a record that exists (no foreign key can say so);
- a done or cancelled production order has no open component or product movement, no work order still to do and no time running on a finished work order;
- a posted payroll run and a posted or paid expense have their posted entry, and the payroll entry costs what its lines say (gross pay plus employer contributions).

Run it after a restore, after an upgrade (`tests/upgrade.py` does), and from monitoring (`ops_status` with `with_invariants`). The concurrency tests run it after every scenario. On the demo business grown to 7,000 orders it takes under 100 ms.

The daily job `core.check_invariants` runs it for every company and emits one `core.invariants.violated` event per company whose invariants are broken (payload: `violations`, and `checks` by name; violations on rows that belong to no company are reported on the job itself), so a webhook on `core.invariants.*` hears of it. `ops_status` then reports `invariant_violated` with what that run found (`invariants_checked_at`, `invariant_violations`) until a clean run; `with_invariants` runs the check now instead.

## Back up

Railway's managed PostgreSQL takes daily backups (**Postgres → Backups**). Take one by hand before an upgrade. Elsewhere:

```bash
pg_dump --format=custom --file sorlean-$(date +%F).dump "$DATABASE_URL"
```

Keep backups off the database server, and keep the environment variables (they hold the keys that are not in the database) in your password manager.

## Restore

Into a new database on the same server:

```bash
createdb sorlean_restored
pg_restore --exit-on-error -d sorlean_restored sorlean-2026-12-18.dump
```

On a new server, create the roles first. Roles live outside databases, so a dump does not carry them:

```sql
create role erp_api nologin;
create role erp_gateway login password '<SORLEAN_GATEWAY_PASSWORD>' in role erp_api;
```

Then restore as the database owner, point `DATABASE_URL` at it and start the service. The start sets the gateway's password again, applies any pending migration, and recreates per-user profile roles on first use.

### Rehearse it

`tools/restore_drill.py` backs a database up, restores it into a new one and proves the copy is the business: every table has the same rows, the migration ledger says the same, the invariants hold, and the gateway starts on the copy and accepts a key issued before the backup. It prints how long each step took:

```bash
PGHOST=... PGUSER=... python3 tools/restore_drill.py sorlean_copy
```

Run it on a scratch server against a copy of a production backup, never against production. A reference run on the demo business grown to 7,000 orders (220,000 rows, a 10 MB backup): backup 1.4 s, restore 4.5 s, checks 1.2 s.

## Capacity

`tools/bench.py` grows the demo business by `--orders` invoiced orders, then runs `--clients` threads through the gateway for `--seconds`. Each operation runs as the user whose job it is: browse lists, look orders up, quote and confirm, invoice and post, record payments, search. It prints the latency percentiles per operation.

A reference run (MacBook, PostgreSQL 15, 8 clients, 7,000 orders, 146 MB) gave about 590 operations per second with no errors:

| Operation | p50 | p95 | p99 |
|---|---|---|---|
| Browse a list page | 9 ms | 18 ms | 25 ms |
| Look an order up | 2 ms | 5 ms | 14 ms |
| Quote with three lines and confirm | 23 ms | 43 ms | 60 ms |
| Invoice and post | 29 ms | 49 ms | 73 ms |
| Record a payment | 13 ms | 28 ms | 37 ms |
| Search everything | 14 ms | 24 ms | 34 ms |

Compare runs on the same machine. The figures say where time goes, not what your server will do.
