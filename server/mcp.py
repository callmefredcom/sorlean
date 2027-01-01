"""A Model Context Protocol server for SORlean: a thin head over the HTTP API for agents that speak MCP (Claude Code, Codex,
Cursor ...). Standard library only, JSON-RPC over stdio, or over Streamable HTTP when the gateway serves it at /mcp
(server/sorlean_api.py runs this same server in-process). Every tool call is an ordinary request to the gateway with the
caller's API key, so roles, key scopes, row-level security, the showroom rule and the audit log apply exactly as they do
to curl; nothing here decides anything.

    SORLEAN_API_URL=https://erp.example.com SORLEAN_API_KEY=sor_... python3 server/mcp.py

Discovery and reads (whoami, domains, describe, list, get, search, events_since, docs) change nothing; nor do the
analytics tools: ask (a question in words, answered by the assistant with SQL run under the key's permissions),
question_run (a saved Insights question, with parameters) and board_get (every card of an Insights board, with filters). create, update and
action change data unless dry_run is true, which sends Prefer: dry-run (the gateway rolls the request back) or the action
is read-only. Every write carries an Idempotency-Key. Resources: sorlean://docs/<slug> and sorlean://openapi/<domain>.
SORLEAN_COMPANY_IDS pins the companies (X-Company-Ids). Docs: client/public/docs/agents.md; test: tests/mcp_unit.py.
"""
import json, os, re, sys, urllib.error, urllib.parse, urllib.request, uuid

PROTOCOL = "2025-06-18"
USER_AGENT = "sorlean-mcp/1"   # a named agent: Cloudflare in front of an installation lets it through
DOMAINS = ["core", "comms", "catalog", "crm", "sales", "accounting", "inventory", "purchasing", "mfg", "hr", "project", "pos", "web", "marketing"]


class Gateway:
    """The HTTP side: one method per verb, answers as (status, parsed body); specs and docs cached per process."""

    def __init__(self, base, key, companies=None, opener=None, timeout=60, specs=None):
        self.base, self.key, self.companies = base.rstrip("/"), key, companies
        self.open, self.timeout = opener or urllib.request.urlopen, timeout
        self._specs = {} if specs is None else specs   # the domain specs, shared between gateways of one process when given

    def request(self, method, path, body=None, query=None, headers=None):
        url = self.base + path + ("?" + urllib.parse.urlencode({k: v for k, v in query.items() if v is not None}) if query else "")
        h = {"Authorization": f"Bearer {self.key}", "Accept": "application/json", "User-Agent": USER_AGENT, **(headers or {})}
        if self.companies:
            h["X-Company-Ids"] = self.companies
        data = None
        if body is not None:
            h["Content-Type"] = "application/json"
            data = json.dumps(body).encode()
        req = urllib.request.Request(url, data=data, method=method, headers=h)
        try:
            with self.open(req, timeout=self.timeout) as r:
                status, raw, ctype = r.status, r.read(), r.headers.get("Content-Type", "")
        except urllib.error.HTTPError as e:
            status, raw, ctype = e.code, e.read(), e.headers.get("Content-Type", "")
        text = raw.decode("utf-8", "replace")
        out = json.loads(text) if raw and "json" in ctype else text
        return status, out

    def spec(self, domain):
        if domain not in DOMAINS and domain not in managed(self):
            raise ToolError(f"unknown domain {domain}: one of {', '.join(DOMAINS)}")
        if domain not in DOMAINS:   # an extension's spec is this installation's own: never shared between gateways
            status, out = self.request("GET", f"/openapi/domains/{domain}.json")
            if status != 200 or not isinstance(out, dict):
                raise ToolError(f"the gateway did not serve /openapi/domains/{domain}.json ({status})")
            return out
        if domain not in self._specs:
            status, out = self.request("GET", f"/openapi/domains/{domain}.json")
            if status != 200 or not isinstance(out, dict):
                raise ToolError(f"the gateway did not serve /openapi/domains/{domain}.json ({status})")
            self._specs[domain] = out
        return self._specs[domain]


class ToolError(Exception):
    pass


# ------------------------------------------------------------------ tools
def J(s):
    return {"type": "string", "description": s}


def I(s):
    return {"type": "integer", "description": s}


