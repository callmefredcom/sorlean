#!/usr/bin/env python3
"""SORlean reference API gateway.

A deliberately small, generic WSGI application that implements openapi/sorlean.yaml on top
of the PostgreSQL schema. There is no per-resource code: resources, columns, foreign keys
and actions are read from the database catalog at start-up, exactly as the spec generator
reads them.

    pip install -r requirements.txt
    SORLEAN_DSN="host=localhost dbname=sorlean user=erp_gateway password=..." \\
        python3 server/sorlean_api.py --port 8080                       # development
    SORLEAN_DSN=... gunicorn -w 4 --threads 8 'server.sorlean_api:create_app()'   # production

Each request takes a pooled connection and runs in one transaction as the unprivileged role
`erp_api` with the caller's identity (app.user_id, app.company_ids), so row-level security
and the action functions' own checks decide what happens. Column restrictions of the
caller's roles (core.field_permission) are applied here, when rows are projected and written.
The gateway holds no business logic and no privileges.
"""
import argparse, base64, contextlib, gzip, hashlib, hmac, importlib.util, io, ipaddress, json, mimetypes, os, re, secrets, sys, threading, time, traceback, uuid
mimetypes.add_type("text/markdown", ".md")   # the Help Docs pages
from socketserver import ThreadingMixIn
import urllib.parse
from urllib.parse import parse_qsl
from wsgiref.simple_server import WSGIRequestHandler, WSGIServer, make_server

import psycopg
import urllib.error
from psycopg import sql as S
from psycopg.types.json import Jsonb
from psycopg_pool import ConnectionPool, PoolTimeout

try:
    from . import assistant as assistant_mod   # gunicorn: server.sorlean_api
    from . import pdf as pdf_mod
    from . import demo_wizard as wizard_mod
    from . import alive as alive_mod
    from . import mcp as mcp_mod
    from . import vies as vies_mod
    from . import bank_feeds as feeds_mod
    from . import kv as kv_mod
    from . import mailer as mailer_mod
    from . import seo as seo_mod
    from . import storage as storage_mod
    from . import worker as worker_mod
    from . import insights as insights_mod
except ImportError:
    import assistant as assistant_mod          # development: python3 server/sorlean_api.py
    import pdf as pdf_mod
    import demo_wizard as wizard_mod
    import alive as alive_mod
    import mcp as mcp_mod
    import vies as vies_mod
    import bank_feeds as feeds_mod
    import kv as kv_mod
    import mailer as mailer_mod
    import seo as seo_mod
    import storage as storage_mod
    import worker as worker_mod
    import insights as insights_mod

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCHEMAS = ["core", "comms", "catalog", "crm", "sales", "accounting", "inventory", "purchasing",
           "mfg", "hr", "project", "pos", "web", "marketing"]
HIDDEN = {"core._base", "core.idempotency_key", "core.hook"}   # plus tables flagged internal
READ_ONLY = {"core.audit_log", "core.event", "core.llm_call", "core.rls_rule", "core.setting_definition", "web.karma_log",
             "web.page_view", "marketing.link_click", "inventory.stock_level", "accounting.reconciliation",
             "core.workflow_run", "core.workflow_step_run", "core.webhook_delivery"}
PLURAL_OVERRIDES = {"person_skill": "person_skills", "status_update": "status_updates", "equipment": "equipment",
                    "lunch_topup": "lunch_topups", "content_progress": "content_progress", "mailing_delivery": "mailing_deliveries",
                    "floor_status": "floor_status", "oee_daily": "oee_daily", "sale_analysis": "sale_analysis", "stock_status": "stock_status"}
BASE_COLS = {"id", "created_at", "updated_at", "created_by", "updated_by", "deleted_at"}
INTERNAL_COLS = {"search_vector"}   # maintained by the database, never returned
SERVER_SET = re.compile(r"server[ -](computed|maintained|set)|\(server |^Server (computed|set)", re.I)
RANGES = {"tstzrange", "daterange", "numrange"}
OPS = {"eq": "=", "ne": "<>", "gt": ">", "gte": ">=", "lt": "<", "lte": "<=", "like": "like", "ilike": "ilike"}
MAX_BODY = 20 * 1024 * 1024   # attachment uploads
MAX_JSON = 10 * 1024 * 1024   # any JSON body (the assistant's receipt images are the largest)
MIME_RE = re.compile(r"[\w.+-]+/[\w.+-]+")
# Cloudflare's published edge ranges (cloudflare.com/ips-v4, /ips-v6): only requests that arrive from these may name the
# visitor's address in CF-Connecting-IP (SORLEAN_TRUST_CLOUDFLARE=1). Refresh the list if Cloudflare announces new ranges.
CLOUDFLARE_NETS = [ipaddress.ip_network(n) for n in (
    "173.245.48.0/20", "103.21.244.0/22", "103.22.200.0/22", "103.31.4.0/22", "141.101.64.0/18", "108.162.192.0/18",
    "190.93.240.0/20", "188.114.96.0/20", "197.234.240.0/22", "198.41.128.0/17", "162.158.0.0/15", "104.16.0.0/13",
    "104.24.0.0/14", "172.64.0.0/13", "131.0.72.0/22", "2400:cb00::/32", "2606:4700::/32", "2803:f800::/32",
    "2405:b500::/32", "2405:8100::/32", "2a06:98c0::/29", "2c0f:f248::/32")]


def from_cloudflare(addr):
    try:
        ip = ipaddress.ip_address(addr)
    except ValueError:
        return False
    ip = getattr(ip, "ipv4_mapped", None) or ip   # ::ffff:172.68.x.x is a Cloudflare IPv4 edge too
    return any(ip in n for n in CLOUDFLARE_NETS if n.version == ip.version)
MAX_EXPAND = 10


def plural(name):
    if name in PLURAL_OVERRIDES:
        return PLURAL_OVERRIDES[name]
    if re.search(r"(s|x|ch|sh)$", name):
        return name + "es"
    if re.search(r"[^aeiou]y$", name):
        return name[:-1] + "ies"
    return name + "s"


def L(value):
    """A quoted SQL literal that is safe to mix with %s parameters (a literal % must be doubled)."""
    return S.SQL(S.Literal(value).as_string().replace("%", "%%"))


class Cursor(psycopg.Cursor):
    def execute(self, query, params=None, **kw):   # always run placeholder processing, so %% means %
        return super().execute(query, () if params is None else params, **kw)


class Raw(str):
    """JSON text produced by PostgreSQL, passed through untouched so numbers keep their exact decimals."""


class Problem(Exception):
    def __init__(self, status, code, detail, hint=None, field=None, headers=None):
        self.status, self.code, self.detail, self.hint, self.field = status, code, detail, hint, field
        self.headers = headers or []

    def body(self):
        titles = {400: "Bad request", 401: "Unauthorized", 403: "Forbidden", 404: "Not found", 409: "Conflict", 413: "Payload too large",
                  422: "Unprocessable", 429: "Too many requests", 500: "Server error", 502: "Bad gateway", 503: "Service unavailable"}
        b = {"type": f"https://sorlean.com/problems/{self.code}", "title": titles.get(self.status, "Error"), "status": self.status,
             "code": self.code, "detail": self.detail}
        if self.hint:
            b["hint"] = self.hint
        if self.field:
            b["field"] = self.field
        return b


assistant_mod.Problem, assistant_mod.Raw = Problem, Raw   # shared plumbing, without a circular import
pdf_mod.Problem = wizard_mod.Problem = vies_mod.Problem = feeds_mod.Problem = Problem


def problem_from_db(e):
    d = e.diag
    state, msg = e.sqlstate or "", d.message_primary or str(e)
    if state == "ERP01":
        code = d.message_detail or msg.split(":", 1)[0]
        text = msg.split(": ", 1)[1] if ": " in msg else msg
        return Problem(404 if code == "not_found" else 422, code, text, d.message_hint or None, d.column_name or None)
    if state == "42501":
        return Problem(403, "permission_denied", msg, d.message_hint or None)
    if state == "23505":
        return Problem(409, "conflict", msg, "A row with the same unique value already exists.", d.column_name)
    if state == "23503":
        return Problem(409, "conflict", msg, d.message_detail)
    if state == "23514" and (d.constraint_name or "").endswith("_format"):
        col = d.constraint_name[:-len("_format")]
        return Problem(422, "invalid_format", f"{col} is not a valid e-mail address", "Use the form name@example.com.", col)
    if state in ("23514", "23502", "23P01") or state.startswith("22"):
        return Problem(422, "validation_failed", msg, d.message_detail, d.column_name)
    if state == "55P03":
        return Problem(409, "busy", "the table is busy (a long transaction holds it)", "Retry in a moment.")
    if state in ("42703", "42883", "42P01", "42804"):
        return Problem(400, "bad_request", msg)
    if state == "25006":   # a showroom seat's request runs read-only (public demo)
        return Problem(403, "demo_showroom", "this demo company is a read-only showroom: changes are switched off here",
                       "Create your own company at /app/setup: it takes a few seconds, everything is editable there, and it is yours for 24 hours.")
    return None


# ------------------------------------------------------------------ catalog
class Catalog:
    def __init__(self, conn):
        # extensions: the schemas an installation's add-ons keep beside SORlean's own, which the API role may use
        self.extensions = [x[0] for x in conn.execute("""
            select n.nspname from pg_namespace n
             where n.nspname !~ '^pg_' and n.nspname not in ('information_schema', 'public') and n.nspname <> all(%s)
               and has_schema_privilege('erp_api', n.oid, 'usage') order by 1""", (SCHEMAS,)).fetchall()]
        # those core.apply_extension_conventions secured are domains like SORlean's own: resources and actions at /<schema>/...
        self.managed = [s for s in conn.execute("select core.extension_schemas()").fetchone()[0]
                        if s in self.extensions and s not in App.API_ROOTS and s not in ("app", "docs", "s", "embed")]
        inlist = S.SQL(",").join(S.Literal(s) for s in SCHEMAS + self.managed)
        rels = conn.execute(S.SQL("""
            select n.nspname, c.relname, c.relkind,
                   (select json_agg(json_build_object('name', a.attname, 'type', format_type(a.atttypid, a.atttypmod),
                             'generated', a.attgenerated <> '' or a.attidentity = 'a', 'comment', coalesce(col_description(c.oid, a.attnum), '')) order by a.attnum)
                      from pg_attribute a where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped),
                   (select json_agg(a.attname order by x.ord) from pg_index i, unnest(i.indkey) with ordinality x(attnum, ord)
                      join pg_attribute a on a.attrelid = c.oid and a.attnum = x.attnum where i.indrelid = c.oid and i.indisprimary),
                   (select json_object_agg(a.attname, fn.nspname || '.' || fc.relname)
                      from pg_constraint k join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
                      join pg_class fc on fc.oid = k.confrelid join pg_namespace fn on fn.oid = fc.relnamespace
                     where k.conrelid = c.oid and k.contype = 'f' and array_length(k.conkey, 1) = 1)
              from pg_class c join pg_namespace n on n.oid = c.relnamespace
             where c.relkind in ('r', 'v') and n.nspname in ({})
               and coalesce(obj_description(c.oid), '') !~ '\\| flags:.*\\minternal\\M'""").format(inlist)).fetchall()
        self.resources, self.by_entity = {}, {}
        for schema, name, kind, cols, pk, fks in rels:
            full = f"{schema}.{name}"
            if full in HIDDEN:
                continue
            r = {"schema": schema, "name": name, "full": full, "view": kind == "v", "pk": pk or [], "fks": fks or {},
                 "cols": {c["name"]: c for c in cols if c["name"] not in INTERNAL_COLS},
                 "read_only": kind == "v" or full in READ_ONLY}
            r["secret"] = {c["name"] for c in cols if "never returned by the API" in c["comment"]}
            r["frozen"] = {c["name"] for c in cols if c["name"] in BASE_COLS or c["generated"] or "[action-only]" in c["comment"]
                           or (SERVER_SET.search(c["comment"]) and c["name"] not in r["secret"])}
            r["has_id"] = "id" in r["cols"] and (r["view"] or r["pk"] == ["id"])
            r["soft"] = "deleted_at" in r["cols"] and not r["view"]
            r["search"] = any(c["name"] == "search_vector" for c in cols)
            self.resources[(schema, plural(name))] = r
            self.by_entity[full] = r
        fns = conn.execute(S.SQL("""
            select n.nspname, p.proname, pg_get_function_arguments(p.oid), pg_get_function_result(p.oid), p.provolatile
              from pg_proc p join pg_namespace n on n.oid = p.pronamespace
             where n.nspname in ({}) and obj_description(p.oid) like '@action%%'
               and has_function_privilege('erp_api', p.oid, 'execute')""").format(inlist)).fetchall()
        self.actions = {}
        for schema, name, args, result, vol in fns:
            params = []
            for part in split_args(args):
                m = re.match(r"(\w+) (.*?)(?: DEFAULT (.*))?$", part)
                if not m or part.startswith("OUT "):
                    continue
                params.append({"sql": m.group(1), "key": re.sub(r"^p_", "", m.group(1)), "type": m.group(2), "required": m.group(3) is None})
            self.actions[(schema, name)] = {"schema": schema, "name": name, "params": params, "result": result.strip(),
                                           "set": result.startswith(("TABLE", "SETOF")), "read_only": vol != "v"}
        self.version = conn.execute("select core.schema_version()").fetchone()[0]
        self.public = set(conn.execute("select core.public_entities()").fetchone()[0])


def split_args(s):
    parts, depth, cur, quote = [], 0, "", False
    for ch in s:
        if ch == "'":
            quote = not quote
        if not quote:
            if ch in "([":
                depth += 1
            elif ch in ")]":
                depth -= 1
            elif ch == "," and depth == 0:
                parts.append(cur.strip()); cur = ""
                continue
        cur += ch
    if cur.strip():
        parts.append(cur.strip())
    return parts


class Access:
    """The caller's column restrictions (from core.field_restrictions), per entity."""
    def __init__(self, fields):
        self.fields = fields or {}

    def hidden(self, r):
        return r["secret"] | set(self.fields.get(r["full"], {}).get("hidden", []))

    def readonly(self, r):
        return set(self.fields.get(r["full"], {}).get("readonly", []))

    def readable(self, r):
        h = self.hidden(r)
        return [n for n in r["cols"] if n not in h]


# -------------------------------------------------------------- SQL building
def select_list(r, acc, fields=None, alias=None):
    names = acc.readable(r)
    if fields:
        unknown = [f for f in fields if f not in names]
        if unknown:
            raise Problem(400, "unknown_field", f"unknown field(s) in `fields`: {', '.join(unknown)}", field=unknown[0])
        names = [n for n in names if n in fields]
    out = []
    for n in names:
        c = S.Identifier(alias, n) if alias else S.Identifier(n)
        if r["cols"][n]["type"] in RANGES:
            out.append(S.SQL("case when {c} is null then null else jsonb_build_object('from', lower({c}), 'to', upper({c})) end as {n}").format(c=c, n=S.Identifier(n)))
        elif r["cols"][n]["type"] == "bytea":
            out.append(S.SQL("(case when {c} is null then null else '<binary>' end) as {n}").format(c=c, n=S.Identifier(n)))
        else:
            out.append(S.SQL("{} as {}").format(c, S.Identifier(n)) if alias else c)
    return S.SQL(", ").join(out)


def table(r):
    return S.Identifier(r["schema"], r["name"])


