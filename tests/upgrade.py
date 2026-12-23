#!/usr/bin/env python3
"""Upgrade test: an existing company moves from a previous release to this one without rebuilding its database.

    PGHOST=/tmp PGUSER=postgres python3 tests/upgrade.py [--base <git revision>] [--keep]

1. The previous release (default: the baseline in migrations/baseline.json, commit 685159a) is taken from git and
   loaded with its own load.sh, then filled with its own demo business and API keys.
2. Every row is fingerprinted (the previous release's columns, table by table), with the trial balance, stock and
   open items of each company, the users' roles and the role grants.
3. server/bootstrap.py migrates it. Afterwards every fingerprint must be unchanged, the schema must equal a fresh
   load of this release (pg_dump --schema-only, every privilege and policy included), a key issued before the upgrade
   must still work, and the business must go on (an order confirmed, delivered, invoiced and paid; invariants hold).
4. An empty database of the previous release is migrated, then every SQL suite of this release runs against it.
5. The runner's refusals: a failing migration, a schema that drifts from a fresh install, an edited or unknown
   migration, a lock it cannot get, and a database that is not the baseline. Each must leave the database unchanged.
6. The API contract of the previous release is compared with this one (tools/contract_check.py).

Databases sorlean_up_* are created and dropped (--keep leaves them for inspection). Production data is never touched.
"""
import argparse, json, os, re, shutil, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "server"))
import bootstrap  # noqa: E402
import psycopg    # noqa: E402

PREFIX = "sorlean_up_"
passed = 0


def ok(cond, msg):
    global passed
    if not cond:
        raise AssertionError(msg)
    passed += 1
    print("ok  " + msg, flush=True)


def run(cmd, cwd=ROOT, check=True, **kw):
    r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, **kw)
    if check and r.returncode:
        sys.exit(f"FAILED: {' '.join(cmd)}\n{r.stdout[-3000:]}\n{r.stderr[-3000:]}")
    return r


def dsn(db):
    return f"host={os.environ.get('PGHOST', '/tmp')} dbname={db} user={os.environ.get('PGUSER', 'postgres')}"


def connect(db):
    return psycopg.connect(dsn(db), autocommit=True)


def psql(db, text, cwd=ROOT):
    return run(["psql", "-d", db, "-AtX", "-v", "ON_ERROR_STOP=1", "-c", text], cwd=cwd).stdout.strip()


def clone(src, dst):
    run(["dropdb", "--if-exists", dst])
    run(["createdb", "-T", src, dst])


# ------------------------------------------------------------------ fingerprints
def columns(conn):
    """{table: [columns]} of every table of the SORlean schemas."""
    rows = conn.execute("""select n.nspname || '.' || c.relname, array_agg(a.attname::text order by a.attnum)
                             from pg_class c join pg_namespace n on n.oid = c.relnamespace
                             join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
                            where c.relkind = 'r' and n.nspname = any(%s) and c.relpersistence = 'p' group by 1""", (bootstrap.SCHEMAS,)).fetchall()
    return dict(rows)


# 0018: rows without a company in these tables are shared by every company; a single company adopts them
ADOPTED = ("core.work_calendar", "core.time_off", "core.resource", "catalog.product", "catalog.price_list", "catalog.supplier_price", "catalog.combo",
           # 0019: the same for contacts, files, chatter and every other row of a business that may stand without a company
           "core.party", "core.attachment", "accounting.payment_term", "accounting.analytic_account", "accounting.analytic_rule", "comms.template",
           "comms.channel", "comms.mail_server", "comms.activity", "comms.calendar_event", "comms.message", "crm.team", "hr.department", "hr.job",
           "hr.leave_type", "hr.lunch_supplier", "hr.applicant", "hr.vehicle", "inventory.carrier", "inventory.location", "inventory.supply_route",
           "inventory.lot", "inventory.package", "marketing.mailing_list", "marketing.campaign", "mfg.equipment", "mfg.maintenance_request",
           "project.task", "sales.loyalty_program", "sales.quote_template", "web.page", "web.visitor", "catalog.category", "catalog.attribute")