RESOURCE = J("A resource as domain/plural, e.g. sales/sales_orders (domain.plural is accepted too).")
TOOLS = [
    {"name": "whoami", "description": "Who the key is: user, roles, permissions per domain (level and scope), companies, key scope and hidden fields. Call it first.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "domains", "description": "The business domains this installation uses, with their purpose, table and action counts, where to read each one's spec, the domains switched off, and the installation's own extensions when it has any.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "describe", "description": "One resource (its fields, enums, references, read-only fields, who may read and write) or one action (arguments, the states it applies to, whether it is read-only, the events it emits), from the domain's OpenAPI spec.",
     "inputSchema": {"type": "object", "properties": {"name": J("sales/sales_orders, sales.sales_order, sales/actions/order_confirm or sales.order_confirm; for an extension: custom, custom.note_add or custom/tables/note")}, "required": ["name"]}},
    {"name": "list", "description": "Rows of a resource, paginated. filter is the API's JSON filter ({\"state\": {\"in\": [...]}, \"gross_total\": {\"gte\": 1000}}); q is full-text search.",
     "inputSchema": {"type": "object", "properties": {"resource": RESOURCE, "filter": {"type": "object"}, "fields": J("Comma-separated columns to return"),
                                                      "order": J("e.g. -gross_total,id"), "limit": I("1-500, default 50"), "cursor": J("next_cursor of the previous page"),
                                                      "expand": J("Comma-separated *_id columns to embed"), "q": J("Search text"), "count": {"type": "boolean"}},
                     "required": ["resource"]}},
    {"name": "get", "description": "One row by id.", "inputSchema": {"type": "object", "properties": {"resource": RESOURCE, "id": I("Row id"), "expand": J("Comma-separated *_id columns to embed")}, "required": ["resource", "id"]}},
    {"name": "search", "description": "Find records by name or reference across every searchable entity (parties, products, orders, invoices, tasks, employees ...).",
     "inputSchema": {"type": "object", "properties": {"query": J("Words to search")}, "required": ["query"]}},
    {"name": "events_since", "description": "Business events after an id (sales.sales_order.confirmed, accounting.journal_entry.paid ...), oldest first.",
     "inputSchema": {"type": "object", "properties": {"after_id": I("Last event id seen (0 for all)"), "topic": J("One topic, optional"), "limit": I("Default 100")}}},
    {"name": "docs", "description": "A Help Docs page as Markdown (slug such as api, agents, choosing, limitations, extending), or the index when no slug is given.",
     "inputSchema": {"type": "object", "properties": {"slug": J("Page slug")}}},
    {"name": "ask", "description": "Ask a question about the data in plain words (revenue by month, who owes the most): the assistant writes one read-only SQL query, runs it with this key's permissions, and returns the SQL, the rows, a chart suggestion and a short answer. Save a good one as an Insights question (create core/insight_questions).",
     "inputSchema": {"type": "object", "properties": {"question": J("The question, in words")}, "required": ["question"]}},
    {"name": "question_run", "description": "Run a saved Insights question (core/insight_questions) again, as this key: its rows now, its chart and whether a person verified it. params sets its :name parameters (dates accept today, start_of_month, -30d ...).",
     "inputSchema": {"type": "object", "properties": {"id": I("Question id"), "params": {"type": "object"}}, "required": ["id"]}},
    {"name": "board_get", "description": "Every card of an Insights board (core/insight_boards), each question run as this key, with the board's filters. filters sets filter values by name.",
     "inputSchema": {"type": "object", "properties": {"id": I("Board id"), "filters": {"type": "object"}}, "required": ["id"]}},
    {"name": "create", "description": "Create a row. Enter facts; totals, numbers and statuses are derived by the database. dry_run answers as if created and rolls back.",
     "inputSchema": {"type": "object", "properties": {"resource": RESOURCE, "data": {"type": "object"}, "dry_run": {"type": "boolean"}}, "required": ["resource", "data"]}},
    {"name": "update", "description": "Change some fields of a row (PATCH: extra is merged key by key). States are refused: use an action. dry_run rolls back.",
     "inputSchema": {"type": "object", "properties": {"resource": RESOURCE, "id": I("Row id"), "data": {"type": "object"}, "dry_run": {"type": "boolean"}}, "required": ["resource", "id", "data"]}},
    {"name": "action", "description": "Run a business action (confirm an order, post an invoice, validate a transfer ...) in one transaction. Read-only actions change nothing; dry_run rolls a write back.",
     "inputSchema": {"type": "object", "properties": {"domain": J("e.g. sales, or an extension such as custom"), "name": J("e.g. order_confirm"), "arguments": {"type": "object"}, "dry_run": {"type": "boolean"}}, "required": ["domain", "name"]}},
]