def typed(r, col, value):
    """A literal cast to the column's type."""
    t = r["cols"][col]["type"]
    if isinstance(value, (dict, list)) and t in ("jsonb", "json"):
        return S.SQL("{}::jsonb").format(L(json.dumps(value)))
    if isinstance(value, list):
        return S.SQL("{}::" + t).format(L([None if x is None else str(x) for x in value]))
    if isinstance(value, bool):
        value = "true" if value else "false"
    return S.SQL("{}::" + t).format(L(None if value is None else str(value)))


def like_escape(text):
    return text.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")


def condition(r, acc, key, value):
    if key in ("or", "and"):
        if not isinstance(value, list) or not value:
            raise Problem(400, "bad_filter", f"`{key}` takes a non-empty array of filter objects")
        return S.SQL("(") + S.SQL(f" {key} ").join(where(r, acc, f) for f in value) + S.SQL(")")
    if key == "not":
        return S.SQL("not (") + where(r, acc, value) + S.SQL(")")
    if key not in r["cols"] or key in acc.hidden(r):
        raise Problem(400, "unknown_field", f"cannot filter on unknown field {key}", field=key)
    col, t = S.Identifier(key), r["cols"][key]["type"]
    if not isinstance(value, dict) or t in ("jsonb", "json") and not (set(value) <= {"contains", "is_null", "eq"}):
        return S.SQL("{} is null").format(col) if value is None else S.SQL("{} = {}").format(col, typed(r, key, value))
    parts = []
    for op, v in value.items():
        if op in ("like", "ilike"):
            parts.append(S.SQL("{}::text " + OPS[op] + " {}").format(col, L(str(v))))
        elif op in OPS:
            parts.append(S.SQL("{} " + OPS[op] + " {}").format(col, typed(r, key, v)))
        elif op == "in":
            if not isinstance(v, list):
                raise Problem(400, "bad_filter", f"`in` on {key} takes an array", field=key)
            parts.append(S.SQL("{} = any({}::" + t + "[])").format(col, L([None if x is None else str(x) for x in v])))
        elif op == "is_null":
            parts.append(S.SQL("{} is null" if v else "{} is not null").format(col))
        elif op == "contains":
            lit = S.SQL("{}::jsonb").format(L(json.dumps(v))) if t in ("jsonb", "json") else S.SQL("{}::" + t).format(L(v if isinstance(v, list) else [v]))
            parts.append(S.SQL("{} @> {}").format(col, lit))
        elif op == "overlaps":
            if t in RANGES and isinstance(v, dict):
                v = range_literal(v)
            parts.append(S.SQL("{} && {}::" + t).format(col, L(v if isinstance(v, (list, str)) else [v])))
        else:
            raise Problem(400, "bad_filter", f"unknown operator {op} on {key}", "Operators: eq, ne, gt, gte, lt, lte, in, like, ilike, is_null, contains, overlaps.", key)
    return S.SQL("(") + S.SQL(" and ").join(parts) + S.SQL(")")


def where(r, acc, flt):
    if not isinstance(flt, dict):
        raise Problem(400, "bad_filter", "filter must be a JSON object")
    conds = [condition(r, acc, k, v) for k, v in flt.items()]
    return S.SQL(" and ").join(conds) if conds else S.SQL("true")


def range_literal(v):
    if v is None:
        return None
    lo, hi = v.get("from"), v.get("to")
    return f"[{'' if lo is None else lo},{'' if hi is None else hi})"


def check_body(r, acc, body):
    if not isinstance(body, dict):
        raise Problem(400, "bad_request", "request body must be a JSON object")
    hidden, readonly = acc.hidden(r) - r["secret"], acc.readonly(r)
    out = {}
    for k, v in body.items():
        if k not in r["cols"] or k in hidden:
            raise Problem(400, "unknown_field", f"{r['full']} has no field {k}",
                          f"Fields: {', '.join(c for c in r['cols'] if c not in r['frozen'] and c not in hidden)}.", k)
        if k in r["frozen"]:
            c = r["cols"][k]["comment"]
            if "[action-only]" in c:
                raise Problem(422, "action_only", f"{k} can only be changed by an action", c.replace("[action-only] ", ""), k)
            raise Problem(422, "read_only_field", f"{k} is maintained by the server and cannot be written", field=k)
        if k in readonly:
            raise Problem(403, "permission_denied", f"your roles may not change {r['full']}.{k}", field=k)
        out[k] = range_literal(v) if r["cols"][k]["type"] in RANGES and isinstance(v, dict) else v
    return out


def order_keys(r, acc, spec):
    keys = []
    for o in (spec or "").split(","):
        o = o.strip()
        if not o:
            continue
        desc, name = o.startswith("-"), o.lstrip("-")
        if name not in r["cols"] or name in acc.hidden(r):
            raise Problem(400, "unknown_field", f"cannot order by unknown field {name}", field=name)
        keys.append((name, desc))
    # a unique tiebreaker makes pages stable and lets the cursor point just after the last row
    tie = ["id"] if "id" in r["cols"] else r["pk"]
    for k in tie:
        if k not in (n for n, _ in keys):
            keys.append((k, False))
    return keys, bool(tie)


def after(r, keys, values):
    """Rows strictly after the given key values in (key asc|desc nulls last, ...) order."""
    ors = []
    for i, (name, desc) in enumerate(keys):
        if values[i] is None:
            continue   # nulls sort last: nothing comes after a null at this position
        eqs = [S.SQL("{} is not distinct from {}").format(S.Identifier(k), typed(r, k, v)) for (k, _), v in zip(keys[:i], values[:i])]
        col = S.Identifier(name)
        eqs.append(S.SQL("({} " + ("<" if desc else ">") + " {} or {} is null)").format(col, typed(r, name, values[i]), col))
        ors.append(S.SQL("(") + S.SQL(" and ").join(eqs) + S.SQL(")"))
    return S.SQL("(") + S.SQL(" or ").join(ors) + S.SQL(")") if ors else S.SQL("false")


def expansions(cat, r, acc, spec):
    """`expand=party_id,currency_id`: embed each referenced row (as the caller may see it) next to its id."""
    out = []
    for col in [c.strip() for c in (spec or "").split(",") if c.strip()][:MAX_EXPAND]:
        target = cat.by_entity.get(r["fks"].get(col, ""))
        if col not in r["cols"] or col in acc.hidden(r) or not target or "id" not in target["cols"]:
            raise Problem(400, "bad_expand", f"{col} is not a reference that can be expanded",
                          f"Expandable: {', '.join(c for c in r['fks'] if c not in acc.hidden(r) and r['fks'][c] in cat.by_entity)}.", col)
        alias = col[:-3] if col.endswith("_id") and col[:-3] not in r["cols"] else col + "_expanded"
        out.append(S.SQL("(select to_jsonb(e) from (select {} from {} e0 where e0.id = t.{}) e) as {}").format(
            select_list(target, acc, alias="e0"), table(target), S.Identifier(col), S.Identifier(alias)))
    return out


def encode_cursor(obj):
    return base64.urlsafe_b64encode(json.dumps(obj, separators=(",", ":")).encode()).decode().rstrip("=")


def decode_cursor(text):
    try:
        return json.loads(base64.urlsafe_b64decode(text + "=" * (-len(text) % 4)))
    except Exception:
        raise Problem(400, "bad_cursor", "cursor must be a value returned as next_cursor", "Start again without `cursor`.")


# ------------------------------------------------------------------ request
class Request:
    def __init__(self, environ):
        self.method = environ["REQUEST_METHOD"].upper()
        self.path = environ.get("PATH_INFO", "/")
        self.query = parse_qsl(environ.get("QUERY_STRING", ""), keep_blank_values=True)
        self.headers = {k[5:].replace("_", "-").lower(): v for k, v in environ.items() if k.startswith("HTTP_")}
        self.environ = environ
        self._body = None
        self.extra_headers = []   # added to the response whatever its outcome (rate-limit headers)
        self.session = None       # the browser session the request came with (sorsess_ token), if any

    @property
    def body(self):
        if self._body is None:
            n = int(self.environ.get("CONTENT_LENGTH") or 0)
            if n > MAX_BODY:
                raise Problem(413, "payload_too_large", f"request body larger than {MAX_BODY // (1024 * 1024)} MB")
            self._body = self.environ["wsgi.input"].read(n) if n else b""
        return self._body

    def json(self):
        if not self.body:
            return {}
        if len(self.body) > MAX_JSON:
            raise Problem(413, "payload_too_large", f"JSON body larger than {MAX_JSON // (1024 * 1024)} MB")
        try:
            return json.loads(self.body)
        except json.JSONDecodeError as e:
            raise Problem(400, "bad_json", f"request body is not valid JSON: {e}")