# columns a migration changes on purpose, table by table, each with the check that it did only that (see main)
TRANSFORMED = {"comms.delivery": {"state", "failure_reason", "updated_at", "updated_by"},   # 0002: e-mails queued before it are failed, not sent late
               "core.party": {"company_id", "updated_at", "updated_by"},   # 0005: contacts made by lead conversion get the company that uses them
               "marketing.mailing_delivery": {"status", "failure_reason", "updated_at", "updated_by"},   # ... and their mailing traces say so
               "core.custom_field": {"help", "updated_at", "updated_by"},   # 0006: the landed cost field's help names the action that sets it
               "core.job": {"command", "updated_at", "updated_by"},   # 0008: the posting schedule job posts drafts one by one
               "sales.sales_order": {"is_locked"},   # 0017: confirmed orders are locked, as confirming now does
               "purchasing.purchase_order": {"is_locked"},   # ... purchase orders too
               **{t: {"company_id"} for t in ADOPTED}}   # 0018: on a single-company installation, its shared rows become its own
DERIVED = {"core.rls_rule", "core.access_version"}   # regenerated by core.apply_conventions (policies, compared by schema_dump), a cache counter
# reference rows a migration may add for what it adds (field permissions of a new table, a new job or setting ...)
REFERENCE = {"core.field_permission", "core.role_grant", "core.job", "core.setting_definition", "core.custom_field", "core.search_field",
             "core.hook", "core.attachment_slot", "core.lookup", "core.role", "core.notification_rule"}


def shared_rows(conn, only=None):
    """(rows without a company in the tables a single company adopts (0018, 0019), a company's own card excepted;
    the tables that have a company column), over `only` when given (the tables that had the column before an upgrade)."""
    n, had = 0, []
    for t in ADOPTED if only is None else only:
        if not conn.execute("select 1 from information_schema.columns where table_schema || '.' || table_name = %s and column_name = 'company_id'", (t,)).fetchone():
            continue
        had.append(t)
        n += conn.execute(f"select count(*) from {t} where company_id is null" + (" and id not in (select party_id from core.company)" if t == "core.party" else "")).fetchone()[0]
    return n, had


def fingerprint(conn, cols):
    """{table: set of md5 of each row over the given columns}: what existed before must exist after, unchanged."""
    out = {}
    for t, cs in sorted(cols.items()):
        if t in DERIVED:
            continue
        sel = ", ".join(f'"{c}"' for c in cs if c not in TRANSFORMED.get(t, ()))
        out[t] = {r[0] for r in conn.execute(f"select md5(row({sel})::text) from {t}")}
    return out


def compare(before, after):
    """(tables that lost or changed rows, tables that gained rows) between two fingerprints."""
    lost = [t for t in before if before[t] - after[t]]
    added = [t for t in before if after[t] - before[t]]
    return lost, added


BUSINESS = {
    "trial balance": """select l.company_id, a.code, sum(l.debit), sum(l.credit) from accounting.journal_line l
                         join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
                         join accounting.account a on a.id = l.account_id group by 1, 2 order by 1, 2""",
    "stock": "select company_id, variant_id, location_id, sum(quantity), sum(reserved_qty) from inventory.stock_level group by 1, 2, 3 order by 1, 2, 3",
    "open items": """select company_id, party_id, account_id, sum(balance_due) from accounting.journal_line where balance_due <> 0
                      group by 1, 2, 3 order by 1, 2, 3""",
    "user roles": "select u.login, r.code from core.user_role ur join core.app_user u on u.id = ur.user_id join core.role r on r.id = ur.role_id order by 1, 2",
    "role grants": "select r.code, g.domain, g.level, g.scope from core.role_grant g join core.role r on r.id = g.role_id order by 1, 2, 3",
    "companies": "select id, name, currency_id from core.company order by id",
}


def business(conn):
    return {k: conn.execute(q).fetchall() for k, q in BUSINESS.items()}


