#!/usr/bin/env python3
"""Correctness under contention and failure: concurrent requests, retries, failed actions and hostile callers must
neither corrupt business state nor get past a permission.

    PGHOST=/tmp PGUSER=postgres python3 tests/concurrency.py [dbname]

Loads a fresh database with the demo business, then, as its users (API keys through core.begin_request, exactly as the
gateway does, and through the gateway itself, in-process):

  * contention: orders reserving the same scarce stock, invoices posted at once, the same invoice posted and paid
    twice at once, invoices and credit notes posted at once in a hash-chained journal, overlapping reconciliations,
    identical requests sharing an Idempotency-Key;
  * failure: an action failing halfway through another domain leaves nothing behind;
  * boundaries: company isolation over every action that takes a record id, privilege escalation, [action-only]
    columns written directly, the trust bracket, pooled connections that must forget who used them last, and
    profile roles prepared by the first of many simultaneous requests;
  * invariants (core.check_invariants) after every scenario.

Deadlocks and serialization failures are retried as a client would (up to 5 times) and counted. Production data is
never touched: everything happens in the database named on the command line (default sorlean_conc), recreated here.
"""
import io, json, os, random, re, subprocess, sys, threading, time
from datetime import date
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "server"))
import psycopg  # noqa: E402

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
ONLY = next((a.split("=", 1)[1].split(",") for a in sys.argv[1:] if a.startswith("--only=")), None)   # --only=isolation,escalation
REUSE = "--reuse" in sys.argv   # keep the database of the previous run (with --only, while working on one scenario)
DB = ARGS[0] if ARGS else "sorlean_conc"
HOST = os.environ.setdefault("PGHOST", "/tmp")
OWNER = f"host={HOST} dbname={DB} user={os.environ.setdefault('PGUSER', 'postgres')}"
GATEWAY = f"host={HOST} dbname={DB} user=erp_gateway"
RETRYABLE = ("40P01", "40001")   # deadlock detected, serialization failure: the client retries
passed, retries = 0, {"count": 0}
lock = threading.Lock()


def ok(cond, msg):
    global passed
    if not cond:
        raise AssertionError(msg)
    passed += 1
    print("ok  " + msg, flush=True)


def owner():
    return psycopg.connect(OWNER, autocommit=True)


def maint(sql, args=()):
    """One statement as the database owner in maintenance mode (no app user: setup and inspection only)."""
    with owner() as c, c.transaction():
        c.execute("select set_config('app.user_id', '', true), set_config('app.company_ids', '', true)")
        cur = c.execute(sql, args or None)
        return cur.fetchall() if cur.description else None


class Caller:
    """A user acting through its API key, as the gateway does it: one transaction per call, identity from
    core.begin_request, role erp_api (or the user's profile role). Retries deadlocks and serialization failures."""
    def __init__(self, key, companies=None):
        self.key, self.companies = key, companies

    def run(self, sql, args=(), conn=None):
        for attempt in range(6):
            c = conn or psycopg.connect(GATEWAY, autocommit=True)
            try:
                with c.transaction():
                    ident = c.execute("select core.begin_request(%s, %s::bigint[])", (self.key, self.companies)).fetchone()[0]
                    if not ident:
                        raise PermissionError("key refused")
                    c.execute("set local role erp_api")
                    if ident.get("db_role", "erp_api") != "erp_api":
                        c.execute(f'set local role "{ident["db_role"]}"')
                    cur = c.execute(sql, args or None)
                    return cur.fetchall() if cur.description else None
            except psycopg.Error as e:
                if e.sqlstate in RETRYABLE and attempt < 5:
                    with lock:
                        retries["count"] += 1
                    time.sleep(random.uniform(0.01, 0.05) * (attempt + 1))
                    continue
                raise
            finally:
                if conn is None:
                    c.close()

    def one(self, sql, args=()):
        rows = self.run(sql, args)
        return rows[0][0] if rows else None

    def outcome(self, sql, args=()):
        """('ok', value) or ('error', problem code or SQLSTATE)."""
        try:
            return "ok", self.one(sql, args)
        except psycopg.Error as e:
            return "error", (e.diag.message_detail if e.sqlstate == "ERP01" and e.diag.message_detail else e.sqlstate)


def at_once(n, fn):
    """Run fn(i) for i in range(n) on n threads released together; returns the results (exceptions included)."""
    gate = threading.Barrier(n)

    def go(i):
        gate.wait()
        try:
            return fn(i)
        except Exception as e:   # noqa: BLE001 - the scenario inspects it
            return e
    with ThreadPoolExecutor(n) as pool:
        return list(pool.map(go, range(n)))


def invariants(msg):
    bad = maint("select check_name, entity, entity_id, detail from core.check_invariants()")
    ok(not bad, f"invariants hold {msg}" + (f": {bad[:3]}" if bad else ""))


