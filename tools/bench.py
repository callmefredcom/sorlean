#!/usr/bin/env python3
"""Benchmark: a small distributor's working day, run by concurrent clients through the real gateway (in-process, as
erp_gateway, with row-level security and every check on), on the demo business grown to a realistic size.

    PGHOST=/tmp PGUSER=postgres python3 tools/bench.py [--db sorlean_bench] [--orders 5000] [--clients 8] [--seconds 30]

Steps: load the schema and the demo; add --orders confirmed and invoiced orders (so lists, the ledger and the event log
have history); then for --seconds run --clients threads doing a weighted mix:

    browse      GET a filtered, sorted list page (orders, invoices, products, parties)        40%
    look up     GET one order with its party expanded                                         20%
    quote       create an order with three lines and confirm it (reserves stock, emits)       15%
    invoice     invoice a confirmed order and post the invoice                                10%
    pay         record a payment against an open invoice                                      10%
    search      core_search across every entity                                                5%

each as the user whose job it is (sales manager, administrator, accountant), and print, per operation, the count,
errors, p50, p95 and p99 latency, plus throughput. Then time the operator's
checks (core.ops_status, core.check_invariants) and the size of the database. Results depend on the machine: compare
runs on the same machine, and see /docs/operations for the figures of a reference run.
"""
import argparse, io, json, os, random, statistics, subprocess, sys, threading, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "server"))
import psycopg  # noqa: E402


def owner_dsn(db):
    return f"host={os.environ.get('PGHOST', '/tmp')} dbname={db} user={os.environ.get('PGUSER', 'postgres')}"


def grow(db, orders):
    """--orders more orders of company 1 (services, so no delivery waits), confirmed, invoiced and posted, a third of
    them paid: the ledger, events and audit history months of trading leave. Maintenance session, through the actions."""
    with psycopg.connect(owner_dsn(db), autocommit=True) as c:
        c.execute("select set_config('app.user_id', '', false), set_config('app.company_ids', '1', false)")
        parties = [r[0] for r in c.execute("select id from core.party where company_id = 1 and is_customer and kind = 'company'")]
        variants = [r[0] for r in c.execute("""select v.id from catalog.variant v join catalog.product p on p.id = v.product_id
                                                where p.company_id = 1 and p.sales_price > 0 and p.active and p.deleted_at is null and p.kind = 'service'""")]
        bank = c.execute("select id from accounting.journal where company_id = 1 and type = 'bank' order by id limit 1").fetchone()[0]
        rnd = random.Random(7)
        t0 = time.time()
        for i in range(orders):
            with c.transaction():
                oid = c.execute("insert into sales.sales_order (party_id, company_id) values (%s, 1) returning id", (rnd.choice(parties),)).fetchone()[0]
                for v in rnd.sample(variants, min(3, len(variants))):
                    c.execute("insert into sales.sales_order_line (order_id, variant_id, quantity) values (%s, %s, %s)", (oid, v, rnd.randint(1, 5)))
                c.execute("select sales.order_confirm(%s)", (oid,))
                inv = c.execute("select sales.order_create_invoice(%s, null, true)", (oid,)).fetchone()[0]
                if i % 3 == 0:
                    c.execute("select accounting.register_payment(array[%s]::bigint[], %s)", (inv, bank))
            if (i + 1) % 1000 == 0:
                print(f"   {i + 1} orders ({(i + 1) / (time.time() - t0):.0f}/s)", flush=True)
        c.execute("analyze")