def pg_dump_for(db):
    """A pg_dump at least as new as the server (PG_DUMP, then the PATH, then the usual per-version folders)."""
    major = int(psql(db, "show server_version_num")) // 10000
    for cand in (os.environ.get("PG_DUMP"), shutil.which("pg_dump"), f"/opt/homebrew/opt/postgresql@{major}/bin/pg_dump",
                 f"/usr/lib/postgresql/{major}/bin/pg_dump", f"/usr/local/opt/postgresql@{major}/bin/pg_dump"):
        if cand and os.path.exists(cand):
            v = re.search(r"(\d+)\.", run([cand, "--version"]).stdout)
            if v and int(v.group(1)) >= major:
                return cand
    sys.exit(f"no pg_dump {major} or later found: set PG_DUMP")


def schema_dump(db, runtime_ddl=False):
    """pg_dump --schema-only of the SORlean schemas (not public, where the ledger lives, nor add-ons'), without the grants to profile
    roles (created on first use from users' field permissions, so they depend on the data). With runtime_ddl, also
    without the GIN indexes core.custom_field_indexed creates when a business declares custom fields."""
    out = run([pg_dump_for(db), "--schema-only", "--no-owner", *[f"--schema={x}" for x in bootstrap.SCHEMAS], "-d", db]).stdout
    blocks = re.split(r"\n(?=--\n-- Name: )", out)
    if runtime_ddl:
        blocks = [b for b in blocks if not re.match(r"--\n-- Name: gin_\w+_extra; Type: INDEX;", b)]
    kept = []
    for b in blocks:
        lines = [l for l in b.splitlines() if not re.search(r"\berp_api_[0-9a-f]{16}\b", l) and not l.startswith(("-- Dumped", "\\restrict", "\\unrestrict"))]
        if any(l.strip() and not l.startswith("--") for l in lines) or not b.startswith("--\n-- Name: "):   # a block of profile-role grants only: gone
            kept.append("\n".join(lines))
    return "\n".join(kept)


def same_schema(a, b, msg, runtime_ddl=False):
    da, db_ = schema_dump(a, runtime_ddl), schema_dump(b, runtime_ddl)
    if da != db_:
        import difflib
        print("\n".join(list(difflib.unified_diff(db_.splitlines(), da.splitlines(), b, a, lineterm="", n=1))[:80]))
    ok(da == db_, msg)


# ------------------------------------------------------------------ steps
def extract_bytes(base, dest):
    tar = subprocess.run(["git", "archive", "--format=tar", base, "sql", "packs", "demo/seed.sql", "load.sh", "server", "openapi"], cwd=ROOT,
                         capture_output=True, check=True).stdout
    subprocess.run(["tar", "-x", "-C", dest], input=tar, check=True)


def load_previous(prev, db, demo):
    run(["sh", os.path.join(prev, "load.sh"), db], cwd=prev)
    if demo:
        run(["psql", "-d", db, "-v", "ON_ERROR_STOP=1", "-q", "-f", "demo/seed.sql"], cwd=prev)


def demo_keys(db):
    """API keys issued under the previous release, as demo.sh issues them."""
    return dict(json.loads(psql(db, "select json_agg(json_build_array(login, core.api_key_create(id, 'before upgrade'))) "
                                    "from core.app_user where login in ('maria', 'alex', 'will', 'robo')")))


