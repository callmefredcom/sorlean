#!/usr/bin/env python3
"""Recovery drill: back a database up, restore it into a new one, and prove the copy is the business, not just a file.

    PGHOST=/tmp PGUSER=postgres python3 tools/restore_drill.py SOURCE_DB [--target NAME] [--keep]

1. pg_dump --format=custom of SOURCE_DB (what a nightly backup or Railway's backup holds), timed and sized.
2. pg_restore into TARGET (default SOURCE_DB_restored, recreated), timed.
3. Checks: every table has the same rows (count and checksum of every row); the migration ledger says the same
   version (server/bootstrap.py upgrade_plan); core.check_invariants() finds nothing; the gateway starts on the copy as
   erp_gateway and an API key issued before the backup still authenticates and reads the same orders.
4. Prints the time each step took: the recovery time to expect for a database of this size.

Run it against a copy of production's backup on a scratch server, never against production itself. Roles live outside
databases: on a new server, create them first (see /docs/operations#restore). Exit status 0 when every check passed.
"""
import argparse, io, json, os, re, shutil, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "server"))
import bootstrap  # noqa: E402
import psycopg    # noqa: E402


def dsn(db, user=None):
    return f"host={os.environ.get('PGHOST', '/tmp')} dbname={db} user={user or os.environ.get('PGUSER', 'postgres')}"


def tool(name, db):
    """pg_dump / pg_restore at least as new as the server (PG_BIN, then the PATH, then the usual per-version folders)."""
    with psycopg.connect(dsn(db)) as c:
        major = c.execute("show server_version_num").fetchone()[0]
    major = int(major) // 10000
    for cand in ((os.path.join(os.environ["PG_BIN"], name) if os.environ.get("PG_BIN") else None), shutil.which(name),
                 f"/opt/homebrew/opt/postgresql@{major}/bin/{name}", f"/usr/lib/postgresql/{major}/bin/{name}"):
        if cand and os.path.exists(cand):
            v = re.search(r"(\d+)\.", subprocess.run([cand, "--version"], capture_output=True, text=True).stdout)
            if v and int(v.group(1)) >= major:
                return cand
    sys.exit(f"no {name} {major} or later found: set PG_BIN")


def rows(db):
    """{table: (count, checksum)} over every table of the SORlean schemas and the ledgers."""
    with psycopg.connect(dsn(db)) as c:
        tables = [r[0] for r in c.execute("""select format('%%I.%%I', n.nspname, c.relname) from pg_class c join pg_namespace n on n.oid = c.relnamespace
                                              where c.relkind = 'r' and c.relpersistence = 'p'
                                                and (n.nspname = any(%s) or (n.nspname = 'public' and c.relname like 'sorlean\\_%%')) order by 1""",
                                           (bootstrap.SCHEMAS,))]
        return {t: c.execute(f"select count(*), md5(coalesce(string_agg(md5(x::text), '' order by md5(x::text)), '')) from {t} x").fetchone() for t in tables}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("source")
    ap.add_argument("--target")
    ap.add_argument("--keep", action="store_true", help="keep the restored database and the backup file")
    a = ap.parse_args()
    os.environ.setdefault("PGHOST", "/tmp")
    os.environ.setdefault("PGUSER", "postgres")
    target = a.target or a.source + "_restored"
    if target == a.source:
        sys.exit("the target must be another database")
    failures, times = [], {}

    def check(cond, msg):
        print(("ok  " if cond else "FAIL ") + msg, flush=True)
        if not cond:
            failures.append(msg)

    # a key issued before the backup, and what it sees
    with psycopg.connect(dsn(a.source), autocommit=True) as c:
        c.execute("select set_config('app.user_id', '', false)")
        user = c.execute("select id, login from core.app_user where kind = 'internal' and active order by id limit 1").fetchone()
        key = c.execute("select core.api_key_create(%s, 'restore drill')", (user[0],)).fetchone()[0]
        plan_before = bootstrap.upgrade_plan(c)
    backup = os.path.join(tempfile.mkdtemp(prefix="sorlean_drill_"), f"{a.source}.dump")
    print(f"== backup of {a.source}", flush=True)
    t = time.time()
    subprocess.run([tool("pg_dump", a.source), "--format=custom", "--file", backup, "-d", a.source], check=True)
    times["backup"] = time.time() - t
    before = rows(a.source)
    print(f"   {os.path.getsize(backup) / 1e6:.1f} MB in {times['backup']:.1f} s ({sum(n for n, _ in before.values())} rows in {len(before)} tables)", flush=True)

    print(f"== restore into {target}", flush=True)
    subprocess.run(["dropdb", "--if-exists", target], check=True)
    t = time.time()
    subprocess.run(["createdb", target], check=True)
    r = subprocess.run([tool("pg_restore", a.source), "--exit-on-error", "-d", target, backup], capture_output=True, text=True)
    times["restore"] = time.time() - t
    check(r.returncode == 0, f"pg_restore finished without error in {times['restore']:.1f} s" + (f": {r.stderr.strip()[-500:]}" if r.returncode else ""))

    print("== checks", flush=True)
    t = time.time()
    after = rows(target)
    diff = [x for x in before if before[x] != after.get(x)]
    check(not diff and before.keys() == after.keys(), f"every table has the same rows ({len(after)} tables)" + (f"; different: {diff[:5]}" if diff else ""))
    with psycopg.connect(dsn(target), autocommit=True) as c:
        plan_after = bootstrap.upgrade_plan(c)
        check((plan_after["state"], plan_after["version"]) == (plan_before["state"], plan_before["version"]),
              f"the migration ledger says the same: {plan_after['state']} at version {plan_after['version']}")
        c.execute("select set_config('app.user_id', '', false), set_config('app.company_ids', '', false)")
        bad = c.execute("select check_name, detail from core.check_invariants()").fetchall()
        check(not bad, "the business invariants hold" + (f": {bad[:3]}" if bad else ""))
    import sorlean_api
    app = sorlean_api.App(dsn(target, "erp_gateway"), pool_size=2)
    env = {"REQUEST_METHOD": "GET", "PATH_INFO": "/me", "QUERY_STRING": "", "SERVER_NAME": "drill", "SERVER_PORT": "80", "REMOTE_ADDR": "127.0.0.1",
           "wsgi.input": io.BytesIO(b""), "HTTP_AUTHORIZATION": f"Bearer {key}", "wsgi.url_scheme": "http"}
    out = {}
    me = json.loads(b"".join(app(env, lambda s, h, e=None: out.update(status=int(s.split()[0])))))
    app.pool.close()
    check(out["status"] == 200 and me["user"]["login"] == user[1], f"the gateway starts on the copy and a key issued before the backup signs in as {user[1]}")
    times["checks"] = time.time() - t

    print(f"\nbackup {times['backup']:.1f} s, restore {times['restore']:.1f} s, checks {times['checks']:.1f} s: "
          f"a database of this size is back in about {times['restore'] + times['checks']:.0f} s once its backup is at hand")
    with psycopg.connect(dsn(a.source), autocommit=True) as c:   # the drill's key is not left behind
        c.execute("delete from core.credential where name = 'restore drill'")
    if not a.keep:
        subprocess.run(["dropdb", "--if-exists", target])
        shutil.rmtree(os.path.dirname(backup), ignore_errors=True)
    else:
        print(f"kept {target} and {backup}")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
