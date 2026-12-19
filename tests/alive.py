#!/usr/bin/env python3
"""It Is Alive, three generations on a scratch database: the living company is born, its team takes 200 steps with no
delay (every kind of step at least once, none refused, each done by a team member through their own key), then it is
reborn twice: each time the old company is gone with its history and nothing is left behind, so a demo that runs for
months stays the size of one day.

    PGHOST=/tmp PGUSER=postgres python3 tests/alive.py [scratch_db]     (the database is recreated; default sorlean_alive)
"""
import collections, os, subprocess, sys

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
    owner = f"host={HOST} dbname={DB}"
    app = type("App", (), {})()
    app.dsn = f"host={HOST} dbname={DB} user=erp_gateway"
    app.pool = ConnectionPool(app.dsn, min_size=1, max_size=2, open=True)
    a = alive.Alive(app, owner, demo_wizard.Wizard)
    a.refresh()
    ok(a.state is None, "no living company before the first start")
    a.rebirth()
    ok(a.state and len(a.state["seats"]) == 7, f"born: {a.state['name'] if a.state else None}, with its team of seven")
    ok(sorted(s["name"] for s in a.state["seats"]) == sorted(alive.TEAM_NAMES.values()), "the team has its own names, not Northwind's")
    sizes = []
    for gen in (1, 2, 3):
        cid = a.state["company_id"]
        done, refused = collections.Counter(), collections.Counter()
        for kind in [s["kind"] for s in a.steps]:   # every kind once, then at random
            r = a.step(kind)
            if r:
                (done if r["ok"] else refused)[kind] += 1
        for _ in range(200):
            r = a.step()
            if r:
                (done if r["ok"] else refused)[r["kind"]] += 1
        ok(not refused, f"generation {gen}: no step refused ({dict(refused)})")
        missing = {s["kind"] for s in a.steps} - set(done) - {"lost"}   # losing a lead is a coin toss
        ok(not missing, f"generation {gen}: every kind of step happened ({sum(done.values())} steps)")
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
    ok(sizes[0] == sizes[1] == sizes[2] and sizes[2][1] <= 1, f"nothing piles up from one day to the next (rows left outside the company: contacts, audit entries, events {sizes})")
    app.pool.close()
    subprocess.run(["dropdb", "--if-exists", DB], check=False)
    print("\nthe living company is born, works and is reborn cleanly")


if __name__ == "__main__":
    main()