def business_goes_on(db, keys):
    """After the upgrade, as people holding keys issued before it: quote to cash on the upgraded company."""
    with connect(db) as c:
        def as_user(login, sql, args=()):
            with c.transaction():
                ident = c.execute("select core.begin_request(%s, null)", (keys[login],)).fetchone()[0]
                assert ident, f"{login}'s key no longer authenticates"
                c.execute("set local role erp_api")
                if ident.get("db_role", "erp_api") != "erp_api":
                    c.execute(f'set local role "{ident["db_role"]}"')
                return c.execute(sql, args).fetchone()
        ok(as_user("robo", "select count(*) from sales.sales_order")[0] > 0, "a key issued before the upgrade still reads (robo, read-only agent)")
        party, variant = as_user("maria", """select o.party_id, l.variant_id from sales.sales_order o join sales.sales_order_line l on l.order_id = o.id
                                              join catalog.variant v on v.id = l.variant_id join catalog.product p on p.id = v.product_id
                                             where o.state = 'confirmed' and p.is_stocked and o.company_id = core.company_id() order by o.id limit 1""")
        oid = as_user("maria", "insert into sales.sales_order (party_id) values (%s) returning id", (party,))[0]
        as_user("maria", "insert into sales.sales_order_line (order_id, variant_id, quantity) values (%s, %s, 1) returning id", (oid, variant))
        ok(as_user("maria", "select sales.order_confirm(%s)", (oid,))[0] is not None, "the sales manager confirms a new order after the upgrade")
        with c.transaction():   # the warehouse delivers what is on hand (maintenance session: the receipt that tops up stock is not the point)
            c.execute("select set_config('app.user_id', '', true), set_config('app.company_ids', '', true)")
            t = c.execute("select id from inventory.transfer where group_key = %s and state <> 'done'", (f"sales.sales_order:{oid}",)).fetchone()
            if t:
                c.execute("select inventory.adjust(m.variant_id, m.source_location_id, a.on_hand + 5) "
                          "from inventory.movement m, inventory.available(m.variant_id, m.source_location_id) a where m.transfer_id = %s", (t[0],))
                c.execute("select inventory.movement_reserve(id) from inventory.movement where transfer_id = %s", (t[0],))
                c.execute("select inventory.transfer_validate(%s)", (t[0],))
        inv = as_user("maria", "select sales.order_create_invoice(%s)", (oid,))[0]
        as_user("alex", "select accounting.journal_entry_post(%s)", (inv,))
        ok(inv is not None, "the sales manager invoices it, the accountant posts the invoice")
        as_user("alex", "select accounting.register_payment(array[%s]::bigint[], (select id from accounting.journal where type = 'bank' "
                        "and company_id = core.company_id() order by id limit 1))", (inv,))
        ok(as_user("alex", "select payment_status from accounting.journal_entry where id = %s", (inv,))[0] in ("paid", "in_payment"),
           "and records the customer's payment")
        if c.execute("select to_regprocedure('core.check_invariants()') is not null").fetchone()[0]:
            bad = c.execute("select check_name, detail from core.check_invariants()").fetchall()
            ok(not bad, f"business invariants hold after the upgrade{': ' + str(bad[:3]) if bad else ''}")


ADDON = os.path.join(ROOT, "examples", "addons", "order_approval")


def checkout_with_addon(src, dest):
    """A gateway checkout (server/ and openapi/ of src) with the example add-on installed in addons/."""
    for part in ("server", "openapi"):
        if not os.path.isdir(os.path.join(dest, part)):
            shutil.copytree(os.path.join(src, part), os.path.join(dest, part), ignore=shutil.ignore_patterns("__pycache__"))
    shutil.copytree(ADDON, os.path.join(dest, "addons", "order_approval"), dirs_exist_ok=True)
    return dest


def extension_flow(base, k, label):
    """The add-on's rule through a gateway: an order over the threshold waits for a sales manager's approval."""
    from client import Sorlean, Problem
    maria = Sorlean(base, k["maria"], sleep=lambda s: None)
    product = next(p for p in maria.pages("/catalog/products", kind="service", limit=20) if (p.get("sales_price") or 0) > 0)
    variant = maria.get("/catalog/variants", product_id=product["id"])["data"][0]["id"]
    party = next(iter(maria.pages("/core/parties", is_customer="true", kind="company", limit=5)))["id"]
    order = maria.post("/sales/sales_orders", {"party_id": party})
    maria.post("/sales/sales_order_lines", {"order_id": order["id"], "variant_id": variant, "quantity": int(100000 / product["sales_price"]) + 10})
    try:
        maria.action("sales", "order_confirm", order_id=order["id"])
        refused = None
    except Problem as p:
        refused = p
    ok(refused is not None and refused.status == 422 and refused.code == "approval_required",
       f"{label}the add-on holds a large order for approval (422 approval_required)")
    try:
        Sorlean(base, k["will"], sleep=lambda s: None).post(f"/approval/orders/{order['id']}/approve", {})
        approved_by_will = True
    except Problem:
        approved_by_will = False
    ok(not approved_by_will, f"{label}the warehouse cannot approve it")
    maria.post(f"/approval/orders/{order['id']}/approve", {})
    ok(maria.action("sales", "order_confirm", order_id=order["id"]), f"{label}once the sales manager approves it, it is confirmed")