# --------------------------------------------------------------------- app
class App:
    def __init__(self, dsn, spec_path=None, client_dir=None, demo_keys=None, pool_size=10, showroom=None):
        self.dsn = dsn
        self.pool = ConnectionPool(dsn, min_size=2, max_size=pool_size, kwargs={"cursor_factory": Cursor}, open=True)
        self.alive = None   # the living company (server/alive.py), started by create_app when SORLEAN_ALIVE=1
        self.spec_path = spec_path if spec_path and os.path.exists(spec_path) else None
        with self.pool.connection() as conn:
            self.catalog = Catalog(conn)
            self.assistant = assistant_mod.Assistant(conn, self.catalog, self.spec_path)
        self.spec_json = None
        self.spec_lock = threading.Lock()
        self.reload_lock = threading.Lock()
        self._static = {}   # (path, etag) -> (bytes, gzipped bytes or None)
        self._spec_files = {}   # /openapi/domains/*.json and .yaml, /openapi/actions.md, by file version
        # HSTS only where TLS is certain: a public https address (Railway, any TLS proxy); never on a plain dev server
        self.hsts = os.environ.get("SORLEAN_BASE_URL", "").startswith("https://") or os.environ.get("SORLEAN_HSTS") == "1"
        if self.spec_path:   # build /openapi.json now, so the first sign-in after a start does not wait for it
            threading.Thread(target=self.openapi_json, name="sorlean-spec", daemon=True).start()
        self.client_dir = client_dir if client_dir and os.path.isdir(client_dir) else None
        # the public site (the landing page, the pages for companies, the prompt library, the contact form, the sitemap and
        # llms.txt) belongs to sorlean.com: SORLEAN_PUBLIC_SITE=1, on by default with a demo (public, or ./demo.sh). A company's own
        # installation serves the web client, the API and the Help Docs, sends / to /app/ and keeps crawlers out.
        self.site = os.environ.get("SORLEAN_PUBLIC_SITE", "1" if os.environ.get("SORLEAN_PUBLIC_DEMO") == "1" or demo_keys is not None else "0") == "1"
        self.seo = seo_mod.Seo(self.client_dir, spec_path=self.spec_path, site=self.site) if self.client_dir else None   # per-page head, structured data, sitemap, llms
        self.demo_keys = demo_keys
        self._mcp_specs = {}   # the domain specs the in-process MCP server reads, loaded once per process
        # the setup wizard (POST /demo/setup, /demo/provision) exists only in demo mode; it provisions on its own connection
        self.wizard = wizard_mod.Wizard(dsn) if demo_keys is not None else None
        # rate limits, caches and browser sessions: Redis when REDIS_URL is set, else in this process (server/kv.py)
        self.kv = kv_mod.KV()
        # attachment bytes: in the database, or in Cloudflare R2 / another S3-compatible bucket (server/storage.py)
        self.storage = storage_mod.from_env()
        self.trust_proxy = os.environ.get("SORLEAN_TRUST_PROXY") == "1"
        self.proxy_hops = max(1, int(os.environ.get("SORLEAN_PROXY_HOPS") or (2 if os.environ.get("RAILWAY_ENVIRONMENT_ID") else 1)))
        self.trust_cloudflare = os.environ.get("SORLEAN_TRUST_CLOUDFLARE") == "1"
        # public demo: the shared demo seats (Northwind) browse read-only; visitors edit their own wizard companies
        self.showroom = set(showroom or ())
        if self.wizard:
            self.wizard.showroom = bool(self.showroom)
            self.wizard.on_event = self.emit
        # private add-ons (addons/<name>/addon.py): extra routes, platform events, scripts on the public pages
        self.addons = load_addons(self)
        # an add-on's own front end (addons/<name>/public/), served at /heads/<name>/, and what it says of itself
        # (addons/<name>/showcase.json) for the showcase page; the seats its demo names may rehearse actions (dry-run)
        self.heads, self.showcase = load_heads()
        self.rehearse = {u["login"] for u in demo_keys or [] if u.get("showcase")}
        self.addon_head = "".join(f'  <script src="{src}" defer></script>\n' for a in self.addons for src in getattr(a, "head", ())).encode()

    # --- WSGI plumbing
    def __call__(self, environ, start_response):
        req = Request(environ)
        try:
            status, body, ctype, extra_headers = self.handle(req)
        except Problem as p:
            status, body, ctype, extra_headers = p.status, p.body(), "application/problem+json", list(p.headers)
        except RecursionError:   # a filter nested hundreds deep
            status, ctype, extra_headers = 400, "application/problem+json", []
            body = Problem(400, "bad_request", "the request is nested too deeply").body()
        except Exception:
            ref = uuid.uuid4().hex[:12]
            print(f"[{ref}] {req.method} {req.path}\n{traceback.format_exc()}", file=sys.stderr, flush=True)
            status, ctype, extra_headers = 500, "application/problem+json", []
            body = Problem(500, "server_error", f"internal error (reference {ref})", "The details are in the server log.").body()
        data = body if isinstance(body, bytes) else b"" if body is None else \
            body.encode() if isinstance(body, Raw) else json.dumps(body, ensure_ascii=False, default=str).encode()
        headers = [("Content-Length", str(len(data)))] + ([("Content-Type", ctype)] if data else []) + extra_headers + req.extra_headers
        # every response: the browser pages carry the policy, API answers are inert to it; a route that sets its own framing
        # policy (an embedded board, framed by the origins its share names) replaces the global CSP and X-Frame-Options
        own = any(k.lower() == "content-security-policy" and "frame-ancestors" in v for k, v in extra_headers)
        headers += [h for h in SECURITY_HEADERS if not (own and h[0] in ("Content-Security-Policy", "X-Frame-Options"))]
        if self.hsts:
            headers.append(("Strict-Transport-Security", "max-age=31536000"))
        start_response(f"{status} {STATUS_TEXT.get(status, '')}", headers)
        return [data]

    # --- shared state: client address, rate limits, sessions
    def client_ip(self, req):
        """The caller's address. Behind a proxy that sets X-Forwarded-For (Railway, a load balancer), set
        SORLEAN_TRUST_PROXY=1 to use the address the proxy saw (see peer: entries the client sent come earlier and are
        never used). Never trust the header when clients reach the gateway directly."""
        peer = self.peer(req)
        # Behind Cloudflare's proxy every request comes from a Cloudflare edge: take the visitor's address from
        # CF-Connecting-IP, but only when the request really came from Cloudflare (anyone can send the header).
        if self.trust_cloudflare and from_cloudflare(peer):
            cf = req.headers.get("cf-connecting-ip", "").strip()
            try:
                return str(ipaddress.ip_address(cf))
            except ValueError:
                pass
        return peer

    def peer(self, req):
        """The address that connected to our outermost trusted proxy: the socket's, or, behind SORLEAN_TRUST_PROXY=1, the
        X-Forwarded-For entry that proxy wrote: SORLEAN_PROXY_HOPS from the end (default 1; 2 on Railway, whose edge
        rewrites the header as [the address it saw, its own internal hop], so the last entry is Railway itself)."""
        peer = req.environ.get("REMOTE_ADDR", "?")
        if self.trust_proxy:
            fwd = [x.strip() for x in req.headers.get("x-forwarded-for", "").split(",") if x.strip()]
            if fwd:
                peer = fwd[-min(self.proxy_hops, len(fwd))]
        return peer

    def visitor_country(self, req):
        """The visitor's country from Cloudflare's CF-IPCountry, believed only for requests that came through Cloudflare."""
        if not (self.trust_cloudflare and from_cloudflare(self.peer(req))):
            return None
        cc = req.headers.get("cf-ipcountry", "").strip().upper()
        return cc if re.fullmatch(r"[A-Z]{2}", cc) and cc not in ("XX", "T1") else None

    def limit(self, req, name, principal):
        """Count the request against limit `name`; 429 with Retry-After when it is exceeded."""
        allowed, limit, remaining, reset = self.kv.hit(name, principal)
        headers = [("RateLimit-Limit", str(limit)), ("RateLimit-Remaining", str(remaining)), ("RateLimit-Reset", str(reset))]
        if not allowed:
            raise Problem(429, "rate_limited", f"too many requests: the limit is {limit} per {kv_mod.limit_of(name)[1]} seconds",
                          f"Try again in {reset} seconds.", headers=headers + [("Retry-After", str(reset))])
        if name == "api":
            req.extra_headers += headers

    def ai_budget(self, req):
        """The server-wide daily allowance of AI requests (assistant and setup wizard), shared by every caller:
        a cost ceiling for public demos. SORLEAN_RATE_AI_DAILY=<n>/86400; unlimited for practical purposes by default."""
        allowed, limit, _, reset = self.kv.hit("ai_daily", "all")
        if not allowed:
            raise Problem(429, "ai_daily_limit", "the AI features have used today's allowance on this server",
                          "Everything else keeps working; the AI is back tomorrow.", headers=[("Retry-After", str(reset))])

    def auth_failed(self, req, detail):
        """401, counted per address: repeated failures (guessing keys or session tokens) turn into 429."""
        self.limit(req, "auth_fail", self.client_ip(req))
        raise Problem(401, "unauthorized", detail)

    def signin_base_url(self, req):
        """Where magic links point. SORLEAN_BASE_URL in production; without it, only console
        delivery may fall back to the request's own host — a Host header is attacker-controlled,
        and a link built from it would hand the token to whoever set the header."""
        base = os.environ.get("SORLEAN_BASE_URL", "").strip().rstrip("/")
        if base:
            return base
        if mailer_mod.provider() == "console":
            return f"http://{req.environ.get('HTTP_HOST', '127.0.0.1')}"
        raise Problem(503, "signin_not_configured", "magic-link sign-in needs SORLEAN_BASE_URL",
                      "Set SORLEAN_BASE_URL to this deployment's public address, e.g. https://erp.example.com.")

    def contact_submit(self, req):
        """POST /contact: the hub's enquiry form, as JSON (the page's script) or as a form post (no script). The enquiry becomes a CRM
        lead (web.enquiry_submit) and, with SORLEAN_CONTACT_TO set, a notification mail; the mail never changes the answer."""
        ip = self.client_ip(req)
        self.limit(req, "contact", ip)
        ctype = req.environ.get("CONTENT_TYPE", "") or ""   # WSGI keeps the content type outside the HTTP_* headers
        as_json = ctype.startswith("application/json") or "application/json" in req.headers.get("accept", "")
        if ctype.startswith("application/json"):
            data = req.json()
            if not isinstance(data, dict):
                raise Problem(400, "bad_request", "the body is a JSON object with name, email and message")
        else:
            if len(req.body) > 64 * 1024:
                raise Problem(413, "payload_too_large", "the form is too large")
            data = dict(parse_qsl(req.body.decode("utf-8", "replace"), keep_blank_values=True))
        text = lambda k, n: (str(data.get(k) or "")).strip()[:n]
        page = text("page", 200)
        back = page if self.seo and self.seo.hub_family([p for p in page.split("/") if p]) else "/contact"
        try:
            if text("website", 100):   # the honeypot: a script filled a field people never see
                row = {"received": True}
            else:
                seats = text("seats", 6)
                seats_n = int(seats) if seats.isdigit() else None
                site_id = int(os.environ.get("SORLEAN_SITE_ID", "1")) if os.environ.get("SORLEAN_STOREFRONT_HOST") else None
                with self.pool.connection() as conn:
                    row = conn.execute("select web.enquiry_submit(%s, %s, %s, %s, %s, %s, %s, %s)",
                                       (text("name", 200), text("email", 254), text("message", 5000), text("company_name", 200) or None, seats_n,
                                        page or None, text("lang", 5) or None, site_id)).fetchone()[0]
                    conn.commit()
                to = os.environ.get("SORLEAN_CONTACT_TO", "").strip()
                if to:
                    body = "".join(f"<p><b>{seo_mod.esc(k)}</b>: {seo_mod.esc(text(k, 5000)).replace(chr(10), '<br>')}</p>"
                                   for k in ("name", "email", "company_name", "seats", "message", "page", "lang") if text(k, 5000))
                    try:
                        mailer_mod.send(to, f"Enquiry from {text('name', 80) or 'the website'}", body)
                    except RuntimeError as e:   # logged server-side only: the enquiry is already a lead
                        print(f"[contact] mail delivery failed: {e}", file=sys.stderr, flush=True)
        except Problem as e:
            if as_json:
                raise
            return 303, None, None, [("Location", f"{back}?error={e.code}"), ("Cache-Control", "no-store")]
        except psycopg.Error as e:
            p = problem_from_db(e)
            if p is None:
                raise
            if as_json:
                raise p
            return 303, None, None, [("Location", f"{back}?error={p.code}"), ("Cache-Control", "no-store")]
        if as_json:
            return 200, row, "application/json", [("Cache-Control", "no-store")]
        return 303, None, None, [("Location", f"{back}?sent=1"), ("Cache-Control", "no-store")]

    def signin_request(self, req):
        """POST /auth/signin {email}: mail a single-use sign-in link. The answer is the same 200
        whatever happens (unknown address, rate cap, provider down), so addresses cannot be probed."""
        ip = self.client_ip(req)
        self.limit(req, "signin", ip)
        body = req.json()
        email = body.get("email") if isinstance(body, dict) else None
        if not isinstance(email, str) or "@" not in email or len(email) > 254 or set(body) - {"email"}:
            raise Problem(400, "missing_argument", "the body is {\"email\": \"<your e-mail address>\"}", field="email")
        base = self.signin_base_url(req)   # fail loudly on missing config, before claiming "sent"
        if base.startswith("https://") and mailer_mod.provider() == "console" and not os.environ.get("SORLEAN_EMAIL_PROVIDER"):
            # nothing configured on a public address: the links would land in the server log, so say so rather than "sent"
            raise Problem(503, "signin_not_configured", "no e-mail provider is configured",
                          "Set SORLEAN_EMAIL_PROVIDER to resend or brevo with its key; set it to console on purpose to log the links instead.")
        with self.pool.connection() as conn:
            issued = conn.execute("select core.signin_start(%s, %s)", (email.strip(), ip)).fetchone()[0]
            conn.commit()
        if issued:
            link = f"{base}/app/signin?token={issued['token']}"
            try:
                mailer_mod.send_signin_link(issued["email"], link, name=issued.get("name"), minutes=issued.get("minutes", 15))
            except RuntimeError as e:   # logged server-side only: the 200 below must stay identical
                print(f"[signin] mail delivery failed: {e}", file=sys.stderr, flush=True)
        return 200, {"sent": True}, "application/json", [("Cache-Control", "no-store")]

    def session_create(self, req):
        """POST /auth/sessions {key} or {token}: exchange an API key, or a magic sign-in link's
        single-use token, for a browser session (the key stays on the server)."""
        ip = self.client_ip(req)
        self.limit(req, "session_create", ip)
        body = req.json()
        if not isinstance(body, dict) or len(set(body) & {"key", "token"}) != 1 or set(body) - {"key", "token"}:
            raise Problem(400, "missing_argument", "the body is {\"key\": \"<your API key>\"} or {\"token\": \"<magic-link token>\"}", field="key")
        if "token" in body:
            tok = body["token"]
            if not isinstance(tok, str) or not (8 <= len(tok.strip()) <= 128):
                raise Problem(400, "bad_request", "that does not look like a sign-in token", field="token")
            with self.pool.connection() as conn:
                res = conn.execute("select core.signin_consume(%s)", (tok.strip(),)).fetchone()[0]
                conn.commit()
            if not res:
                self.auth_failed(req, "this sign-in link is invalid, already used or expired; request a new one")
            key = res["key"]
        else:
            key = body["key"]
            if not isinstance(key, str) or not key.strip() or len(key) > 256:
                raise Problem(400, "missing_argument", "the body is {\"key\": \"<your API key>\"}", field="key")
            if key.startswith(self.kv.TOKEN_PREFIX):
                raise Problem(400, "bad_request", "send an API key, not a session token", field="key")
        with self.pool.connection() as conn:
            ident = conn.execute("select core.authenticate(%s)", (key.strip(),)).fetchone()[0]
            conn.commit()
        if not ident:
            self.auth_failed(req, "unknown, expired or disabled API key")
        try:
            token, rec = self.kv.session_create(key.strip(), ident, ip, req.headers.get("user-agent"))
        except RuntimeError:
            raise Problem(503, "session_store_unavailable", "sessions cannot be stored right now",
                          "Try again shortly, or call the API with the key itself (Authorization: Bearer <key>).")
        seats = {u.get("login") for u in self.demo_keys or []}
        self.emit("signin", ident.get("login"), via="link" if "token" in body else "key", seat=ident.get("login") in seats,
                       user_kind=ident.get("kind"), company_id=ident.get("company_id"))
        return 201, {"token": token, "session": rec, "user": {"id": ident.get("user_id"), "login": ident.get("login")}}, "application/json", \
            [("Cache-Control", "no-store")]

    def invite(self, cur, req, ident):
        """POST /auth/invitations: core.user_invite with the caller's rights (administrators, their own companies), then,
        once committed, the first sign-in link by mail. The token is minted on the gateway's own connection and only
        ever reaches the invitee's inbox: the answer says whether a mail went out, never what it contained."""
        b = req.json()
        allowed = {"name", "email", "kind", "roles", "company_ids", "login"}
        if not isinstance(b, dict) or set(b) - allowed or not b.get("email") or not b.get("name"):
            raise Problem(400, "missing_argument", "the body is {name, email, kind?, roles?, company_ids?, login?}", field="email")
        roles, companies = b.get("roles"), b.get("company_ids")
        if roles is not None and not (isinstance(roles, list) and all(isinstance(x, str) for x in roles)):
            raise Problem(400, "bad_request", "roles is a list of role codes", field="roles")
        if companies is not None and not (isinstance(companies, list) and all(isinstance(x, int) for x in companies)):
            raise Problem(400, "bad_request", "company_ids is a list of company ids", field="company_ids")
        user = cur.execute("select core.user_invite(%s, %s, %s, %s::text[], %s::bigint[], %s)",
                           (str(b["name"])[:200], str(b["email"])[:254], b.get("kind") or "internal", roles if roles is not None else ["employee"],
                            companies, (str(b["login"])[:60] if b.get("login") else None))).fetchone()[0]
        inviter = cur.execute("select p.name from core.app_user u join core.party p on p.id = u.party_id where u.id = %s", (ident["user_id"],)).fetchone()
        company = cur.execute("select name from core.company where id = %s", (user["company_ids"][0],)).fetchone()
        body = {"user": user, "link_sent": False}
        req.after_commit.append(lambda: self.send_invitation(req, user, inviter[0] if inviter else None, company[0] if company else None, body))
        return 201, body

    def send_invitation(self, req, user, inviter, company, body):
        """Mail the invitee their first sign-in link; record the outcome in the answer (body['link_sent'], body['note'])."""
        try:
            base = self.signin_base_url(req)
        except Problem:
            body["note"] = "No sign-in link was mailed: set SORLEAN_BASE_URL and an e-mail provider. Give them an API key meanwhile."
            return
        if base.startswith("https://") and mailer_mod.provider() == "console" and not os.environ.get("SORLEAN_EMAIL_PROVIDER"):
            body["note"] = "No e-mail provider is configured, so no link was mailed. Set SORLEAN_EMAIL_PROVIDER and its key."
            return
        with self.pool.connection() as conn:
            issued = conn.execute("select core.signin_start(%s, %s)", (user["email"], self.client_ip(req))).fetchone()[0]
            conn.commit()
        if not issued:
            body["note"] = "The sign-in link could not be issued just now (rate cap); they can ask for one on the sign-in page."
            return
        try:
            mailer_mod.send_invitation(issued["email"], f"{base}/app/signin?token={issued['token']}", name=user.get("name"),
                                       inviter=inviter, company=company, signin_url=f"{base}/app/signin", minutes=issued.get("minutes", 15))
        except RuntimeError as e:   # logged without the link; the person exists, the mail can be retried from the screen
            print(f"[invite] mail delivery failed: {e}", file=sys.stderr, flush=True)
            body["note"] = "The invitation could not be mailed; try “Send sign-in link” again later."
            return
        body["link_sent"] = True
        if mailer_mod.provider() == "console":
            body["note"] = "Mail runs in console mode here: the link is in the server log."

    def sessions_route(self, req, parts, ident):
        """GET /auth/sessions: your live sessions. DELETE /auth/sessions/{id|current}: end one."""
        uid = ident["user_id"]
        if parts == ["auth", "sessions"] and req.method == "GET":
            cur_hash = req.session[0] if req.session else None
            return 200, [dict({k: v for k, v in r.items() if k != "hash"}, current=r["hash"] == cur_hash) for r in self.kv.sessions_of(uid)]
        if len(parts) == 3 and req.method == "DELETE":
            if parts[2] == "current":
                if not req.session:
                    raise Problem(400, "no_session", "this request was not made with a session token",
                                  "API keys are revoked with DELETE /core/credentials/{id}; sessions end with DELETE /auth/sessions/{id}.")
                self.kv.session_delete(req.session[0], uid)
                return 204, None
            for r in self.kv.sessions_of(uid):
                if r["id"] == parts[2]:
                    self.kv.session_delete(r["hash"], uid)
                    return 204, None
            raise Problem(404, "not_found", "no such session (it may have expired)")
        raise Problem(404, "no_such_route", f"no route {req.method} /{'/'.join(parts)}")

    def handle(self, req):
        parts = [p for p in req.path.split("/") if p]
        if parts[:2] == ["api", "v1"]:
            parts = parts[2:]
        # Prefer: dry-run on a write: the request runs in its transaction and is rolled back instead of committed, so a caller
        # sees the answer it would get (totals, refusals, the action's result) without changing anything
        req.dry_run = req.method != "GET" and "dry-run" in [t.strip().lower() for t in req.headers.get("prefer", "").split(",")]
        if req.dry_run and parts[:1] in (["demo"], ["auth"], ["prompt-builder"]):
            raise Problem(400, "dry_run_unsupported", "this request has effects outside a database transaction, so it cannot be rolled back",
                          "Send it without Prefer: dry-run.")
        if self.wizard and parts[:1] == ["demo"] and parts != ["demo", "users"] and parts[1:2] not in (["alive"], ["hooks"]):
            req.environ["sorlean.client_ip"] = self.client_ip(req)   # the visitor, not the proxy in front of us
            self.limit(req, "provision" if parts == ["demo", "provision"] and req.method == "POST" else "demo", self.client_ip(req))
            if parts == ["demo", "setup"] and req.method == "POST":   # the proposal is written by the language model
                self.ai_budget(req)
                return self.proposal(req, parts)
            status, body = self.wizard.handle(req, parts)
            return status, body, "application/json", [("Cache-Control", "no-store")]
        if parts[:2] in (["demo", "alive"], ["demo", "hooks"]):
            return self.alive_route(req, parts)
        for addon in self.addons:
            res = addon.route(req, parts) if hasattr(addon, "route") else None
            if res is not None:
                return res
        if req.method == "GET" and len(parts) == 2 and parts[0] == "media":
            return self.public_file(req, parts[1])
        if req.method == "GET" and len(parts) == 2 and parts[0] in ("s", "embed") and re.fullmatch(r"sis_[0-9a-f]{48}", parts[1]):
            return self.insight_share_page(req, parts[0], parts[1])
        if req.method == "GET":
            if parts in (["openapi.yaml"], ["openapi"]) and self.spec_path:
                return 200, open(self.spec_path, "rb").read(), "application/yaml", []
            if parts == ["openapi.json"] and self.spec_path:
                raw, packed, etag = self.openapi_json()
                cache = [("ETag", etag), ("Cache-Control", "no-cache"), ("Vary", "Accept-Encoding")]
                if req.headers.get("if-none-match") == etag:
                    return 304, None, None, cache
                if "gzip" in req.headers.get("accept-encoding", ""):
                    return 200, packed, "application/json", cache + [("Content-Encoding", "gzip")]
                return 200, raw, "application/json", cache
            if parts[:1] == ["openapi"] and len(parts) >= 2 and self.spec_path:   # anything else under /openapi/ is a 404 from spec_file
                return self.spec_file(req, parts[1:])   # one domain's spec, or the actions index: what an agent loads instead of the whole contract
            if parts == ["health"]:
                return 200, {"status": "ok", "kv": self.kv.health()}, "application/json", [("Cache-Control", "no-store")]
            if parts == ["demo", "users"] and (self.demo_keys is not None or self.alive is not None):
                self.limit(req, "demo", self.client_ip(req))
                wanted = dict(req.query).get("showcase")   # an example's own seats, for its front end; the sign-in list leaves them out
                if wanted:
                    return 200, [u for u in self.demo_keys or [] if u.get("showcase") == wanted], "application/json", [("Cache-Control", "no-store")]
                return 200, [u for u in self.demo_keys or [] if not u.get("showcase")] + (self.alive.seats() if self.alive else []), "application/json", [("Cache-Control", "no-store")]
            if parts == ["heads", "index.json"]:   # the front ends this installation serves, with what each says of itself
                return 200, self.showcase, "application/json", [("Cache-Control", "no-cache")]
            if parts[:1] == ["heads"] and len(parts) >= 2 and parts[1] in self.heads:
                if len(parts) == 2 and not req.path.endswith("/"):   # relative links in the page resolve under /heads/<name>/
                    return 301, None, None, [("Location", f"/heads/{parts[1]}/"), ("Cache-Control", "public, max-age=3600")]
                return self.static(parts[2:], req, base=self.heads[parts[1]])

            if self.client_dir and not parts:
                if self.site and os.path.isfile(os.path.join(self.client_dir, "landing.html")):
                    return self.html(self.seo.page("landing.html"), req)   # what the demo is and what to try in it
                return 302, None, None, [("Location", "/app/"), ("Cache-Control", "no-store")]   # a company's own installation: the client
            if self.client_dir and self.site and parts == ["prompt-builder"]:
                return self.html(self.seo.page("prompt-builder.html"), req)   # a custom build prompt for a coding agent, from a few answers
            if self.client_dir and parts == ["api-spec"]:
                return self.html(self.seo.page("api-spec.html"), req)   # /openapi.json made readable, with a copy button
            if self.client_dir and self.site and parts == ["design-system"]:
                return self.html(self.seo.page("design-system.html"), req)   # the client's tokens and components, live, with copy buttons
            if self.client_dir and parts == ["3d-immersive"]:
                return self.html(self.seo.page("3d-immersive.html"), req)   # the whole schema as a 3D world, with its flows
            if self.client_dir and parts[:2] == ["docs", "schema"] and len(parts) <= 3 and self.spec_path:
                # the schema reference: every table, field and action of a domain, rendered from its generated spec
                page = self.seo.schema(parts[2] if len(parts) == 3 else None)
                if page is None:
                    status, body, ctype, headers = self.html(self.seo.docs_missing(), req)
                    return (404 if status == 200 else status), body, ctype, headers
                return self.html(page, req)
            if self.client_dir and parts and parts[0] == "docs" and len(parts) <= 2:
                # the public Help Docs: the page prerendered for crawlers, then drawn from /app/docs/ in the browser
                page = self.seo.docs(parts[1] if len(parts) == 2 else "start")
                if page is None:   # a real 404 (no soft 404s in search results); the browser still shows "Page not found"
                    status, body, ctype, headers = self.html(self.seo.docs_missing(), req)
                    return (404 if status == 200 else status), body, ctype, headers
                return self.html(page, req)
            if self.client_dir and self.site and len(parts) == 1 and parts[0] != "en" and parts[0] in self.seo.hub_manifest().get("languages", []):
                return 301, None, None, [("Location", f"/{parts[0]}/for-companies"), ("Cache-Control", "public, max-age=3600")]   # /fr, /nl: the hub in that language
            if self.client_dir and self.site and self.seo.hub_family(parts):
                # the buyers' hub (/why, /guides/<slug>, /compare/<slug>, /for/<slug>, /cost, /contact, /for-companies and /fr, /nl): prerendered
                page = self.seo.hub(parts)
                if page is None:
                    status, body, ctype, headers = self.html(self.seo.hub_missing(), req)
                    return (404 if status == 200 else status), body, ctype, headers
                q = dict(req.query)
                if "sent" in q or "error" in q:   # a no-script contact post comes back here: show its outcome in the page as served
                    shown = b'id="contact-sent" hidden' if "sent" in q else b'id="contact-error" hidden'
                    page = page.replace(shown, shown[:-7], 1)
                return self.html(page, req)
            if self.client_dir and parts == ["robots.txt"] and not self.site:
                return self.html(b"User-agent: *\nDisallow: /\n", req, "text/plain; charset=utf-8")   # a company's own installation is not for search engines
            if self.client_dir and self.site and parts in (["robots.txt"], ["sitemap.xml"], ["llms.txt"], ["llms-full.txt"]):
                body = {"robots.txt": self.seo.robots, "sitemap.xml": self.seo.sitemap, "llms.txt": self.seo.llms, "llms-full.txt": self.seo.llms_full}[parts[0]]()
                ctype = "application/xml" if parts[0] == "sitemap.xml" else "text/plain"
                return self.html(body, req, ctype + "; charset=utf-8")
            if self.client_dir and parts == ["capabilities.json"]:   # what is implemented, measured by tools/gen_stats.py
                if not os.path.isfile(os.path.join(self.client_dir, "capabilities.json")):
                    raise Problem(404, "not_found", "this build has no capability description", "Run ./test.sh: tools/gen_stats.py writes client/public/capabilities.json.")
                return self.static(["capabilities.json"], req)
            if self.client_dir and self.site and parts == ["showcase"]:
                return self.static(["showcase.html"], req)   # the examples: businesses with rules and front ends of their own (/heads/<name>/)
            if self.client_dir and self.site and parts == ["app", "agentic-flow"]:
                return self.static(["agentic-flow.html"], req)   # deploying and customising by agent, step by step: shared by link
            if self.client_dir and (not parts or parts[0] == "app"):
                return self.static(parts[1:] if parts else [], req)
        if parts == ["prompt-builder", "built"] and req.method == "POST" and self.site:
            return self.prompt_built(req)

        if req.method == "GET" and self.client_dir and parts and not req.headers.get("authorization") \
                and "text/html" in req.headers.get("accept", "") and not self.api_path(parts):
            status, body, ctype, headers = self.html(self.seo.hub_missing() if self.site else self.seo.docs_missing(), req)   # a browser on a page that does not exist
            return (404 if status == 200 else status), body, ctype, headers
        if parts == ["contact"] and req.method == "POST" and self.site:
            return self.contact_submit(req)
        if parts == ["mcp"]:
            return self.mcp_route(req)
        if parts == ["auth", "signin"] and req.method == "POST":
            return self.signin_request(req)
        if parts == ["auth", "sessions"] and req.method == "POST":
            return self.session_create(req)
        return self.authenticated(req, parts, self.dispatch)

    API_ROOTS = {"me", "auth", "assistant", "insights", "demo", "prompt-builder", "openapi", "openapi.yaml", "openapi.json", "api", "media", "health", "contact", "mcp", "extensions"}

    def mcp_route(self, req):
        """/mcp: the Model Context Protocol over Streamable HTTP, served by the same server as server/mcp.py, run in-process:
        every tool call becomes an API request through the gateway under the caller's key, with the same roles, limits and
        audit as any other call. The key travels as `Authorization: Bearer <key>`; without one, a public demo answers as its
        agent seat (read-only, counted against the demo limit) so a client that cannot send a header can still look around."""
        auth = req.headers.get("authorization", "")
        key = auth[7:].strip() if auth.lower().startswith("bearer ") else ""
        if not key:
            seat = next((u for u in self.demo_keys or [] if u.get("kind") == "agent" and u.get("key")), None) if self.showroom else None
            if seat is None:
                raise Problem(401, "unauthorized", "send your API key as `Authorization: Bearer <key>`",
                              "An MCP client that cannot send a header can look around the public demo at https://sorlean.com/mcp.",
                              headers=[("WWW-Authenticate", "Bearer")])
            self.limit(req, "demo", self.client_ip(req))
            key = seat["key"]
        gw = mcp_mod.Gateway("http://in-process", key, req.headers.get("x-company-ids") or None, opener=inprocess_opener(self), specs=self._mcp_specs)
        status, body, ctype, headers = mcp_mod.http(mcp_mod.Server(gw), req.method, req.headers, req.body)
        return status, body, ctype, headers

    def api_path(self, parts):
        """Whether the first segment names something the API serves: a domain of the catalog or one of the gateway's own routes."""
        cat = getattr(self, "catalog", None)
        roots = self.API_ROOTS if self.site else self.API_ROOTS - {"contact", "prompt-builder"}   # the site's own routes do not exist elsewhere
        return parts[0] in roots or (cat is not None and any(parts[0] == s for s, _ in list(cat.resources) + list(cat.actions)))

    def api_call(self, req, parts, fn):
        """An add-on's route as an authenticated API request: the same key or session token, rate limits, failed-key
        counting, database role, read-only showroom seats and transaction as every other call. fn(cur, ident) runs as
        the caller, after core.begin_request, and returns (status, body); a database refusal becomes its problem."""
        return self.authenticated(req, parts, lambda conn, req, parts, key: fn(*self.begin(conn, req, parts, key)[:2]))

    def authenticated(self, req, parts, work):
        """The bearer key or session token, its rate limit, then work(conn, req, parts, key) in one transaction."""
        auth = req.headers.get("authorization", "")
        if not auth.lower().startswith("bearer "):
            raise Problem(401, "unauthorized", "send your API key (or a session token) as `Authorization: Bearer <key>`")
        key = auth[7:].strip()
        if key.startswith(self.kv.TOKEN_PREFIX):   # a browser session: the key it stands for is kept server-side
            found = self.kv.session_resolve(key)
            if not found:
                self.auth_failed(req, "your session has ended (signed out, expired or revoked)")
            key, rec = found
            req.session = (self.kv._hash(auth[7:].strip()), rec)
        # rate limits before any database work, so a limited client costs nothing: per user for sessions, per key otherwise;
        # the storefront's in-process calls count per shop visitor instead of all against the site's one public user
        if req.environ.get("SERVER_NAME") == "storefront":
            self.limit(req, "storefront", req.environ.get("sorlean.visitor") or "?")
        else:
            login = req.session[1].get("login") if req.session else None
            shared = login is not None and (login in self.showroom or (self.alive is not None and self.alive.is_seat(login)))
            # a shared demo seat is many visitors at once: each browser session gets its own allowance
            self.limit(req, "api", ("s:" + req.session[1]["id"]) if shared else req.session[1].get("user_id") if req.session else "k:" + hashlib.sha256(key.encode()).hexdigest()[:24])
        req.llm_records = []   # LLM usage of this request, written only once its transaction is over
        req.after_commit = []  # work that must see the committed rows, or must not hold the request's transaction (mail)
        try:
            with contextlib.ExitStack() as stack:
                try:
                    conn = stack.enter_context(self.pool.connection())
                except PoolTimeout:
                    raise Problem(503, "busy", "every database connection is in use", "Retry in a moment.", headers=[("Retry-After", "2")])
                try:
                    status, body = work(conn, req, parts, key)
                    if getattr(req, "dry_run", False):
                        conn.rollback()
                    else:
                        conn.commit()
                except psycopg.Error as e:
                    conn.rollback()
                    p = problem_from_db(e)
                    if p is None:
                        raise
                    raise p
                except Exception:
                    conn.rollback()
                    raise
        finally:
            # logging inside the request's transaction would wait on that transaction's own locks
            # (begin_request refreshes the user's access cache): flush after commit or rollback instead
            for rec in req.llm_records:
                self.llm_log(*req.llm_auth, rec)
                self.emit("ai", req.session[1].get("login") if req.session else None, ok=not rec["error_code"], feature=rec["feature"],
                               model=rec["model"], input_tokens=rec["input_tokens"] or 0, output_tokens=rec["output_tokens"] or 0,
                               latency_ms=rec["latency_ms"], error_code=rec["error_code"])
        applied = [("Preference-Applied", "dry-run")] if getattr(req, "dry_run", False) else []
        if not applied:   # mail and other work that must see committed rows: nothing was committed in a dry run
            for fn in req.after_commit:
                fn()
        if isinstance(body, tuple):   # file download: (bytes, content type[, extra headers])
            return status, body[0], body[1], (list(body[2]) if len(body) > 2 else []) + applied
        return status, body, "application/json", [("Cache-Control", "no-store")] + applied   # authenticated answers are nobody's to cache

    def alive_route(self, req, parts):
        """The living company (server/alive.py), public:
             GET  /demo/alive              the company, its team with their latest step, seats, today's counts, latest steps
             GET  /demo/alive/world        the office it works in, for the Bitworldkit view
             POST /demo/alive/hand         a writable seat for half an hour (lend a hand): {login, key, name, expires_at}
             POST /demo/alive/webhook      {topic}: a webhook on the company delivering to the inspector: {token, url, secret}
             GET  /demo/hooks/<token>      the deliveries the inspector received (?after=<id>)
             POST /demo/hooks/<token>      where those deliveries arrive (the worker posts them)"""
        if self.alive is None:
            raise Problem(404, "not_running", "this server runs no living company", hint="Start it with SORLEAN_ALIVE=1.")
        ip = self.client_ip(req)
        nocache = [("Cache-Control", "no-store")]
        if parts[1] == "hooks" and len(parts) == 3:
            self.limit(req, "alive", ip)
            if req.method == "POST":
                headers = {k: v for k, v in req.headers.items() if k.lower().startswith("x-sorlean") or k.lower() in ("content-type", "user-agent")}
                if not self.alive.inspector_receive(parts[2], headers, req.body.decode("utf-8", "replace") if req.body else ""):
                    raise Problem(404, "not_found", "no such inspector, or it has expired")
                return 204, None, None, nocache
            if req.method == "GET":
                try:
                    after = int(dict(req.query).get("after", 0))
                except ValueError:
                    raise Problem(400, "bad_request", "after must be an integer")
                out = self.alive.inspector_list(parts[2], after)
                if out is None:
                    raise Problem(404, "not_found", "no such inspector, or it has expired")
                return 200, out, "application/json", nocache
        if parts == ["demo", "alive"] and req.method == "GET":
            self.limit(req, "alive", ip)
            return 200, {**self.alive.status(), "seats": self.alive.seats()}, "application/json", nocache
        if parts == ["demo", "alive", "world"] and req.method == "GET":
            self.limit(req, "alive", ip)
            return 200, self.alive.world(), "application/json", nocache
        if parts == ["demo", "alive", "hand"] and req.method == "POST":
            self.limit(req, "alive_hand", ip)
            out = self.alive.lend_hand()
            if out is None:
                raise Problem(503, "not_available", "the living company is not taking helpers right now", hint="Try again in a minute.")
            self.emit("alive_hand", login=out["login"])
            return 201, out, "application/json", nocache
        if parts == ["demo", "alive", "webhook"] and req.method == "POST":
            self.limit(req, "alive_hand", ip)
            body = req.json() or {}
            topic = body.get("topic") if isinstance(body, dict) else None
            if topic not in self.alive.INSPECT_TOPICS:
                raise Problem(422, "invalid_topic", "choose what to receive", hint="One of: " + ", ".join(self.alive.INSPECT_TOPICS), field="topic")
            # where the worker reaches this server: the inspector's own address when set (tests, private networks), else the public one
            base = os.environ.get("SORLEAN_INSPECTOR_URL") or os.environ.get("SORLEAN_BASE_URL") or f"{req.environ.get('wsgi.url_scheme', 'http')}://{req.headers.get('host', 'localhost')}"
            own = (body.get("url") or "").strip() if isinstance(body.get("url"), str) else ""
            if own:   # the visitor's own address: on the public internet, like every webhook the worker delivers to
                why = None if len(own) <= 500 else "the address is too long"
                why = why or alive_mod.public_endpoint(own, env={})   # strictly public, whatever SORLEAN_WEBHOOK_ALLOW_PRIVATE says
                if why:
                    raise Problem(422, "invalid_url", f"that address can't receive webhooks: {why}", hint="Give a public https address, e.g. a request bin from webhook.site.", field="url")
            out = self.alive.inspector_create(topic, base, own or None)
            if out is None:
                raise Problem(503, "not_available", "too many inspectors are open right now", hint="Try again in a few minutes.")
            return 201, out, "application/json", nocache
        if parts[:2] == ["demo", "alive"] and len(parts) <= 3:
            raise Problem(405, "method_not_allowed", f"{req.method} is not allowed here")
        raise Problem(404, "no_such_route", f"no route {req.method} /{'/'.join(parts)}")

    def prompt_built(self, req):
        """POST /prompt-builder/built: the prompt builder says a prompt was made, with what it covers and never what the
        visitor wrote (modules, country, agent, options). Handed to the add-ons as a prompt_built event; answers 204."""
        self.limit(req, "demo", self.client_ip(req))
        b = req.json()
        if not isinstance(b, dict):
            raise Problem(400, "bad_request", "the body is {modules, country, agent, options}")
        known = {m["code"] for m in self.wizard.modules} if self.wizard else None
        code = re.compile(r"[a-z][a-z0-9_]{0,40}")
        modules = sorted({m for m in b.get("modules") or [] if isinstance(m, str) and code.fullmatch(m) and (known is None or m in known)})[:40]
        country = b.get("country") if isinstance(b.get("country"), str) and re.fullmatch(r"[A-Z]{2}|other", b.get("country")) else None
        agent = b.get("agent") if b.get("agent") in ("claude", "codex") else None
        options = sorted({o for o in b.get("options") or [] if isinstance(o, str) and code.fullmatch(o)})[:20]
        self.emit("prompt_built", modules=modules, country=country, agent=agent, options=options)
        return 204, None, None, [("Cache-Control", "no-store")]

    def proposal(self, req, parts):
        """POST /demo/setup through the wizard, handed to the add-ons as a proposal event with what the visitor described."""
        body = req.json()
        desc = str(body.get("description") or "")[:1000] if isinstance(body, dict) else ""
        try:
            status, res = self.wizard.handle(req, parts)
        except Problem as p:
            self.emit("proposal", ok=False, description=desc, code=p.code)
            raise
        bp = res.get("blueprint") or {}
        self.emit("proposal", description=desc, company=(bp.get("company") or {}).get("name"), country=(bp.get("company") or {}).get("country"),
                       sector=bp.get("sector"), domains=bp.get("domains"))
        return status, res, "application/json", [("Cache-Control", "no-store")]

    def emit(self, kind, actor=None, ok=True, **detail):
        """Hand a platform event to the add-ons: signin, proposal, provision (from the wizard's thread) or ai. An add-on's
        failure is logged and never reaches the request that caused the event."""
        for addon in self.addons:
            if hasattr(addon, "event"):
                try:
                    addon.event(kind, actor, ok, detail)
                except Exception as e:
                    print(f"[addons] {type(addon).__module__} failed on {kind}: {type(e).__name__}", file=sys.stderr, flush=True)

    def public_file(self, req, rid):
        """GET /media/{id}: a public attachment (core.attachment.is_public: product images) without sign-in, from the row or
        the bucket. Private files answer 404 here whatever the caller. Images display inline; anything else downloads."""
        self.limit(req, "media", self.client_ip(req))
        if not rid.isdigit():
            raise Problem(404, "not_found", "no such file")
        with self.pool.connection() as conn:
            row = conn.execute("select * from core.public_file(%s)", (int(rid),)).fetchone()
        if not row:
            raise Problem(404, "not_found", "no such public file")
        content, mime, key, name, digest = row
        etag = f'"{digest[:24]}"' if digest else None
        headers = [("Cache-Control", "public, max-age=86400"), ("X-Content-Type-Options", "nosniff"), ("Content-Security-Policy", "default-src 'none'; sandbox")]
        if etag:
            headers.append(("ETag", etag))
            if req.headers.get("if-none-match") == etag:
                return 304, None, None, headers
        if content is None:
            if not self.storage:
                raise Problem(503, "storage_not_configured", "this file is in object storage, which this server is not connected to")
            try:
                content = self.storage.get(key, True)
            except storage_mod.StorageError as e:
                raise Problem(502, "storage_unavailable", str(e), "Try again in a moment.")
        ctype = mime if mime and MIME_RE.fullmatch(mime) else "application/octet-stream"
        inline = ctype in storage_mod.EXTENSIONS and ctype.startswith("image/")
        filename = re.sub(r"[^A-Za-z0-9._-]+", "-", name or "").strip("-") or f"file-{rid}"
        return 200, bytes(content), ctype, headers + [("Content-Disposition", f'{"inline" if inline else "attachment"}; filename="{filename}"')]

    def openapi_json(self):
        """The spec as JSON, gzipped and tagged, built once per process (a few seconds for 3 MB of YAML: the start-up
        thread does it, and a request that arrives earlier waits for that build instead of starting its own)."""
        with self.spec_lock:
            if self.spec_json is None:
                import yaml
                loader = getattr(yaml, "CSafeLoader", yaml.SafeLoader)   # libyaml when available: about four times faster
                with open(self.spec_path, encoding="utf-8") as f:
                    raw = json.dumps(yaml.load(f, Loader=loader)).encode()
                self.spec_json = (raw, gzip.compress(raw), '"' + hashlib.sha256(raw).hexdigest()[:20] + '"')
            return self.spec_json

    def spec_file(self, req, parts):
        """GET /openapi/domains/<domain>.yaml|.json and /openapi/actions.md: the files tools/gen_openapi.py writes beside the
        spec, so an agent loads one domain (74 KB to 1.1 MB) instead of the whole contract. JSON is converted once per file version."""
        base = os.path.dirname(self.spec_path)
        if parts == ["actions.md"]:
            path, ctype, as_json = os.path.join(base, "ACTIONS.md"), "text/markdown; charset=utf-8", False
        elif len(parts) == 2 and parts[0] == "domains" and re.fullmatch(r"[a-z][a-z0-9_]*\.(yaml|json)", parts[1]):
            name, ext = parts[1].rsplit(".", 1)
            path, as_json = os.path.join(base, "domains", name + ".yaml"), ext == "json"
            ctype = "application/json" if as_json else "application/yaml"
        else:
            raise Problem(404, "not_found", "no such spec file", "See /openapi/actions.md, /openapi/domains/<domain>.yaml or .json, and /openapi.json.")
        if not os.path.isfile(path):
            raise Problem(404, "not_found", f"no spec file {'/'.join(parts)}", "The domains are listed in /llms.txt.")
        st = os.stat(path)
        cached = self._spec_files.get((path, as_json))
        if cached is None or cached[0] != (st.st_mtime_ns, st.st_size):
            with open(path, "rb") as f:
                raw = f.read()
            if as_json:
                import yaml
                raw = json.dumps(yaml.load(raw, Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))).encode()
            cached = self._spec_files[(path, as_json)] = ((st.st_mtime_ns, st.st_size), raw)
        return self.html(cached[1], req, ctype)

    def html(self, raw, req, ctype="text/html; charset=utf-8"):
        """A page built at serve time (server/seo.py): revalidated by a hash of its bytes, gzipped, add-on scripts in."""
        if raw is None:
            raise Problem(404, "not_found", "no such page")
        if self.addon_head and ctype.startswith("text/html"):
            raw = raw.replace(b"</head>", self.addon_head + b"</head>", 1)
        etag = '"' + hashlib.sha256(raw).hexdigest()[:20] + '"'
        headers = [("Cache-Control", "no-cache"), ("ETag", etag), ("Vary", "Accept-Encoding")]
        if req.headers.get("if-none-match") == etag:
            return 304, None, None, headers
        if len(raw) > 1024 and "gzip" in req.headers.get("accept-encoding", ""):
            return 200, gzip.compress(raw, 6), ctype, headers + [("Content-Encoding", "gzip")]
        return 200, raw, ctype, headers

    def static(self, parts, req=None, base=None):
        """A file of the web client, or of an add-on's front end when base is its folder."""
        root = base or self.client_dir
        rel = "/".join(parts) or "index.html"
        try:
            path = os.path.realpath(os.path.join(root, rel))
            if base and os.path.isdir(path):
                path = os.path.join(path, "index.html")
        except ValueError:   # a null byte in the path
            path = ""
        if not path.startswith(os.path.realpath(root) + os.sep) or not os.path.isfile(path):
            if base:
                raise Problem(404, "not_found", "this front end has no such file")
            path = os.path.join(self.client_dir, "index.html")   # single-page app: unknown paths render the shell
        ctype = mimetypes.guess_type(path)[0] or "application/octet-stream"
        text = ctype.startswith("text/") or ctype.endswith(("javascript", "json", "svg+xml"))
        st = os.stat(path)
        etag = f'"{st.st_mtime_ns:x}-{st.st_size:x}"'   # revalidation: the browser re-downloads only what changed
        headers = [("Cache-Control", "no-cache"), ("ETag", etag), ("Vary", "Accept-Encoding")]
        if req is not None and req.headers.get("if-none-match") == etag:
            return 304, None, None, headers
        cached = self._static.get((path, etag))
        if cached is None:
            raw = open(path, "rb").read()
            if self.addon_head and path.endswith(".html") and not base:   # an add-on's scripts on every page (a tracker, say)
                raw = raw.replace(b"</head>", self.addon_head + b"</head>", 1)
            cached = (raw, gzip.compress(raw, 6) if text and len(raw) > 1024 else None)
            if len(self._static) > 512:
                self._static.clear()
            self._static[(path, etag)] = cached
        raw, packed = cached
        full = ctype + ("; charset=utf-8" if text and not ctype.endswith("svg+xml") else "")
        if packed is not None and req is not None and "gzip" in req.headers.get("accept-encoding", ""):
            return 200, packed, full, headers + [("Content-Encoding", "gzip")]
        return 200, raw, full, headers

    # --- request
    def begin(self, conn, req, parts, key):
        """Authenticate the request and take on the caller: (cursor, identity, showroom seat?, company ids asked for)."""
        cur = conn.cursor()
        wanted = None
        hdr = req.headers.get("x-company-ids")
        if hdr:
            try:
                wanted = [int(x) for x in hdr.split(",") if x.strip()]
            except ValueError:
                raise Problem(400, "bad_request", "X-Company-Ids must be comma-separated integers")
        # authentication, user context and role switch in one round trip
        role_cur = conn.cursor()
        with conn.pipeline():
            cur.execute("select core.begin_request(%s, %s::bigint[])", (key, wanted))
            role_cur.execute("set local role erp_api")
        ident = cur.fetchone()[0]
        if not ident:
            if req.session:   # the key behind a live session was revoked: end the session too
                self.kv.session_delete(req.session[0], req.session[1].get("user_id"))
            self.auth_failed(req, "unknown, expired or disabled API key")
        if ident.get("db_role", "erp_api") != "erp_api":   # a profile role that also holds the restricted columns this user may use
            cur.execute(S.SQL("set local role {}").format(S.Identifier(ident["db_role"])))
        # the shared demo seats, and the living company's team, whose seats visitors watch through
        showroom = ident.get("login") in self.showroom or (self.alive is not None and self.alive.is_seat(ident.get("login")))
        # the database refuses every write of this request (25006 -> demo_showroom); an example's seat may rehearse one with
        # Prefer: dry-run: the rules run and answer, and the transaction is rolled back
        rehearsal = getattr(req, "dry_run", False) and ident.get("login") in self.rehearse
        if showroom and req.method != "GET" and not rehearsal:
            cur.execute("set transaction read only")
        if req.method != "GET":   # why what this request changes happened: the action, or the direct write (core.event.cause, core.audit_log.cause)
            cause = (f"{parts[0]}.{parts[2]}" if len(parts) == 3 and parts[1] == "actions"
                     else f"{parts[1]}.{parts[3]}" if len(parts) == 4 and parts[0] == "extensions" and parts[2] == "actions" else f"{req.method} /{'/'.join(parts)}")
            cur.execute(S.SQL("set local app.cause = {}").format(S.Literal(cause[:200])))
        return cur, ident, showroom, wanted

    def dispatch(self, conn, req, parts, key):
        cur, ident, showroom, wanted = self.begin(conn, req, parts, key)
        if ident.get("schema_version") != self.catalog.version:
            self.reload(ident.get("schema_version"))
        acc = Access(ident.get("fields"))
        cat = self.catalog

        if parts == ["me"] and req.method == "GET":
            user = cur.execute(S.SQL("select to_jsonb(x)::text from (select {} from core.app_user where id = %s) x").format(
                select_list(cat.resources[("core", "app_users")], acc)), (ident["user_id"],)).fetchone()[0]
            rest = json.dumps({"roles": ident["roles"], "permissions": ident["permissions"], "company_ids": ident["company_ids"],
                               "key_scope": ident.get("scope"), "field_restrictions": ident.get("fields") or {}, "showroom": showroom,
                               "inactive_domains": ident.get("inactive_domains") or [],
                               "alive": self.alive is not None and (self.alive.is_seat(ident.get("login")) or self.alive.is_guest(ident.get("login"))),
                               "guest": self.alive is not None and self.alive.is_guest(ident.get("login"))})
            return 200, Raw('{"user": ' + user + ", " + rest[1:])

        if getattr(req, "dry_run", False) and (parts[:1] in (["auth"], ["assistant"]) or parts[:2] in (["accounting", "vat_check"], ["accounting", "bank_feeds"], ["core", "attachments"])
                                                or parts == ["core", "actions", "custom_field_promote"]):
            raise Problem(400, "dry_run_unsupported", "this request has effects outside the database transaction (an outside service, a file, a schema change), so it cannot be rolled back",
                          "Send it without Prefer: dry-run.")
        read_only_action = len(parts) == 3 and parts[1] == "actions" and bool((cat.actions.get((parts[0], parts[2])) or {}).get("read_only"))
        idem = req.headers.get("idempotency-key") if req.method in ("POST", "PATCH", "DELETE") and not showroom and not read_only_action else None
        op_name = req.method + " /" + "/".join(parts)
        if idem:
            fingerprint = hashlib.sha256(op_name.encode() + b"?" + json.dumps(sorted(req.query)).encode() + b"\n" + req.body).hexdigest()
            status, body = cur.execute("select (r ->> 'status')::int, (r -> 'body')::text from core.idempotency_claim(%s, %s, %s) r",
                                       (idem, op_name, fingerprint)).fetchone()
            if status is not None:
                return status, (None if body in (None, "null") else Raw(body))

        reload_after = False
        if parts[:2] == ["auth", "sessions"]:
            status, body = self.sessions_route(req, parts, ident)
        elif parts == ["auth", "invitations"] and req.method == "POST":
            self.limit(req, "invite", ident["user_id"])
            status, body = self.invite(cur, req, ident)
        elif parts == ["assistant", "config"] and req.method == "GET":
            status, body = 200, self.assistant.config()
        elif len(parts) == 2 and parts[0] == "assistant" and req.method == "POST":
            self.limit(req, "assistant_answer" if parts[1] == "answer" else "assistant", ident["user_id"])
            if parts[1] not in ("config", "answer"):   # a summary belongs to a question the allowance already counted
                self.ai_budget(req)
            req.llm_auth = (key, wanted)   # set first: a failed call is still flushed and logged
            status, body = self.assistant.handle(cur, parts[1], req.json(), ident, log=req.llm_records.append)
        elif parts[:1] == ["insights"]:   # saved questions and boards run again as the caller (server/insights.py)
            status, body = self.insights_route(cur, req, parts)
        elif parts == ["accounting", "vat_check"] and req.method == "POST":   # VIES check of a party's VAT number (server/vies.py)
            self.limit(req, "vies", ident["user_id"])   # an EU service with its own patience
            status, body = vies_mod.check(cur, req.json(), kv=self.kv)
        elif len(parts) == 4 and parts[:2] == ["accounting", "bank_feeds"] and parts[3] in ("connect", "sync", "revoke") and req.method == "POST":
            self.limit(req, "bank_feed", ident["user_id"])
            status, body = feeds_mod.handle(cur, parts[2], parts[3], req.json())   # bank feeds over PSD2 (server/bank_feeds.py)
        elif parts == ["accounting", "bank_feeds", "institutions"] and req.method == "GET":
            status, body = feeds_mod.institutions(cur, req.query, kv=self.kv)
        elif parts[:1] == ["extensions"]:   # the actions and tables of the installation's add-ons, as the caller
            status, body = self.extension(cur, req, parts[1:], ident)
        elif len(parts) == 3 and parts[1] == "actions" and req.method == "POST":
            status, body = self.action(cur, req, parts[0], parts[2])
            reload_after = (parts[0], parts[2]) == ("core", "custom_field_promote")
        elif parts[:2] == ["core", "attachments"] and len(parts) == 4 and parts[3] == "content":
            return self.attachment(cur, req, parts[2])
        elif len(parts) == 4 and parts[3] == "pdf" and req.method == "GET":
            return pdf_mod.render(cur, ROOT, parts[0], parts[1], parts[2])
        elif len(parts) == 4 and parts[3] == "restore" and req.method == "POST" and (parts[0], parts[1]) in cat.resources:
            r = cat.resources[(parts[0], parts[1])]
            if not r["soft"] or not parts[2].isdigit():
                raise Problem(404, "no_such_route", f"{r['full']} rows have no trash")
            cur.execute("select core.record_restore(%s, %s)", (r["full"], int(parts[2])))
            status, body = 200, self.one(cur, r, acc, int(parts[2]))
        elif len(parts) in (2, 3) and (parts[0], parts[1]) in cat.resources:
            r = cat.resources[(parts[0], parts[1])]
            if r["schema"] in (ident.get("inactive_domains") or []):   # core.perm_scope closes it to everyone: say why
                raise Problem(403, "domain_inactive", f"the {r['schema']} domain is switched off on this installation",
                              "A platform administrator switches it on with POST /core/actions/domain_activate (GET /core/domains lists them).")
            domains = {p["domain"] for p in ident["permissions"]}
            if req.method == "GET" and ident["kind"] != "system" and r["full"] not in cat.public and not domains & {r["schema"], "*"}:
                raise Problem(403, "permission_denied", f"your roles give no read access to the {r['schema']} domain",
                              f"Domains you can read: {', '.join(sorted(domains)) or 'none'}.")
            status, body = self.resource(cur, req, r, acc, parts[2] if len(parts) == 3 else None)
        else:
            raise Problem(404, "no_such_route", f"no route {req.method} /{'/'.join(parts)}",
                          "See /openapi.yaml: resources are /{domain}/{resources}[/{id}], actions are POST /{domain}/actions/{name}.")
        if idem and status < 300:
            text = "null" if body is None else body if isinstance(body, Raw) else json.dumps(body, default=str)
            cur.execute("select core.idempotency_put(%s, jsonb_build_object('status', %s::int, 'body', %s::jsonb))", (idem, status, text))
        if reload_after:
            conn.commit()
            self.reload()
        return status, body

    def insights_route(self, cur, req, parts):
        """GET /insights/boards/{id}/data, POST /insights/questions/{id}/run, POST /insights/shares/{id}/snapshot: every query
        runs on the request's connection as the caller, so each person gets the rows their roles allow."""
        if len(parts) == 4 and parts[3:] == ["data"] and parts[1] == "boards" and parts[2].isdigit() and req.method == "GET":
            return 200, insights_mod.board_data(cur, int(parts[2]), {k: v for k, v in dict(req.query).items() if isinstance(v, str)})
        if len(parts) == 4 and parts[3:] == ["run"] and parts[1] == "questions" and parts[2].isdigit() and req.method == "POST":
            body = req.json() if req.body else {}
            values = body.get("params") if isinstance(body, dict) and isinstance(body.get("params"), dict) else {}
            return 200, insights_mod.run_question(cur, insights_mod.question(cur, int(parts[2])), values)
        if len(parts) == 4 and parts[3:] == ["snapshot"] and parts[1] == "shares" and parts[2].isdigit() and req.method == "POST":
            row = cur.execute("select board_id, locked_params from core.insight_share where id = %s", (int(parts[2]),)).fetchone()
            if not row:
                raise Problem(404, "not_found", f"share {parts[2]} not found or not accessible")
            data = insights_mod.board_data(cur, row[0], locked=row[1])
            at = cur.execute("select core.insight_share_snapshot(%s, %s)", (int(parts[2]), Jsonb(data))).fetchone()[0]
            return 200, {"share_id": int(parts[2]), "snapshot_at": at, "cards": len(data["cards"])}
        raise Problem(404, "no_such_route", f"no route {req.method} /{'/'.join(parts)}",
                      "Insights has GET /insights/boards/{id}/data, POST /insights/questions/{id}/run and POST /insights/shares/{id}/snapshot.")

    def insight_share_page(self, req, kind, token):
        """/s/{token}: a public share's stored snapshot (no query runs). /embed/{token}: the board run live as the share's
        read-only agent with its locked filters, framed only by the origins the share names. No script on either page."""
        self.limit(req, "insights_share", self.client_ip(req))
        with self.pool.connection() as conn:
            with conn.transaction():
                cur = conn.cursor()
                # a public share is read, never run; an embed's token takes on its read-only agent for this transaction
                share = cur.execute("select core.insight_share_open(%s)" if kind == "s" else "select core.insight_share_begin(%s)", (token,)).fetchone()[0]
                if not share or share["kind"] != ("public" if kind == "s" else "embed"):
                    page = insights_mod.page_html("Link not available", [], "This link was revoked, has expired, or never existed.")
                    return 404, page, "text/html; charset=utf-8", [("Cache-Control", "no-store"), ("X-Robots-Tag", "noindex")]
                if kind == "s":
                    snap = share.get("snapshot") or {}
                    title = (snap.get("board") or {}).get("title") or "Shared board"
                    note = f"Snapshot of {str(share.get('snapshot_at') or '')[:16].replace('T', ' ')} UTC" if share.get("snapshot_at") else "No snapshot stored yet."
                    page = insights_mod.page_html(title, snap.get("cards") or [], note)
                    policy = "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
                else:
                    cur.execute(S.SQL("set local role {}").format(S.Identifier(share.get("db_role") or "erp_api")))
                    cur.execute("set transaction read only")
                    values = {k: v for k, v in dict(req.query).items() if isinstance(v, str)}
                    data = insights_mod.board_data(cur, share["board_id"], values, locked=share.get("locked_params") or {})
                    page = insights_mod.page_html(data["board"]["title"], data["cards"], data["board"].get("description"), data["filters"])
                    policy = ("default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'self'; frame-ancestors "
                              + " ".join(share.get("allowed_origins") or []))
        return 200, page, "text/html; charset=utf-8", [("Cache-Control", "no-store"), ("X-Robots-Tag", "noindex"),
                                                        ("Content-Security-Policy", policy), ("Referrer-Policy", "no-referrer")]

    def llm_log(self, key, wanted, rec):
        """One core.llm_call row, written on another pooled connection in its own short transaction, so it
        survives the request's read-only savepoint and a request that fails afterwards. The same key and
        companies authenticate it, and core.llm_log takes the user from that context. Failures are logged
        here (no secrets) and swallowed: usage tracking never breaks an answer."""
        try:
            with self.pool.connection(timeout=5) as c:
                c.execute("set local lock_timeout = '2s'")   # usage tracking must never hold up a request thread
                c.execute("select core.begin_request(%s, %s::bigint[])", (key, wanted))
                c.execute("set local role erp_api")
                c.execute("select core.llm_log(%s, %s, %s, %s, %s, %s, %s, %s)",
                          (rec["feature"], rec["provider"], rec["model"], rec["input_tokens"], rec["output_tokens"],
                           rec["latency_ms"], rec["status"], rec["error_code"]))
                c.commit()
        except Exception as e:
            print(f"[assistant] usage log failed: {type(e).__name__}: {str(e).splitlines()[0][:200] if str(e) else ''}",
                  file=sys.stderr, flush=True)

    def reload(self, version=None):
        """Rebuild the catalog after a schema change, once: concurrent requests that saw the new version wait for the
        rebuild instead of each starting their own, and skip it when it is already done."""
        with self.reload_lock:
            if version is not None and self.catalog.version == version:
                return
            with self.pool.connection() as c:
                self.catalog = Catalog(c)
                self.assistant.refresh(c, self.catalog)   # the assistant knows the new tables and columns too

    # --- resources
    def one(self, cur, r, acc, rid, fields=None, expand=None):
        exp = expansions(self.catalog, r, acc, expand)
        cols = select_list(r, acc, fields, alias="t")
        row = cur.execute(S.SQL("select to_jsonb(x)::text from (select {} from {} t where t.id = %s) x").format(
            S.SQL(", ").join([cols] + exp), table(r)), (rid,)).fetchone()
        if not row:
            raise Problem(404, "not_found", f"{r['full']} {rid} not found or not visible to you")
        return Raw(row[0])

    def resource(self, cur, req, r, acc, rid):
        q = dict(req.query)
        fields = [f.strip() for f in q.get("fields", "").split(",") if f.strip()] or None
        if rid is not None:
            if not r["has_id"] or r["view"]:
                raise Problem(404, "no_such_route", f"{r['full']} rows are not addressable by id")
            if not rid.isdigit():
                raise Problem(400, "bad_request", "id must be an integer")
            rid = int(rid)
            if req.method == "GET":
                return 200, self.one(cur, r, acc, rid, fields, q.get("expand"))
            if r["read_only"]:
                raise Problem(403, "read_only_resource", f"{r['full']} is read-only")
            if req.method == "PATCH":
                body = check_body(r, acc, req.json())
                if body:
                    sets = []
                    for k in body:
                        src = S.SQL("(select {c} from jsonb_populate_record(null::{t}, %(b)s))").format(c=S.Identifier(k), t=table(r))
                        # extra is merged key by key (a null value removes the key), so writers of different keys do not clobber each other
                        sets.append(S.SQL("{c} = ").format(c=S.Identifier(k)) + (
                            S.SQL("jsonb_strip_nulls(coalesce({c}, '{{}}') || ") .format(c=S.Identifier(k)) + src + S.SQL(")")
                            if k == "extra" and isinstance(body[k], dict) else src))
                    n = cur.execute(S.SQL("update {} set ").format(table(r)) + S.SQL(", ").join(sets) + S.SQL(" where id = %(id)s"),
                                    {"b": Jsonb(body), "id": rid}).rowcount
                    if not n:
                        raise Problem(404, "not_found", f"{r['full']} {rid} not found or you may not change it")
                return 200, self.one(cur, r, acc, rid)
            if req.method == "DELETE":
                return self.delete(cur, r, rid, q.get("permanent") in ("true", "1"))
            raise Problem(400, "bad_request", f"{req.method} is not supported here")

        if req.method == "GET":
            return self.list(cur, req, r, acc, q, fields)
        if r["read_only"]:
            raise Problem(403, "read_only_resource", f"{r['full']} is read-only")
        if req.method == "POST":
            body = check_body(r, acc, req.json())
            cols = S.SQL(", ").join(S.Identifier(k) for k in body)
            if not body:
                row = cur.execute(S.SQL("insert into {} default values returning {}").format(table(r), S.SQL("id") if r["has_id"] else S.SQL("1"))).fetchone()
            else:
                row = cur.execute(S.SQL("insert into {t} ({c}) select {c} from jsonb_populate_record(null::{t}, %s) returning {ret}").format(
                    t=table(r), c=cols, ret=S.SQL("id") if r["has_id"] else S.SQL("1")), (Jsonb(body),)).fetchone()
            return 201, (self.one(cur, r, acc, row[0]) if r["has_id"] else Raw(json.dumps(body, default=str)))
        if req.method == "DELETE" and not r["has_id"]:
            if not r["pk"] or set(q) - {"fields"} != set(r["pk"]):
                raise Problem(400, "bad_request", f"give exactly the key columns as query parameters: {', '.join(r['pk'])}")
            if not cur.execute(S.SQL("delete from {} where {}").format(table(r), where(r, acc, {k: q[k] for k in r["pk"]}))).rowcount:
                raise Problem(404, "not_found", "no such row")
            return 204, None
        raise Problem(400, "bad_request", f"{req.method} is not supported on a collection")

    def delete(self, cur, r, rid, permanent):
        if not r["soft"]:
            if not cur.execute(S.SQL("delete from {} where id = %s").format(table(r)), (rid,)).rowcount:
                raise Problem(404, "not_found", f"{r['full']} {rid} not found or you may not delete it")
            return 204, None
        if not cur.execute(S.SQL("select 1 from {} where id = %s").format(table(r)), (rid,)).fetchone():
            raise Problem(404, "not_found", f"{r['full']} {rid} not found or not visible to you")
        if permanent:
            cur.execute("select core.hard_delete_mode(true)")   # set_config itself is the owner's (sql/99_finalize.sql)
            n = cur.execute(S.SQL("delete from {} where id = %s").format(table(r)), (rid,)).rowcount
            cur.execute("select core.hard_delete_mode(false)")
            if not n:
                raise Problem(404, "not_found", f"{r['full']} {rid} not found or you may not delete it")
            return 204, None
        cur.execute(S.SQL("delete from {} where id = %s").format(table(r)), (rid,))   # the database moves it to the trash
        if not cur.execute(S.SQL("select 1 from {} where id = %s and deleted_at is not null").format(table(r)), (rid,)).fetchone():
            raise Problem(404, "not_found", f"{r['full']} {rid} not found or you may not delete it")
        return 204, None

    def list(self, cur, req, r, acc, q, fields):
        flt = {}
        for k, v in req.query:
            if k in ("filter", "q", "order", "limit", "cursor", "fields", "expand", "trash", "count"):
                continue
            if k not in r["cols"] or k in acc.hidden(r):
                raise Problem(400, "unknown_parameter", f"unknown query parameter {k}", "Filter on column names, or use `filter` with JSON.", k)
            flt[k] = v
        if q.get("filter"):
            try:
                extra = json.loads(q["filter"])
            except json.JSONDecodeError as e:
                raise Problem(400, "bad_filter", f"`filter` is not valid JSON: {e}")
            if not isinstance(extra, dict):
                raise Problem(400, "bad_filter", "filter must be a JSON object")
            flt.update(extra)
        cond = where(r, acc, flt)
        if r["soft"]:
            trash = q.get("trash", "exclude")
            if trash not in ("exclude", "only", "include"):
                raise Problem(400, "bad_request", "trash must be exclude, only or include")
            cond = cond + S.SQL({"exclude": " and deleted_at is null", "only": " and deleted_at is not null", "include": ""}[trash])
        if q.get("q", "").strip():
            if r["search"]:
                cond = cond + S.SQL(" and search_vector @@ core.search_query({})").format(L(q["q"]))
            else:
                text_cols = [c for c in ("name", "code", "ref", "title", "email", "login", "sku", "barcode") if c in r["cols"] and c not in acc.hidden(r)]
                if text_cols:
                    pat = L("%" + like_escape(q["q"]) + "%")
                    cond = cond + S.SQL(" and (") + S.SQL(" or ").join(S.SQL("{}::text ilike {}").format(S.Identifier(c), pat) for c in text_cols) + S.SQL(")")
        total = None
        if q.get("count") in ("true", "1"):
            total = cur.execute(S.SQL("select count(*) from {} where {}").format(table(r), cond)).fetchone()[0]
        keys, keyset = order_keys(r, acc, q.get("order"))
        try:
            limit = max(1, min(500, int(q.get("limit", 50))))
        except ValueError:
            raise Problem(400, "bad_request", "limit must be an integer")
        offset = 0
        if q.get("cursor"):
            c = decode_cursor(q["cursor"])
            if keyset and isinstance(c, dict) and isinstance(c.get("k"), list) and len(c["k"]) == len(keys):
                cond = cond + S.SQL(" and ") + after(r, keys, c["k"])
            elif not keyset and isinstance(c, dict) and isinstance(c.get("o"), int):
                offset = c["o"]
            else:
                raise Problem(400, "bad_cursor", "this cursor belongs to another ordering", "Start again without `cursor`.")
        order = S.SQL(", ").join(S.SQL("{} desc nulls last" if d else "{} asc nulls last").format(S.Identifier(n)) for n, d in keys) if keys else S.SQL("1")
        cols = S.SQL(", ").join([select_list(r, acc, fields, alias="t")] + expansions(self.catalog, r, acc, q.get("expand")))
        stmt = S.SQL("""select count(*) > %(lim)s,
                               coalesce(jsonb_agg(x.j order by x.rn) filter (where x.rn <= %(lim)s), '[]')::text,
                               (array_agg(x.k order by x.rn) filter (where x.rn = %(lim)s))[1]
                          from (select to_jsonb(y) - '__k' - '__rn' as j, y."__k" as k, y."__rn" as rn
                                  from (select {cols}, jsonb_build_array({keycols}) as "__k", row_number() over (order by {order}) as "__rn"
                                          from {t} t where {cond} order by {order} limit %(lim)s + 1 offset %(off)s) y) x""").format(
            cols=cols, keycols=S.SQL(", ").join(S.Identifier("t", n) for n, _ in keys) if keys else S.SQL(""),
            order=order, t=table(r), cond=cond)
        more, rows, last = cur.execute(stmt, {"lim": limit, "off": offset}).fetchone()
        nxt = None
        if more:
            nxt = encode_cursor({"k": last}) if keyset else encode_cursor({"o": offset + limit})
        out = '{"data": ' + rows + ', "next_cursor": ' + json.dumps(nxt)
        return 200, Raw(out + (', "total": ' + str(total) if total is not None else "") + "}")

    # --- actions
    def action(self, cur, req, schema, name, a=None):
        a = a or self.catalog.actions.get((schema, name))
        if not a:
            raise Problem(404, "no_such_action", f"no action {schema}.{name}", "See openapi/ACTIONS.md or /openapi.yaml.")
        body = req.json()
        if not isinstance(body, dict):
            raise Problem(400, "bad_request", "request body must be a JSON object")
        by_key = {p["key"]: p for p in a["params"]}
        unknown = [k for k in body if k not in by_key]
        if unknown:
            raise Problem(400, "unknown_field", f"{schema}.{name} has no argument {unknown[0]}", f"Arguments: {', '.join(by_key)}.", unknown[0])
        missing = [p["key"] for p in a["params"] if p["required"] and p["key"] not in body]
        if missing:
            raise Problem(400, "missing_argument", f"missing required argument(s): {', '.join(missing)}", field=missing[0])
        args = []
        for k, v in body.items():
            p = by_key[k]
            if p["type"] in ("jsonb", "json"):
                lit = S.SQL("{}::jsonb").format(L(json.dumps(v)))
            elif isinstance(v, list):
                lit = S.SQL("{}::" + p["type"]).format(L([None if x is None else str(x) for x in v]))
            elif isinstance(v, dict):
                raise Problem(400, "bad_request", f"argument {k} must be a {p['type']}", field=k)
            else:
                lit = S.SQL("{}::" + p["type"]).format(L(None if v is None else ("true" if v is True else "false" if v is False else str(v))))
            args.append(S.SQL("{} => ").format(S.Identifier(p["sql"])) + lit)
        call = S.SQL("{}({})").format(S.Identifier(schema, name), S.SQL(", ").join(args))
        if a["set"]:
            res = cur.execute(S.SQL("select coalesce(jsonb_agg(to_jsonb(r)), '[]')::text from {} r").format(call)).fetchone()[0]
        elif a["result"] == "void":
            cur.execute(S.SQL("select {}").format(call)); res = "null"
        else:
            res = cur.execute(S.SQL("select coalesce(to_jsonb({}), 'null')::text").format(call)).fetchone()[0]
        return 200, Raw('{"result": ' + res + "}")

    # --- extensions
    EXT_ACTIONS = """
        select p.proname, p.proretset, p.prorettype::regtype::text,
               coalesce(p.proargnames[1:p.pronargs], '{}'::text[]),   -- the input arguments come first; the columns of "returns table" follow
               array(select format_type(t.oid, null) from unnest(p.proargtypes::oid[]) with ordinality as t(oid, i) order by t.i),
               p.pronargdefaults, p.provolatile <> 'v', coalesce(obj_description(p.oid, 'pg_proc'), '')
          from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname = %s and p.prokind = 'f' and (p.proargmodes is null or p.proargmodes <@ array['i', 't']::"char"[])
           and obj_description(p.oid, 'pg_proc') like '@action%%' and has_function_privilege(p.oid, 'execute')
           and (%s::text is null or p.proname = %s)
         order by p.proname"""
    EXT_TABLES = """
        select c.relname, c.relkind = 'v', coalesce(obj_description(c.oid, 'pg_class'), ''),
               (select coalesce(json_agg(json_build_object('name', a.attname, 'type', format_type(a.atttypid, a.atttypmod),
                                 'description', coalesce(col_description(c.oid, a.attnum), '')) order by a.attnum), '[]'::json)
                  from pg_attribute a where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped and has_column_privilege(c.oid, a.attnum, 'select'))
          from pg_class c join pg_namespace n on n.oid = c.relnamespace
         where n.nspname = %s and has_any_column_privilege(c.oid, 'select')
           -- rows are read as the caller: a table is served once row-level security is on, a view once it runs as its caller
           and ((c.relkind = 'r' and c.relrowsecurity)
                or (c.relkind = 'v' and coalesce(c.reloptions, '{}') && array['security_invoker=true', 'security_invoker=on']))
           and (%s::text is null or c.relname = %s)
         order by c.relname"""

    def extension_actions(self, cur, schema, name=None):
        """An extension's actions the caller may run, in the catalog's shape. A name declared twice, or with unnamed
        arguments, is left out: the JSON body names every argument."""
        rows = cur.execute(self.EXT_ACTIONS, (schema, name, name)).fetchall()
        seen = [r[0] for r in rows]
        return [{"name": fn, "set": is_set, "result": result, "read_only": read_only, "summary": re.sub(r"\s*\[when [^\]]*\]\s*$", "", comment[len("@action"):].strip()),
                 "params": [{"key": a[2:] if a.startswith("p_") else a, "sql": a, "type": t, "required": i < len(names) - defaults}
                            for i, (a, t) in enumerate(zip(names, types))]}
                for fn, is_set, result, names, types, defaults, read_only, comment in rows
                if seen.count(fn) == 1 and len(names) == len(types) and all(names)]

    def extension(self, cur, req, parts, ident):
        """GET  /extensions                                 each extension with its actions and tables, as the caller sees them
           POST /extensions/{extension}/actions/{name}      run one of its actions (the arguments as the JSON body)
           GET  /extensions/{extension}/tables/{table}      the rows of one of its tables or views (?limit=, ?offset=)
        An extension is a schema an add-on keeps beside SORlean's own. Everything runs as the caller: an action checks
        its caller itself (core.require), and rows pass the table's own row-level security."""
        known = self.catalog.extensions
        if not parts and req.method == "GET":
            # an extension the conventions secured is listed for the roles granted its name, like any domain
            domains = {p["domain"] for p in ident["permissions"]}
            listed = [s for s in known if s not in self.catalog.managed or ident["kind"] == "system" or domains & {s, "*"}]
            return 200, {"data": [{
                "name": s,
                "managed": s in self.catalog.managed,   # secured by core.apply_extension_conventions: a domain like SORlean's own
                "actions": [{"name": a["name"], "summary": a["summary"], "read_only": a["read_only"], "returns": ("setof " if a["set"] else "") + a["result"],
                             "arguments": [{"name": p["key"], "type": p["type"], "required": p["required"]} for p in a["params"]]}
                            for a in self.extension_actions(cur, s)],
                "tables": [{"name": t, "is_view": view, "summary": re.sub(r"\s*\|\s*flags:.*$", "", comment or ""), "columns": cols,
                            # a table the conventions secured is a resource like SORlean's own: filters, create, change, delete
                            **({"path": f"/{s}/{plural(t)}"} if s in self.catalog.managed and f"{s}.{t}" in self.catalog.by_entity else {})}
                           for t, view, comment, cols in cur.execute(self.EXT_TABLES, (s, None, None)).fetchall()]} for s in listed]}
        if len(parts) == 3 and parts[0] in known and parts[1] == "actions" and req.method == "POST":
            found = self.extension_actions(cur, parts[0], parts[2])
            if not found:
                raise Problem(404, "no_such_action", f"no action {parts[0]}.{parts[2]}", "GET /extensions lists each extension's actions.")
            return self.action(cur, req, parts[0], parts[2], found[0])
        if len(parts) == 3 and parts[0] in known and parts[1] == "tables" and req.method == "GET":
            row = cur.execute(self.EXT_TABLES, (parts[0], parts[2], parts[2])).fetchone()
            if not row or not row[3]:
                raise Problem(404, "not_found", f"no table {parts[0]}.{parts[2]} served to you", "GET /extensions lists each extension's tables.")
            try:
                q = dict(req.query)
                limit, offset = min(max(int(q.get("limit", 50)), 1), 200), max(int(q.get("offset", 0)), 0)
            except (TypeError, ValueError):
                raise Problem(400, "bad_request", "limit and offset must be integers")
            names = [c["name"] for c in row[3]]
            rows = json.loads(cur.execute(S.SQL("select coalesce(jsonb_agg(to_jsonb(x)), '[]')::text from (select {} from {} order by {} desc limit %s offset %s) x").format(
                S.SQL(", ").join(S.Identifier(n) for n in names), S.Identifier(parts[0], parts[2]), S.Identifier("id" if "id" in names else names[0])),
                (limit + 1, offset)).fetchone()[0])
            return 200, {"data": rows[:limit], "next_offset": offset + limit if len(rows) > limit else None}
        raise Problem(404, "no_such_route", f"no route {req.method} /extensions/{'/'.join(parts)}", "GET /extensions lists the extensions with their actions and tables.")

    def attachment(self, cur, req, rid):
        """GET/PUT /core/attachments/{id}/content. The row is read and written as the caller (row-level security and the
        slot rules of sql/32_media.sql decide); the bytes live in the row or in object storage (server/storage.py)."""
        if not rid.isdigit():
            raise Problem(400, "bad_request", "id must be an integer")
        if req.method == "GET":
            row = cur.execute("select content, mime_type, storage_url, name, storage_key, is_public from core.attachment where id = %s", (int(rid),)).fetchone()
            if not row:
                raise Problem(404, "not_found", "attachment not found or not visible to you")
            content, mime, url, name, key, public = row
            if content is None and key is None:
                if url:
                    raise Problem(409, "stored_externally", "this file lives elsewhere", f"Fetch it from {url}.")
                raise Problem(409, "not_uploaded", "this attachment has no content yet", f"Upload it with PUT /core/attachments/{rid}/content.")
            if content is None:
                if not self.storage:
                    raise Problem(503, "storage_not_configured", "this file is in object storage, which this server is not connected to",
                                  "Set the R2_* variables (see /docs/files).")
                try:
                    content = self.storage.get(key, public)
                except storage_mod.StorageError as e:
                    raise Problem(502, "storage_unavailable", str(e), "Try again in a moment.")
            ctype = mime if mime and MIME_RE.fullmatch(mime) else "application/octet-stream"   # the row's text is not a header
            filename = re.sub(r"[^A-Za-z0-9._-]+", "-", name or "").strip("-") or f"attachment-{rid}"
            return 200, (bytes(content), ctype, [("Content-Disposition", f'attachment; filename="{filename}"'), ("X-Content-Type-Options", "nosniff")])
        if req.method == "PUT":
            data = req.body
            row = cur.execute("select mime_type, is_public, company_id, entity from core.attachment where id = %s", (int(rid),)).fetchone()
            if not row:
                raise Problem(404, "not_found", "attachment not found or you may not change it")
            declared, public, company, entity = row
            # the type the bytes prove wins over the declared one; a file that claims a type it does not have is refused
            proven = storage_mod.sniff(data)
            if data and proven is None and (declared or "").lower() in storage_mod.EXTENSIONS:
                raise Problem(422, "content_mismatch", f"the file is not the {declared} it says it is", "Upload the file itself, not a renamed one.", field="mime_type")
            mime = proven or declared or "application/octet-stream"
            digest = hashlib.sha256(data).hexdigest()
            if self.storage and data:
                key = f"{company or 'shared'}/{(entity or 'files').replace('.', '/')}/{rid}-{secrets.token_hex(8)}{storage_mod.EXTENSIONS.get(mime, '')}"
                # the row first: the slot rules (type, size) refuse it before any byte leaves; the object second, so a
                # bucket that fails rolls the row back; a replaced object is queued for deletion by the database
                cur.execute("select core.attachment_store(%s, %s, %s, %s, %s, %s)",
                            (int(rid), key, self.storage.public_address(key, public), len(data), digest, mime))
                try:
                    self.storage.put(key, data, mime, public)
                except storage_mod.StorageError as e:
                    raise Problem(502, "storage_unavailable", str(e), "Nothing was saved; try again in a moment.")
            else:
                n = cur.execute("update core.attachment set content = %s, storage_key = null, size_bytes = %s, sha256 = %s, mime_type = %s where id = %s",
                                (data, len(data), digest, mime, int(rid))).rowcount
                if not n:
                    raise Problem(404, "not_found", "attachment not found or you may not change it")
            return 204, None
        raise Problem(400, "bad_request", f"{req.method} is not supported here")