def extensions(gw):
    """The installation's extensions (GET /extensions): the schemas its add-ons keep beside SORlean's own domains, each
    with the actions and tables the caller may use. Empty on a gateway that serves none."""
    status, out = gw.request("GET", "/extensions")
    return {e["name"]: e for e in out.get("data", [])} if status == 200 and isinstance(out, dict) else {}


def managed(gw):
    """The extensions core.apply_extension_conventions secured: domains like SORlean's own, with resources and a spec."""
    return {n for n, e in extensions(gw).items() if e.get("managed")}


def resource_path(gw, name):
    m = re.fullmatch(r"([a-z_0-9]+)[/.]([a-z_0-9]+)", name or "")
    if m and m.group(1) not in DOMAINS:   # an extension's table, by its plural or by the name GET /extensions gives
        ext = extensions(gw).get(m.group(1))
        if ext and ext.get("managed"):
            path = next((t["path"] for t in ext["tables"] if t["name"] == m.group(2) and t.get("path")), f"/{m.group(1)}/{m.group(2)}")
            return path, m.group(1), path.rsplit("/", 1)[1]
        m = None
    if not m:
        raise ToolError(f"resource must be domain/plural, e.g. sales/sales_orders (got {name!r})")
    return f"/{m.group(1)}/{m.group(2)}", m.group(1), m.group(2)


def compact(schema):
    """A field or argument schema in few tokens: type, enum, references, read-only, description."""
    t = schema.get("type")
    out = {"type": ("|".join(t) if isinstance(t, list) else t) or "any"}
    for k, v in (("enum", "enum"), ("x-references", "references"), ("readOnly", "read_only"), ("writeOnly", "write_only"), ("default", "default"), ("format", "format")):
        if k in schema:
            out[v] = schema[k]
    if schema.get("description"):
        out["description"] = schema["description"]
    return out


def describe(gw, name):
    first = re.match(r"[a-z_0-9]+", name or "")
    if first and first.group(0) not in DOMAINS:   # an extension, one of its actions or one of its tables
        ext = extensions(gw).get(first.group(0))
        if ext is None:
            raise ToolError(f"unknown domain or extension {first.group(0)}: see the domains tool")
        rest = re.sub(r"^(?:/actions/|/tables/|[./])", "", (name or "")[first.end():])
        if not rest:
            return {"extension": ext["name"], "actions": ext["actions"], "tables": ext["tables"],
                    "use": "the action tool with domain set to the extension; the list tool with resource <extension>/<table>"
                           + ("; a table with a path is a resource: list with filters, get, create and update work on it" if ext.get("managed") else "")}
        if ext.get("managed"):   # a domain like SORlean's own: its spec describes the action or the table in full
            try:
                return describe_domain(gw, f"{ext['name']}/actions/{rest}" if any(x["name"] == rest for x in ext["actions"]) else f"{ext['name']}/{rest}")
            except ToolError:
                pass
        for kind in ("actions", "tables"):
            for item in ext[kind]:
                if item["name"] == rest:
                    return {kind[:-1]: f"{ext['name']}/{kind}/{rest}", **item}
        raise ToolError(f"the extension {ext['name']} has no action or table {rest}: describe {ext['name']} lists them")
    return describe_domain(gw, name)