def through_gateway(root, db, port, k, label):
    import integration
    srv = integration.start_gateway(db, port, root)
    try:
        integration.client_flow(f"http://127.0.0.1:{port}", k, label)
        extension_flow(f"http://127.0.0.1:{port}", k, label)
    finally:
        srv.terminate()
        srv.wait()


def suites_on_upgraded(prev, db, fresh):
    load_previous(prev, db, demo=False)
    with connect(db) as c:
        bootstrap.migrate(c)
    same_schema(db, fresh, "an upgraded empty database has exactly the schema of a fresh install")
    out, okc = "", 0
    for f in sorted(os.listdir(os.path.join(ROOT, "tests"))):
        if re.match(r"\d+_.*\.sql$", f):
            r = run(["psql", "-q", "-v", "ON_ERROR_STOP=1", "-d", db, "-f", os.path.join("tests", f)], check=False)
            out += r.stdout + r.stderr
            if r.returncode:
                sys.exit(f"FAILED: tests/{f} on the upgraded database\n{r.stderr[-3000:]}")
    okc = out.count("NOTICE:  ok")
    ok(okc > 1000 and "ERROR:" not in out, f"every SQL suite passes on an upgraded empty database ({okc} assertions)")


def refusals(fresh, scratch):
    """The runner refuses, and changes nothing, whenever it cannot produce exactly the current schema."""
    files = bootstrap.migration_files()
    nxt = (files[-1][0] if files else 0) + 1

    def folder_with(extra_sql):
        d = tempfile.mkdtemp(prefix="sorlean_mig_")
        for _, _, path, _ in files:
            shutil.copy(path, d)
        for name in ("schema.json", "baseline.json"):
            shutil.copy(os.path.join(bootstrap.MIGRATIONS, name), d)
        if extra_sql is not None:
            open(os.path.join(d, f"{nxt:04d}_extra.sql"), "w").write(extra_sql)
        return d

    def stamped():
        clone(fresh, scratch)
        c = connect(scratch)
        bootstrap.stamp_fresh(c)
        return c

    def refused(c, folder, words, msg, during=None, **kw):
        before = bootstrap.manifest(c)
        ledger = c.execute("select count(*), max(version) from public.sorlean_migration").fetchone()
        blocker = None
        if during:   # another session holds a lock for as long as the upgrade tries
            blocker = connect(scratch)
            blocker.execute("begin")
            blocker.execute(during)
        try:
            bootstrap.migrate(c, folder, **kw)
        except bootstrap.UpgradeError as e:
            if blocker:
                blocker.execute("rollback")
                blocker.close()
            ok(words in str(e) and bootstrap.manifest(c) == before
               and c.execute("select count(*), max(version) from public.sorlean_migration").fetchone() == ledger, msg)
            return
        raise AssertionError(f"{msg}: the upgrade went through")

    with stamped() as c:
        ok(bootstrap.upgrade_plan(c)["state"] == "current", "a fresh install records every migration: nothing to do")
        refused(c, folder_with("create table core.half_done (id int);\nselect 1 / 0;"), "failed",
                "a failing migration rolls back everything before it in the same upgrade")
        refused(c, folder_with("create table core.no_comment (id int);"), "apply_conventions() refused",
                "a migration that breaks the conventions (a table without a comment) is rolled back")
        refused(c, folder_with("create table core.not_in_the_schema (like core._base including all);\n"
                               "comment on table core.not_in_the_schema is 'Not in sql/.';"), "differs from a fresh install",
                "a migration whose result differs from a fresh install is rolled back")
        refused(c, folder_with("alter table core.party add column surplus int;"), "stayed locked",
                "a table it cannot lock in time makes it give up without waiting forever", lock_timeout="1s",
                during="lock table core.party in access exclusive mode")
        if files:
            c.execute("update public.sorlean_migration set checksum = 'edited' where version = %s", (files[-1][0],))
            p = bootstrap.upgrade_plan(c)
            ok(p["state"] == "blocked" and "changed after it was applied" in " ".join(p["problems"]), "an edited migration blocks the upgrade")
            c.execute("update public.sorlean_migration set checksum = %s where version = %s", (files[-1][3], files[-1][0]))
        c.execute("insert into public.sorlean_migration (version, name, checksum, mode) values (%s, 'from_the_future', 'x', 'upgrade')", (nxt,))
        p = bootstrap.upgrade_plan(c)
        ok(p["state"] == "blocked" and "newer SORlean" in " ".join(p["problems"]), "a database upgraded by a newer release is not downgraded")
    clone(fresh, scratch)
    with connect(scratch) as c:   # no ledger and not the baseline (this release's schema, or one changed by hand)
        c.execute("comment on table core.party is 'changed by hand'")
        refused_adopt = False
        try:
            bootstrap.migrate(c)
        except bootstrap.UpgradeError as e:
            refused_adopt = "not the baseline" in str(e) and c.execute("select to_regclass('public.sorlean_migration')").fetchone()[0] is None
        ok(refused_adopt, "a database without a ledger is adopted only when its schema is the baseline's")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default=None, help="previous release (git revision); default: the commit in migrations/baseline.json")
    ap.add_argument("--keep", action="store_true", help="keep the sorlean_up_* databases")
    a = ap.parse_args()
    os.environ.setdefault("PGHOST", "/tmp")
    os.environ.setdefault("PGUSER", "postgres")
    base = a.base or json.load(open(os.path.join(bootstrap.MIGRATIONS, "baseline.json"))).get("commit", "685159a")
    prev = tempfile.mkdtemp(prefix="sorlean_prev_")
    extract_bytes(base, prev)
    t0 = time.time()
    fresh, demo, empty, scratch = (PREFIX + x for x in ("fresh", "demo", "empty", "scratch"))
    try:
        print(f"== previous release {base}, this release at migration {len(bootstrap.migration_files())}", flush=True)
        run(["sh", "load.sh", fresh])
        load_previous(prev, demo, demo=True)
        keys = demo_keys(demo)
        print("== the previous release, with an add-on and an external client", flush=True)
        sys.path[:0] = [os.path.join(ROOT, "tests"), os.path.join(ROOT, "examples", "integration")]
        with connect(demo) as c:
            ok(bootstrap.migrate_addon(c, "order_approval", os.path.join(ADDON, "migrations")) == [1], "the order approval add-on installs its migration")
            c.execute("insert into approval.threshold values (1, 100000)")
        through_gateway(checkout_with_addon(prev, prev), demo, 8768, keys, "previous release: ")
        with connect(demo) as c:
            cols = columns(c)
            before, books = fingerprint(c, cols), business(c)
            queued = {r[0] for r in c.execute("select id from comms.delivery where channel = 'email' and state = 'queued'")}
            shared_before, had_company = shared_rows(c)
        ok(sum(map(len, before.values())) > 10000, f"the previous release holds a populated business ({sum(map(len, before.values()))} rows in {len(before)} tables)")
        print("== upgrade", flush=True)
        t1 = time.time()
        with connect(demo) as c:
            plan = bootstrap.migrate(c)
        ok(plan["state"] == "adopt", f"the pre-ledger database is adopted and migrated ({len(plan['pending'])} migrations, {time.time() - t1:.1f} s)")
        with connect(demo) as c:
            after, books_after = fingerprint(c, cols), business(c)
            lost, added = compare(before, after)
            ok(not lost, "every row of every table is still there, unchanged" + (f" (lost or changed: {lost})" if lost else ""))
            ok(set(added) <= REFERENCE, "rows were added only to reference tables" + (f" ({added})" if added else ""))
            failed = {r[0] for r in c.execute("select id from comms.delivery where state = 'failed' and failure_reason like 'not sent: queued before%%'")}
            ok(queued and failed == queued and not c.execute("select count(*) from comms.delivery where channel = 'email' and state = 'queued'").fetchone()[0],
               f"the {len(queued)} e-mails queued before the upgrade are marked failed, to be re-queued by choice, not sent late")
            ok(c.execute("select command from core.job where name = 'accounting.posting_schedule'").fetchone()[0] == "select accounting.posting_schedule_run()",
               "the posting schedule job posts drafts one by one")
            ok(c.execute("select help from core.custom_field where entity = 'inventory.movement' and key = 'landed_cost'").fetchone()[0]
               == "Landed costs allocated to this receipt (inventory.landed_cost_validate).", "the landed cost field's help names the action that sets it")
            ok(not c.execute("select count(*) from sales.sales_order where state = 'confirmed' and not is_locked").fetchone()[0]
               and not c.execute("select count(*) from purchasing.purchase_order where state = 'confirmed' and not is_locked").fetchone()[0],
               "confirmed sales and purchase orders are locked")
            shared = shared_rows(c)[0] if c.execute("select count(*) from core.company").fetchone()[0] == 1 else shared_rows(c, had_company)[0] - shared_before
            ok(shared == 0,
               "a single company adopts its calendars, products, price lists and vendor prices without a company; several keep them shared")
            for k in BUSINESS:
                if k == "role grants":   # 0019 gives the sales manager the catalog and a view of the stock
                    added = set(books_after[k]) - set(books[k])
                    ok(set(books[k]) <= set(books_after[k]) and added == {("sales_manager", "catalog", "write", "all"), ("sales_manager", "inventory", "read", "all")},
                       f"{k}: identical, plus the sales manager's catalog and stock rights" + (f" ({added})" if added != {("sales_manager", "catalog", "write", "all"), ("sales_manager", "inventory", "read", "all")} else ""))
                    continue
                ok(books[k] == books_after[k], f"{k}: identical")
            ok(bootstrap.upgrade_plan(c)["state"] == "current", "the ledger records the upgrade: nothing left to do")
        same_schema(demo, fresh, "the upgraded schema is identical to a fresh install (pg_dump --schema-only: tables, functions, "
                    "policies, privileges; less the business's own custom-field indexes)", runtime_ddl=True)
        business_goes_on(demo, keys)
        print("== this release, with the same add-on and client", flush=True)
        with connect(demo) as c:
            ok(c.execute("select count(*) from public.sorlean_addon_migration where addon = 'order_approval'").fetchone()[0] == 1
               and bootstrap.migrate_addon(c, "order_approval", os.path.join(ADDON, "migrations")) == [],
               "the add-on's ledger is untouched by the upgrade: nothing to re-apply")
        through_gateway(checkout_with_addon(ROOT, tempfile.mkdtemp(prefix="sorlean_new_")), demo, 8769, keys, "this release: ")
        print("== the SQL suites on an upgraded empty database", flush=True)
        suites_on_upgraded(prev, empty, fresh)
        print("== refusals", flush=True)
        refusals(fresh, scratch)
        print("== API contract", flush=True)
        r = run([sys.executable, "tools/contract_check.py", "--base", base], check=False)
        print(r.stdout.strip())
        ok(r.returncode == 0, "no breaking change in the API contract since the previous release")
    finally:
        shutil.rmtree(prev, ignore_errors=True)
        if not a.keep:
            for db in (fresh, demo, empty, scratch):
                subprocess.run(["dropdb", "--if-exists", db], capture_output=True)
    print(f"\n{passed} upgrade checks passed in {time.time() - t0:.0f} s")


if __name__ == "__main__":
    main()
