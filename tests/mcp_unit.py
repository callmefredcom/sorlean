"""The MCP server (server/mcp.py) against a fake gateway: every tool is one HTTP request with the key, writes carry an
Idempotency-Key, dry_run sends Prefer: dry-run, read-only tools never send a write, refusals come back as isError with the
problem, and describe reads one domain's spec. No network. Run: .venv/bin/python tests/mcp_unit.py"""
import io, json, os, sys, urllib.error

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "server"))
import mcp

passed = 0


def ok(cond, msg):
    global passed
    if not cond:
        print(f"FAIL {msg}"); sys.exit(1)
    passed += 1
    print(f"ok  {msg}")


SPEC = {"paths": {
    "/sales/sales_orders": {"get": {"responses": {"200": {"content": {"application/json": {"schema": {"properties": {"data": {"items": {"$ref": "#/components/schemas/SalesSalesOrder"}}}}}}}}},
                            "post": {}},
    "/sales/actions/order_confirm": {"post": {"summary": "Confirm", "description": "Confirm a quotation.", "x-read-only": False, "x-when": {"state": ["draft", "sent"]},
                                              "x-emits": ["sales.sales_order.confirmed"],
                                              "requestBody": {"content": {"application/json": {"schema": {"properties": {"order_id": {"type": "integer", "x-references": "sales.sales_order"}}, "required": ["order_id"]}}}}}}},
    "components": {"schemas": {"SalesSalesOrder": {"description": "A quotation or order.", "x-flags": ["audited"], "x-access": {"domain": "sales", "read": "read", "write": "write"},
                                                   "properties": {"id": {"type": "integer", "readOnly": True}, "state": {"type": "string", "enum": ["draft", "sent"], "readOnly": True, "x-changed-by": "action"},
                                                                  "party_id": {"type": "integer", "x-references": "core.party", "description": "The customer."}}}}}}

calls = []


class Resp:
    def __init__(self, status, body, ctype="application/json"):
        self.status, self._body, self.headers = status, body, {"Content-Type": ctype}

    def read(self):
        return self._body.encode() if isinstance(self._body, str) else json.dumps(self._body).encode()

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


def opener(req, timeout=None):
    calls.append((req.get_method(), req.full_url, {k.lower(): v for k, v in req.header_items()}, req.data))
    path = req.full_url.split("://", 1)[1].split("/", 1)[1].split("?")[0]
    if path == "me":
        return Resp(200, {"user": {"login": "agent.sales"}, "roles": ["sales_user"], "inactive_domains": ["mfg"]})
    if path == "openapi/domains/sales.json":
        return Resp(200, SPEC)
    if path == "capabilities.json":
        return Resp(200, {"version": "0.3.0", "schema": {"domains": {"sales": {"tables": 8, "actions": 20, "read_only_actions": 1}, "mfg": {"tables": 16, "actions": 12, "read_only_actions": 5}}}})
    if path == "sales/sales_orders" and req.get_method() == "GET":
        return Resp(200, {"data": [{"id": 1}], "next_cursor": None})
    if path == "sales/sales_orders" and req.get_method() == "POST":
        return Resp(201, {"id": 99, "state": "draft"})
    if path == "sales/actions/order_confirm":
        body = json.loads(req.data)
        if body.get("order_id") == 7:
            raise urllib.error.HTTPError(req.full_url, 422, "Unprocessable", {"Content-Type": "application/problem+json"},
                                         io.BytesIO(json.dumps({"code": "order_not_quotation", "hint": "Already confirmed."}).encode()))
        return Resp(200, {"result": "S00116"})
    if path in ("assistant/query", "insights/questions/4/run", "insights/boards/2/data"):
        return Resp(200, {"path": path})
    if path == "app/docs/agents.md":
        return Resp(200, "# AI agents on SORlean\n", "text/markdown; charset=utf-8")
    if path == "app/docs/manifest.json":
        return Resp(200, {"pages": [{"slug": "agents", "title": "AI agents on SORlean", "summary": "How agents connect."}]})
    raise urllib.error.HTTPError(req.full_url, 404, "Not found", {"Content-Type": "application/problem+json"}, io.BytesIO(b'{"code":"no_such_route"}'))


def rpc(server, method, params=None, mid=1):
    return server.handle({"jsonrpc": "2.0", "id": mid, "method": method, "params": params or {}})


srv = mcp.Server(mcp.Gateway("http://gw.test", "sor_test", companies="1,3", opener=opener))