def describe_domain(gw, name):
    m = re.fullmatch(r"([a-z_0-9]+)(?:/actions/|\.)([a-z_0-9]+)", name or "")
    if m:
        spec = gw.spec(m.group(1))
        op = (spec["paths"].get(f"/{m.group(1)}/actions/{m.group(2)}") or {}).get("post")
        if op:
            body = ((op.get("requestBody") or {}).get("content") or {}).get("application/json", {}).get("schema", {})
            return {"action": f"{m.group(1)}/actions/{m.group(2)}", "summary": op.get("summary"), "description": op.get("description"),
                    "read_only": op.get("x-read-only", False), "applies_when": op.get("x-when"), "emits": op.get("x-emits"),
                    "arguments": {k: compact(v) for k, v in (body.get("properties") or {}).items()}, "required": body.get("required", [])}
    path, domain, plural = resource_path(gw, name.replace(".", "/") if m else name)
    spec = gw.spec(domain)
    item = spec["paths"].get(path, {}).get("get")
    if item is None:   # a table name (sales.sales_order): the resource whose rows are that component
        want = "".join(p.capitalize() for p in (domain + "_" + plural).split("_"))
        for p, ops in spec["paths"].items():
            ref = (((ops.get("get") or {}).get("responses") or {}).get("200") or {}).get("content", {}).get("application/json", {}).get("schema", {}).get("properties", {}).get("data", {}).get("items", {}).get("$ref", "")
            if ref.endswith("/" + want):
                path, item = p, ops["get"]
                break
    if item is None:
        raise ToolError(f"no resource {name} in the {domain} domain: see the domains tool or /openapi/domains/{domain}.json")
    ref = item["responses"]["200"]["content"]["application/json"]["schema"]["properties"]["data"]["items"]["$ref"]
    comp = spec["components"]["schemas"][ref.rsplit("/", 1)[1]]
    fields = {k: compact(v) for k, v in comp.get("properties", {}).items()}
    actions = sorted(p.rsplit("/", 1)[1] for p, ops in spec["paths"].items() if p.startswith(f"/{domain}/actions/")
                     and any(v.get("x-references") == f"{domain}.{plural[:-1] if plural.endswith('s') else plural}" or v.get("x-references", "").startswith(f"{domain}.{plural[:-1]}")
                             for v in (((ops.get("post") or {}).get("requestBody") or {}).get("content", {}).get("application/json", {}).get("schema", {}).get("properties") or {}).values()))
    return {"resource": path.strip("/"), "description": comp.get("description"), "flags": comp.get("x-flags"), "access": comp.get("x-access"),
            "methods": sorted(mth.upper() for mth in spec["paths"].get(path, {}) if mth in ("get", "post", "patch", "delete")),
            "fields": fields, "writable": [k for k, v in fields.items() if not v.get("read_only")], "actions_taking_its_id": actions}


def extension_counts(gw):
    """What the domains tool adds on an installation with add-ons: each extension with its action and table counts."""
    ext = extensions(gw)
    return {"extensions": {n: {"actions": len(e["actions"]), "tables": len(e["tables"])} for n, e in ext.items()},
            "extensions_note": "This installation's own additions: describe <extension> lists its actions and tables."} if ext else {}