class Client:
    """One person at the till of each role, calling the gateway's WSGI app directly (no network: what is measured is the
    gateway and the database). Each operation runs as the user whose job it is: the sales manager quotes and looks
    orders up, the administrator invoices, the accountant records payments."""
    def __init__(self, app, keys):
        self.app, self.keys, self.key = app, keys, None

    errors = {}

    def as_(self, role):
        self.key = self.keys[role]
        return self

    def call(self, method, path, body=None, query=""):
        raw = json.dumps(body).encode() if body is not None else b""
        env = {"REQUEST_METHOD": method, "PATH_INFO": path, "QUERY_STRING": query, "SERVER_NAME": "bench", "SERVER_PORT": "80",
               "REMOTE_ADDR": "127.0.0.1", "wsgi.input": io.BytesIO(raw), "CONTENT_LENGTH": str(len(raw)), "CONTENT_TYPE": "application/json",
               "HTTP_AUTHORIZATION": f"Bearer {self.key}", "wsgi.url_scheme": "http"}
        out = {}
        data = b"".join(self.app(env, lambda status, headers, exc=None: out.update(status=int(status.split()[0]))))
        body = json.loads(data) if data else None
        if out["status"] >= 400:
            k = f"{out['status']} {(body or {}).get('code')}"
            Client.errors[k] = Client.errors.get(k, 0) + 1
        return out["status"], body


