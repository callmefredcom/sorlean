#!/usr/bin/env python3
"""The integration examples (examples/integration/) against a running gateway and the worker: an external client that
loses answers and retries, and a webhook receiver that goes down, refuses forgeries and catches up.

    PGHOST=/tmp PGUSER=postgres python3 tests/integration.py [dbname]

Loads the demo business into the database named (default sorlean_integ), starts server/sorlean_api.py as erp_gateway on
port 8776 and a receiver on 8777, and runs server/worker.py rounds in-process on the owner connection.
client_flow() is also run by tests/upgrade.py, before and after an upgrade, against the gateway of each release.
"""
import json, os, socket, subprocess, sys, time, urllib.error, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [os.path.join(ROOT, "server"), os.path.join(ROOT, "examples", "integration")]
import psycopg                         # noqa: E402
from client import Sorlean, Problem    # noqa: E402
from receiver import Receiver          # noqa: E402

passed = 0


def ok(cond, msg):
    global passed
    if not cond:
        raise AssertionError(msg)
    passed += 1
    print("ok  " + msg, flush=True)


def dsn(db, user=None):
    return f"host={os.environ.get('PGHOST', '/tmp')} dbname={db} user={user or os.environ.get('PGUSER', 'postgres')}"


def start_gateway(db, port, root=ROOT):
    """server/sorlean_api.py of the given checkout, as erp_gateway, on a loopback port; waits for /health."""
    srv = subprocess.Popen([sys.executable, os.path.join(root, "server", "sorlean_api.py"), "--port", str(port), "--dsn", dsn(db, "erp_gateway"),
                            "--client", os.path.join(root, "nowhere")],
                           cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env={**os.environ, "SORLEAN_JOBS_DSN": ""})
    for _ in range(100):
        try:
            urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=1)
            return srv
        except Exception:
            if srv.poll() is not None:
                sys.exit("gateway did not start:\n" + srv.stdout.read())
            time.sleep(0.2)
    srv.kill()
    sys.exit("gateway did not answer")


def keys(db, logins=("admin", "maria", "alex", "will")):
    with psycopg.connect(dsn(db), autocommit=True) as c:
        c.execute("select set_config('app.user_id', '', false)")
        return dict(c.execute("select login, core.api_key_create(id, 'integration') from core.app_user where login = any(%s)", (list(logins),)).fetchall())


class LosesFirstAnswer:
    """An opener that lets the request through, then loses the answer the first time: the server did the work,
    the client never heard back (a timeout, a reset, a proxy giving up)."""
    def __init__(self):
        self.lost = 0

    def __call__(self, req, timeout=None):
        resp = urllib.request.urlopen(req, timeout=timeout)
        if req.get_method() != "GET" and not self.lost:
            self.lost += 1
            resp.read()
            raise TimeoutError("the answer was lost on the way back")
        return resp


def client_flow(base, k, label=""):
    """What an integration does every day, with a lost answer on the first write. Returns the order id."""
    flaky = LosesFirstAnswer()
    sales = Sorlean(base, k["maria"], opener=flaky, sleep=lambda s: None)
    party = next(iter(Sorlean(base, k["maria"]).pages("/core/parties", is_customer="true", kind="company", limit=5)))["id"]
    service = next(p for p in Sorlean(base, k["maria"]).pages("/catalog/products", kind="service", limit=20))["id"]
    variant = Sorlean(base, k["maria"]).get("/catalog/variants", product_id=service)["data"][0]["id"]
    ref = f"integration-{label}-{time.time()}"
    order = sales.post("/sales/sales_orders", {"party_id": party, "client_ref": ref})
    ok(flaky.lost == 1 and sales.retried == 1, f"{label}a lost answer is retried with the same Idempotency-Key")
    found = Sorlean(base, k["maria"]).get("/sales/sales_orders", client_ref=ref)["data"]
    ok(len(found) == 1 and found[0]["id"] == order["id"], f"{label}and the order exists once")
    sales.post("/sales/sales_order_lines", {"order_id": order["id"], "variant_id": variant, "quantity": 2})
    ok(sales.action("sales", "order_confirm", order_id=order["id"]), f"{label}the order is confirmed")
    try:
        sales.action("sales", "order_confirm", order_id=order["id"])
        ok(False, "a second confirmation should be refused")
    except Problem as p:
        ok(p.status == 422 and p.code == "order_not_quotation", f"{label}confirming twice is a business refusal with a stable code ({p.code}), not retried")
    try:
        Sorlean(base, k["will"]).action("accounting", "journal_entry_post", journal_entry_id=1)
        ok(False, "the warehouse should not post entries")
    except Problem as p:
        ok(p.status in (403, 404), f"{label}a permission refusal is reported, not retried ({p.status} {p.code})")
    return order["id"]


