#!/usr/bin/env python3
"""It Is Alive, three generations on a scratch database: the living company is born, its team takes 200 steps with no
delay (every kind of step at least once, none refused, each done by a team member through their own key), then it is
reborn twice: each time the old company is gone with its history and nothing is left behind, so a demo that runs for
months stays the size of one day.

    PGHOST=/tmp PGUSER=postgres python3 tests/alive.py [scratch_db]     (the database is recreated; default sorlean_alive)
"""
import collections, json, os, subprocess, sys
from datetime import datetime, timezone

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "server"))
import psycopg
from psycopg_pool import ConnectionPool
import alive, demo_wizard

DB = sys.argv[1] if len(sys.argv) > 1 else "sorlean_alive"
HOST = os.environ.get("PGHOST", "/tmp")


def ok(cond, msg):
    if not cond:
        sys.exit(f"FAIL {msg}")
    print(f"ok  {msg}")


class Problem(Exception):
    def __init__(self, *a, **k):
        super().__init__(a)


def main():
    subprocess.run([os.path.join(ROOT, "load.sh"), DB], check=True, stdout=subprocess.DEVNULL)
    demo_wizard.Problem = Problem
    owner = f"host={HOST} dbname={DB} user={os.environ.get('PGUSER', 'postgres')}"
    os.environ["SORLEAN_PROVISION_DSN"] = owner   # the wizard provisions on this connection, as under the gateway
    app = type("App", (), {})()
    app.dsn = f"host={HOST} dbname={DB} user=erp_gateway"
    app.pool = ConnectionPool(app.dsn, min_size=1, max_size=2, open=True)
    a = alive.Alive(app, owner, demo_wizard.Wizard)
    a.refresh()
    ok(a.state is None, "no living company before the first start")
    # reborn at the same quiet hour every day, never less than two hours after birth
    a.hours = None
    at = lambda iso: a.rebirth_time(datetime.fromisoformat(iso)).astimezone(a.tz).strftime("%Y-%m-%d %H:%M")
    ok(at("2026-12-19T09:00:00+00:00") == "2026-12-20 05:00", "born at 10:00 in Brussels, reborn at 05:00 the next morning")
    ok(at("2026-12-20T03:30:00+00:00") == "2026-12-21 05:00", "born at 04:30, not reborn half an hour later but the next day")
    a.rebirth()
    ok(a.state and len(a.state["seats"]) == 7, f"born: {a.state['name'] if a.state else None}, with its team of seven")
    ok(sorted(s["name"] for s in a.state["seats"]) == sorted(alive.TEAM_NAMES.values()), "the team has its own names, not Northwind's")
    sizes = []
    for gen in (1, 2, 3):
        cid = a.state["company_id"]
        with psycopg.connect(owner) as c:
            ok(c.execute("select count(*) from comms.template where company_id = %s and code = 'sales.quotation'", (cid,)).fetchone()[0] == 1,
               f"generation {gen}: the company has a quotation e-mail template of its own")
        done, refused, why = collections.Counter(), collections.Counter(), {}
        for kind in [s["kind"] for s in a.steps]:   # every kind once, then at random
            r = a.step(kind)
            if r:
                (done if r["ok"] else refused)[kind] += 1
                r["ok"] or why.setdefault(kind, r.get("text"))
        for _ in range(200):
            r = a.step()
            if r:
                (done if r["ok"] else refused)[r["kind"]] += 1
                r["ok"] or why.setdefault(r["kind"], r.get("text"))
        ok(not refused, f"generation {gen}: no step refused ({dict(refused)}: {why})")
        # losing a lead is a coin toss; a new stoppage waits for a station to be up, and at zero delay none has been down four minutes yet
        missing = {s["kind"] for s in a.steps} - set(done) - {"lost", "report_stop"}
        ok(not missing, f"generation {gen}: every kind of step happened ({sum(done.values())} steps{', missing: ' + ', '.join(sorted(missing)) if missing else ''})")
        with psycopg.connect(owner) as c:
            team = {s["user_id"] for s in a.state["seats"]}
            who = {r[0] for r in c.execute("select distinct user_id from demo.alive_step where company_id = %s", (cid,))}
            ok(who <= team, f"generation {gen}: every step was done by a member of the team")
            ok(c.execute("select count(*) > 0 from core.audit_log where company_id = %s and user_id = any(%s)", (cid, list(team))).fetchone()[0],
               f"generation {gen}: their changes are in the audit trail under their names")
        a.rebirth()
        with psycopg.connect(owner) as c:
            q = lambda sql, *x: c.execute(sql, x).fetchone()[0]
            ok(q("select count(*) from core.company where id = %s", cid) == 0, f"generation {gen}: reborn, the old company is gone")
            ok(q("select count(*) from core.audit_log where company_id = %s", cid) + q("select count(*) from core.event where company_id = %s", cid) == 0,
               f"generation {gen}: with its history")
            ok(q("select count(*) from core.company") == 1 and q("select name from core.company") == "Brightspoke Cycles", f"generation {gen}: one living company, under its own name")
            # rows outside the living company: what earlier days left behind (only its own legal entity's creation, filed before the company existed)
            sizes.append((q("select count(*) from core.party where company_id is distinct from %s", a.state["company_id"]),
                          q("select count(*) from core.audit_log where company_id is distinct from %s", a.state["company_id"]),
                          q("select count(*) from core.event where company_id is distinct from %s", a.state["company_id"])))
    # a helper lends a hand: a writable seat, marked as a guest everywhere
    hand = a.lend_hand()
    ok(hand and a.is_guest(hand["login"]) and not a.is_seat(hand["login"]), "a visitor lending a hand gets a seat of their own, not one of the team's")
    # a visitor's own company: their colleagues keep working in it, never as the visitor (the admin seat)
    bp, _ = demo_wizard.Wizard(app.dsn).validate({"company": {"name": "Visitor Bakery", "country": "BE"}, "domains": ["contacts", "catalog", "sales", "accounting", "crm"], "scale": "small"}, naming=False)
    job = {"id": "v", "blueprint": bp, "steps": []}
    w = demo_wizard.Wizard(app.dsn); w.on_event = lambda *x, **k: None; w.run(job)
    vid = job["result"]["company_id"]
    a.visitors_read = 0
    a.visitor_pace = (0, 0)
    for _ in range(40):
        for v in a.visitors.values():
            v["next"] = 0
        a.visitor_steps()
    with psycopg.connect(owner) as c:
        n, admins = c.execute("""select count(*), count(*) filter (where u.base = 'admin') from demo.alive_step s join demo.users(%s) u on u.user_id = s.user_id
                                  where s.company_id = %s and s.ok""", (vid, vid)).fetchone()
    ok(n > 0, f"a visitor's own company comes alive: their colleagues took {n} steps in it")
    ok(admins == 0, "never as the visitor: the administrator's seat is theirs")
    ok(sizes[0] == sizes[1] == sizes[2] and sizes[2][1] <= 1, f"nothing piles up from one day to the next (rows left outside the company: contacts, audit entries, events {sizes})")
    app.pool.close()
    subprocess.run(["dropdb", "--if-exists", DB], check=False)
    print("\nthe living company is born, works and is reborn cleanly")


if __name__ == "__main__":
    main()