r = rpc(srv, "initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "t"}})
ok(r["result"]["protocolVersion"] == "2025-06-18" and "tools" in r["result"]["capabilities"], "initialize answers the protocol version and capabilities")
ok(srv.handle({"jsonrpc": "2.0", "method": "notifications/initialized"}) is None, "a notification gets no answer")
tools = rpc(srv, "tools/list")["result"]["tools"]
ok({t["name"] for t in tools} == {"whoami", "domains", "describe", "list", "get", "search", "events_since", "docs", "ask", "question_run", "board_get",
                                  "create", "update", "action"}, "tools/list names the fourteen tools")
ok(all("inputSchema" in t and t["description"] for t in tools), "every tool has a description and an input schema")

r = rpc(srv, "tools/call", {"name": "whoami"})
out = json.loads(r["result"]["content"][0]["text"])
ok(out["user"]["login"] == "agent.sales" and not r["result"].get("isError"), "whoami is GET /me")
m, url, h, data = calls[-1]
ok(h["authorization"] == "Bearer sor_test" and h["x-company-ids"] == "1,3", "the key and the companies travel as headers")
ok(h["user-agent"] == mcp.USER_AGENT, "every request names its user agent, as Cloudflare in front of a site expects")

r = rpc(srv, "tools/call", {"name": "domains"})
ok(json.loads(r["result"]["content"][0]["text"])["domains"]["sales"]["actions"] == 20, "domains reads /capabilities.json")
doms = json.loads(r["result"]["content"][0]["text"])
ok("mfg" not in doms["domains"] and doms["inactive_domains"] == ["mfg"], "domains leaves out a domain the installation switched off, and names it")



def refusing(req, timeout=None):
    raise urllib.error.HTTPError(req.full_url, 403, "Forbidden", {"Content-Type": "text/html"}, io.BytesIO(b"error code: 1010"))


r = rpc(mcp.Server(mcp.Gateway("http://edge.test", "sor_test", opener=refusing)), "tools/call", {"name": "domains"})
ok(r["result"].get("isError") is True and "neither" in r["result"]["content"][0]["text"], "domains reports a gateway that answers neither file instead of an empty list")

r = rpc(srv, "tools/call", {"name": "describe", "arguments": {"name": "sales.order_confirm"}})
d = json.loads(r["result"]["content"][0]["text"])
ok(d["applies_when"] == {"state": ["draft", "sent"]} and d["required"] == ["order_id"] and d["arguments"]["order_id"]["references"] == "sales.sales_order"
   and d["emits"] == ["sales.sales_order.confirmed"], "describe an action: states, arguments, references, emitted events")
r = rpc(srv, "tools/call", {"name": "describe", "arguments": {"name": "sales/sales_orders"}})
d = json.loads(r["result"]["content"][0]["text"])
ok(d["flags"] == ["audited"] and d["access"]["write"] == "write" and d["writable"] == ["party_id"] and d["fields"]["state"]["enum"] == ["draft", "sent"]
   and d["actions_taking_its_id"] == ["order_confirm"], "describe a resource: flags, access, fields, writable ones, the actions that take its id")
r = rpc(srv, "tools/call", {"name": "describe", "arguments": {"name": "sales.sales_order"}})
ok(json.loads(r["result"]["content"][0]["text"])["resource"] == "sales/sales_orders", "a table name finds its resource")
n = len(calls)
rpc(srv, "tools/call", {"name": "describe", "arguments": {"name": "sales/sales_orders"}})
ok(len(calls) == n, "a domain's spec is fetched once")

r = rpc(srv, "tools/call", {"name": "list", "arguments": {"resource": "sales/sales_orders", "filter": {"state": "draft"}, "limit": 5, "count": True}})
m, url, h, data = calls[-1]
ok(m == "GET" and "filter=%7B%22state%22%3A+%22draft%22%7D" in url and "limit=5" in url and "count=true" in url and data is None, "list is a GET with the JSON filter, the page size and count")
ok(json.loads(r["result"]["content"][0]["text"])["data"][0]["id"] == 1, "and returns the page")

r = rpc(srv, "tools/call", {"name": "create", "arguments": {"resource": "sales.sales_orders", "data": {"party_id": 10}, "dry_run": True}})
m, url, h, data = calls[-1]
ok(m == "POST" and h["prefer"] == "dry-run" and h["idempotency-key"] and json.loads(data) == {"party_id": 10}, "create with dry_run: POST, Prefer: dry-run, an Idempotency-Key")
ok(json.loads(r["result"]["content"][0]["text"])["id"] == 99, "and the answer is the gateway's")

r = rpc(srv, "tools/call", {"name": "action", "arguments": {"domain": "sales", "name": "order_confirm", "arguments": {"order_id": 1}}})
m, url, h, data = calls[-1]
ok(url.endswith("/sales/actions/order_confirm") and "prefer" not in h and h["idempotency-key"] and json.loads(r["result"]["content"][0]["text"])["result"] == "S00116",
   "action: POST /{domain}/actions/{name} with an Idempotency-Key and no Prefer header")
r = rpc(srv, "tools/call", {"name": "action", "arguments": {"domain": "sales", "name": "order_confirm", "arguments": {"order_id": 7}}})
ok(r["result"].get("isError") is True and json.loads(r["result"]["content"][0]["text"])["code"] == "order_not_quotation", "a refusal is isError with the problem's code and hint")
r = rpc(srv, "tools/call", {"name": "ask", "arguments": {"question": "revenue by month"}})
m, url, h, data = calls[-1]
ok(m == "POST" and url.endswith("/assistant/query") and json.loads(data) == {"question": "revenue by month", "answer": True} and "idempotency-key" not in h,
   "ask is POST /assistant/query with the answer, and no write headers")
r = rpc(srv, "tools/call", {"name": "question_run", "arguments": {"id": 4, "params": {"from_on": "-30d"}}})
m, url, h, data = calls[-1]
ok(m == "POST" and url.endswith("/insights/questions/4/run") and json.loads(data) == {"params": {"from_on": "-30d"}}, "question_run posts the parameters to the question")
r = rpc(srv, "tools/call", {"name": "board_get", "arguments": {"id": 2, "filters": {"period_from": "start_of_year"}}})
m, url, h, data = calls[-1]
ok(m == "GET" and "/insights/boards/2/data?period_from=start_of_year" in url and data is None, "board_get reads the board with its filters as the query")
r = rpc(srv, "tools/call", {"name": "action", "arguments": {"domain": "nope", "name": "x"}})
ok(r["result"].get("isError") is True and "domain" in r["result"]["content"][0]["text"], "an unknown domain is refused before any request")
r = rpc(srv, "tools/call", {"name": "list", "arguments": {"resource": "drop table"}})
ok(r["result"].get("isError") is True, "a malformed resource is refused before any request")

n = len(calls)
r = rpc(srv, "tools/call", {"name": "docs", "arguments": {"slug": "agents"}})
ok(r["result"]["content"][0]["text"].startswith("# AI agents") and calls[-1][1].endswith("/app/docs/agents.md"), "docs fetches the page's Markdown")
r = rpc(srv, "resources/list")
ok(any(x["uri"] == "sorlean://docs/agents" for x in r["result"]["resources"]) and any(x["uri"] == "sorlean://openapi/sales" for x in r["result"]["resources"]), "resources list the docs pages and the domain specs")
r = rpc(srv, "resources/read", {"uri": "sorlean://openapi/sales"})
ok(json.loads(r["result"]["contents"][0]["text"])["paths"], "a domain spec is readable as a resource")
r = rpc(srv, "no/such")
ok(r["error"]["code"] == -32601, "an unknown method is a JSON-RPC error")
ok(all(c[0] == "GET" for c in calls if "/actions/" not in c[1] and not (c[0] == "POST" and c[1].endswith("/sales/sales_orders"))
        and not c[1].endswith(("/assistant/query", "/run"))), "every discovery and read tool is a GET (ask and question_run post a question, never a write)")

# the Streamable HTTP exchange (served by the gateway at /mcp)
st, body, ctype, hd = mcp.http(srv, "GET", {}, b"")
ok(st == 405 and ("Allow", "POST") in hd and json.loads(body)["error"]["code"] == -32000, "HTTP: GET is 405 with Allow: POST (no stream, no session)")
st, body, ctype, hd = mcp.http(srv, "POST", {}, b'{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t"}}}')
ok(st == 200 and ctype == "application/json" and json.loads(body)["result"]["serverInfo"]["name"] == "sorlean" and ("Cache-Control", "no-store") in hd, "HTTP: a request is answered as JSON")
st, body, ctype, hd = mcp.http(srv, "POST", {}, b'{"jsonrpc":"2.0","method":"notifications/initialized"}')
ok(st == 202 and body is None, "HTTP: a notification alone is 202 with no body")
st, body, ctype, hd = mcp.http(srv, "POST", {}, b'[{"jsonrpc":"2.0","method":"notifications/initialized"},{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"whoami"}}]')
out = json.loads(body)
ok(st == 200 and isinstance(out, list) and len(out) == 1 and out[0]["id"] == 5 and json.loads(out[0]["result"]["content"][0]["text"])["user"]["login"] == "agent.sales", "HTTP: a batch answers its requests only, as a list")
st, body, ctype, hd = mcp.http(srv, "POST", {}, b"not json")
ok(st == 400 and json.loads(body)["error"]["code"] == -32700, "HTTP: a body that is not JSON is 400 with a parse error")
shared = {}
g1, g2 = mcp.Gateway("http://gw.test", "k1", opener=opener, specs=shared), mcp.Gateway("http://gw.test", "k2", opener=opener, specs=shared)
g1.spec("sales"); n = len(calls); g2.spec("sales")
ok(len(calls) == n and "sales" in shared, "gateways given one specs dict share the domain specs")

# the stdio loop
inp = io.StringIO(json.dumps({"jsonrpc": "2.0", "id": 9, "method": "ping"}) + "\nnot json\n")
out = io.StringIO()
mcp.serve(srv, inp, out)
lines = [json.loads(l) for l in out.getvalue().splitlines()]
ok(lines[0]["id"] == 9 and lines[0]["result"] == {} and lines[1]["error"]["code"] == -32700, "the stdio loop answers one line per message and reports a parse error")
print(f"{passed} MCP checks passed")