def call_tool(gw, name, a):
    a = a or {}
    if name == "whoami":
        return gw.request("GET", "/me")
    if name == "domains":
        status, caps = gw.request("GET", "/capabilities.json")
        if status == 200 and isinstance(caps, dict):
            status, me = gw.request("GET", "/me")
            off = set(me.get("inactive_domains") or []) if status == 200 and isinstance(me, dict) else set()
            note = {"inactive_domains": sorted(off), "inactive_note": "Switched off on this installation (core.domain): closed to everyone until a platform administrator "
                                                                       "runs core.domain_activate."} if off else {}
            return 200, {"version": caps.get("version"), "domains": {d: v for d, v in caps["schema"]["domains"].items() if d not in off}, **note,
                         "spec": "/openapi/domains/{domain}.json", "actions_index": "/openapi/actions.md", **extension_counts(gw)}
        status, md = gw.request("GET", "/openapi/actions.md")
        if status != 200 or not isinstance(md, str):
            raise ToolError(f"the gateway served neither /capabilities.json nor /openapi/actions.md ({status}): check SORLEAN_API_URL and the key")
        counts = {}
        for line in (md if isinstance(md, str) else "").splitlines():
            if line.startswith("## "):
                cur = line[3:].strip()
                counts[cur] = {"actions": 0}
            elif line.startswith("- `"):
                counts[cur]["actions"] += 1
        return 200, {"domains": counts, "spec": "/openapi/domains/{domain}.json", "actions_index": "/openapi/actions.md", **extension_counts(gw)}
    if name == "describe":
        return 200, describe(gw, a.get("name"))
    if name == "list":
        m = re.fullmatch(r"([a-z_0-9]+)[/.]([a-z_0-9]+)", a.get("resource") or "")
        if m and m.group(1) not in DOMAINS and m.group(1) in extensions(gw) and m.group(1) not in managed(gw):   # an extension's table: pages by offset, newest id first
            return gw.request("GET", f"/extensions/{m.group(1)}/tables/{m.group(2)}", query={"limit": a.get("limit"), "offset": a.get("cursor")})
        path, _, _ = resource_path(gw, a.get("resource"))
        q = {k: a.get(k) for k in ("fields", "order", "limit", "cursor", "expand", "q")}
        if a.get("filter") is not None:
            q["filter"] = json.dumps(a["filter"])
        if a.get("count"):
            q["count"] = "true"
        return gw.request("GET", path, query=q)
    if name == "get":
        path, _, _ = resource_path(gw, a.get("resource"))
        return gw.request("GET", f"{path}/{int(a['id'])}", query={"expand": a.get("expand")} if a.get("expand") else None)
    if name == "search":
        return gw.request("POST", "/core/actions/search", {"query": a.get("query", "")})
    if name == "events_since":
        q = {"filter": json.dumps({"id": {"gt": int(a.get("after_id") or 0)}, **({"topic": a["topic"]} if a.get("topic") else {})}), "order": "id", "limit": int(a.get("limit") or 100)}
        return gw.request("GET", "/core/events", query=q)
    if name == "docs":
        slug = a.get("slug")
        if slug and not re.fullmatch(r"[a-z0-9-]+", slug):
            raise ToolError("slug: lower-case letters, digits and dashes")
        return gw.request("GET", f"/app/docs/{slug}.md" if slug else "/llms.txt", headers={"Accept": "text/markdown, text/plain"})
    if name == "ask":
        return gw.request("POST", "/assistant/query", {"question": a.get("question", ""), "answer": True})
    if name == "question_run":
        return gw.request("POST", f"/insights/questions/{int(a['id'])}/run", {"params": a.get("params") or {}})
    if name == "board_get":
        return gw.request("GET", f"/insights/boards/{int(a['id'])}/data", query={str(k): str(v) for k, v in (a.get("filters") or {}).items()} or None)
    write = {"Idempotency-Key": str(uuid.uuid4()), **({"Prefer": "dry-run"} if a.get("dry_run") else {})}
    if name == "create":
        path, _, _ = resource_path(gw, a.get("resource"))
        return gw.request("POST", path, a.get("data") or {}, headers=write)
    if name == "update":
        path, _, _ = resource_path(gw, a.get("resource"))
        return gw.request("PATCH", f"{path}/{int(a['id'])}", a.get("data") or {}, headers=write)
    if name == "action":
        if not re.fullmatch(r"[a-z_0-9]+", a.get("domain") or "") or not re.fullmatch(r"[a-z_0-9]+", a.get("name") or ""):
            raise ToolError("action needs a domain and a name, e.g. sales and order_confirm")
        if a["domain"] not in DOMAINS:
            if a["domain"] not in extensions(gw):
                raise ToolError(f"unknown domain {a['domain']}: one of {', '.join(DOMAINS)}, or an extension the domains tool lists")
            return gw.request("POST", f"/extensions/{a['domain']}/actions/{a['name']}", a.get("arguments") or {}, headers=write)
        return gw.request("POST", f"/{a['domain']}/actions/{a['name']}", a.get("arguments") or {}, headers=write)
    raise ToolError(f"unknown tool {name}")