# Sent on every response. The client is same-origin only (its own JS modules, CSS, fonts and
# images), so the policy is strict: no outside scripts, no embedding, no MIME sniffing. Inline
# style attributes stay allowed — the client sets widths and chart geometry through them.
_MEDIA = urllib.parse.urlparse(os.environ.get("R2_PUBLIC_URL", "").strip())
MEDIA_ORIGIN = f"{_MEDIA.scheme}://{_MEDIA.netloc}" if _MEDIA.scheme == "https" and _MEDIA.netloc else ""   # public images
SECURITY_HEADERS = [
    ("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
                                f"img-src 'self' data: blob:{' ' + MEDIA_ORIGIN if MEDIA_ORIGIN else ''}; font-src 'self'; connect-src 'self'; "
                                "frame-ancestors 'none'; base-uri 'self'; form-action 'self'; object-src 'none'"),
    ("X-Content-Type-Options", "nosniff"),
    ("X-Frame-Options", "DENY"),
    ("Referrer-Policy", "strict-origin-when-cross-origin"),
    ("Permissions-Policy", "camera=(self), microphone=(), geolocation=()"),   # the camera reads barcodes (the browser still asks)
]

STATUS_TEXT = {200: "OK", 201: "Created", 202: "Accepted", 204: "No Content", 304: "Not Modified", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found",
               409: "Conflict", 413: "Payload Too Large", 422: "Unprocessable Content", 429: "Too Many Requests", 500: "Internal Server Error",
               502: "Bad Gateway", 503: "Service Unavailable"}