def workload(client, rnd, facts):
    """One operation of the mix: (name, ok); facts["errors"] counts the error codes."""
    r = rnd.random()
    client = client.as_(rnd.choice(("sales", "admin", "accounts")) if r < 0.40 or r >= 0.95 else
                        "sales" if r < 0.75 else "admin" if r < 0.85 else "accounts")
    if r < 0.40:
        path, q = rnd.choice([("/sales/sales_orders", "state=confirmed&order=-id&limit=50"), ("/accounting/journal_entries", "type=customer_invoice&state=posted&order=-date&limit=50"),
                              ("/catalog/products", "order=name&limit=50"), ("/core/parties", "is_customer=true&order=name&limit=50")])
        st, _ = client.call("GET", path, query=q)
        return "browse", st == 200
    if r < 0.60:
        st, _ = client.call("GET", f"/sales/sales_orders/{rnd.choice(facts['orders'])}", query="expand=party_id")
        return "look up", st == 200
    if r < 0.75:
        st, o = client.call("POST", "/sales/sales_orders", {"party_id": rnd.choice(facts["parties"])})
        if st != 201:
            return "quote", False
        for v in rnd.sample(facts["variants"], 3):
            client.call("POST", "/sales/sales_order_lines", {"order_id": o["id"], "variant_id": v, "quantity": rnd.randint(1, 4)})
        st, _ = client.call("POST", "/sales/actions/order_confirm", {"order_id": o["id"]})
        if st == 200:
            with facts["lock"]:
                facts["confirmed"].append(o["id"])
        return "quote", st == 200
    if r < 0.85:
        with facts["lock"]:
            oid = facts["confirmed"].pop() if facts["confirmed"] else None
        if oid is None:
            return "invoice", True
        st, res = client.call("POST", "/sales/actions/order_create_invoice", {"order_id": oid, "post": True})
        if st == 200:
            with facts["lock"]:
                facts["invoices"].append(res["result"])
        return "invoice", st == 200
    if r < 0.95:
        with facts["lock"]:
            inv = facts["invoices"].pop() if facts["invoices"] else None
        if inv is None:
            return "pay", True
        st, _ = client.call("POST", "/accounting/actions/register_payment", {"journal_entry_ids": [inv], "journal_id": facts["bank"]})
        return "pay", st == 200
    st, _ = client.call("POST", "/core/actions/search", {"query": rnd.choice(["chair", "desk", "north", "invoice", "coffee", "S000"])})
    return "search", st == 200


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--db", default="sorlean_bench")
    ap.add_argument("--orders", type=int, default=5000)
    ap.add_argument("--clients", type=int, default=8)
    ap.add_argument("--seconds", type=int, default=30)
    ap.add_argument("--reuse", action="store_true", help="keep the database of the previous run (skips loading and growing)")
    a = ap.parse_args()
    os.environ.setdefault("PGHOST", "/tmp")
    os.environ.setdefault("PGUSER", "postgres")
    if not a.reuse:
        print(f"== loading {a.db} with the demo business", flush=True)
        subprocess.run([os.path.join(ROOT, "load.sh"), a.db], check=True, stdout=subprocess.DEVNULL)
        subprocess.run(["psql", "-q", "-d", a.db, "-v", "ON_ERROR_STOP=1", "-f", "demo/seed.sql"], cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
        print(f"== growing it by {a.orders} invoiced orders", flush=True)
        t0 = time.time()
        grow(a.db, a.orders)
        print(f"   done in {time.time() - t0:.0f} s", flush=True)
    os.environ.setdefault("SORLEAN_RATE_API", "1000000/60")   # the per-user rate limit would cap the load at 1,200 calls a minute
    import sorlean_api
    with psycopg.connect(owner_dsn(a.db), autocommit=True) as c:
        c.execute("select set_config('app.user_id', '', false)")
        keys = dict(c.execute("select case login when 'maria' then 'sales' when 'alex' then 'accounts' else 'admin' end, core.api_key_create(id, 'bench') "
                              "from core.app_user where login in ('maria', 'alex', 'admin')").fetchall())
        facts = {"orders": [r[0] for r in c.execute("select id from sales.sales_order where company_id = 1 order by random() limit 2000")],
                 "parties": [r[0] for r in c.execute("select id from core.party where company_id = 1 and is_customer and kind = 'company'")],
                 "variants": [r[0] for r in c.execute("""select v.id from catalog.variant v join catalog.product p on p.id = v.product_id
                                                          where p.company_id = 1 and p.sales_price > 0 and p.active and p.kind = 'service'""")],
                 "bank": c.execute("select id from accounting.journal where company_id = 1 and type = 'bank' order by id limit 1").fetchone()[0],
                 "confirmed": [], "invoices": [], "lock": threading.Lock()}
        size = c.execute("select pg_size_pretty(pg_database_size(current_database())), (select count(*) from sales.sales_order), "
                         "(select count(*) from accounting.journal_line), (select count(*) from core.event)").fetchone()
    app = sorlean_api.App(f"host={os.environ['PGHOST']} dbname={a.db} user=erp_gateway", pool_size=a.clients + 2)
    results, stop = [], time.time() + a.seconds

    def run(i):
        rnd, client = random.Random(i), Client(app, keys)
        while time.time() < stop:
            t = time.perf_counter()
            name, good = workload(client, rnd, facts)
            results.append((name, good, (time.perf_counter() - t) * 1000))
    print(f"== {a.clients} clients for {a.seconds} s on {size[0]} ({size[1]} orders, {size[2]} journal lines, {size[3]} events)", flush=True)
    threads = [threading.Thread(target=run, args=(i,)) for i in range(a.clients)]
    t0 = time.time()
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    elapsed = time.time() - t0
    print(f"\n{'operation':<10} {'count':>7} {'errors':>7} {'p50 ms':>8} {'p95 ms':>8} {'p99 ms':>8}")
    for name in ("browse", "look up", "quote", "invoice", "pay", "search"):
        ms = sorted(m for n, _, m in results if n == name)
        if not ms:
            continue
        q = lambda p: ms[min(len(ms) - 1, int(p * len(ms)))]
        print(f"{name:<10} {len(ms):>7} {sum(1 for n, g, _ in results if n == name and not g):>7} {statistics.median(ms):>8.1f} {q(0.95):>8.1f} {q(0.99):>8.1f}")
    print(f"\n{len(results)} operations in {elapsed:.0f} s: {len(results) / elapsed:.0f} operations/s")
    if Client.errors:
        print("errors: " + ", ".join(f"{k} x{n}" for k, n in sorted(Client.errors.items(), key=lambda x: -x[1])))
    with psycopg.connect(owner_dsn(a.db), autocommit=True) as c:
        c.execute("select set_config('app.user_id', '', false), set_config('app.company_ids', '', false)")
        for label, q in (("core.ops_status()", "select core.ops_status()"), ("core.check_invariants()", "select count(*) from core.check_invariants()")):
            t = time.perf_counter()
            n = c.execute(q).fetchone()[0]
            print(f"{label:<26} {(time.perf_counter() - t) * 1000:8.0f} ms" + (f"  ({n} violations)" if isinstance(n, int) else ""))
    app.pool.close()
    errors = sum(1 for _, g, _ in results if not g)
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
