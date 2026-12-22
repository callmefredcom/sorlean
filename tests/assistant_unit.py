"""The assistant's SQL guard (server/assistant.py Assistant._check_sql) without a database or a model: what it lets
through to the read-only sandbox and what it refuses; the trash filters it drops from tables without a trash, and the
dates it writes for the summary. Run: .venv/bin/python tests/assistant_unit.py"""
import os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "server"))
import sorlean_api   # wires Problem into the assistant module
from types import SimpleNamespace
from zoneinfo import ZoneInfo
import assistant as assistant_mod
from assistant import Assistant, readable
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

# trash filters: only tables with a deleted_at column have a trash
a = Assistant.__new__(Assistant)
a.catalog = SimpleNamespace(by_entity={"core.event": {"cols": {"id": {}, "occurred_at": {}}},
                                       "core.party": {"cols": {"id": {}, "name": {}, "deleted_at": {}}},
                                       "core.app_user": {"cols": {"id": {}, "party_id": {}}}})
ok(a._trash_filters("select min(occurred_at) from core.event where deleted_at is null")
   == "select min(occurred_at) from core.event where true", "a trash filter on a table without a trash is dropped")
sql = ("select e.topic from core.event e join core.app_user u on u.id = e.user_id join core.party p on p.id = u.party_id "
       "where e.deleted_at is null and u.deleted_at IS NULL and p.deleted_at is null")
ok(a._trash_filters(sql).endswith("where true and true and p.deleted_at is null"), "per alias: kept only where the table has a trash")
ok(a._trash_filters("select count(*) from core.party where deleted_at is null") == "select count(*) from core.party where deleted_at is null",
   "kept on a table with a trash")
ok(a._trash_filters("select 1 from core.event, core.party where deleted_at is null").endswith("deleted_at is null"),
   "an unqualified filter stays when any table of the query has a trash")
ok(a._trash_filters("with t as (select * from core.party) select * from t where t.deleted_at is null").endswith("t.deleted_at is null"),
   "a filter on a name it cannot resolve (a CTE) stays")

# the tables a question needs: picked by the model from every table, with the tables they reference
a.catalog = SimpleNamespace(by_entity={"core.party": {"fks": {}}, "core.app_user": {"fks": {"party_id": "core.party"}},
                                       "core.company": {"fks": {}}, "mfg.work_center": {"fks": {"plant_id": "mfg.plant"}},
                                       "mfg.plant": {"fks": {}}, "mfg.time_log": {"fks": {"work_center_id": "mfg.work_center"}},
                                       "crm.lead": {"fks": {}}})
a.index = "(index)"
def picks(reply, ctx=None, history=(), question="question", remembered=False):
    assistant_mod.chat = lambda *args, **kw: reply
    if not remembered:
        a._picks = {}
    return a._pick_tables("base", "model", list(history), question, None, ctx)
got = picks('{"tables": ["mfg.time_log"]}')
ok(got[:3] == ["core.party", "core.app_user", "core.company"] and "mfg.time_log" in got and "mfg.work_center" in got,
   "a picked table comes with people and companies, and the tables it references")
ok("nope.table" not in picks('{"tables": ["mfg.time_log", "nope.table"]}'), "a table that does not exist is left out")
ok("crm.lead" in picks('{"tables": ["mfg.time_log"]}', ctx="crm.lead"), "the record the user is looking at is always included")
first = picks('{"tables": ["mfg.time_log"]}', question="Which stations stopped today?")
ok(picks("the model is not asked", question="which  stations stopped TODAY?", remembered=True) == first,
   "the same question asked again reuses its pick without asking the model")
ok("crm.lead" in picks('{"tables": ["crm.lead"]}', question="Which stations stopped today?", remembered=True,
                       history=[{"role": "user", "content": "earlier"}]), "a question within a conversation is always picked afresh")
assistant_mod.DIGEST_TABLES = ["core.party", "crm.lead"]
ok(picks('{"tables": []}') == ["core.party", "crm.lead"] and picks("not json") == ["core.party", "crm.lead"],
   "when the pick fails, the fixed digest")

# dates for the summary, as people write them
bxl = ZoneInfo("Europe/Brussels")
ok(readable("2026-02-02T12:11:28.647439+00:00", bxl) == "2 Feb 2026 13:11", "a timestamp reads as day, month, year and time, in the user's zone")
ok(readable("2026-12-22T09:27:30.1264+00:00", bxl) == "22 Dec 2026 10:27", "whatever its fraction of a second")
ok(readable("2026-02-02") == "2 Feb 2026", "a date reads as day, month and year")
ok(readable("2026-02") == "2026-02" and readable(42) == 42 and readable("Maria") == "Maria", "anything else is left alone")
ok(readable("00:35:12.808975", kind="interval") == "35 min" and readable("01:05:00", kind="interval") == "1 h 05 min",
   "a duration reads in minutes and hours")
ok(readable("1 day 02:05:00", kind="interval") == "1 d 2 h" and readable("3 mons 2 days", kind="interval") == "3 mo 2 d"
   and readable("-00:05:00", kind="interval") == "-5 min", "in days and months when longer, negative when it is")
ok(readable("12:30:00", kind="time") == "12:30" and readable("12:30:00") == "12:30:00",
   "a time of day stays a time: only its column's type makes a value a duration")
ok(readable(0.6220008658) == 0.62 and readable(1.5) == 1.5, "a long fraction is rounded to two decimals")
print(f"\nall {passed} assistant checks passed")