def load_demo_keys(path):
    """Development only: the sign-in-as list written by demo.sh. Never enable it on a reachable server."""
    if not path:
        return None
    return json.load(open(path))


_storefront_visitor = threading.local()   # the shop visitor behind the storefront's in-process API call


class InprocessAnswer(io.BytesIO):
    """What the in-process opener returns: the body as a stream, with the status and headers urllib's answers carry."""
    def __init__(self, status, headers, data):
        super().__init__(data)
        self.status, self.headers = status, dict(headers)


def inprocess_opener(app):
    """A urllib-style opener that hands the request straight to the gateway's WSGI callable. The storefront and the MCP
    server, served by the same process, call the API this way: no network round trip, and no worker left waiting on itself."""
    def opener(req, timeout=None):
        url = urllib.parse.urlsplit(req.full_url)
        body = req.data or b""
        env = {"REQUEST_METHOD": req.get_method(), "PATH_INFO": url.path, "QUERY_STRING": url.query, "wsgi.input": io.BytesIO(body),
               "CONTENT_LENGTH": str(len(body)), "REMOTE_ADDR": "127.0.0.1", "SERVER_NAME": "storefront", "SERVER_PORT": "0",
               "wsgi.url_scheme": "http", "sorlean.visitor": getattr(_storefront_visitor, "ip", None)}
        for k, v in req.header_items():
            name = k.upper().replace("-", "_")
            env[name if name in ("CONTENT_TYPE", "CONTENT_LENGTH") else "HTTP_" + name] = v
        out = {}
        def start_response(status, headers, exc_info=None):
            out["status"], out["headers"] = int(status.split()[0]), headers
        data = b"".join(app(env, start_response))
        if out["status"] >= 400:
            raise urllib.error.HTTPError(req.full_url, out["status"], STATUS_TEXT.get(out["status"], ""), dict(out["headers"]), io.BytesIO(data))
        return InprocessAnswer(out["status"], out["headers"], data)
    return opener


