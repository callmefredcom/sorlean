"""Insights' transport code (server/insights.py) without a database: a saved question's :name parameters become typed
placeholders only outside quoted text, a literal % is doubled, every value drawn into a digest, a page or a Slack message
is escaped, an alert reads the first row's number, and the worker's calls cast their arguments (a Python float is not a
numeric). Run: .venv/bin/python tests/insights_unit.py"""
import os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "server"))
import insights

passed = 0


def ok(cond, msg):
    global passed
    if not cond:
        print(f"FAIL {msg}"); sys.exit(1)
    passed += 1
    print(f"ok  {msg}")


P = [{"name": "from_on", "kind": "date"}, {"name": "min", "kind": "number"}]
sql = insights.prepare("select x::date, '50% :from_on' as t from t where d >= :from_on and n > :min and y like 'a%' and z = :other", P)
ok("%(p_from_on)s::date" in sql and "%(p_min)s::numeric" in sql, "declared parameters become typed placeholders")
ok("'50%% :from_on'" in sql, "a :name inside quoted text stays text, and its % is doubled")
ok("x::date" in sql and ":other" in sql, "casts and undeclared names are left alone (the database refuses undeclared ones)")
ok("like 'a%%'" in sql, "every literal % is doubled for psycopg")
ok(insights.prepare("select 1", []) == "select 1", "SQL without parameters is unchanged")

evil = {"title": "<script>x</script>", "verified": True, "chart": {"type": "table"}, "columns": ["name"], "rows": [{"name": "<img src=x onerror=1>"}], "kinds": {}}
html = insights.card_html(evil)
ok("<script>" not in html and "<img" not in html and "&lt;img src=x onerror=1&gt;" in html, "a card escapes titles and values")
page = insights.page_html("A & B", [evil], filters=[{"name": "c", "label": "<b>", "raw": "\"><x", "locked": False}]).decode()
ok("<script" not in page and "&lt;b&gt;" in page and "&quot;&gt;&lt;x" in page and 'name="robots" content="noindex' in page,
   "a shared page carries no script, escapes filter labels and values, and asks not to be indexed")
ok('name="c"' not in insights.page_html("T", [], filters=[{"name": "c", "label": "C", "raw": "1", "locked": True}]).decode(), "a locked filter is not offered")
msg = insights.slack_payload("<!channel>", [evil])
ok("<!channel>" not in str(msg["blocks"][1:]) and "&lt;img" in msg["blocks"][1]["text"]["text"], "a Slack message escapes what it quotes")
dm = insights.discord_payload("Week @everyone", [evil, {"title": "<@1>", "chart": {"type": "value"}, "columns": ["n"], "rows": [{"n": 3}], "kinds": {}}], link="https://x.example/b/1")
ok(dm["allowed_mentions"] == {"parse": []} and "\\@everyone" in dm["content"], "a Discord message pings nobody, whatever its text says")
ok("\\<img" in dm["embeds"][0]["description"] and dm["embeds"][1]["description"].startswith("**3**") and dm["embeds"][0]["url"] == "https://x.example/b/1",
   "Discord embeds escape what they quote, show a single number big, and link back")
many = insights.discord_payload("T", [{"title": "c%d" % i, "chart": {}, "columns": ["a"], "rows": [{"a": "x" * 3000}, {"a": 1}], "kinds": {}} for i in range(12)])
ok(len(many["embeds"]) <= 10 and len(many["content"]) + sum(len(e["title"]) + len(e.get("description", "")) for e in many["embeds"]) <= 6000,
   "Discord's limits hold: ten embeds, six thousand characters in all")
bars = insights.card_html({"title": "T", "chart": {"type": "bar", "x": "k", "y": "v"}, "columns": ["k", "v"], "rows": [{"k": "a", "v": 10}, {"k": "b", "v": 5}], "kinds": {}})
ok("width:100%" in bars and "width:50%" in bars, "bars are drawn to scale")
ok(insights.first_value({"rows": [{"n": "12.5"}]}, "n") == 12.5 and insights.first_value({"rows": []}, "n") is None
   and insights.first_value({"rows": [{"n": "x"}]}, "n") is None and insights.first_value({"error": {"code": "query_failed"}, "rows": [{"n": 1}]}, "n") is None,
   "an alert reads the first row's number, and nothing when there is none")


class Conn:
    """Records the worker's statements; one claimed alert whose run returns n = 7."""
    def __init__(self):
        self.calls = []

    def execute(self, q, args=None):
        self.calls.append((q, args))
        c = self
        class R:
            def fetchall(self):
                return [(1, "alert", 5, "Ada", "ada@x.example", "in_app", None, None, 9, "Q", "n", ">", 3)] if "insight_claim" in q else []
            def fetchone(self):
                if "begin_as" in q:
                    return [{"db_role": "erp_api"}]
                if "insight_alert_evaluate" in q:
                    return [True]
                return [None]
        return R()

    def transaction(self):
        class T:
            def __enter__(s): return s
            def __exit__(s, *a): return False
        return T()

    def cursor(self):
        return self


orig_question, orig_run = insights.question, insights.run_question
insights.question = lambda cur, qid: {"id": qid, "title": "Q", "sql_text": "select 7 as n"}
insights.run_question = lambda cur, q, values=None, locked=None: {"title": "Q", "columns": ["n"], "rows": [{"n": 7}], "chart": {}}
conn = Conn()
out = insights.deliver(conn, env={}, post=None, send_mail=None)
insights.question, insights.run_question = orig_question, orig_run
ok(out == (1, 0, 0), "a triggered in-app alert is sent")
ev = next(q for q, a in conn.calls if "insight_alert_evaluate" in q)
ok("::bigint" in ev and "::numeric" in ev, "the worker casts its arguments: a Python float reaches a numeric parameter")
ok(any("set local role" in str(q) for q, a in conn.calls), "and runs the check under the recipient's role")
print(f"{passed} insights checks passed")