def main():
    db = sys.argv[1] if len(sys.argv) > 1 else "sorlean_integ"
    os.environ.setdefault("PGHOST", "/tmp")
    os.environ.setdefault("PGUSER", "postgres")
    os.environ["SORLEAN_WEBHOOK_ALLOW_PRIVATE"] = "1"   # the receiver is on this machine
    import worker
    subprocess.run([os.path.join(ROOT, "load.sh"), db], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(["psql", "-q", "-d", db, "-v", "ON_ERROR_STOP=1", "-f", "demo/seed.sql"], cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
    k = keys(db)
    gw_port, rx_port = 8776, 8777   # e2e_api.py uses 8765 and 8766, upgrade.py 8768 and 8769
    srv = start_gateway(db, gw_port)
    base = f"http://127.0.0.1:{gw_port}"
    rx = Receiver("integration-secret")
    rx_server = rx.serve(rx_port)
    owner = psycopg.connect(dsn(db), autocommit=True)
    try:
        print("== the client", flush=True)
        admin = Sorlean(base, k["admin"])
        hook = admin.post("/core/webhooks", {"name": "integration", "topic_pattern": "sales.sales_order.%",
                                             "url": f"http://127.0.0.1:{rx_port}/events", "secret": "integration-secret"})
        order = client_flow(base, k)

        print("== webhooks", flush=True)
        worker.run_once(owner)
        got = [e for e in rx.events if e["entity_id"] == order]
        ok([e["topic"] for e in got] == ["sales.sales_order.confirmed"], "the receiver gets the confirmation, signed and verified")
        admin.action("core", "webhook_replay", webhook_id=hook["id"], from_event_id=got[0]["id"], to_event_id=got[0]["id"])
        worker.run_once(owner)
        ok(rx.duplicates == 1 and len([e for e in rx.events if e["entity_id"] == order]) == 1, "a replayed event is recognised as a duplicate by its id")

        rx_server.shutdown()
        rx_server.server_close()
        second = client_flow(base, k, "while the receiver is down: ")
        worker.run_once(owner)
        st = owner.execute("select d.status, d.attempts, d.last_status_code, d.next_attempt_at > now() from core.webhook_delivery d join core.event e on e.id = d.event_id "
                           "where d.webhook_id = %s and e.entity_id = %s", (hook["id"], second)).fetchone()
        ok(st[0] == "pending" and st[1] == 1 and st[2] is None and st[3], f"an unreachable receiver leaves the delivery pending, to be tried later ({st})")
        rx_server = rx.serve(rx_port)
        rx.fail_next = 1
        owner.execute("update core.webhook_delivery set next_attempt_at = now() where status = 'pending'")
        worker.run_once(owner)
        ok(owner.execute("select last_status_code from core.webhook_delivery d join core.event e on e.id = d.event_id where e.entity_id = %s and d.webhook_id = %s",
                         (second, hook["id"])).fetchone()[0] == 503, "a receiver answering 503 gets another attempt later")
        owner.execute("update core.webhook_delivery set next_attempt_at = now() where status = 'pending'")
        worker.run_once(owner)
        ok(any(e["entity_id"] == second for e in rx.events), "back up, the receiver gets what it missed")

        print("== dead letters and recovery", flush=True)
        owner.execute("update core.webhook set url = %s where id = %s", (f"http://127.0.0.1:{rx_port}/wrong-secret", hook["id"]))
        rx.secret = "rotated-without-telling-sorlean"
        third = client_flow(base, k, "with a mismatched secret: ")
        for _ in range(10):
            owner.execute("update core.webhook_delivery set next_attempt_at = now() where status = 'pending'")
            worker.run_once(owner)
        ok(rx.refused >= 10, "every attempt with a signature the receiver cannot verify is refused (401)")
        status = admin.action("core", "ops_status")
        dead = [p for p in status["problems"] if p["code"] == "webhook_dead"]
        ok(status["status"] == "failing" and dead and dead[0]["retry_safe"], "after ten attempts the delivery is dead, and the status says a replay is safe")
        rx.secret = "integration-secret"
        ok(admin.action("core", "webhook_replay", webhook_id=hook["id"]) >= 1, "with the secrets matching again, the operator replays the dead deliveries")
        worker.run_once(owner)
        ok(any(e["entity_id"] == third for e in rx.events), "and the receiver gets them")
        ok(admin.action("core", "ops_status")["status"] in ("ok", "degraded"), "nothing is failing any more")

        print("== catching up without webhooks", flush=True)
        last = max(e["id"] for e in rx.events)
        missed = list(Sorlean(base, k["admin"]).events_since(last - 1, "sales.sales_order.confirmed"))
        ok(missed and missed[0]["id"] == last, "an integration can also read every event after the last one it processed")
        try:
            Sorlean(base, "sor_" + "0" * 48).get("/me")
            ok(False, "an unknown key should be refused")
        except Problem as p:
            ok(p.status == 401, "an unknown key is a 401, not retried")
    finally:
        owner.close()
        srv.terminate()
        rx_server.shutdown()
    print(f"\n{passed} integration checks passed")


if __name__ == "__main__":
    main()