def load_addons(gateway):
    """Private add-ons: every addons/<name>/addon.py, which this repository does not contain (server/bootstrap.py
    downloads them at start when SORLEAN_ADDONS is set). Its setup(gateway, api) returns an object with any of:
    route(req, parts) -> (status, body, content type, headers) or None to pass (gateway.api_call runs one as an
    authenticated API request); event(kind, actor, ok, detail);
    head, the script URLs to add to every HTML page. addons/<name>/prepare.sql runs as the owner on every start."""
    out, base = [], os.path.join(ROOT, "addons")
    for name in sorted(os.listdir(base)) if os.path.isdir(base) else []:
        path = os.path.join(base, name, "addon.py")
        if not os.path.isfile(path):
            continue
        spec = importlib.util.spec_from_file_location(f"sorlean_addon_{name}", path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        out.append(mod.setup(gateway, sys.modules[__name__]))
        print(f"[addons] {name} loaded", file=sys.stderr, flush=True)
    return out


def load_heads():
    """({name: folder} of the add-ons that ship a front end, [what each add-on says of itself]). A front end is
    addons/<name>/public/ with an index.html; showcase.json describes the example (its seats are left out here)."""
    heads, entries, base = {}, [], os.path.join(ROOT, "addons")
    for name in sorted(os.listdir(base)) if os.path.isdir(base) else []:
        public = os.path.join(base, name, "public")
        if re.fullmatch(r"[a-z][a-z0-9_]*", name) and os.path.isfile(os.path.join(public, "index.html")):
            heads[name] = public
            about = os.path.join(base, name, "showcase.json")
            entry = json.load(open(about, encoding="utf-8")) if os.path.isfile(about) else {}
            entries.append({**{k: v for k, v in entry.items() if k != "seats"}, "slug": name, "path": f"/heads/{name}/"})
    return heads, entries


def load_storefront(gateway):
    """storefront/server.py, wired to this gateway in-process. Its key (the site company's public user) comes from the
    environment, set by server/bootstrap.py at start-up; the CSRF secret is derived from SORLEAN_SECRET_KEY so every
    worker and every restart accept the same tokens."""
    spec = importlib.util.spec_from_file_location("sorlean_storefront", os.path.join(ROOT, "storefront", "server.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    key = os.environ.get("SORLEAN_SITE_KEY", "")
    if not key:
        sys.exit("SORLEAN_STOREFRONT_HOST is set but SORLEAN_SITE_KEY is not: start through server/bootstrap.py, which issues the storefront's key")
    master = os.environ.get("SORLEAN_SECRET_KEY", "")
    secret = os.environ.get("SORLEAN_SITE_SECRET") or (hmac.new(master.encode(), b"sorlean storefront csrf", "sha256").hexdigest() if master else uuid.uuid4().hex)
    api = mod.Api("http://in-process/api/v1", key, opener=inprocess_opener(gateway))
    return mod.App(api, int(os.environ.get("SORLEAN_SITE_ID", "1")), secret, secure=os.environ.get("SORLEAN_SITE_SECURE", "1") == "1")


class HostSwitch:
    """One service, two heads: requests for the storefront's host name go to the storefront, everything else to the gateway."""
    def __init__(self, gateway, storefront, host):
        self.gateway, self.storefront, self.host = gateway, storefront, host

    def __call__(self, environ, start_response):
        host = (environ.get("HTTP_HOST") or "").rsplit(":", 1)[0].lower()
        if host != self.host:
            return self.gateway(environ, start_response)
        _storefront_visitor.ip = self.gateway.client_ip(Request(environ))   # rate limits count per shop visitor
        try:
            return self.storefront(environ, start_response)
        finally:
            _storefront_visitor.ip = None

    def __getattr__(self, name):
        return getattr(self.gateway, name)


def purge_storage(conn, store, limit=200):
    """Delete the objects of deleted or replaced attachments (core.storage_purge, filled by the database), then their queue
    rows. A bucket that fails stops this round; the rest waits for the next tick."""
    try:
        rows = conn.execute("select storage_key, is_public from core.storage_purge order by queued_at limit %s", (limit,)).fetchall()
    except psycopg.errors.UndefinedTable:
        return
    done = 0
    for key, public in rows:
        try:
            store.delete(key, public)
        except storage_mod.StorageError as e:
            print(f"[storage] purge paused: {e}", file=sys.stderr, flush=True)
            break
        conn.execute("delete from core.storage_purge where storage_key = %s", (key,))
        done += 1
    if done:
        print(f"[storage] deleted {done} unused object(s)", file=sys.stderr, flush=True)


def start_job_ticker(dsn, every):
    """Runs core.run_due_jobs() every `every` seconds on the owner connection (scheduled posting, accruals, purges, workflow
    escalation, expired demo companies), then deletes unused objects from object storage. An advisory lock lets one worker
    tick at a time; the gateway has no timer otherwise."""
    store = storage_mod.from_env()
    def loop():
        time.sleep(min(60, every))
        while True:
            try:
                with psycopg.connect(dsn, autocommit=True, connect_timeout=10) as c:
                    if c.execute("select pg_try_advisory_lock(hashtext('sorlean.run_due_jobs'))").fetchone()[0]:
                        try:
                            n = c.execute("select core.run_due_jobs()").fetchone()[0]
                            if store:
                                purge_storage(c, store)
                            failed = c.execute("select count(*) from core.job where last_status = 'failed' and last_run_at > now() - make_interval(secs => %s)",
                                               (every,)).fetchone()[0]
                            if n:
                                print(f"[jobs] ran {n} due job(s)" + (f", {failed} failed (see core.job.last_error)" if failed else ""), file=sys.stderr, flush=True)
                        finally:
                            c.execute("select pg_advisory_unlock(hashtext('sorlean.run_due_jobs'))")
            except Exception as e:
                print(f"[jobs] tick failed: {type(e).__name__}: {str(e).splitlines()[0][:200] if str(e) else ''}", file=sys.stderr, flush=True)
            time.sleep(every)
    threading.Thread(target=loop, name="sorlean-jobs", daemon=True).start()


def create_app(dsn=None, spec=None, client=None, demo=None, loopback=False):
    """WSGI entry point, e.g. gunicorn 'server.sorlean_api:create_app()'. Reads SORLEAN_* environment variables."""
    demo = demo or os.environ.get("SORLEAN_DEMO_KEYS")
    public = os.environ.get("SORLEAN_PUBLIC_DEMO") == "1"
    if demo and not loopback and not public:
        sys.exit("SORLEAN_DEMO_KEYS hands out API keys to anyone who asks: set SORLEAN_PUBLIC_DEMO=1 to run a public demo on purpose")
    keys = load_demo_keys(demo)
    app = App(dsn or os.environ.get("SORLEAN_DSN", "dbname=sorlean"),
              spec or os.environ.get("SORLEAN_SPEC", os.path.join(ROOT, "openapi", "sorlean.yaml")),
              client or os.environ.get("SORLEAN_CLIENT", os.path.join(ROOT, "client", "public")),
              keys, int(os.environ.get("SORLEAN_POOL_SIZE", 10)),
              showroom=[u["login"] for u in keys] if public and keys else None)
    # the living company: a virtual team working one demo company, reborn every day (server/alive.py)
    if os.environ.get("SORLEAN_ALIVE") == "1":
        owner = os.environ.get("SORLEAN_PROVISION_DSN") or os.environ.get("SORLEAN_JOBS_DSN") or wizard_mod.default_dsn(app.dsn)
        app.alive = alive_mod.Alive(app, owner, wizard_mod.Wizard)
        app.alive.start()
    every = int(os.environ.get("SORLEAN_JOBS_EVERY", "600") or 0)
    if os.environ.get("SORLEAN_JOBS_DSN") and every > 0:
        start_job_ticker(os.environ["SORLEAN_JOBS_DSN"], every)
    # webhooks and e-mail queued by the database (server/worker.py), on the same owner connection as the jobs
    if os.environ.get("SORLEAN_JOBS_DSN") and int(os.environ.get("SORLEAN_WORKER_EVERY", "5") or 0) > 0:
        worker_mod.start(os.environ["SORLEAN_JOBS_DSN"], int(os.environ.get("SORLEAN_WORKER_EVERY", "5")))
    host = (os.environ.get("SORLEAN_STOREFRONT_HOST") or "").strip().lower()
    return HostSwitch(app, load_storefront(app), host) if host else app


class ThreadingWSGIServer(ThreadingMixIn, WSGIServer):
    daemon_threads = True


class QuietHandler(WSGIRequestHandler):
    def log_message(self, *a):
        if os.environ.get("SORLEAN_LOG"):
            super().log_message(*a)


def main():
    ap = argparse.ArgumentParser(description="SORlean reference API gateway (development server; use gunicorn in production)")
    ap.add_argument("--port", type=int, default=int(os.environ.get("PORT", 8080)))
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--dsn", default=os.environ.get("SORLEAN_DSN", "dbname=sorlean"))
    ap.add_argument("--spec", default=os.path.join(ROOT, "openapi", "sorlean.yaml"))
    ap.add_argument("--client", default=os.path.join(ROOT, "client", "public"), help="directory of the browser client served at /app/")
    ap.add_argument("--demo", help="demo key file written by demo.sh: enables GET /demo/users and the setup wizard under /demo/ (local demos only; "
                                   "provisioning uses SORLEAN_PROVISION_DSN, default: the main DSN's host and database as the OS user)")
    a = ap.parse_args()
    if a.demo and a.host not in ("127.0.0.1", "localhost", "::1"):
        sys.exit("--demo hands out API keys; it is only allowed on a loopback address")
    app = create_app(a.dsn, a.spec, a.client, a.demo, loopback=True)
    print(f"SORlean API on http://{a.host}:{a.port}  ({len(app.catalog.resources)} resources, {len(app.catalog.actions)} actions)"
          + (f"  client at http://{a.host}:{a.port}/app/" if app.client_dir else ""), flush=True)
    make_server(a.host, a.port, app, server_class=ThreadingWSGIServer, handler_class=QuietHandler).serve_forever()


if __name__ == "__main__":
    main()
