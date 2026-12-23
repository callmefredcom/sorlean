# Upgrade safely

A company's database moves from one SORlean release to the next without being rebuilt. Every change to the schema ships with a migration; the upgrade applies the pending ones in a single transaction and checks the result against a fresh install before it commits. The database is either upgraded to exactly the new schema or left as it was.

## How it works

- `sql/` always describes the **current** schema. A new database is loaded from it, and every migration is recorded as already applied.
- `migrations/NNNN_<what>.sql` holds the **changes**, one file per step, numbered 0001, 0002 ... without gaps. A migration is never edited once released.
- `public.sorlean_migration` is the **ledger**: one row per migration applied, with its file's checksum.
- `migrations/schema.json` is what a fresh load of this release gives: tables, columns in order with their types and comments, functions with their bodies, constraints, indexes, triggers and policies. `./test.sh` writes it from a freshly loaded database.
- `migrations/privileges.json` is the security model that load grants, one line per object: row-level security and the API role's privileges per table and column, every policy's expression, who may execute each function, the access rules, the roles' grants and the field permissions. `tools/privilege_check.py` writes it and lists what a change widened; the diff is reviewed with the commit.
- `migrations/baseline.json` is the schema of the last release before the ledger existed (commit 685159a). A database loaded before then is **adopted** at version 0 when its schema matches it.

On start, `server/bootstrap.py serve` takes an advisory lock, so replicas starting together wait for each other, then:

1. **Checks before it touches anything:** PostgreSQL 15 or later; the extensions SORlean needs; no applied migration missing from this release (a database upgraded by a newer release is never downgraded); no applied migration whose file changed; no gap.
2. **Applies every pending migration in one transaction**, in maintenance mode (no application user), with `lock_timeout` at 10 seconds so it never queues behind long transactions for ever.
3. **Runs `core.apply_conventions()`**, which regenerates policies, grants and guards for whatever the migrations added.
4. **Compares the result with `migrations/schema.json`.** Anything missing or different rolls the whole upgrade back. Extra columns are allowed: they are custom fields a business promoted with `core.custom_field_promote`.
5. **Commits** and records each migration in the ledger.

Add-ons with their own migrations (`addons/<name>/migrations/`) are applied next, each add-on in its own transaction, recorded in `public.sorlean_addon_migration`. See [Extending SORlean](/docs/extending#add-ons-with-their-own-schema).

## Upgrade a deployment

On Railway, deploying the new release is the upgrade: the start applies the pending migrations, then starts the gateway. The log says what it did:

```text
[bootstrap] upgrading the database from version 1 to 3: 0002_integrations, 0003_blocked_invoices
[bootstrap] database upgraded to version 3
```

To upgrade by hand, for example after taking a backup in a maintenance window, set `SORLEAN_AUTO_MIGRATE=0`. The service then refuses to start while migrations are pending, and you run:

```bash
DATABASE_URL=... python server/bootstrap.py migrate --check   # what would happen: exit 0 current, 3 pending, 1 blocked
DATABASE_URL=... python server/bootstrap.py migrate           # apply
```

> [!NOTE]
> Take a backup before every upgrade (Railway: **Postgres → Backups → Create backup**). The upgrade cannot half-apply, but a backup also covers what a correct upgrade cannot: a release you decide not to keep.

## When an upgrade refuses

Nothing was changed. The message names the cause.

| Message | What it means | What to do |
|---|---|---|
| `a table stayed locked by other sessions for over 10s` | A long transaction or report held a table the migration alters | Retry when traffic is lower, or stop the other services first |
| `migration NNNN_x failed: ...` | The SQL of a migration failed on this database | Report it with the message. Stay on the previous release meanwhile |
| `after the migrations the schema differs from a fresh install` | The migrations do not produce this release's schema, here | Same. Usually a hand-made change to SORlean's objects on this database |
| `migration NNNN_x was applied by a newer SORlean` | You deployed an older release onto an upgraded database | Deploy the newer release again, or restore the backup taken before it |
| `migrations/NNNN_x.sql changed after it was applied` | A released migration was edited | Restore the file; put the change in a new migration |
| `no migration ledger and its schema is not the baseline's` | A database from before 685159a, or changed by hand | Load a fresh database and move the data, or set `SORLEAN_ADOPT_BASELINE=1` once you have checked the listed differences yourself |

## Recover from a release you do not want

Migrations only go forward. To go back:

1. Stop the service, so nothing writes to the database meanwhile.
2. Restore the backup taken before the upgrade into a new database ([Run it in production](/docs/operations#restore)).
3. Point `DATABASE_URL` at it and deploy the previous release.

Work done since the upgrade is lost by a restore, so decide quickly. Data changes migrations make are listed at the top of each migration file: 0002, for example, marks e-mails that previous releases had queued but never sent as `failed`, so an operator decides which still matter instead of sending them weeks late.

## Write a migration

Every change to `sql/` that changes the schema comes with a migration in the same commit:

1. **Change `sql/`** so a fresh load gives the new schema. Add a new column **at the end** of its `create table`: an `alter table ... add column` puts it there, and both must end up in the same order.
2. **Write `migrations/NNNN_<what>.sql`** with the next number. Start with a comment that says what it does, and any data it changes and why.
   - Changed functions: `create or replace function`, copied from `sql/` together with its `comment on function`. Definer rights and grants are restored by `core.apply_conventions()`.
   - New tables: the same `create table`, comments and indexes as in `sql/`. Reference rows a fresh install inserts for every table (field permissions in `sql/99_finalize.sql`, say) must be inserted for the new one too.
   - Changed `check` lists: drop the constraint and add it again under the same name.
   - Plain SQL that runs in a transaction: no `create index concurrently`, no `vacuum`.
3. **Run `./test.sh <scratch_db>`.** It rewrites `migrations/schema.json` and says so when the schema changed. It also rewrites `migrations/privileges.json` and prints every privilege, policy or grant the change widened (`tools/privilege_check.py`), to review before the commit.
4. **Run `python3 tests/upgrade.py`.** It takes the previous release from git, loads it with its own demo business, migrates it and checks that:
   - every row is still there, unchanged, and the trial balance, stock, open items, roles and grants are identical;
   - the schema equals a fresh install, privileges and policies included (`pg_dump --schema-only`);
   - a key issued before the upgrade still works, and quote to cash runs on the upgraded company;
   - an add-on installed before the upgrade and an external client keep working, through the previous release's gateway and then this one's;
   - every SQL suite passes on an upgraded empty database;
   - the refusals above hold: a failing migration, a drifting schema, a lock, an edited or unknown migration, a foreign database.
5. **Run `python3 tools/contract_check.py`** to see what the change does to the API contract ([API compatibility](/docs/api-compatibility)).