# ------------------------------------------------------------------ set-up
def setup():
    if REUSE:
        return {k: Caller(v) for k, v in maint("select login, core.api_key_create(id, 'concurrency') from core.app_user "
                                               "where login in ('admin','maria','sam','alex','will','robo','globex','iso')")}
    subprocess.run([os.path.join(ROOT, "load.sh"), DB], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(["psql", "-q", "-d", DB, "-v", "ON_ERROR_STOP=1", "-f", "demo/seed.sql"], cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
    # iso: an administrator of company 1 only, to probe the other companies' records
    maint("""insert into core.party (name, kind, company_id) values ('Iso Admin', 'person', 1);
             insert into core.app_user (login, party_id, kind, company_id) select 'iso', id, 'internal', 1 from core.party where name = 'Iso Admin';
             insert into core.user_role select u.id, r.id from core.app_user u, core.role r where u.login = 'iso' and r.code = 'admin';""")
    keys = dict(maint("select login, core.api_key_create(id, 'concurrency') from core.app_user where login in ('admin','maria','sam','alex','will','robo','globex','iso')"))
    # a product of its own, so no demo order competes for its stock
    maint("""insert into catalog.product (name, kind, is_stocked, sales_price, company_id, unit_id)
             select 'Contended widget', 'goods', true, 50, 1, unit_id from catalog.product where company_id = 1 and is_stocked order by id limit 1""")
    return {k: Caller(v) for k, v in keys.items()}


def stock_location():
    return maint("select stock_location_id from inventory.warehouse where company_id = 1 order by id limit 1")[0][0]


def customer():
    return maint("select id from core.party where company_id = 1 and is_customer and kind = 'company' order by id limit 1")[0][0]


def new_order(caller, variant, qty, party=None):
    oid = caller.one("insert into sales.sales_order (party_id) values (%s) returning id", (party or customer(),))
    caller.run("insert into sales.sales_order_line (order_id, variant_id, quantity) values (%s, %s, %s)", (oid, variant, qty))
    return oid


# ------------------------------------------------------------------ contention
def stock_contention(u):
    print("== stock: eight orders reserve the same ten units at once", flush=True)
    variant = maint("select v.id from catalog.variant v join catalog.product p on p.id = v.product_id where p.name = 'Contended widget'")[0][0]
    loc = stock_location()
    maint("select inventory.adjust(%s, %s, 10)", (variant, loc))
    orders = [new_order(u["maria"], variant, 3) for _ in range(8)]
    res = at_once(8, lambda i: u["maria"].one("select sales.order_confirm(%s)", (orders[i],)))
    ok(all(isinstance(r, str) for r in res), f"every order is confirmed ({sum(isinstance(r, str) for r in res)}/8)")
    on_hand, reserved = maint("select sum(quantity), sum(reserved_qty) from inventory.stock_level where variant_id = %s", (variant,))[0]
    held = maint("""select coalesce(sum(ml.quantity), 0) from inventory.movement_line ml join inventory.movement m on m.id = ml.movement_id
                     where m.variant_id = %s and ml.is_reserved and m.state not in ('done','cancelled')""", (variant,))[0][0]
    ok(on_hand == 10 and reserved == 10 and held == 10, f"exactly the ten units on hand are reserved, never more (reserved {reserved}, held by movements {held})")
    states = sorted(r[0] for r in maint("select m.state from inventory.movement m where m.variant_id = %s and m.state <> 'done'", (variant,)))
    ok(states.count("reserved") == 3 and states.count("partially_reserved") == 1, f"three orders fully reserved, one partly, the rest waiting ({states})")
    # the warehouse ships two of them at once while sales cancels another
    picks = maint("""select t.id from inventory.transfer t join inventory.movement m on m.transfer_id = t.id
                      where m.variant_id = %s and m.state = 'reserved' order by t.id limit 2""", (variant,))
    cancel = maint("""select o.id from sales.sales_order o where o.id = any(%s) and not exists (select 1 from inventory.transfer t
                       where t.group_key = 'sales.sales_order:' || o.id and t.id = any(%s)) order by o.id desc limit 1""",
                   (orders, [p[0] for p in picks]))[0][0]
    res = at_once(3, lambda i: u["will"].one("select inventory.transfer_validate(%s)", (picks[i][0],)) if i < 2
                  else u["maria"].run("select sales.order_cancel(%s)", (cancel,)))
    ok(not any(isinstance(r, Exception) for r in res), f"two deliveries and a cancellation run side by side ({res})")
    on_hand = maint("select sum(quantity) from inventory.stock_level where variant_id = %s and location_id in (select inventory.location_tree(%s))", (variant, loc))[0][0]
    ok(on_hand == 4, f"on hand drops by exactly what shipped (10 - 6 = {on_hand})")
    invariants("after reservations, deliveries and a cancellation in parallel")


def posting_contention(u):
    print("== invoices: twenty posted at once, one posted by five clerks at once", flush=True)
    variant = maint("select v.id from catalog.variant v join catalog.product p on p.id = v.product_id where p.company_id = 1 and p.kind = 'service' order by v.id limit 1")[0][0]
    journal = maint("select (settings ->> 'sale_journal_id')::bigint from core.company where id = 1")[0][0]
    invs = []
    for _ in range(21):
        oid = new_order(u["maria"], variant, 1)
        u["maria"].one("select sales.order_confirm(%s)", (oid,))
        invs.append(u["maria"].one("select sales.order_create_invoice(%s)", (oid,)))
    before = maint("select count(*) from accounting.journal_entry where journal_id = %s and state = 'posted'", (journal,))[0][0]
    names = at_once(20, lambda i: u["alex"].one("select accounting.journal_entry_post(%s)", (invs[i],)))
    ok(all(isinstance(n, str) for n in names) and len(set(names)) == 20, "twenty invoices posted at once get twenty distinct numbers")
    seq = sorted(int(re.search(r"(\d+)$", n).group(1)) for n in names)
    ok(seq == list(range(seq[0], seq[0] + 20)), f"with no gap ({seq[0]} .. {seq[-1]})")
    target = invs[20]
    res = at_once(5, lambda i: u["alex"].outcome("select accounting.journal_entry_post(%s)", (target,)))
    oks = [r for r in res if r[0] == "ok"]
    ok(len(oks) == 1 and all(r == ("error", "entry_not_draft") for r in res if r[0] != "ok"),
       f"the same invoice posted five times at once: posted once, refused four times as entry_not_draft ({res})")
    ok(maint("select count(*) from core.event where topic = 'accounting.journal_entry.posted' and entity_id = %s", (target,))[0][0] == 1,
       "and announced once")
    ok(maint("select count(*) from accounting.journal_entry where journal_id = %s and state = 'posted'", (journal,))[0][0] == before + 21,
       "21 more posted invoices, no more")
    invariants("after concurrent posting")
    return invs


def hash_chain_contention(u):
    print("== hash chain: twelve invoices and twelve credit notes, the journal's first, posted at once in a hash-chained journal", flush=True)
    journal = maint("""insert into accounting.journal (company_id, code, name, type, default_account_id, hash_chain)
                       select 1, 'HCC', 'Hash-chained sales', 'sale', default_account_id, true from accounting.journal
                        where id = (select (settings ->> 'sale_journal_id')::bigint from core.company where id = 1) returning id""")[0][0]
    party = customer()
    drafts = [maint("""with m as (insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on)
                                  values (1, %s, %s, %s, current_date) returning id)
                       insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price) select id, 'product', 'Service', 1, 100 from m
                       returning journal_entry_id""", (journal, "customer_credit_note" if i % 2 else "customer_invoice", party))[0][0] for i in range(24)]
    # the journal's first invoice and first credit note: their numberings are created by this race
    names = at_once(24, lambda i: u["alex"].one("select accounting.journal_entry_post(%s)", (drafts[i],)))
    ok(all(isinstance(n, str) for n in names), f"all 24 posted, the numberings created on the way ({[n for n in names if not isinstance(n, str)][:2]})")
    year = date.today().year
    ok(sorted(names) == sorted([f"HCC/{year}/{n:05d}" for n in range(1, 13)] + [f"RHCC/{year}/{n:05d}" for n in range(1, 13)]),
       f"numbered 1 to 12 in each numbering, with no gap ({sorted(names)[:2]} ..)")
    ok(maint("select array_agg(integrity_seq order by integrity_seq) from accounting.journal_entry where journal_id = %s", (journal,))[0][0] == list(range(1, 25)),
       "they take positions 1 to 24 in the chain, one each")
    bad = maint("select problem, name, detail from accounting.integrity_check(%s)", (journal,))
    ok(not bad, "each chains from the one posted before it: integrity_check finds nothing wrong" + (f": {bad[:3]}" if bad else ""))


def stock_journal_throughput(u, clerks=8, products=20, rounds=8):
    print(f"== stock journals: {clerks} clerks at two sites count {products} perpetual products each, {rounds} times, "
          "first in the shared miscellaneous journal, then with a stock journal per site", flush=True)
    # stock on two accounts, the accountant's entries on two others, so the stock ledger stays equal to the valuation
    a, b, c, d = [r[0] for r in maint("select id from accounting.account where company_id = 1 and type not in ('receivable','payable') "
                                      "and not is_reconcilable order by id limit 4")]
    maint(f"""insert into catalog.category (name, costing_method, valuation) values ('Throughput', 'standard', 'perpetual');
              insert into accounting.category_account (category_id, company_id, stock_valuation_account_id, stock_variation_account_id)
              select id, 1, {a}, {b} from catalog.category where name = 'Throughput';
              insert into catalog.product (name, kind, is_stocked, sales_price, company_id, unit_id, category_id)
              select 'Throughput ' || n, 'goods', true, 10, 1, (select unit_id from catalog.product where company_id = 1 and is_stocked order by id limit 1),
                     (select id from catalog.category where name = 'Throughput') from generate_series(1, {clerks * products}) n;
              update catalog.variant v set cost = 2 from catalog.product p where p.id = v.product_id and p.name like 'Throughput %';
              insert into inventory.warehouse (name, code, company_id) values ('Throughput B', 'TPB', 1)""")
    sites = [r[0] for r in maint("select id from inventory.warehouse where company_id = 1 and (code = 'TPB' or id = (select min(id) from inventory.warehouse where company_id = 1)) order by id")]
    locs = {w: maint("select stock_location_id from inventory.warehouse where id = %s", (w,))[0][0] for w in sites}
    variants = [r[0] for r in maint("select v.id from catalog.variant v join catalog.product p on p.id = v.product_id where p.name like 'Throughput %' order by v.id")]
    misc = maint("select (settings ->> 'misc_journal_id')::bigint from core.company where id = 1")[0][0]

    def run(first_qty):
        """Each clerk counts its own products at its site, one transaction per count; meanwhile an accountant posts
        ten entries in the miscellaneous journal. Returns (seconds, slowest accountant posting in seconds)."""
        drafts = [maint("""with m as (insert into accounting.journal_entry (company_id, journal_id, type, ref) values (1, %s, 'entry', 'throughput') returning id)
                           insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit)
                           select id, 1, x.acc, 'throughput', x.d, x.c from m, (values (%s, 1, 0), (%s, 0, 1)) x(acc, d, c) returning journal_entry_id""",
                        (misc, c, d))[0][0] for _ in range(10)]
        waits = []

        def clerk(i):
            if i == clerks:   # the accountant
                for d in drafts:
                    t = time.time()
                    u["admin"].one("select accounting.journal_entry_post(%s)", (d,))
                    waits.append(time.time() - t)
                    time.sleep(0.05)
                return None
            mine, loc = variants[i * products:(i + 1) * products], locs[sites[i % 2]]
            for r in range(rounds):
                u["admin"].run("select count(inventory.adjust(v, %s, %s)) from unnest(%s::bigint[]) v", (loc, first_qty + r, mine))
            return None
        t0 = time.time()
        res = at_once(clerks + 1, clerk)
        ok(not any(isinstance(r, Exception) for r in res), f"every count and posting succeeds ({[r for r in res if isinstance(r, Exception)][:1]})")
        return time.time() - t0, max(waits)

    n = clerks * products * rounds
    shared, shared_wait = run(1)
    stock = maint("""select count(*) from accounting.journal_entry m join accounting.journal_line l on l.journal_entry_id = m.id and l.variant_id = any(%s)
                      where m.journal_id = %s and l.debit > 0""", (variants, misc))[0][0]
    ok(stock == n, f"shared: the {n} stock entries are in the miscellaneous journal ({stock})")
    for code, w in zip(("TPA", "TPB"), sites):
        maint("insert into accounting.journal (company_id, code, name, type) values (1, %s, %s, 'general')", (code, "Stock " + code))
        maint("update inventory.warehouse set stock_journal_id = (select id from accounting.journal where company_id = 1 and code = %s) where id = %s", (code, w))
    split, split_wait = run(1 + rounds)
    year = date.today().year
    for code in ("TPA", "TPB"):
        names = sorted(r[0] for r in maint("select m.name from accounting.journal_entry m join accounting.journal j on j.id = m.journal_id where j.code = %s and j.company_id = 1", (code,)))
        ok(names == [f"{code}/{year}/{k:05d}" for k in range(1, n // 2 + 1)], f"per site: {code} holds its site's {n // 2} entries, numbered with no gap")
    print(f"   shared journal:   {n} stock entries in {shared:.2f} s ({n / shared:.0f}/s), an accountant's posting waited up to {shared_wait * 1000:.0f} ms", flush=True)
    print(f"   journal per site: {n} stock entries in {split:.2f} s ({n / split:.0f}/s), an accountant's posting waited up to {split_wait * 1000:.0f} ms", flush=True)
    invariants("after counts at two sites at once")


def payment_contention(u, invs):
    print("== payments: the same invoice paid by four clerks at once; overlapping reconciliations", flush=True)
    bank = maint("select id from accounting.journal where company_id = 1 and type = 'bank' order by id limit 1")[0][0]
    inv = invs[0]
    res = at_once(4, lambda i: u["alex"].outcome("select accounting.register_payment(array[%s]::bigint[], %s)", (inv, bank)))
    paid = [r for r in res if r[0] == "ok"]
    ok(len(paid) == 1, f"one payment is recorded, the other three are refused as a sequential retry would be ({res})")
    due, status = maint("select balance_due, payment_status from accounting.journal_entry where id = %s", (inv,))[0]
    ok(due == 0 and status in ("paid", "in_payment"), f"the invoice is settled exactly once (due {due}, {status})")
    # overlapping reconciliations: payments on account, then two clerks match overlapping sets at once
    party = maint("select party_id from accounting.journal_entry where id = %s", (invs[1],))[0][0]
    pays = [u["alex"].one("select accounting.register_payment(array[%s]::bigint[], %s)", (invs[i], bank)) for i in (1, 2)]
    lines = maint("""select l.id from accounting.journal_line l join accounting.account a on a.id = l.account_id and a.type = 'receivable'
                      where l.journal_entry_id = any(%s) and l.balance_due <> 0""", ([invs[3], invs[4], invs[5]],))
    ok(len(lines) == 3, "three open receivable lines to fight over")
    unreconciled = [r[0] for r in maint("""select l.id from accounting.journal_line l join accounting.account a on a.id = l.account_id and a.type = 'receivable'
                                             where l.journal_entry_id in (select journal_entry_id from accounting.payment where id = any(%s))""", (pays,))]
    ids = [x[0] for x in lines]
    res = at_once(2, lambda i: u["alex"].outcome("select accounting.reconcile(%s::bigint[])", (ids[i:i + 2] + unreconciled,)))
    ok(all(r[0] in ("ok", "error") for r in res), f"two overlapping reconciliations finish ({res})")
    invariants(f"after concurrent payments and reconciliations of party {party}")


def idempotency(u, keys):
    print("== duplicate requests: ten identical POSTs with one Idempotency-Key, through the gateway", flush=True)
    import sorlean_api
    app = sorlean_api.App(GATEWAY, pool_size=12)

    def http(key, method, path, body=None, headers=None):
        raw = json.dumps(body).encode() if body is not None else b""
        env = {"REQUEST_METHOD": method, "PATH_INFO": path, "QUERY_STRING": "", "SERVER_NAME": "test", "SERVER_PORT": "80",
               "REMOTE_ADDR": "127.0.0.1", "wsgi.input": io.BytesIO(raw), "CONTENT_LENGTH": str(len(raw)), "CONTENT_TYPE": "application/json",
               "HTTP_AUTHORIZATION": f"Bearer {key}", "wsgi.url_scheme": "http"}
        for k, v in (headers or {}).items():
            env["HTTP_" + k.upper().replace("-", "_")] = v
        out = {}
        data = b"".join(app(env, lambda status, hdrs, exc=None: out.update(status=int(status.split()[0]))))
        return out["status"], (json.loads(data) if data else None)

    name = f"Retry storm {time.time()}"
    res = at_once(10, lambda i: http(keys["maria"], "POST", "/crm/leads", {"name": name}, {"Idempotency-Key": "lead-1"}))
    ok(all(r[0] == 201 for r in res) and len({r[1]["id"] for r in res}) == 1, f"all ten get 201 with the same lead ({sorted({r[0] for r in res})})")
    ok(maint("select count(*) from crm.lead where name = %s", (name,))[0][0] == 1, "and exactly one lead exists")
    st, body = http(keys["maria"], "POST", "/crm/leads", {"name": name + " (other)"}, {"Idempotency-Key": "lead-1"})
    ok(st == 422 and body["code"] == "idempotency_key_reused", "the same key with another body is refused (422 idempotency_key_reused)")
    st, body = http(keys["sam"], "POST", "/crm/leads", {"name": name + " (sam)"}, {"Idempotency-Key": "lead-1"})
    ok(st == 201 and body["name"].endswith("(sam)"), "keys are per user: another user's identical key is a new request")
    oid = new_order(u["maria"], maint("select v.id from catalog.variant v join catalog.product p on p.id = v.product_id where p.company_id = 1 and p.kind = 'service' order by v.id limit 1")[0][0], 1)
    res = at_once(6, lambda i: http(keys["maria"], "POST", "/sales/actions/order_confirm", {"order_id": oid}, {"Idempotency-Key": f"confirm-{oid}"}))
    ok(all(r == res[0] for r in res) and res[0][0] == 200, "six retries of an action get the first answer")
    ok(maint("select count(*) from core.event where topic = 'sales.sales_order.confirmed' and entity_id = %s", (oid,))[0][0] == 1, "the order is confirmed once")
    st, _ = http(keys["maria"], "POST", "/sales/actions/order_confirm", {"order_id": oid})
    ok(st == 422, "without a key, a second confirmation is refused by the state machine (422)")

    print("== pooled connections forget who used them", flush=True)
    seen = []
    for i in range(40):
        k = ("maria", "robo", "globex", "alex")[i % 4]
        st, me = http(keys[k], "GET", "/me")
        seen.append(me["user"]["login"] == k)
        if i % 5 == 0:   # failures in between: a business error, a permission error, an unknown key
            http(keys["robo"], "POST", "/crm/leads", {"name": "x"})
            http(keys["maria"], "POST", "/sales/actions/order_confirm", {"order_id": -1})
            http("sor_" + "0" * 48, "GET", "/me")
    ok(all(seen), "40 requests over a small pool, interleaved with failures: each sees only its own identity")
    st, _ = http(keys["globex"], "GET", "/me", headers={"X-Company-Ids": "2"})
    ok(st == 403, "a company the caller does not belong to is refused, whoever used the connection before")
    leaks = []
    for _ in range(4):
        with app.pool.connection() as c:
            leaks.append(c.execute("select current_user, current_setting('app.user_id', true), current_setting('app.company_ids', true)").fetchone())
    ok(all(r[0] == "erp_gateway" and not r[1] and not r[2] for r in leaks), f"connections back in the pool carry no role and no identity ({leaks[0]})")
    app.pool.close()


# ------------------------------------------------------------------ failure
def rollback_on_failure(u):
    print("== failure: an action that fails in another domain leaves nothing behind", flush=True)
    variant = maint("select v.id from catalog.variant v join catalog.product p on p.id = v.product_id where p.name = 'Contended widget'")[0][0]
    maint("select inventory.adjust(%s, %s, 50)", (variant, stock_location()))
    maint("""create function pg_temp_fail_hook(bigint, jsonb) returns void language plpgsql as $$
             begin raise exception 'downstream system refused'; end $$""".replace("pg_temp_fail_hook", "core.test_fail_hook"))
    maint("insert into core.hook (topic, handler) values ('sales.sales_order.confirmed', 'core.test_fail_hook')")
    oid = new_order(u["maria"], variant, 5)
    before = maint("""select (select count(*) from inventory.transfer), (select count(*) from inventory.movement), (select count(*) from core.event),
                             (select sum(reserved_qty) from inventory.stock_level where variant_id = %s)""", (variant,))[0]
    r = u["maria"].outcome("select sales.order_confirm(%s)", (oid,))
    ok(r[0] == "error", f"a hook failing after the delivery was created fails the confirmation ({r})")
    after = maint("""select (select count(*) from inventory.transfer), (select count(*) from inventory.movement), (select count(*) from core.event),
                            (select sum(reserved_qty) from inventory.stock_level where variant_id = %s)""", (variant,))[0]
    ok(after == before and maint("select state from sales.sales_order where id = %s", (oid,))[0][0] == "draft",
       "no transfer, movement, reservation or event survives; the order is still a draft")
    maint("delete from core.hook where handler = 'core.test_fail_hook'; drop function core.test_fail_hook(bigint, jsonb)")
    ok(u["maria"].one("select sales.order_confirm(%s)", (oid,)) is not None, "once the cause is gone, the same call succeeds")
    # an invoice that cannot be posted (period locked) is not created either
    svc = maint("select v.id from catalog.variant v join catalog.product p on p.id = v.product_id where p.company_id = 1 and p.kind = 'service' order by v.id limit 1")[0][0]
    o2 = new_order(u["maria"], svc, 1)
    u["maria"].one("select sales.order_confirm(%s)", (o2,))
    maint("update core.company set sales_locked_until = current_date where id = 1")
    n = maint("select count(*) from accounting.journal_entry")[0][0]
    r = u["admin"].outcome("select sales.order_create_invoice(%s, null, true)", (o2,))
    ok(r == ("error", "period_locked") and maint("select count(*) from accounting.journal_entry")[0][0] == n,
       "invoicing and posting into a locked period creates no invoice at all")
    maint("update core.company set sales_locked_until = null where id = 1")
    invariants("after failed actions")


# ------------------------------------------------------------------ boundaries
def placeholder(t):
    return {"integer": 1, "numeric": 1, "text": "x", "date": "2025-01-01", "boolean": False, "jsonb": "{}", "text[]": ["x"],
            "timestamp with time zone": "2025-01-01T00:00:00Z", "interval": "1 day"}.get(t)


def company_isolation(u):
    print("== company isolation: every id parameter of every action, given another company's record", flush=True)
    tables = [r[0] for r in maint("""select n.nspname || '.' || c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
                                      where c.relkind = 'r' and n.nspname = any('{core,comms,catalog,crm,sales,accounting,inventory,purchasing,mfg,hr,project,pos,web,marketing}')
                                        and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'company_id' and not a.attisdropped)
                                      order by 1""")]
    by_name = {}
    for t in tables:
        by_name.setdefault(t.split(".")[1], []).append(t)
    # the other companies' data, table by table: what a leak would change
    probe_sql = " union all ".join(f"select {i}, count(*), md5(coalesce(string_agg(md5(t::text), '' order by md5(t::text)), '')) from {t} t where company_id <> 1"
                                   for i, t in enumerate(tables))

    def others():
        return {tables[i]: (n, h) for i, n, h in maint(probe_sql)}

    acts = maint(r"""
      select p.proname, n.nspname, (select array_agg(x order by o) from unnest(p.proargnames) with ordinality y(x, o) where o <= p.pronargs),
             (select array_agg(format_type(t, null) order by o) from unnest(p.proargtypes) with ordinality y(t, o)), p.pronargs - p.pronargdefaults
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where obj_description(p.oid, 'pg_proc') like '@action%%' and p.provolatile = 'v' and n.nspname <> 'demo'
         and p.proname not in ('company_open', 'load_pack', 'api_key_create', 'user_invite')""")

    alias = {"order": ("sales.sales_order", "purchasing.purchase_order", "mfg.production_order"), "line": ("accounting.bank_statement_line",),
             "batch": ("accounting.payment_batch", "inventory.batch"), "feed": ("accounting.bank_feed",), "run": ("core.workflow_run",),
             "statement": ("accounting.bank_statement",), "transaction": ("accounting.payment_transaction",), "production": ("mfg.production_order",),
             "repair": ("mfg.repair_order",), "session": ("pos.session",), "sale": ("pos.sale",), "register": ("pos.register",),
             "vat_filing": ("accounting.vat_filing",), "mandate": ("accounting.sepa_mandate",), "list": ("marketing.mailing_list",),
             "post": ("web.forum_post", "web.blog_post"), "company": ("core.company",)}

    def target(schema, pname):
        stem = re.sub(r"_ids?$", "", pname[2:])
        cands = (f"{schema}.{stem}", f"{schema}.{schema}_{stem}") + tuple(t for t in alias.get(stem, ()) if t.startswith(schema + "."))
        cands += tuple(by_name.get(stem, ())) + alias.get(stem, ()) + tuple(by_name.get(stem.split("_")[-1], ()))
        return next((c for c in cands if c in tables or c == "core.company"), None)

    def row_of(t, company, n=1):
        if t == "core.company":
            return [company]
        return [r[0] for r in maint(f"select id from {t} where company_id = %s order by id limit %s", (company, n))]

    leaks, probed = [], 0
    for name, schema, argnames, types, required in acts:
        argnames, types = argnames or [], types or []
        idpos = [i for i, (a, t) in enumerate(zip(argnames, types)) if a and re.match(r"p_\w+_ids?$", a) and t in ("bigint", "bigint[]") and target(schema, a)]
        for i in idpos:
            foreign = row_of(target(schema, argnames[i]), 2, 2)
            if not foreign:
                continue
            args = []
            for j, (a, t) in enumerate(zip(argnames, types)):
                if j == i:
                    args.append(foreign if t == "bigint[]" else foreign[0])
                elif j in idpos:
                    mine = row_of(target(schema, a), 1, 2)
                    args.append(mine if t == "bigint[]" else (mine[0] if mine else None))
                elif j < required:
                    args.append(placeholder(t))
                else:
                    break
            before, events = others(), maint("select coalesce(max(id), 0) from core.event")[0][0]
            try:
                u["iso"].run(f"select {schema}.{name}({', '.join(['%s'] * len(args))})", args)
                outcome = "ok"
            except psycopg.Error as e:
                outcome = e.diag.message_detail if e.sqlstate == "ERP01" else e.sqlstate
            probed += 1
            after = others()
            changed = [t for t in tables if before[t] != after[t]]
            ev = maint("select count(*) from core.event where id > %s and company_id <> 1", (events,))[0][0]
            if changed or ev:
                leaks.append(f"{schema}.{name} with {argnames[i]} of company 2 ({outcome}): changed {changed[:4]}" + (f", {ev} events" if ev else ""))
    for x in leaks:
        print("   LEAK " + x, flush=True)
    ok(probed >= 80 and not leaks, f"{probed} calls gave an action another company's record: none changed another company's data")
    invariants("after the isolation sweep")


def privilege_escalation(u):
    print("== privilege escalation", flush=True)
    sam_id = maint("select id from core.app_user where login = 'sam'")[0][0]
    admin_id = maint("select id from core.app_user where login = 'admin'")[0][0]
    attempts = {
        "grant oneself the admin role": ("select core.user_set_roles(%s, array['admin'])", (sam_id,)),
        "insert a role directly": ("insert into core.user_role select %s, id from core.role where code = 'admin' returning role_id", (sam_id,)),
        "widen one's role's grants": ("update core.role_grant set level = 'admin' where role_id = (select id from core.role where code = 'sales_user') returning role_id", ()),
        "join another company": ("insert into core.user_company values (%s, 2) returning company_id", (sam_id,)),
        "issue a key for the administrator": ("select core.api_key_create(%s, 'stolen')", (admin_id,)),
        "register a webhook (administrators only)": ("insert into core.webhook (name, topic_pattern, url) values ('x', '%%', 'https://evil.example') returning id", ()),
        "schedule arbitrary SQL": ("insert into core.job (name, command) values ('x', 'drop schema sales cascade') returning id", ()),
        "take over the identity settings": ("select set_config('app.user_id', %s::text, true)", (admin_id,)),
        "open a trust bracket": ("select core.trust_begin()", ()),
        "forge a trusted call": ("insert into core.trusted_call values (pg_current_xact_id(), 1) returning depth", ()),
        "call an internal function": ("select inventory.stock_level_add(1, 1, 1, 100)", ()),
        "make oneself a system user": ("update core.app_user set kind = 'system' where id = %s returning id", (sam_id,)),
    }
    for what, (sql, args) in attempts.items():
        r = u["sam"].outcome(sql, args)
        ok(r[0] == "error" or r == ("ok", None), f"a salesperson cannot {what} ({r[1]})")
    ok(maint("select count(*) from core.user_role ur join core.role r on r.id = ur.role_id where ur.user_id = %s and r.code = 'admin'", (sam_id,))[0][0] == 0
       and maint("select kind from core.app_user where id = %s", (sam_id,))[0][0] == "internal"
       and maint("select count(*) from core.role_grant g join core.role r on r.id = g.role_id where r.code = 'sales_user' and g.level = 'admin'")[0][0] == 0,
       "and nothing about sam or the sales roles changed")
    r = u["admin"].outcome("update core.job set command = 'select 1' where name = 'core.purge_trash' returning id")
    ok(r == ("error", "job_command_fixed"), "even an administrator cannot change what a scheduled job runs")
    for login in ("robo", "globex"):
        r = u[login].outcome("select sales.order_confirm((select min(id) from sales.sales_order where state = 'draft'))")
        ok(r[0] == "error", f"{login} cannot act on orders ({r[1]})")
    ok(Caller(u["globex"].key, [2]).outcome("select 1")[0] == "error", "a portal user cannot switch into another company")


def action_only_columns(u):
    print("== [action-only] columns cannot be written directly, even by an administrator", flush=True)
    cols = maint(r"""select n.nspname || '.' || c.relname, a.attname, format_type(a.atttypid, null) from pg_attribute a join pg_class c on c.oid = a.attrelid
                       join pg_namespace n on n.oid = c.relnamespace
                      where c.relkind = 'r' and col_description(c.oid, a.attnum) like '%%[action-only]%%' and not a.attisdropped
                        and n.nspname not in ('demo') order by 1, 2""")
    other = {"boolean": 'not coalesce("{c}", false)', "numeric": 'coalesce("{c}", 0) + 1', "integer": 'coalesce("{c}", 0) + 1',
             "bigint": 'coalesce("{c}", 0) + 1', "date": "coalesce(\"{c}\", current_date) + 1", "jsonb": "coalesce(\"{c}\", '{{}}') || '{{\"x\": 1}}'",
             "timestamp with time zone": "coalesce(\"{c}\", now()) + interval '1 day'"}
    tried, slipped = 0, []
    for table, col, typ in cols:
        has_company = maint("select count(*) from pg_attribute where attrelid = %s::regclass and attname = 'company_id'", (table,))[0][0]
        row = maint(f"select id from {table} where company_id = 1 order by id limit 1" if has_company else f"select id from {table} order by id limit 1")
        if not row:
            continue
        tried += 1
        value = other.get(typ, "coalesce(\"{c}\"::text, '') || '-changed'").format(c=col)
        r = u["admin"].outcome(f'update {table} set "{col}" = {value} where id = %s returning id', (row[0][0],))
        if r != ("error", "action_only"):
            slipped.append(f"{table}.{col} {r}")
    ok(tried > 30 and not slipped, f"{tried} [action-only] columns refused a direct change with action_only" + (f"; not refused: {slipped}" if slipped else ""))


def first_use_profiles(u):
    print("== a permission change, then eight users of the same new profile at the same instant", flush=True)
    maint("""insert into core.party (name, kind, company_id) select 'Profile ' || g, 'person', 1 from generate_series(1, 8) g;
             insert into core.app_user (login, party_id, kind, company_id) select 'profile.' || p.id, p.id, 'internal', 1 from core.party p where p.name like 'Profile %';
             insert into core.user_role select u.id, r.id from core.app_user u, core.role r where u.login like 'profile.%' and r.code in ('employee', 'sales_user')""")
    callers = [Caller(k) for (k,) in maint("select core.api_key_create(id, 'profile') from core.app_user where login like 'profile.%' order by id")]
    # a column newly restricted for some role: everyone who may still read it needs a profile role that does not exist yet
    maint("""insert into core.field_permission (role_id, entity, field, can_read, can_update)
             select id, 'crm.lead', 'expected_revenue', false, false from core.role where code = 'pos_user' on conflict do nothing""")
    before = maint("select count(*) from core.request_profile")[0][0]
    res = at_once(8, lambda i: callers[i].one("select count(*) from crm.lead"))
    ok(all(isinstance(r, int) for r in res), f"all eight first requests succeed while one of them prepares the profile role ({[type(r).__name__ for r in res]})")
    ok(maint("select count(*) from core.request_profile")[0][0] == before + 1, "and the role is prepared once")


def trust_bracket(u):
    print("== the trust bracket stays inside the action that opened it", flush=True)
    with psycopg.connect(GATEWAY, autocommit=True) as c:
        variant = maint("select v.id from catalog.variant v join catalog.product p on p.id = v.product_id where p.company_id = 1 and p.kind = 'service' order by v.id limit 1")[0][0]
        oid = new_order(u["maria"], variant, 1)
        u["maria"].run("select sales.order_confirm(%s)", (oid,), conn=c)   # opens and closes brackets internally
        ok(u["sam"].run("select core.is_trusted()", conn=c)[0][0] is False, "the next request on the same connection is not trusted")
        r = u["sam"].outcome("select sales.order_confirm(%s)", (oid,))
        ok(r[0] == "error", "nor can it act on what the previous caller could")
    ok(maint("select count(*) from core.trusted_call")[0][0] == 0, "no bracket is left open once transactions end, failed ones included")


def main():
    t0 = time.time()
    print(f"== loading {DB} with the demo business", flush=True)
    u = setup()
    keys = {k: c.key for k, c in u.items()}
    def want(name):
        return ONLY is None or name in ONLY
    if want("stock"):
        stock_contention(u)
    if want("posting") or want("payments"):
        invs = posting_contention(u)
        if want("payments"):
            payment_contention(u, invs)
    if want("hashchain"):
        hash_chain_contention(u)
    if want("stockjournals"):
        stock_journal_throughput(u)
    if want("idempotency"):
        idempotency(u, keys)
    if want("rollback"):
        rollback_on_failure(u)
    if want("isolation"):
        company_isolation(u)
    if want("escalation"):
        privilege_escalation(u)
    if want("guards"):
        action_only_columns(u)
    if want("profiles"):
        first_use_profiles(u)
    if want("trust"):
        trust_bracket(u)
    invariants("at the end")
    print(f"\n{passed} checks passed in {time.time() - t0:.0f} s ({retries['count']} deadlock or serialization retries)")


if __name__ == "__main__":
    main()