# ------------------------------------------------------------------ the protocol
class Server:
    def __init__(self, gw):
        self.gw = gw

    def handle(self, msg):
        """One JSON-RPC message in, one response out (None for a notification)."""
        mid, method, params = msg.get("id"), msg.get("method"), msg.get("params") or {}
        if method is None or (mid is None and method.startswith("notifications/")):
            return None
        try:
            return {"jsonrpc": "2.0", "id": mid, "result": self.dispatch(method, params)}
        except ToolError as e:
            return {"jsonrpc": "2.0", "id": mid, "result": {"content": [{"type": "text", "text": str(e)}], "isError": True}}
        except KeyError as e:
            return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32602, "message": f"missing parameter {e}"}}
        except NotImplementedError:
            return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": f"method not found: {method}"}}

    def dispatch(self, method, params):
        if method == "initialize":
            v = params.get("protocolVersion") or PROTOCOL
            return {"protocolVersion": v if v in ("2024-11-05", "2025-03-26", PROTOCOL) else PROTOCOL,
                    "capabilities": {"tools": {}, "resources": {}},
                    "serverInfo": {"name": "sorlean", "version": "1"},
                    "instructions": ("SORlean is a schema-first, headless ERP: every rule is enforced by its PostgreSQL schema, and this server is one "
                                     "more client of its API under your key. Start with whoami, then domains and describe; read with list, get and "
                                     "search; prefer business actions over editing rows; use dry_run before a write you are unsure of; read the "
                                     "problem's code and hint when refused.")}
        if method == "ping":
            return {}
        if method == "tools/list":
            return {"tools": TOOLS}
        if method == "tools/call":
            status, out = call_tool(self.gw, params["name"], params.get("arguments"))
            text = out if isinstance(out, str) else json.dumps(out, ensure_ascii=False, separators=(",", ":"))
            return {"content": [{"type": "text", "text": text}], **({"isError": True} if status >= 400 else {})}
        if method == "resources/list":
            status, man = self.gw.request("GET", "/app/docs/manifest.json")
            pages = man.get("pages", []) if isinstance(man, dict) else []
            return {"resources": [{"uri": f"sorlean://docs/{p['slug']}", "name": p["title"], "description": p.get("summary", ""), "mimeType": "text/markdown"} for p in pages]
                    + [{"uri": f"sorlean://openapi/{d}", "name": f"OpenAPI: {d}", "description": f"The {d} domain's resources and actions", "mimeType": "application/json"} for d in DOMAINS]}
        if method == "resources/templates/list":
            return {"resourceTemplates": []}
        if method == "resources/read":
            uri = params["uri"]
            m = re.fullmatch(r"sorlean://(docs|openapi)/([a-z0-9-]+)", uri)
            if not m:
                raise ToolError(f"unknown resource {uri}: sorlean://docs/<slug> or sorlean://openapi/<domain>")
            if m.group(1) == "docs":
                status, out = self.gw.request("GET", f"/app/docs/{m.group(2)}.md", headers={"Accept": "text/markdown"})
                if status != 200:
                    raise ToolError(f"no docs page {m.group(2)}")
                return {"contents": [{"uri": uri, "mimeType": "text/markdown", "text": out if isinstance(out, str) else json.dumps(out)}]}
            return {"contents": [{"uri": uri, "mimeType": "application/json", "text": json.dumps(self.gw.spec(m.group(2)), separators=(",", ":"))}]}
        raise NotImplementedError


def http(server, method, headers, body):
    """One exchange of the Streamable HTTP transport (MCP 2025-03-26 and later), without sessions or a server-initiated stream:
    POST carries one JSON-RPC message or a batch and gets the answer as JSON, or 202 with no body when there is nothing to
    answer (notifications); GET and DELETE are 405. Returns (status, body bytes or None, content type, headers)."""
    plain = [("Cache-Control", "no-store")]
    if method != "POST":
        err = {"jsonrpc": "2.0", "id": None, "error": {"code": -32000, "message": "POST a JSON-RPC message to this address; there is no server-initiated stream and no session"}}
        return 405, json.dumps(err).encode(), "application/json", plain + [("Allow", "POST")]
    try:
        msg = json.loads(body.decode("utf-8") if isinstance(body, bytes) else body or "")
    except (ValueError, UnicodeDecodeError):
        return 400, json.dumps({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "parse error"}}).encode(), "application/json", plain
    batch = isinstance(msg, list)
    answers = [r for r in (server.handle(m) for m in (msg if batch else [msg]) if isinstance(m, dict)) if r is not None]
    if not answers:
        return 202, None, None, plain
    out = answers if batch else answers[0]
    return 200, json.dumps(out, ensure_ascii=False).encode(), "application/json", plain


def serve(server, inp=sys.stdin, out=sys.stdout):
    for line in inp:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except ValueError:
            out.write(json.dumps({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "parse error"}}) + "\n")
            out.flush()
            continue
        resp = server.handle(msg)
        if resp is not None:
            out.write(json.dumps(resp, ensure_ascii=False) + "\n")
            out.flush()


if __name__ == "__main__":
    key = os.environ.get("SORLEAN_API_KEY", "")
    if not key:
        sys.exit("SORLEAN_API_KEY is not set: an API key of the agent's own user (core.api_key_create), never a person's")
    serve(Server(Gateway(os.environ.get("SORLEAN_API_URL", "http://127.0.0.1:8080"), key, os.environ.get("SORLEAN_COMPANY_IDS") or None)))
