"""The assistant's SQL guard (server/assistant.py Assistant._check_sql) without a database or a model: what it lets
through to the read-only sandbox and what it refuses. Run: .venv/bin/python tests/assistant_unit.py"""
import os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "server"))
import sorlean_api   # wires Problem into the assistant module
from assistant import Assistant
from sorlean_api import Problem

passed = 0


def ok(cond, msg):
    global passed
    if not cond:
        print(f"FAIL {msg}"); sys.exit(1)
    passed += 1
    print(f"ok  {msg}")


def refused(sql):
    try:
        Assistant._check_sql(Assistant, sql)
    except Problem as p:
        return p.code
    return None


ok(refused("select count(*) from crm.lead") is None, "a plain SELECT passes")
ok(refused("with t as (select 1) select * from t") is None, "a CTE passes")
ok(refused("update crm.lead set name = 'x'") == "query_rejected", "a write is refused")
ok(refused("select 1; drop table crm.lead") == "query_rejected", "a second statement is refused")
ok(refused("select count(*) from crm.lead, (select set_config('app.user_id','1',true)) s") == "query_rejected",
   "set_config (impersonating another user inside a SELECT) is refused")
ok(refused("with s as materialized (select SET_CONFIG('app.company_ids','1,2',true)) select * from s, core.company") == "query_rejected",
   "whatever the case or the shape of the query")
ok(refused("select pg_sleep(30)") == "query_rejected", "pg_sleep is refused")
ok(refused("select pg_read_file('/etc/passwd')") == "query_rejected", "server file access is refused")
ok(refused("select pg_terminate_backend(1)") == "query_rejected", "backend control is refused")
ok(refused("select current_setting('app.user_id')") is None, "reading a setting is harmless and allowed")
ok(refused("select name from catalog.product where name ilike '%set_configuration%'") is None,
   "the guard matches whole words only: a literal that merely contains one still passes")
print(f"\nall {passed} assistant guard checks passed")
