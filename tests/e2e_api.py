

#!/usr/bin/env python3
"""End-to-end test of the reference API gateway, acting as AI agents with API keys.

Loads a fresh database, starts server/sorlean_api.py as the unprivileged erp_gateway role and
drives quote-to-cash over HTTP. Every response is validated against openapi/sorlean.yaml.

    PGHOST=/tmp PGUSER=postgres python3 tests/e2e_api.py [dbname]
"""
import shutil
import hashlib, json, os, re, subprocess, sys, time, urllib.request, urllib.parse, urllib.error
import yaml
from jsonschema import Draft202012Validator
from referencing import Registry, Resource
from referencing.jsonschema import DRAFT202012

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DB = sys.argv[1] if len(sys.argv) > 1 else "sorlean_e2e"
PORT = 8765
BASE = f"http://127.0.0.1:{PORT}"
SPEC = yaml.safe_load(open(os.path.join(ROOT, "openapi", "sorlean.yaml")))
REG = Registry().with_resource("urn:spec", Resource(contents=SPEC, specification=DRAFT202012))
OPS = {}
for path, item in SPEC["paths"].items():
    for m, op in item.items():
        if m in ("get", "post", "patch", "put", "delete"):
            OPS[(m.upper(), path)] = op
passed = 0


def psql(sql_text):
    r = subprocess.run(["psql", "-d", DB, "-AtXq", "-v", "ON_ERROR_STOP=1", "-c", sql_text], capture_output=True, text=True)   # -q: values only, no command tags
    if r.returncode:
        sys.exit(r.stderr)
    return r.stdout.strip()


def ok(cond, msg):
    global passed
    if not cond:
        raise AssertionError(msg)
    passed += 1
    print("ok  " + msg)


def match_op(method, path):
    parts = path.strip("/").split("/")
    for (m, tpl), op in OPS.items():
        tp = tpl.strip("/").split("/")
        if m == method and len(tp) == len(parts) and all(a == b or a.startswith("{") for a, b in zip(tp, parts)):
            return op
    return None


def call(key, method, path, body=None, query=None, headers=None, expect=None):
    url = BASE + path + ("?" + urllib.parse.urlencode(query) if query else "")
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, method=method, headers={"Authorization": f"Bearer {key}", "Content-Type": "application/json", **(headers or {})})
    try:
        with urllib.request.urlopen(req) as resp:
            status, raw, ctype = resp.status, resp.read(), resp.headers.get("Content-Type", "")
    except urllib.error.HTTPError as e:
        status, raw, ctype = e.code, e.read(), e.headers.get("Content-Type", "")
    out = json.loads(raw) if raw and "json" in ctype else None
    # contract check: the operation exists, the status is documented, the body matches its schema
    op = match_op(method, path)
    assert op is not None, f"{method} {path} is not in the OpenAPI spec"
    resp_spec = op["responses"].get(str(status))
    assert resp_spec is not None, f"{method} {path} returned undocumented status {status}: {out}"
    if "$ref" in resp_spec:
        resp_spec = SPEC["components"]["responses"][resp_spec["$ref"].split("/")[-1]]
    for ct, media in (resp_spec.get("content") or {}).items():
        if "json" in ct and out is not None:
            schema = json.loads(json.dumps(media["schema"]).replace('"#/', '"urn:spec#/'))
            errs = list(Draft202012Validator(schema, registry=REG).iter_errors(out))
            assert not errs, f"{method} {path} response does not match the spec: {errs[0].message} at {list(errs[0].path)}"
    if expect is not None:
        assert status == expect, f"{method} {path}: expected {expect}, got {status}: {out}"
    return status, out


def main():
    env = {**os.environ}
    subprocess.run([os.path.join(ROOT, "load.sh"), DB], check=True, env=env, stdout=subprocess.DEVNULL)
    subprocess.run(["psql", "-q", "-d", DB, "-v", "ON_ERROR_STOP=1", "-f", os.path.join(ROOT, "tests", "01_setup.sql")], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    # a warehouse with stock, an agent with sales + warehouse + billing roles, a read-only agent, a portal customer
    keys = json.loads(psql("""
      select set_config('app.user_id','1',false), set_config('app.company_ids','1',false);
      insert into inventory.warehouse (name, code) values ('Main', 'WH');
      select inventory.adjust((select id from catalog.variant where product_id = 1), (select stock_location_id from inventory.warehouse where code = 'WH'), 100);
      insert into core.party (id, name, kind) overriding system value values (701,'Sales Agent','person'),(702,'Audit Agent','person');
      insert into core.party (id, name, kind) overriding system value values (704,'Admin Agent','person');
      insert into core.app_user (id, login, party_id, kind, company_id) overriding system value values (701,'agent.sales',701,'agent',1),(702,'agent.audit',702,'agent',1),(703,'hank',12,'portal',1),(704,'agent.admin',704,'agent',1);
      insert into core.user_role select u.id, r.id from core.app_user u join core.role r on
        (u.id = 701 and r.code in ('employee','sales_manager','inventory_user','billing')) or (u.id = 702 and r.code = 'agent_readonly') or (u.id = 703 and r.code = 'portal') or (u.id = 704 and r.code = 'admin');
      select json_build_object('sales', core.api_key_create(701, 'e2e'), 'audit', core.api_key_create(702, 'e2e'), 'portal', core.api_key_create(703, 'e2e'), 'admin', core.api_key_create(704, 'e2e'));
    """).splitlines()[-1])
    psql("alter role erp_gateway password 'e2e'")
    # an extension, as an installation's add-on adds one (tests/extension_fixture.sql): the gateway finds it when it starts
    subprocess.run(["psql", "-q", "-d", DB, "-v", "ON_ERROR_STOP=1", "-f", os.path.join(ROOT, "tests", "extension_fixture.sql")], check=True, stdout=subprocess.DEVNULL)
    # --demo (with an empty key list) switches the setup wizard on; it provisions on its own connection as the database owner
    demo_keys = os.path.join(ROOT, "tests", ".e2e_keys.json")
    with open(demo_keys, "w") as f:
        f.write("[]")
    env["SORLEAN_PROVISION_DSN"] = f"host={os.environ.get('PGHOST', '/tmp')} dbname={DB} user={os.environ.get('PGUSER', 'postgres')}"
    env["SORLEAN_RATE_SESSION_CREATE"] = "6/60"   # low, so the e2e run reaches the sign-in limit
    env["SORLEAN_PUBLIC_SITE"] = "1"   # this server is sorlean.com: the landing page, the hub and the crawl files are checked below
    srv = subprocess.Popen([sys.executable, os.path.join(ROOT, "server", "sorlean_api.py"), "--port", str(PORT),
                            "--dsn", f"host=127.0.0.1 dbname={DB} user=erp_gateway password=e2e", "--demo", demo_keys],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env)
    try:
        for _ in range(50):
            try:
                urllib.request.urlopen(BASE + "/health"); break
            except Exception:
                time.sleep(0.2)
        else:
            sys.exit("server did not start: " + (srv.stdout.read() if srv.poll() is not None else ""))
        K = keys["sales"]

        st, me = call(K, "GET", "/me", expect=200)
        ok(me["user"]["login"] == "agent.sales" and "sales_manager" in me["roles"], "whoami returns the agent, its roles and permissions")
        st, _ = call("wrong-key", "GET", "/me"); ok(st == 401, "unknown API key is rejected (401)")
        ok(me["key_scope"] is None, "an unscoped key says so")
        st, scoped = call(K, "POST", "/core/actions/api_key_create", {"name": "crm reader", "scope": "crm:read"}, expect=200)
        SK = scoped["result"]
        st, me2 = call(SK, "GET", "/me", expect=200)
        ok(me2["key_scope"] == "crm:read" and [(p["domain"], p["level"]) for p in me2["permissions"]] == [("crm", "read")],
           "a scoped key reports its scope and only the permissions it leaves")
        st, err = call(SK, "GET", "/sales/sales_orders", expect=403)
        ok(err["code"] == "permission_denied", "a domain outside the key's scope answers 403, whatever the user's roles")
        st, err = call(SK, "POST", "/crm/leads", {"name": "from a read-only key"}, expect=403)
        ok(True, "and it cannot write where it may only read (403)")
        st, err = call(SK, "POST", "/core/actions/api_key_create", {"name": "escape"}, expect=422)
        ok(err["code"] == "scope_too_wide", "nor mint itself an unscoped key (422 scope_too_wide)")

        # discover a product and a customer
        st, prods = call(K, "GET", "/catalog/products", query={"q": "widget", "fields": "id,name,sales_price"}, expect=200)
        ok(len(prods["data"]) == 1 and prods["data"][0]["sales_price"] == 100, "search products by text, with field selection")
        st, variants = call(K, "GET", "/catalog/variants", query={"product_id": prods["data"][0]["id"]}, expect=200)
        variant = variants["data"][0]["id"]
        st, avail = call(K, "POST", "/inventory/actions/available", {"variant_id": variant}, expect=200)
        ok(avail["result"][0]["available"] == 100, "read-only action: stock availability")
        st, cust = call(K, "POST", "/core/parties", {"name": "Wayne Enterprises", "is_customer": True, "vat": "BE0477472701",
                                                      "country_id": int(psql("select id from core.country where code='BE'"))}, expect=201)
        st, bad = call(K, "POST", "/core/parties", {"name": "Bad", "vat": "BE0000000001"})
        ok(st == 422 and bad["code"] == "vat_invalid" and "hint" in bad, "business rule violation -> 422 with code and hint (invalid VAT)")

        # quotation: enter facts, the server derives the rest
        hdr = {"Idempotency-Key": "order-1"}
        st, order = call(K, "POST", "/sales/sales_orders", {"party_id": cust["id"]}, headers=hdr, expect=201)
        st, again = call(K, "POST", "/sales/sales_orders", {"party_id": cust["id"]}, headers=hdr, expect=201)
        ok(again["id"] == order["id"], "idempotent retry returns the same order instead of creating a second one")
        st, line = call(K, "POST", "/sales/sales_order_lines", {"order_id": order["id"], "variant_id": variant, "quantity": 5}, expect=201)
        ok(line["unit_price"] == 100 and line["gross_amount"] == 605, "line price and taxes filled in by the server (5 x 100 + 21%)")
        st, order = call(K, "GET", f"/sales/sales_orders/{order['id']}", expect=200)
        ok(order["gross_total"] == 605 and order["state"] == "draft" and order["name"].startswith("S"), "order totals and number computed")
        st, err = call(K, "PATCH", f"/sales/sales_orders/{order['id']}", {"state": "confirmed"})
        ok(st == 422 and err["code"] == "action_only" and "sales.order_confirm" in err["hint"], "writing state directly -> 422 action_only, hint names the action")
        st, err = call(K, "PATCH", f"/sales/sales_orders/{order['id']}", {"gross_total": 1})
        ok(st == 422 and err["code"] == "read_only_field", "computed fields are refused")
        st, err = call(K, "PATCH", f"/sales/sales_orders/{order['id']}", {"nonsense": 1})
        ok(st == 400 and err["code"] == "unknown_field" and err["field"] == "nonsense", "unknown field -> 400 naming the field")
        st, order = call(K, "PATCH", f"/sales/sales_orders/{order['id']}", {"client_ref": "PO-7781", "valid_until": "2027-01-31"}, expect=200)
        ok(order["client_ref"] == "PO-7781", "partial update")

        # a dry run: the answer the write would give, then everything rolled back
        st, dry = call(K, "POST", "/sales/sales_orders", {"party_id": cust["id"], "client_ref": "DRY"}, headers={"Prefer": "dry-run"}, expect=201)
        ok(dry["id"] > order["id"] and psql(f"select count(*) from sales.sales_order where id = {dry['id']}") == "0",
           "Prefer: dry-run on a create answers 201 with the row the database would have made, and keeps nothing")
        st, b, hd = http(BASE, "POST", "/sales/actions/order_confirm", {"order_id": order["id"]}, key=K, headers={"Prefer": "dry-run"})
        ok(st == 200 and json.loads(b)["result"] == order["name"] and hd.get("Preference-Applied") == "dry-run"
           and psql(f"select state from sales.sales_order where id = {order['id']}") == "draft",
           "Prefer: dry-run on an action returns its result with Preference-Applied, and the order is still a quotation")
        st, b, _ = http(BASE, "POST", "/assistant/query", {"question": "x"}, key=K, headers={"Prefer": "dry-run"})
        ok(st == 400 and json.loads(b)["code"] == "dry_run_unsupported", "a route with effects outside the database refuses a dry run (400 dry_run_unsupported)")
        st, b, _ = http(BASE, "POST", "/auth/sessions", {"key": K}, headers={"Prefer": "dry-run"})
        ok(st == 400 and json.loads(b)["code"] == "dry_run_unsupported", "so does a public write route")

        # confirm -> deliver -> invoice -> pay
        st, res = call(K, "POST", "/sales/actions/order_confirm", {"order_id": order["id"]}, headers={"Idempotency-Key": "confirm-1"}, expect=200)
        ok(res["result"] == order["name"], "action: confirm the order")
        st, err = call(K, "POST", "/sales/actions/order_confirm", {"order_id": order["id"]})
        ok(st == 422 and err["code"] == "order_not_quotation", "confirming twice -> 422 order_not_quotation")
        st, res2 = call(K, "POST", "/sales/actions/order_confirm", {"order_id": order["id"]}, headers={"Idempotency-Key": "confirm-1"}, expect=200)
        ok(res2 == res, "...but a retry with the same Idempotency-Key replays the first answer")
        st, tr = call(K, "GET", "/inventory/transfers", query={"group_key": f"sales.sales_order:{order['id']}"}, expect=200)
        ok(len(tr["data"]) == 1 and tr["data"][0]["state"] == "ready", "delivery created and stock reserved")
        call(K, "POST", "/inventory/actions/transfer_validate", {"transfer_id": tr["data"][0]["id"]}, expect=200)
        order_id = order["id"]
        st, order = call(K, "GET", f"/sales/sales_orders/{order_id}", query={"fields": "delivery_status,invoicing_status"}, expect=200)
        ok(order == {"delivery_status": "full", "invoicing_status": "to_invoice"}, "order shows delivered / to invoice")
        st, inv = call(K, "POST", "/sales/actions/order_create_invoice", {"order_id": order_id}, expect=200)
        call(K, "POST", "/accounting/actions/journal_entry_post", {"journal_entry_id": inv["result"]}, expect=200)
        st, invoice = call(K, "GET", f"/accounting/journal_entries/{inv['result']}", expect=200)
        ok(invoice["state"] == "posted" and invoice["gross_total"] == 605 and invoice["name"].startswith("INV/"), "invoice posted with its number")
        st, lines = call(K, "GET", "/accounting/journal_lines", query={"journal_entry_id": inv["result"], "order": "-debit"}, expect=200)
        ok(sum(l["debit"] for l in lines["data"]) == sum(l["credit"] for l in lines["data"]) == 605, "journal lines balance (derived tax and receivable lines)")
        st, pay = call(K, "POST", "/accounting/actions/register_payment", {"journal_entry_ids": [inv["result"]], "journal_id": 3}, expect=200)
        st, invoice = call(K, "GET", f"/accounting/journal_entries/{inv['result']}", query={"fields": "payment_status,balance_due"}, expect=200)
        ok(invoice == {"payment_status": "paid", "balance_due": 0}, "invoice paid")

        # the invoice prints as a PDF (typst binary pinned by tools/get-typst.sh, fetched on first use)
        bin_dir = os.path.join(ROOT, ".bin")
        if not (os.path.isdir(bin_dir) and any(p.startswith("typst-") for p in os.listdir(bin_dir))):
            subprocess.run([os.path.join(ROOT, "tools", "get-typst.sh")], check=True, stdout=subprocess.DEVNULL)
        r = urllib.request.urlopen(urllib.request.Request(BASE + f"/accounting/journal_entries/{inv['result']}/pdf",
                                                          headers={"Authorization": f"Bearer {K}"}))
        pdf = r.read()
        ok(r.headers.get("Content-Type") == "application/pdf" and pdf.startswith(b"%PDF") and len(pdf) > 10240
           and r.headers.get("Content-Disposition", "").endswith('.pdf"'), "invoice downloads as a PDF named after its number")
        st, err = call(keys["portal"], "GET", f"/accounting/journal_entries/{inv['result']}/pdf")
        ok(st == 404 and err["code"] == "not_found", "portal customer of another company gets 404 for that invoice's PDF")

        # filters, pagination, events
        st, page = call(K, "GET", "/accounting/accounts", query={"limit": 5, "order": "code"}, expect=200)
        st, page2 = call(K, "GET", "/accounting/accounts", query={"limit": 5, "order": "code", "cursor": page["next_cursor"]}, expect=200)
        ok(len(page["data"]) == 5 and page2["data"][0]["code"] > page["data"][-1]["code"], "cursor pagination")
        st, f = call(K, "GET", "/sales/sales_orders", query={"filter": json.dumps({"gross_total": {"gte": 600}, "state": {"in": ["confirmed"]}})}, expect=200)
        ok([o["id"] for o in f["data"]] == [int(psql("select max(id) from sales.sales_order"))], "structured JSON filter")
        st, ev = call(K, "GET", "/core/events", query={"filter": json.dumps({"topic": {"like": "sales.%"}})}, expect=200)
        ok(any(e["topic"] == "sales.sales_order.confirmed" for e in ev["data"]), "business events are readable")
        st, msg = call(K, "POST", "/comms/actions/post_message", {"entity": "sales.sales_order", "entity_id": f["data"][0]["id"], "body": "Shipped today.", "kind": "note"}, expect=200)
        st, tb = call(K, "POST", "/accounting/actions/trial_balance", {"company_id": 1, "from": "2026-01-01", "to": "2027-12-31"}, expect=200)
        ok(round(sum(r["debit"] - r["credit"] for r in tb["result"]), 2) == 0, "table-returning action: trial balance")

        # other identities
        A = keys["audit"]
        st, o = call(A, "GET", f"/sales/sales_orders/{f['data'][0]['id']}", expect=200)
        st, err = call(A, "POST", "/sales/actions/order_cancel", {"order_id": o["id"]})
        ok(st == 403 and err["code"] == "permission_denied", "read-only agent can read but not act (403)")
        st, err = call(A, "POST", "/crm/leads", {"name": "x"}); ok(st == 403, "read-only agent cannot create (403)")
        st, users = call(A, "GET", "/core/app_users", query={"limit": 1}, expect=200)
        ok("password_hash" not in users["data"][0], "secret columns never appear")
        P = keys["portal"]
        st, mine = call(P, "GET", "/sales/sales_orders", expect=200)
        ok(mine["data"] == [], "portal customer of another company sees none of these orders")
        st, err = call(P, "GET", f"/sales/sales_orders/{o['id']}"); ok(st == 404, "and gets 404 for an order that is not theirs")
        st, err = call(K, "GET", "/sales/sales_orders", headers={"X-Company-Ids": "999"}); ok(st == 403, "cannot switch to a company you are not a member of")
        st, err = call(K, "GET", "/sales/sales_orders/999999"); ok(st == 404 and err["code"] == "not_found", "missing row -> 404 not_found")
        # an administrator agent opens a French company, installs the French pack and invoices across the border
        ADM = keys["admin"]
        st, co = call(ADM, "POST", "/core/actions/company_open", {"name": "Acme France SAS", "country_code": "FR", "vat": "FR40303265045"}, expect=200)
        fr = co["result"]
        pack = json.load(open(os.path.join(ROOT, "packs", "fr.json")))
        H = {"X-Company-Ids": str(fr)}
        # a customer belongs to the company that created it: the French company has its own
        ok(cust["company_id"] == 1, "a customer created over the API belongs to the company that created it")
        st, err = call(ADM, "GET", f"/core/parties/{cust['id']}", headers=H); ok(st == 404, "and another company does not see it")
        st, frcust = call(ADM, "POST", "/core/parties", {"name": "Wayne Enterprises Belgium", "is_customer": True, "vat": "BE0477472701",
                                                        "country_id": cust["country_id"]}, headers=H, expect=201)
        ok(frcust["company_id"] == fr, "a customer created for the French company is the French company's")
        st, res = call(ADM, "POST", "/accounting/actions/load_pack", {"company_id": fr, "pack": pack}, headers=H, expect=200)
        ok(res["result"]["accounts"] > 300 and res["result"]["taxes"] == len(pack["taxes"]), "French chart of accounts and taxes installed over the API")
        st, err = call(ADM, "POST", "/accounting/actions/load_pack", {"company_id": fr, "pack": pack}, headers=H)
        ok(st == 422 and err["code"] == "pack_loaded", "a company takes one pack (422 pack_loaded)")
        call(ADM, "POST", "/core/actions/set_rates", {"rates": {"USD": 1.1, "GBP": 0.85}, "company_id": fr}, headers=H, expect=200)
        st, fp = call(ADM, "POST", "/accounting/actions/detect_tax_regime", {"company_id": fr, "party_id": frcust["id"]}, headers=H, expect=200)
        st, fpos = call(ADM, "GET", f"/accounting/tax_regimes/{fp['result']}", headers=H, expect=200)
        ok(fpos["name"] == "Intra-Community", "French company -> Belgian business customer: intra-EU B2B detected")
        st, jr = call(ADM, "GET", "/accounting/journals", query={"code": "INV"}, headers=H, expect=200)
        ok(len(jr["data"]) == 1 and jr["data"][0]["company_id"] == fr, "company header scopes what is visible")
        st, eur = call(ADM, "GET", "/core/currencies", query={"code": "EUR"}, expect=200)
        st, inv2 = call(ADM, "POST", "/accounting/journal_entries", {"type": "customer_invoice", "journal_id": jr["data"][0]["id"], "party_id": frcust["id"],
                                                            "currency_id": eur["data"][0]["id"], "invoiced_on": "2027-02-01"}, headers=H, expect=201)
        ok(inv2["company_id"] == fr and inv2["tax_regime_id"] == fp["result"], "invoice created in the French company with the tax regime applied")
        call(ADM, "POST", "/accounting/journal_lines", {"journal_entry_id": inv2["id"], "kind": "product", "name": "Conseil", "quantity": 2, "unit_price": 500}, headers=H, expect=201)
        st, inv2 = call(ADM, "GET", f"/accounting/journal_entries/{inv2['id']}", headers=H, expect=200)
        ok(inv2["net_total"] == 1000 and inv2["tax_total"] == 0, "default French VAT replaced by the 0% intra-EU tax")
        st, addr = call(ADM, "POST", "/core/actions/format_address", {"party_id": cust["id"]}, expect=200)
        ok(addr["result"].startswith("Wayne Enterprises"), "address formatted per country")

        # concurrent retries with one Idempotency-Key create one row; reusing the key for another body is refused
        from concurrent.futures import ThreadPoolExecutor
        with ThreadPoolExecutor(8) as ex:
            got = list(ex.map(lambda _: call(K, "POST", "/crm/leads", {"name": "Race lead"}, headers={"Idempotency-Key": "race-1"}), range(8)))
        ok(all(s == 201 for s, _ in got) and len({b["id"] for _, b in got}) == 1 and psql("select count(*) from crm.lead where name = 'Race lead'") == "1",
           "8 concurrent retries with the same Idempotency-Key create exactly one lead")
        st, err = call(K, "POST", "/crm/leads", {"name": "Other lead"}, headers={"Idempotency-Key": "race-1"})
        ok(st == 422 and err["code"] == "idempotency_key_reused", "same key with a different body -> 422 idempotency_key_reused")

        # keyset pagination: no row skipped or repeated on duplicate sort values, nor when rows arrive between pages
        for i in range(7):
            call(K, "POST", "/core/parties", {"name": "Dup Co", "email": f"dup{i}@dup.example"}, expect=201)
        seen, cur = [], None
        while True:
            st, pg = call(K, "GET", "/core/parties", query={"q": "dup", "order": "name", "limit": 3, "count": "true", **({"cursor": cur} if cur else {})}, expect=200)
            seen += [p["id"] for p in pg["data"]]
            if len(seen) == 3:
                call(K, "POST", "/core/parties", {"name": "Dup Co", "email": "late@dup.example"}, expect=201)
            cur = pg["next_cursor"]
            if not cur:
                break
        ok(len(seen) == len(set(seen)) == 8 and pg["total"] == 8, "pages keyed on the last row: duplicates and late inserts neither skipped nor repeated")
        st, f = call(K, "GET", "/core/parties", query={"filter": json.dumps({"and": [{"name": "Dup Co"}, {"not": {"email": {"ilike": "dup0%"}}}]}), "count": "true"}, expect=200)
        ok(f["total"] == 7, "filters nest with and / not")

        # full-text search, expansion of references
        st, s = call(K, "GET", "/core/parties", query={"q": "wayne ent"}, expect=200)
        ok([p["id"] for p in s["data"]] == [cust["id"]], "q is full-text and prefix-matching")
        st, s = call(K, "POST", "/core/actions/search", {"query": "dup.example"}, expect=200)
        ok(len(s["result"]) == 8 and all(r["entity"] == "core.party" for r in s["result"]), "cross-entity search action")
        st, o = call(K, "GET", f"/sales/sales_orders/{order_id}", query={"expand": "party_id,currency_id", "fields": "id,party_id"}, expect=200)
        ok(o["party"]["name"] == "Wayne Enterprises" and o["currency"]["code"] == "EUR", "expand embeds referenced rows")
        st, err = call(K, "GET", "/sales/sales_orders", query={"expand": "name"}); ok(st == 400 and err["code"] == "bad_expand", "only references expand")

        # soft delete
        st, tmp = call(K, "POST", "/core/parties", {"name": "Short-lived Ltd"}, expect=201)
        st, err = call(K, "DELETE", f"/core/parties/{tmp['id']}", query={"permanent": "true"})
        ok(st == 422 and err["code"] == "not_in_trash", "permanent delete needs the row in the trash first")
        call(K, "DELETE", f"/core/parties/{tmp['id']}", expect=204)
        st, live = call(K, "GET", "/core/parties", query={"name": "Short-lived Ltd"}, expect=200)
        st, trash = call(K, "GET", "/core/parties", query={"name": "Short-lived Ltd", "trash": "only"}, expect=200)
        ok(live["data"] == [] and trash["data"][0]["deleted_at"], "deleted row leaves the list and shows in the trash")
        st, back = call(K, "POST", f"/core/parties/{tmp['id']}/restore", expect=200)
        ok(back["deleted_at"] is None, "restored from the trash")
        call(K, "DELETE", f"/core/parties/{tmp['id']}", expect=204)
        call(K, "DELETE", f"/core/parties/{tmp['id']}", query={"permanent": "true"}, expect=204)
        ok(psql(f"select count(*) from core.party where id = {tmp['id']}") == "0", "then deleted for good")

        # custom fields: declared, typed, merged, promoted
        call(ADM, "POST", "/core/custom_fields", {"entity": "core.party", "key": "tier", "label": "Tier", "data_type": "select", "options": ["bronze", "silver", "gold"]}, expect=201)
        call(ADM, "POST", "/core/custom_fields", {"entity": "core.party", "key": "linkedin", "label": "LinkedIn", "data_type": "text"}, expect=201)
        st, err = call(K, "PATCH", f"/core/parties/{cust['id']}", {"extra": {"tier": "platinum"}})
        ok(st == 422 and err["code"] == "invalid_custom_value" and "gold" in err["hint"] and err["field"] == "extra.tier",
           "custom value outside its options -> 422 naming the field, with the allowed values")
        st, att = call(K, "POST", "/core/attachments", {"name": "terms.txt", "mime_type": "text/plain", "entity": "core.party", "entity_id": cust["id"]}, expect=201)
        st, err = call(K, "GET", f"/core/attachments/{att['id']}/content")
        ok(st == 409 and err["code"] == "not_uploaded", "an attachment can be created first, its content uploaded next")
        terms = b"Terms and conditions, version 3."
        st, _ = put_bytes(K, f"/core/attachments/{att['id']}/content", terms, "text/plain")
        ok(st == 204, "the bytes are uploaded with PUT")
        st, row = call(K, "GET", f"/core/attachments/{att['id']}", expect=200)
        in_bucket = bool(os.environ.get("R2_BUCKET"))
        ok(row["size_bytes"] == len(terms) and row["sha256"] == hashlib.sha256(terms).hexdigest() and bool(row.get("storage_key")) == in_bucket,
           "the row records size and digest" + (", and the object's key in the bucket" if in_bucket else ", and holds the bytes itself"))
        st, body, hdr = get_bytes(K, f"/core/attachments/{att['id']}/content")
        ok(st == 200 and body == terms and hdr.get("Content-Type", "").startswith("text/plain") and 'filename="terms.txt"' in hdr.get("Content-Disposition", ""),
           "and the file comes back as uploaded, with its type and name")
        st, pic = call(K, "POST", "/core/attachments", {"name": "photo.png", "mime_type": "image/png", "entity": "core.party", "entity_id": cust["id"]}, expect=201)
        st, err = put_bytes(K, f"/core/attachments/{pic['id']}/content", b"not a picture", "image/png")
        ok(st == 422 and err["code"] == "content_mismatch" and err["field"] == "mime_type", "bytes that are not the declared type are refused (422 content_mismatch)")
        st, _ = put_bytes(K, f"/core/attachments/{pic['id']}/content", b"\x89PNG\r\n\x1a\n" + b"\x00" * 64, "image/png")
        ok(st == 204, "a real PNG is accepted")
        st, _ = call(P, "GET", f"/core/attachments/{att['id']}"); st2, _, _ = get_bytes(P, f"/core/attachments/{att['id']}/content")
        ok(st == 404 and st2 == 404, "another company's portal user sees neither the row nor the file")
        st, err = call(K, "PATCH", f"/core/parties/{cust['id']}", {"extra": {"twitter": "@wayne"}})
        ok(st == 422 and err["code"] == "unknown_custom_field", "undeclared custom field -> 422")
        call(K, "PATCH", f"/core/parties/{cust['id']}", {"extra": {"tier": "gold"}}, expect=200)
        st, p = call(K, "PATCH", f"/core/parties/{cust['id']}", {"extra": {"linkedin": "https://linkedin.example/wayne"}}, expect=200)
        ok(p["extra"] == {"tier": "gold", "linkedin": "https://linkedin.example/wayne"}, "PATCH merges extra key by key")
        st, p = call(K, "PATCH", f"/core/parties/{cust['id']}", {"extra": {"linkedin": None}}, expect=200)
        ok(p["extra"] == {"tier": "gold"}, "a null removes a custom key")
        st, f = call(K, "GET", "/core/parties", query={"filter": json.dumps({"extra": {"contains": {"tier": "gold"}}})}, expect=200)
        ok([x["id"] for x in f["data"]] == [cust["id"]], "filter on a custom field")
        st, res = call(ADM, "POST", "/core/actions/custom_field_promote", {"entity": "core.party", "key": "tier"}, expect=200)
        r = urllib.request.urlopen(urllib.request.Request(BASE + f"/core/parties/{cust['id']}", headers={"Authorization": f"Bearer {K}"}))
        p = json.loads(r.read())
        ok(res["result"]["rows_migrated"] == 1 and p["tier"] == "gold" and "tier" not in p["extra"], "custom field promoted to a real column, served at once")

        # field permissions: a portal customer never sees product costs
        st, v = call(P, "GET", "/catalog/variants", query={"limit": 1}, expect=200)
        ok(v["data"] and "cost" not in v["data"][0], "hidden field left out of responses")
        st, err = call(P, "GET", "/catalog/variants", query={"order": "-cost"}); ok(st == 400 and err["field"] == "cost", "and cannot be sorted on")
        st, me = call(P, "GET", "/me", expect=200)
        ok("cost" in me["field_restrictions"]["catalog.variant"]["hidden"], "/me lists the caller's field restrictions")
        st, v = call(K, "GET", "/catalog/variants", query={"limit": 1, "fields": "id,cost"}, expect=200)
        ok("cost" in v["data"][0], "a role that is not restricted still sees it")
        st, mine = call(P, "GET", "/sales/sales_orders", query={"limit": 1}, expect=200)
        st, lines = call(P, "GET", "/sales/sales_order_lines", query={"limit": 1}, expect=200)
        ok(all(k not in row for row in mine["data"] + lines["data"] for k in ("owner_id", "created_by", "updated_by", "unit_cost")),
           "portal customer sees no staff references and no cost copies")
        st, err = call(P, "GET", "/crm/leads")
        ok(st == 403 and err["code"] == "permission_denied" and "Domains you can read" in err["hint"], "listing a domain you cannot read -> 403, not an empty list")
        st, cur = call(P, "GET", "/core/currencies", query={"limit": 1}, expect=200)
        ok(len(cur["data"]) == 1, "reference data stays readable by everyone")
        st, err = call(K, "POST", "/core/parties", {"name": "Bad Mail", "email": "not-an-address"})
        ok(st == 422 and err["code"] == "invalid_format" and err["field"] == "email", "malformed e-mail -> 422 invalid_format naming the field")

        # assistant configuration: which models serve which role, by name only (not in the spec: a gateway route)
        raw = urllib.request.urlopen(urllib.request.Request(BASE + "/assistant/config", headers={"Authorization": f"Bearer {K}"})).read().decode()
        cfg = json.loads(raw)
        dotenv = {}
        if os.path.exists(os.path.join(ROOT, ".env")):
            for ln in open(os.path.join(ROOT, ".env")):
                if "=" in ln and not ln.lstrip().startswith("#"):
                    k, v = ln.split("=", 1)
                    dotenv[k.strip()] = v.strip().strip("'\"")
        secrets = [v for k, v in {**dotenv, **os.environ}.items() if k.endswith("_API_KEY") and len(v) >= 8]
        ok(cfg["text"]["provider"] == "groq" and cfg["vision"]["provider"] == "huggingface"
           and cfg["text"]["model"] == (os.environ.get("GROQ_TEXT_MODEL") or dotenv.get("GROQ_TEXT_MODEL") or None)
           and cfg["vision"]["model"] == (os.environ.get("HF_VISION_MODEL") or dotenv.get("HF_VISION_MODEL") or None)
           and set(cfg["configured"]) == {"text", "vision"}
           and not re.search(r"(gsk|hf)_[A-Za-z0-9]{8,}|bearer|api_?key", raw, re.I) and not any(v in raw for v in secrets),
           "/assistant/config names the models and returns no key material")
        try:
            urllib.request.urlopen(BASE + "/assistant/config"); st = 200
        except urllib.error.HTTPError as e:
            st = e.code
        ok(st == 401, "/assistant/config needs an API key")

        # setup wizard (demo-only gateway routes, kept out of the spec): a tiny visitor company next to Acme, step by step,
        # and row-level security between the two
        def demo(method, path, body=None):
            req = urllib.request.Request(BASE + path, data=None if body is None else json.dumps(body).encode(), method=method, headers={"Content-Type": "application/json"})
            try:
                with urllib.request.urlopen(req) as r:
                    return r.status, json.loads(r.read())
            except urllib.error.HTTPError as e:
                return e.code, json.loads(e.read())
        st, job = demo("POST", "/demo/provision", {"blueprint": {"company": {"name": "E2E Visitor", "country": "BE"}, "domains": ["crm"], "scale": "small"},
                                                   "description": "We sell heat pumps in Ghent.", "rationale": "CRM for the leads."})
        assert st == 202, f"provision: {st} {job}"
        for _ in range(240):
            st, prog = demo("GET", f"/demo/provision/{job['job_id']}")
            if prog["status"] != "running":
                break
            time.sleep(0.5)
        ok(prog["status"] == "done" and len(prog["steps"]) >= 4 and all(s["done"] and isinstance(s["ms"], int) and isinstance(s["count"], int) for s in prog["steps"])
           and {"contacts", "crm"} <= set(prog["result"]["domains"]) and prog["result"]["company_id"] != 1,
           "the setup wizard provisions a visitor company in its own transactions, with real per-step counts and timings")
        visitor = prog["result"]
        VK = next(u["key"] for u in visitor["users"] if "sales_user" in u["roles"])
        st, vo = call(VK, "GET", "/sales/sales_orders", query={"count": "true", "limit": 1}, expect=200)
        st, al = call(K, "GET", "/crm/leads", query={"count": "true", "limit": 500}, expect=200)
        st, vme = call(VK, "GET", "/me", expect=200)
        st, vco = call(VK, "GET", f"/core/companies/{visitor['company_id']}", query={"fields": "settings"}, expect=200)
        ok(vco["settings"]["demo"].get("description") == "We sell heat pumps in Ghent." and vco["settings"]["demo"].get("rationale") == "CRM for the leads.",
           "the visitor's description and the reason for the modules are kept on the company, for its Build it yourself prompt")
        ok(vo["total"] == 0 and all(l["company_id"] != visitor["company_id"] for l in al["data"]) and vme["company_ids"] == [visitor["company_id"]],
           "a visitor's salesperson sees 0 of Acme's orders and Acme's agent none of the visitor's leads (row-level security across companies)")
        # workflows: an administrator defines one over the API, a salesperson starts it on an order, works the task from
        # the work list, and the database runs the automated step (trusted) before closing the run
        def raw_call(key, method, path, body=None):
            req = urllib.request.Request(BASE + path, data=None if body is None else json.dumps(body).encode(), method=method,
                                         headers={"Authorization": f"Bearer {key}", "Content-Type": "application/json"})
            try:
                with urllib.request.urlopen(req) as r:
                    return r.status, json.loads(r.read())
            except urllib.error.HTTPError as e:
                return e.code, json.loads(e.read())
        st, roles = call(ADM, "GET", "/core/roles", query={"code": "sales_manager"}, expect=200)
        st, wf = call(ADM, "POST", "/core/workflows", {"entity": "sales.sales_order", "name": "E2E order review", "description": "A manual review, then a note"}, expect=201)
        ok(wf["manual_start"] is True and wf["version"] == 1 and wf["family_id"] == wf["id"] and wf["trigger_topic"] is None,
           "workflow definition created over the API (version 1 of its own family, manual start)")
        st, err = call(ADM, "POST", "/core/workflows", {"entity": "sales.sales_order", "name": "Bad topic", "trigger_topic": "sales.sales_order.confirm"})
        ok(st == 422 and err["code"] == "unknown_topic" and "sales.sales_order.confirmed" in err["hint"], "an unknown trigger topic -> 422 unknown_topic with the closest topics in the hint")
        st, s1 = call(ADM, "POST", "/core/workflow_steps", {"workflow_id": wf["id"], "sequence": 10, "label": "Review the order", "mode": "manual", "assignee_kind": "role",
                                                             "assignee_role_id": roles["data"][0]["id"], "due_days": 2, "instructions": "Check the margin."}, expect=201)
        st, s2 = call(ADM, "POST", "/core/workflow_steps", {"workflow_id": wf["id"], "sequence": 20, "label": "Note on the order", "mode": "automated", "action": "comms.post_message",
                                                             "action_args": {"p_entity": "sales.sales_order", "p_body": "Reviewed by the workflow.", "p_kind": "note"}}, expect=201)
        st, err = call(ADM, "POST", "/core/workflow_steps", {"workflow_id": wf["id"], "sequence": 30, "label": "Bad", "mode": "automated", "action": "sales.nonsense"})
        ok(st == 422 and err["code"] == "unknown_action" and err["field"] == "action", "a step naming a function that is not an action -> 422 unknown_action")
        st, err = call(A, "POST", "/core/workflow_steps", {"workflow_id": wf["id"], "sequence": 30, "label": "Mine", "mode": "manual", "assignee_kind": "initiator"})
        ok(st in (403, 404), "a read-only agent is no designer: cannot add steps (a sales manager is: admin level in sales)")
        st, run = call(K, "POST", "/core/actions/workflow_start", {"workflow_id": wf["id"], "entity_id": order_id}, expect=200)
        run_id = run["result"]
        st, err = call(K, "POST", "/core/actions/workflow_start", {"workflow_id": wf["id"], "entity_id": order_id})
        ok(st == 422 and err["code"] == "workflow_already_running", "starting it twice on the same record -> 422 workflow_already_running")
        st, tasks = call(K, "GET", "/core/workflow_tasks", query={"filter": json.dumps({"owner_id": 701, "state": "planned"})}, expect=200)
        task = next((t for t in tasks["data"] if t["run_id"] == run_id), None)
        ok(task is not None and task["step_label"] == "Review the order" and task["mode"] == "manual" and task["step_count"] == 2 and task["steps_done"] == 0
           and task["due_on"] > time.strftime("%Y-%m-%d") and task["run_status"] == "running" and task["instructions"] == "Check the margin.",
           "the salesperson's work list shows the task with its step context (step 1 of 2, due in working days)")
        st, err = call(K, "POST", "/comms/actions/activity_done", {"activity_id": task["activity_id"]})
        ok(st == 422 and err["code"] == "workflow_task", "a workflow task cannot be closed as a plain activity (422 workflow_task)")
        st, res = call(K, "POST", "/core/actions/workflow_step_complete", {"step_run_id": task["id"]}, headers={"Idempotency-Key": "wf-step-1"}, expect=200)
        ok(res["result"] == run_id, "the assignee completes the manual step")
        st, run = call(K, "GET", f"/core/workflow_runs/{run_id}", query={"expand": "workflow_id"}, expect=200)
        st, msgs = call(K, "GET", "/comms/messages", query={"entity": "sales.sales_order", "entity_id": order_id, "filter": json.dumps({"body": {"like": "Reviewed by the workflow%"}})}, expect=200)
        ok(run["status"] == "done" and run["outcome"] == "done" and run["finished_at"] and run["workflow"]["name"] == "E2E order review" and len(msgs["data"]) == 1,
           "the automated step posted its note and the run is done")
        st, srs = call(K, "GET", "/core/workflow_step_runs", query={"run_id": run_id, "order": "sequence"}, expect=200)
        ok([x["status"] for x in srs["data"]] == ["done", "done"] and srs["data"][0]["done_by"] == 701 and srs["data"][1]["result"]["actor"] == "workflow",
           "step runs record who did what (the person, then the workflow)")
        st, err = raw_call(ADM, "PATCH", f"/core/workflow_runs/{run_id}", {"status": "cancelled"})
        ok(st == 403 and err["code"] == "read_only_resource", "runs are read-only resources: PATCH -> 403 read_only_resource (no such operation in the spec)")
        st, err = raw_call(K, "POST", "/assistant/workflow_draft", {})
        ok(st == 400 and err["code"] == "bad_request" and err["field"] == "text", "/assistant/workflow_draft without text -> 400 naming the field")
        st, err = raw_call(K, "POST", "/assistant/workflow_draft", {"text": "x", "entity": "sales.nonsense"})
        ok(st == 400 and err["field"] == "entity", "...and an unknown entity hint -> 400 naming the field")

        # Insights: a saved question runs again as its viewer with bound, typed parameters; a board runs every card and
        # survives a bad one; a public share serves a stored snapshot, an embed runs live as its read-only agent
        st, q = call(K, "POST", "/core/insight_questions", {"title": "Orders since", "sql_text": "select count(*) as n from sales.sales_order where created_at >= :from_on",
                                                            "params": [{"name": "from_on", "kind": "date", "default": "-30d"}], "chart": {"type": "value", "y": "n"}}, expect=201)
        st, r = raw_call(K, "POST", f"/insights/questions/{q['id']}/run", {"params": {"from_on": "start_of_year"}})
        ok(st == 200 and r["columns"] == ["n"] and r["rows"][0]["n"] >= 1 and r["params"]["from_on"].endswith("-01-01"),
           "insights: a saved question runs again, its date parameter resolved (start_of_year) and bound")
        st, r = raw_call(K, "POST", f"/insights/questions/{q['id']}/run", {"params": {"from_on": "2026-01-01'; drop table core.party; --"}})
        ok(st == 200 and r["error"]["code"] == "param_invalid", "insights: a parameter value is checked by its kind, never pasted into the SQL")
        st, bad = call(K, "POST", "/core/insight_questions", {"title": "Sneaky", "sql_text": "select set_config('app.user_id', '1', true) as x"}, expect=201)
        st, r = raw_call(K, "POST", f"/insights/questions/{bad['id']}/run", {})
        ok(st == 200 and r["error"]["code"] == "query_rejected", "insights: stored SQL goes through the assistant's guard every time it runs (set_config refused)")
        st, board = call(K, "POST", "/core/insight_boards", {"title": "E2E review"}, expect=201)
        call(K, "POST", "/core/insight_board_filters", {"board_id": board["id"], "name": "since", "kind": "date", "default_value": "-1y"}, expect=201)
        call(K, "POST", "/core/insight_board_cards", {"board_id": board["id"], "question_id": q["id"], "position": 1, "param_map": {"from_on": "filter:since"}}, expect=201)
        st, bad_card = call(K, "POST", "/core/insight_board_cards", {"board_id": board["id"], "question_id": bad["id"], "position": 2}, expect=201)
        st, d = raw_call(K, "GET", f"/insights/boards/{board['id']}/data?since=start_of_month")
        ok(st == 200 and len(d["cards"]) == 2 and d["filters"][0]["value"].endswith("-01") and "rows" in d["cards"][0] and d["cards"][1]["error"]["code"] == "query_rejected",
           "insights: a board runs every card with its filter, and one refused card does not sink the others")
        st, _ = raw_call(keys["portal"], "GET", f"/insights/boards/{board['id']}/data")
        ok(st == 403, "insights: a portal customer has no Insights at all (403), whatever the board")
        call(K, "DELETE", f"/core/insight_board_cards/{bad_card['id']}", expect=204)
        st, err = call(K, "POST", "/core/actions/insight_board_share", {"board_id": board["id"], "kind": "public"}, expect=422)
        ok(err["code"] == "question_not_verified_for_share", "insights: an unverified board is not shared outside SORlean")
        call(K, "POST", "/core/actions/insight_question_verify", {"question_id": q["id"]}, expect=200)
        st, share = call(K, "POST", "/core/actions/insight_board_share", {"board_id": board["id"], "kind": "public"}, expect=200)
        tok = share["result"]["token"]
        st, b, _ = http(BASE, "GET", share["result"]["path"])
        ok(st == 200 and "No snapshot stored yet" in b, "insights: a public link before its snapshot says so")
        st, snap = raw_call(K, "POST", f"/insights/shares/{share['result']['id']}/snapshot", {})
        ok(st == 200 and snap["cards"] == 1, "insights: the owner stores the snapshot they see")
        st, b, hd = http(BASE, "GET", f"/s/{tok}")
        ok(st == 200 and "E2E review" in b and "Orders since" in b and "<script" not in b and "frame-ancestors 'none'" in hd.get("Content-Security-Policy", "")
           and hd.get("X-Robots-Tag") == "noindex", "insights: /s/{token} serves the snapshot without sign-in: no script, not framed, not indexed")
        call(K, "POST", "/core/actions/insight_share_revoke", {"share_id": share["result"]["id"]}, expect=200)
        st, b, _ = http(BASE, "GET", f"/s/{tok}")
        ok(st == 404, "insights: a revoked link is gone")
        call(K, "PATCH", f"/core/insight_questions/{q['id']}", {"is_shared": True}, expect=200)
        call(K, "PATCH", f"/core/insight_boards/{board['id']}", {"is_shared": True}, expect=200)   # an administrator embeds a shared board
        st, emb = call(ADM, "POST", "/core/actions/insight_board_share", {"board_id": board["id"], "kind": "embed", "principal_id": 702,
                                                                            "allowed_origins": ["https://portal.example.com"], "locked_params": {"since": "2000-01-01"}}, expect=200)
        st, b, hd = http(BASE, "GET", emb["result"]["path"] + "?since=today")
        ok(st == 200 and "Orders since" in b and 'name="since"' not in b and "frame-ancestors https://portal.example.com" in hd.get("Content-Security-Policy", "")
           and hd.get("X-Frame-Options") is None, "insights: /embed/{token} runs live as its read-only agent, the locked filter not offered, framed by its origin only")
        st, b, _ = http(BASE, "GET", "/embed/sis_" + "0" * 48)
        ok(st == 404, "insights: an unknown embed token opens nothing")

        # browser sessions and rate limits (server/kv.py: Redis when REDIS_URL is set, else the gateway process)
        health = json.loads(urllib.request.urlopen(BASE + "/health").read())
        ok(health["kv"]["ok"] and health["kv"]["backend"] == ("redis" if env.get("REDIS_URL") else "memory"), f"/health reports the shared-state backend ({health['kv']['backend']})")
        st, sess = call(None, "POST", "/auth/sessions", {"key": K}, expect=201)
        T = sess["token"]
        ok(T.startswith("sorsess_") and K not in json.dumps(sess) and sess["user"]["id"] == 701, "POST /auth/sessions exchanges a key for a session token (the key is not echoed)")
        st, sme = call(T, "GET", "/me", expect=200)
        ok(sme["user"]["id"] == 701, "the session token works as a Bearer credential")
        st, lst = call(T, "GET", "/auth/sessions", expect=200)
        ok(any(x["current"] for x in lst) and all("key" not in x and "hash" not in x for x in lst), "GET /auth/sessions lists the current session, without key material")
        st, err = call(None, "POST", "/auth/sessions", {"key": "not-a-key"})
        ok(st == 401 and err["code"] == "unauthorized", "a wrong key gets no session (401)")
        r = urllib.request.urlopen(urllib.request.Request(BASE + "/me", headers={"Authorization": f"Bearer {K}"}))
        ok(r.headers.get("RateLimit-Limit") and int(r.headers.get("RateLimit-Remaining")) >= 0, "authenticated responses carry RateLimit-* headers")
        ok(r.headers.get("Cache-Control") == "no-store", "and are never cached")
        r = urllib.request.urlopen(urllib.request.Request(BASE + "/app/js/app.js", headers={"Accept-Encoding": "gzip"}))
        etag, enc = r.headers.get("ETag"), r.headers.get("Content-Encoding")
        ok(etag and enc == "gzip" and r.read()[:2] == b"\x1f\x8b", "static files come gzipped with an ETag")
        try:
            urllib.request.urlopen(urllib.request.Request(BASE + "/app/js/app.js", headers={"If-None-Match": etag})); st = 200
        except urllib.error.HTTPError as e:
            st = e.code
        ok(st == 304, "and are not sent again when the browser already has that version")
        deep = {"state": {"eq": "draft"}}
        for _ in range(700):
            deep = {"not": deep}
        st, err = call(K, "GET", "/sales/sales_orders", query={"filter": json.dumps(deep)})
        ok(st == 400, "a filter nested hundreds deep is refused, not a crash")
        call(T, "DELETE", "/auth/sessions/current", expect=204)
        st, err = call(T, "GET", "/me")
        ok(st == 401, "after sign-out the token is refused (401)")
        # magic-link sign-in (sql/28_signin.sql + server/mailer.py in console mode)
        st, r = call(None, "POST", "/auth/signin", {"email": "ghost@nowhere.example"}, expect=200)
        ok(r == {"sent": True}, "an unknown address gets the same {sent: true} as a known one (no enumeration)")
        psql("update core.party set email = 'hank.signin@e2e.example' where id = (select party_id from core.app_user where login = 'hank')")
        st, r = call(None, "POST", "/auth/signin", {"email": "hank.signin@e2e.example"}, expect=200)
        ok(r == {"sent": True}, "a known address gets a link (delivered to the server log in console mode)")
        st, err = call(None, "POST", "/auth/sessions", {"key": "x", "token": "y"})
        ok(st == 400, "sending both key and token is refused")
        magic = psql("update core.signin_token set created_at = created_at - interval '2 minutes';"
                     "select core.signin_start('hank.signin@e2e.example') ->> 'token'")
        st, sess2 = call(None, "POST", "/auth/sessions", {"token": magic}, expect=201)
        ok(sess2["token"].startswith("sorsess_") and sess2["user"]["login"] == "hank", "a magic-link token becomes a session")
        st, me2 = call(sess2["token"], "GET", "/me", expect=200)
        ok(me2["user"]["login"] == "hank", "the magic-link session works against the API")
        st, err = call(None, "POST", "/auth/sessions", {"token": magic})
        ok(st == 401, "a magic-link token works exactly once")

        # sign-ins past the limit (the exhaustion below also counts the session_create window)
        statuses, retry = [], None
        for _ in range(8):   # SORLEAN_RATE_SESSION_CREATE=6/60 in this run
            try:
                urllib.request.urlopen(urllib.request.Request(BASE + "/auth/sessions", data=json.dumps({"key": K}).encode(), method="POST",
                                                              headers={"Content-Type": "application/json"})); statuses.append(201)
            except urllib.error.HTTPError as e:
                statuses.append(e.code); retry = retry or e.headers.get("Retry-After"); body = json.loads(e.read())
        ok(statuses[-1] == 429 and body["code"] == "rate_limited" and retry and int(retry) > 0, "sign-ins past the limit get 429 rate_limited with Retry-After")

        # The plant floor: a plant, a line, a station on it, a stop with a reason, the live floor view, OEE (sql/30_plant_floor.sql)
        st, plant = call(ADM, "POST", "/mfg/plants", {"name": "E2E plant", "code": "E2E", "timezone": "Europe/Brussels"}, expect=201)
        st, line = call(ADM, "POST", "/mfg/production_lines", {"plant_id": plant["id"], "name": "Line 1", "code": "L1"}, expect=201)
        st, wc = call(ADM, "POST", "/mfg/work_centers", {"name": "E2E press", "cost_per_hour": 50, "line_id": line["id"], "sequence": 10}, expect=201)
        ok(wc["plant_id"] == plant["id"], "a station on a line is placed in the line's plant by the database")
        st, _ = call(ADM, "POST", "/mfg/downtime_reasons", {"code": "BRK", "name": "Breakdown", "category": "breakdown"}, expect=201)
        st, err = call(ADM, "POST", "/mfg/actions/downtime_start", {"work_center_id": wc["id"], "reason_code": "NOPE"})
        ok(st == 422 and err["code"] == "unknown_reason" and err.get("field") == "reason_code", "a stop needs one of the company's reasons, named on its field")
        st, d = call(ADM, "POST", "/mfg/actions/downtime_start", {"work_center_id": wc["id"], "reason_code": "BRK", "note": "e2e"}, expect=200)
        st, fs = call(ADM, "GET", "/mfg/floor_status", query={"filter": json.dumps({"work_center_id": {"eq": wc["id"]}})}, expect=200)
        ok(fs["data"][0]["state"] == "down" and fs["data"][0]["downtime_reason"] == "BRK", "the floor view shows the station down with its reason")
        st, n = call(ADM, "POST", "/mfg/actions/downtime_end", {"work_center_id": wc["id"]}, expect=200)
        ok(n["result"] == 1, "ending the stop closes one downtime")
        st, o = call(ADM, "POST", "/mfg/actions/oee", {"work_center_id": wc["id"], "from": "2026-01-01T00:00:00Z", "to": "2027-01-01T00:00:00Z"}, expect=200)
        ok("availability" in o["result"] and "oee" in o["result"], "OEE is read for any period")

        # Users & access: invite, refuse a second invitation, roles, deactivation (POST /auth/invitations, core.user_set_*)
        st, inv = call(ADM, "POST", "/auth/invitations", {"name": "Ines Invite", "email": "ines.invite@e2e.example", "roles": ["employee", "sales_user"]}, expect=201)
        ok(inv["user"]["login"] == "ines.invite" and inv["user"]["roles"] == ["employee", "sales_user"], "an administrator invites someone with their roles in one call")
        ok(inv["link_sent"] is True and "token" not in json.dumps(inv), "the first sign-in link is mailed (console here), never returned")
        ok(psql("select count(*) from core.signin_token t join core.app_user u on u.id = t.user_id where u.login = 'ines.invite'") == "1",
           "and exists as a single-use token for the invitee")
        st, err = call(ADM, "POST", "/auth/invitations", {"name": "Ines Again", "email": "INES.invite@e2e.example"})
        ok(st == 422 and err["code"] == "already_a_user" and err.get("field") == "email", "a second invitation to the same address is refused on its field")
        st, err = call(K, "POST", "/auth/invitations", {"name": "Not Allowed", "email": "nope@e2e.example"})
        ok(st == 403, "only administrators invite")
        uid = inv["user"]["user_id"]
        st, r = call(ADM, "POST", "/core/actions/user_set_roles", {"user_id": uid, "role_codes": ["employee"]}, expect=200)
        ok(r["result"] == ["employee"], "an administrator replaces someone's roles")
        st, r = call(ADM, "POST", "/core/actions/user_set_active", {"user_id": uid, "active": False}, expect=200)
        ok(psql(f"select active::text from core.app_user where id = {uid}") == "false" and psql(f"select count(*) from core.signin_token where user_id = {uid}") == "0",
           "deactivating someone also cancels their pending sign-in link")
        # an agent's principal: who answers for what it does (core.user_set_principal, core.audit_log.principal_id)
        st, pr = call(ADM, "POST", "/auth/invitations", {"name": "Paula Principal", "email": "paula.principal@e2e.example", "roles": ["employee"]}, expect=201)
        pid = pr["user"]["user_id"]
        st, err = call(ADM, "POST", "/core/actions/user_set_principal", {"user_id": pid, "principal_id": pid})
        ok(st == 422 and err["code"] == "not_an_agent", "only an agent answers to a principal")
        st, err = call(K, "POST", "/core/actions/user_set_principal", {"user_id": 701, "principal_id": pid})
        ok(st == 403, "only administrators set it")
        st, r = call(ADM, "POST", "/core/actions/user_set_principal", {"user_id": 701, "principal_id": pid}, expect=200)
        st, lead = call(K, "POST", "/crm/leads", {"name": "drafted by an agent"}, expect=201)
        ok(psql(f"select a.user_id || ',' || a.principal_id || ',' || (a.credential_id = c.id) from core.audit_log a join core.credential c on c.user_id = 701 and c.name = 'e2e' "
                f"where a.entity = 'crm.lead' and a.entity_id = {lead['id']} and a.operation = 'insert'") == f"701,{pid},true",
           "the agent's change records the agent, its principal and the key it used")

        # extensions: an add-on's schema beside SORlean's own, served as the caller
        st, ext = call(K, "GET", "/extensions", expect=200)
        custom = next(e for e in ext["data"] if e["name"] == "custom")
        ok({a["name"] for a in custom["actions"]} == {"note_add", "note_count"} and [t["name"] for t in custom["tables"]] == ["note"] and custom["managed"] is False,
           "GET /extensions lists the extension's actions and the table under row-level security, and neither the function without @action nor the table without it")
        add = next(a for a in custom["actions"] if a["name"] == "note_add")
        ok(add["arguments"] == [{"name": "body", "type": "text", "required": True}, {"name": "pinned", "type": "boolean", "required": False}]
           and add["read_only"] is False and next(a for a in custom["actions"] if a["name"] == "note_count")["read_only"] is True,
           "with each action's arguments, which are required, and whether it only reads")
        st, r = call(K, "POST", "/extensions/custom/actions/note_add", {"body": "dry"}, headers={"Prefer": "dry-run"}, expect=200)
        st, n0 = call(K, "POST", "/extensions/custom/actions/note_count", {}, expect=200)
        ok(n0["result"] == 0, "Prefer: dry-run on an extension's action answers and keeps nothing")
        st, r = call(K, "POST", "/extensions/custom/actions/note_add", {"body": "first note"}, expect=200)
        st, rows = call(K, "GET", "/extensions/custom/tables/note", expect=200)
        ok(len(rows["data"]) == 1 and rows["data"][0]["id"] == r["result"] and rows["data"][0]["body"] == "first note" and rows["next_offset"] is None,
           "an extension's action runs as the caller and its rows are read back from the table")
        st, err = call(K, "POST", "/extensions/custom/actions/note_add", {"body": " "})
        ok(st == 422 and err["code"] == "note_empty" and err.get("field") == "body", "its refusal is a problem with the action's own code and field")
        st, err = call(K, "POST", "/extensions/custom/actions/note_add", {})
        ok(st == 400 and err["code"] == "missing_argument", "a missing argument is refused before the call")
        st, err = call(K, "POST", "/extensions/custom/actions/note_add", {"body": "x", "colour": "red"})
        ok(st == 400 and err["code"] == "unknown_field", "and so is an unknown one")
        st, err = call(A, "POST", "/extensions/custom/actions/note_add", {"body": "from a reader"})
        ok(st == 403, "a user without the permission the action requires is refused")
        st, err = call(K, "POST", "/extensions/custom/actions/note_purge", {})
        ok(st == 404 and err["code"] == "no_such_action", "a function without @action is not an action")
        st, err = call(K, "GET", "/extensions/custom/tables/draft")
        ok(st == 404, "a table without row-level security is not served")
        st, err = call(K, "POST", "/extensions/sales/actions/order_confirm", {})
        ok(st == 404, "SORlean's own domains are not extensions")
        st, rows = call(ADM, "GET", "/extensions/custom/tables/note", headers={"X-Company-Ids": str(fr)}, expect=200)
        ok(rows["data"] == [], "another company's request sees none of the first company's rows")
        rpc = lambda n, name, args: json.loads(http(BASE, "POST", "/mcp", {"jsonrpc": "2.0", "id": n, "method": "tools/call", "params": {"name": name, "arguments": args}},
                                                   key=K, headers={"Accept": "application/json, text/event-stream"})[1])["result"]
        d = json.loads(rpc(1, "domains", {})["content"][0]["text"])
        ok(d["extensions"] == {"custom": {"actions": 2, "tables": 1}}, "MCP: the domains tool names the extension the caller can use")
        d = json.loads(rpc(2, "describe", {"name": "custom.note_add"})["content"][0]["text"])
        ok(d["action"] == "custom/actions/note_add" and d["arguments"][0]["name"] == "body", "MCP: describe gives an extension's action with its arguments")
        r = rpc(3, "action", {"domain": "custom", "name": "note_add", "arguments": {"body": "from an agent"}})
        ok(not r.get("isError") and isinstance(json.loads(r["content"][0]["text"])["result"], int), "MCP: the action tool runs it")
        r = json.loads(rpc(4, "list", {"resource": "custom/note"})["content"][0]["text"])
        ok([x["body"] for x in r["data"]] == ["from an agent", "first note"], "MCP: the list tool reads the extension's table, newest first")
        r = rpc(5, "action", {"domain": "nowhere", "name": "x"})
        ok(r.get("isError") is True and "unknown domain" in r["content"][0]["text"], "MCP: an unknown domain is refused")

        # an extension core.apply_extension_conventions secured is a domain like SORlean's own: its tables are resources and
        # its actions are actions, for the roles granted its name (this server serves SORlean's contract, so these calls
        # are made beside the contract check; private_instance below serves the installation's own)
        def ws(key, method, path, body=None, headers=None):
            st, b, _ = http(BASE, method, path, body, key=key, headers=headers)
            return st, (json.loads(b) if b else None)
        st, ext = call(ADM, "GET", "/extensions", expect=200)
        shop = next(e for e in ext["data"] if e["name"] == "workshop")
        ok(shop["managed"] is True and {t["name"]: t.get("path") for t in shop["tables"]} == {"job": "/workshop/jobs", "job_part": "/workshop/job_parts"}
           and [a["name"] for a in shop["actions"]] == ["job_close"], "GET /extensions marks the secured extension and gives each table's resource path")
        st, job = ws(ADM, "POST", "/workshop/jobs", {"title": "Replace the belt", "customer_id": cust["id"], "hours": 1.5})
        ok(st == 201 and job["company_id"] == 1 and job["owner_id"] == 704 and job["state"] == "open", "a row is created in the caller's company, theirs, in its first state")
        st, err = ws(ADM, "POST", "/workshop/jobs", {"title": "x", "state": "done"})
        ok(st == 422 and err["code"] == "action_only", "an [action-only] column is refused on create")
        st, err = ws(ADM, "POST", "/workshop/jobs", {"title": "x", "hours": -1})
        ok(st in (400, 409, 422) and err.get("code"), "a CHECK constraint is a problem with a code")
        st, part = ws(ADM, "POST", "/workshop/job_parts", {"job_id": job["id"], "name": "Belt", "part_qty": 2})
        ok(st == 201 and part["job_id"] == job["id"], "a child row is created under its parent")
        st, got = ws(ADM, "GET", f"/workshop/jobs/{job['id']}?expand=customer_id")
        ok(st == 200 and got["customer"]["name"] == "Wayne Enterprises", "a reference into SORlean's own tables expands")
        st, page = ws(ADM, "GET", "/workshop/jobs?" + urllib.parse.urlencode({"filter": json.dumps({"hours": {"gte": 1}}), "order": "-id", "count": "true"}))
        ok(st == 200 and [x["id"] for x in page["data"]] == [job["id"]], "the list takes filters and an order")
        st, upd = ws(ADM, "PATCH", f"/workshop/jobs/{job['id']}", {"hours": 3})
        ok(st == 200 and upd["hours"] in (3, "3.00", 3.0), "a row is changed")
        st, err = ws(K, "GET", "/workshop/jobs")
        ok(st == 403 and err["code"] == "permission_denied", "a user whose roles have no grant on the extension reads none of it")
        st, err = ws(K, "POST", "/workshop/jobs", {"title": "Not mine to add"})
        ok(st in (403, 404) , "nor writes to it")
        st, err = ws(K, "POST", "/workshop/actions/job_close", {"job_id": job["id"]})
        ok(st == 404 and err["code"] == "not_found", "nor runs its actions on a row they cannot see")
        st, page = ws(A, "GET", "/workshop/jobs")
        ok(st == 200 and len(page["data"]) == 1, "a role that reads every domain reads the extension")
        st, err = ws(A, "PATCH", f"/workshop/jobs/{job['id']}", {"hours": 9})
        ok(st in (403, 404), "and does not write it")
        st, page = ws(ADM, "GET", "/workshop/jobs", headers={"X-Company-Ids": str(fr)})
        ok(st == 200 and page["data"] == [], "another company's request sees none of the first company's rows")
        st, frjob = ws(ADM, "POST", "/workshop/jobs", {"title": "French job"}, headers={"X-Company-Ids": str(fr)})
        st, page = ws(ADM, "GET", "/workshop/jobs", headers={"X-Company-Ids": "1"})
        ok(frjob["company_id"] == fr and [x["id"] for x in page["data"]] == [job["id"]], "and its own rows stay its own")
        st, err = ws(ADM, "POST", "/workshop/job_parts", {"job_id": frjob["id"], "name": "Across"}, headers={"X-Company-Ids": "1"})
        ok(st in (403, 404), "a child row cannot be attached to a parent of another company")
        # the administrator grants the sales role read on the extension: a grant on its name as a domain
        role_id = int(psql("select id from core.role where code = 'sales_manager'"))
        st, err = call(ADM, "POST", "/core/role_grants", {"role_id": role_id, "domain": "workshop", "level": "read", "scope": "all"})
        ok(st == 403, "roles are every company's: an administrator of some companies only does not change their grants")
        psql("insert into core.user_company (user_id, company_id) select 704, id from core.company where active on conflict do nothing")
        call(ADM, "POST", "/core/role_grants", {"role_id": role_id, "domain": "workshop", "level": "read", "scope": "all"}, expect=201)
        st, page = ws(K, "GET", "/workshop/jobs")
        ok(st == 200 and len(page["data"]) == 1, "an administrator grants a role read on the extension, and its people read it")
        st, err = ws(K, "PATCH", f"/workshop/jobs/{job['id']}", {"hours": 9})
        ok(st in (403, 404), "read is not write")
        st, _ = call(ADM, "DELETE", "/core/role_grants", query={"role_id": role_id, "domain": "workshop", "level": "read"})
        call(ADM, "POST", "/core/role_grants", {"role_id": role_id, "domain": "workshop", "level": "write", "scope": "all"}, expect=201)
        st, r = ws(K, "POST", "/workshop/actions/job_close", {"job_id": job["id"]}, headers={"Prefer": "dry-run"})
        st, got = ws(K, "GET", f"/workshop/jobs/{job['id']}")
        ok(r["result"] == "done" and got["state"] == "open", "Prefer: dry-run on its action answers and keeps nothing")
        st, r = ws(K, "POST", "/workshop/actions/job_close", {"job_id": job["id"]})
        st, got = ws(K, "GET", f"/workshop/jobs/{job['id']}")
        ok(st == 200 and got["state"] == "done", "with write, the action runs and moves the state")
        st, err = ws(K, "POST", "/workshop/actions/job_close", {"job_id": job["id"]})
        ok(st == 422 and err["code"] == "job_already_done" and err.get("hint"), "its refusal is a problem with the action's own code and hint")
        st, _ = ws(K, "DELETE", f"/workshop/jobs/{job['id']}")
        st2, gone = ws(K, "GET", "/workshop/jobs")
        st3, back = ws(K, "POST", f"/workshop/jobs/{job['id']}/restore")
        ok(st == 204 and gone["data"] == [] and st3 == 200 and back["deleted_at"] is None, "a row goes to the trash and comes back")
        ok(int(psql(f"select count(*) from core.audit_log where entity = 'workshop.job' and entity_id = {job['id']}")) >= 4, "an audited table keeps its history")
        call(ADM, "DELETE", "/core/role_grants", query={"role_id": role_id, "domain": "workshop", "level": "write"})

        # domains switched off for the installation (sql/37_domains.sql): closed to everyone, then back as they were
        st, doms = call(ADM, "GET", "/core/domains", query={"limit": 100})
        dom = {d["code"]: d for d in doms["data"]}
        ok(st == 200 and len(dom) == 14 and all(d["is_active"] for d in dom.values()) and dom["sales"]["requires"] == ["catalog", "accounting"]
           and dom["core"]["is_always_on"], "GET /core/domains lists every domain with what it needs, all switched on")
        st, err = call(K, "POST", "/core/actions/domain_deactivate", {"domain_id": dom["mfg"]["id"]})
        ok(st == 403, "a salesperson switches no domain off")
        st, plan = call(ADM, "POST", "/core/actions/domain_keep", {"codes": ["sales"], "hide_records": True}, headers={"Prefer": "dry-run"}, expect=200)
        st, me = call(ADM, "GET", "/me")
        ok(plan["result"]["active"] == ["accounting", "catalog", "comms", "core", "sales"] and plan["result"]["added_as_needed"] == ["accounting", "catalog"]
           and me["inactive_domains"] == [], "Prefer: dry-run on domain_keep answers the list it would keep, with what sales needs, and switches nothing")
        st, err = call(ADM, "POST", "/core/actions/domain_keep", {"codes": ["sales", "fishing"]})
        ok(st in (409, 422) and err["code"] == "unknown_domain" and "accounting" in err["hint"], "an unknown code is refused with the list of domains")
        st, err = call(ADM, "POST", "/core/actions/domain_deactivate", {"domain_id": dom["core"]["id"]})
        ok(st in (409, 422) and err["code"] == "domain_always_on", "the platform's own domain stays on")
        st, err = call(ADM, "POST", "/core/actions/domain_deactivate", {"domain_id": dom["catalog"]["id"]})
        ok(st in (409, 422) and err["code"] == "domain_needed" and "sales" in err["detail"], "a domain another one needs stays on, and the answer names which")
        st, off = call(ADM, "POST", "/core/actions/domain_deactivate", {"domain_id": dom["mfg"]["id"], "hide_records": True}, expect=200)
        st, me = call(ADM, "GET", "/me")
        ok(off["result"]["deactivated"] == ["mfg"] and me["inactive_domains"] == ["mfg"], "manufacturing is switched off, and GET /me says so")
        st, err = call(ADM, "GET", "/mfg/work_centers")
        ok(st == 403 and err["code"] == "domain_inactive" and "domain_activate" in err["hint"], "its resources answer 403 domain_inactive to an administrator")
        st, err = call(A, "GET", "/mfg/work_centers")
        ok(st == 403 and err["code"] == "domain_inactive", "and to an agent that reads every domain")
        st, err = call(ADM, "POST", "/mfg/actions/production_confirm", {"production_id": 1})
        ok(st in (409, 422) and err["code"] == "domain_inactive", "its actions are refused with the same code")
        st, page = call(ADM, "GET", "/sales/sales_orders", query={"limit": 1})
        ok(st == 200 and page["data"], "the other domains answer as before")
        st, on = call(ADM, "POST", "/core/actions/domain_activate", {"domain_id": dom["mfg"]["id"]}, expect=200)
        st, page = call(ADM, "GET", "/mfg/work_centers")
        ok(on["result"]["activated"] == ["mfg"] and st == 200, "switched on again, it answers as it did")

        # a mail server names the variable that holds its password; the password itself is not a field to read
        st, msrv = call(ADM, "POST", "/comms/mail_servers", {"name": "Newsletters", "direction": "outgoing", "protocol": "smtp",
                                                            "host": "smtp.news.example", "secret_variable": "SORLEAN_SMTP_PASSWORD_NEWS"})
        ok(st == 201 and msrv["secret_variable"] == "SORLEAN_SMTP_PASSWORD_NEWS" and "secret" not in msrv, "a mail server is recorded with the name of its password variable")
        st, err = call(ADM, "POST", "/comms/mail_servers", {"name": "x", "direction": "outgoing", "protocol": "smtp", "host": "h.example", "secret_variable": "SORLEAN_ADMIN_KEY"})
        ok(st in (400, 409, 422) and err.get("code"), "any other variable name is refused")

        public_demo(env, K, A)
        private_instance(env, K, keys["admin"])

        print(f"\n{passed} API checks passed; every response matched the OpenAPI spec.")
    finally:
        srv.terminate()
        os.remove(demo_keys)


def put_bytes(key, path, data, content_type):
    """PUT raw bytes (a file's content): (status, problem json or None)."""
    req = urllib.request.Request(BASE + path, data=data, method="PUT", headers={"Authorization": f"Bearer {key}", "Content-Type": content_type})
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, None
    except urllib.error.HTTPError as e:
        raw_body = e.read()
        return e.code, json.loads(raw_body) if raw_body and "json" in e.headers.get("Content-Type", "") else None


def get_bytes(key, path):
    """GET raw bytes (a file's content): (status, bytes, headers)."""
    req = urllib.request.Request(BASE + path, headers={"Authorization": f"Bearer {key}"})
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, r.read(), r.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read(), e.headers


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **kw):
        return None


def raw(base, method, path, body=None, key=None, host=None, headers=None, follow=True):
    """A request outside the contract check (storefront pages, public-demo refusals): (status, body text, headers). A string body
    is sent as is (a form post); follow=False returns a redirect instead of following it."""
    h = {"Content-Type": "application/json", **({"Authorization": f"Bearer {key}"} if key else {}), **({"Host": host} if host else {}), **(headers or {})}
    data = None if body is None else body.encode() if isinstance(body, str) else json.dumps(body).encode()
    req = urllib.request.Request(base + path, data=data, method=method, headers=h)
    opener = urllib.request.urlopen if follow else urllib.request.build_opener(_NoRedirect()).open
    try:
        with opener(req) as r:
            return r.status, r.read().decode(), r.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(), e.headers


http = raw   # main() has a local named raw; the dry-run checks reach the helper through this name


def private_instance(env, K, ADM):
    """A company's own installation (SORLEAN_PUBLIC_SITE unset, no public demo): the client, the API and the Help Docs, and none of
    sorlean.com's pages."""
    base = f"http://127.0.0.1:{PORT + 2}"
    env3 = {k: v for k, v in env.items() if k not in ("SORLEAN_PUBLIC_SITE", "SORLEAN_PUBLIC_DEMO", "SORLEAN_DEMO_KEYS")}
    env3 = dict(env3, SORLEAN_DSN=f"host=127.0.0.1 dbname={DB} user=erp_gateway password=e2e", SORLEAN_SECRET_KEY="e2e-private")
    # the contract an installation with a secured extension serves, as a deployment generates it when it starts
    sys.path.insert(0, os.path.join(ROOT, "server"))
    import bootstrap, tempfile
    spec_dir = tempfile.mkdtemp(prefix="sorlean-e2e-spec-")
    os.environ["SORLEAN_SPEC_DIR"] = spec_dir
    spec_path = bootstrap.instance_spec(f"host={os.environ.get('PGHOST', '/tmp')} dbname={DB} user={os.environ.get('PGUSER', 'postgres')}")
    ok(spec_path is not None and os.path.isfile(spec_path), "private: a deployment with a secured extension generates its own contract")
    own = yaml.safe_load(open(spec_path))
    extra = sorted(p for p in own["paths"] if p not in SPEC["paths"])
    ok(extra == ["/workshop/actions/job_close", "/workshop/job_parts", "/workshop/job_parts/{id}", "/workshop/jobs", "/workshop/jobs/{id}", "/workshop/jobs/{id}/restore"]
       and all(own["paths"][p] == SPEC["paths"][p] for p in SPEC["paths"]) and [t["name"] for t in own["tags"]][-1] == "workshop",
       "private: it is SORlean's contract plus the extension's resources and action, under a domain of its name")
    env3["SORLEAN_SPEC"] = spec_path
    code = (f"import sys; sys.path.insert(0, {os.path.join(ROOT, 'server')!r}); import sorlean_api as g; from wsgiref.simple_server import make_server; "
            f"make_server('127.0.0.1', {PORT + 2}, g.create_app(), server_class=g.ThreadingWSGIServer, handler_class=g.QuietHandler).serve_forever()")
    srv = subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env3)
    try:
        for _ in range(50):
            try:
                urllib.request.urlopen(base + "/health"); break
            except Exception:
                time.sleep(0.2)
        st, b, hd = raw(base, "GET", "/", follow=False)
        ok(st == 302 and hd.get("Location") == "/app/", "private: / sends the visitor to the client")
        st, b, _ = raw(base, "GET", "/app/")
        ok(st == 200 and "<html" in b, "private: the client is served")
        for path in ("/why", "/for-companies", "/prompts", "/deploy/claude", "/fr/cost", "/contact", "/sitemap.xml", "/llms.txt", "/prompt-builder", "/design-system"):
            st, b, _ = raw(base, "GET", path, headers={"Accept": "text/html"})
            ok(st == 404 and 'content="noindex"' in b and "data-cta-card" not in b, f"private: {path} does not exist")
        st, b, _ = raw(base, "GET", "/robots.txt")
        ok(st == 200 and b.strip() == "User-agent: *\nDisallow: /", "private: robots.txt keeps search engines out")
        st, b, _ = raw(base, "POST", "/contact", {"name": "A", "email": "a@b.c", "message": "hello"})
        ok(st in (401, 404), "private: there is no contact form to post to")
        st, b, _ = raw(base, "GET", "/docs/deploy")
        ok(st == 200 and "<h1" in b and "data-deploy" not in b and "co-menu" not in b, "private: the Help Docs are served without the marketing card")
        st, b, _ = raw(base, "GET", "/api-spec")
        ok(st == 200, "private: the API specification page is served")
        # the extension through the contract and through the MCP tools
        reg = Registry().with_resource("urn:spec", Resource(contents=own, specification=DRAFT202012))
        def conforms(path_tpl, method, status, body):
            schema = own["paths"][path_tpl][method]["responses"][str(status)]
            schema = own["components"]["responses"][schema["$ref"].split("/")[-1]] if "$ref" in schema else schema
            schema = json.loads(json.dumps(next(iter(schema["content"].values()))["schema"]).replace('"#/', '"urn:spec#/'))
            return not list(Draft202012Validator(schema, registry=reg).iter_errors(body))
        st, b, _ = raw(base, "GET", "/openapi.json")
        ok(st == 200 and "/workshop/jobs" in json.loads(b)["paths"], "private: /openapi.json describes the extension's resources")
        st, b, _ = raw(base, "POST", "/workshop/jobs", {"title": "Sharpen the blades", "hours": 0.5}, key=ADM)
        made = json.loads(b)
        ok(st == 201 and conforms("/workshop/jobs", "post", 201, made), "private: a created row matches the generated contract")
        st, b, _ = raw(base, "GET", "/workshop/jobs", key=ADM)
        ok(st == 200 and conforms("/workshop/jobs", "get", 200, json.loads(b)), "private: and so does the list")
        st, b, _ = raw(base, "POST", "/workshop/actions/job_close", {"job_id": 0}, key=ADM)
        ok(st == 404 and conforms("/workshop/actions/job_close", "post", 404, json.loads(b)), "private: and a refusal of its action")
        rpc = lambda n, name, args: json.loads(raw(base, "POST", "/mcp", {"jsonrpc": "2.0", "id": n, "method": "tools/call", "params": {"name": name, "arguments": args}},
                                                   key=ADM, headers={"Accept": "application/json, text/event-stream"})[1])["result"]
        d = json.loads(rpc(1, "describe", {"name": "workshop.job"})["content"][0]["text"])
        ok(d["resource"] == "workshop/jobs" and "title" in d["writable"] and "state" not in d["writable"] and d["access"]["domain"] == "workshop"
           and d["actions_taking_its_id"] == ["job_close"], "MCP: describe gives the extension's table as a resource, with what is writable and its actions")
        d = json.loads(rpc(2, "describe", {"name": "workshop.job_close"})["content"][0]["text"])
        ok(d["action"] == "workshop/actions/job_close" and d["applies_when"] == {"state": ["open"]}, "MCP: and its action, with the states it applies in")
        r = rpc(3, "create", {"resource": "workshop/jobs", "data": {"title": "From an agent"}})
        new = json.loads(r["content"][0]["text"])
        ok(not r.get("isError") and new["title"] == "From an agent", "MCP: the create tool writes a row")
        r = json.loads(rpc(4, "update", {"resource": "workshop/job", "id": new["id"], "data": {"hours": 2}})["content"][0]["text"])
        ok(r["hours"] in (2, 2.0, "2.00"), "MCP: the update tool changes it, by the table's name too")
        r = json.loads(rpc(5, "list", {"resource": "workshop/jobs", "filter": {"title": "From an agent"}})["content"][0]["text"])
        ok([x["id"] for x in r["data"]] == [new["id"]], "MCP: the list tool filters it")
        r = json.loads(rpc(6, "action", {"domain": "workshop", "name": "job_close", "arguments": {"job_id": new["id"]}})["content"][0]["text"])
        ok(r["result"] == "done", "MCP: the action tool runs its action")
        st, b, hd = raw(base, "POST", "/mcp", {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "whoami"}})
        ok(st == 401 and hd.get("WWW-Authenticate") == "Bearer" and json.loads(b)["code"] == "unauthorized", "private: /mcp without a key is 401, there is no anonymous seat")
        st, b, _ = raw(base, "POST", "/mcp", {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "whoami"}}, key=K)
        ok(st == 200 and json.loads(json.loads(b)["result"]["content"][0]["text"])["user"]["login"] == "agent.sales", "private: /mcp with a key works as that user")
    finally:
        srv.terminate()
        import shutil
        shutil.rmtree(spec_dir, ignore_errors=True)
        os.environ.pop("SORLEAN_SPEC_DIR", None)


def public_demo(env, showroom_key, other_key):
    """SORLEAN_PUBLIC_DEMO=1 as on sorlean.com: one service that also serves the storefront by host name, runs the
    scheduled jobs, keeps the shared demo seats read-only and caps the AI requests of the whole server."""
    base = f"http://127.0.0.1:{PORT + 1}"
    site = psql("with s as (insert into web.site (company_id, name) values (1, 'E2E Shop') returning id) select id from s")
    psql("with p as (insert into core.party (name, kind, company_id) values ('E2E Public', 'person', 1) returning id), "
         "u as (insert into core.app_user (login, party_id, kind, company_id) select 'e2e.public', id, 'public', 1 from p returning id) "
         "insert into core.user_role (user_id, role_id) select u.id, r.id from u, core.role r where r.code = 'public'")
    site_key = psql("select core.api_key_create((select id from core.app_user where login = 'e2e.public'), 'storefront head')")
    psql("update core.job set next_run_at = now() - interval '1 minute', last_run_at = null where name = 'core.purge_trash'")
    # the read-only agent seat: what /mcp answers as when the caller sends no key
    psql("with p as (insert into core.party (name, kind, company_id) values ('Robo Agent', 'person', 1) returning id), "
         "u as (insert into core.app_user (login, party_id, kind, company_id) select 'agent.robo', id, 'agent', 1 from p returning id) "
         "insert into core.user_role (user_id, role_id) select u.id, r.id from u, core.role r where r.code = 'agent_readonly'")
    robo_key = psql("select core.api_key_create((select id from core.app_user where login = 'agent.robo'), 'mcp seat')")
    # an add-on that ships a front end, with a seat of its own that may rehearse actions (the showcase on sorlean.com)
    psql("with p as (insert into core.party (name, kind, company_id) values ('E2E Rehearse', 'person', 1) returning id), "
         "u as (insert into core.app_user (login, party_id, kind, company_id) select 'e2e.rehearse', id, 'internal', 1 from p returning id) "
         "insert into core.user_role (user_id, role_id) select u.id, r.id from u, core.role r where r.code in ('employee', 'sales_manager')")
    rehearse_key = psql("select core.api_key_create((select id from core.app_user where login = 'e2e.rehearse'), 'showcase seat')")
    head_dir = os.path.join(ROOT, "addons", "e2e_head")
    os.makedirs(os.path.join(head_dir, "public"), exist_ok=True)
    with open(os.path.join(head_dir, "public", "index.html"), "w") as f:
        f.write("<!doctype html><title>E2E head</title><script src=\"app.js\"></script>")
    with open(os.path.join(head_dir, "public", "app.js"), "w") as f:
        f.write("// e2e\n")
    with open(os.path.join(head_dir, "showcase.json"), "w") as f:
        json.dump({"name": "E2E Head", "seats": [{"login": "e2e.rehearse", "description": "rehearses"}]}, f)
    seats = os.path.join(ROOT, "tests", ".e2e_showroom.json")
    with open(seats, "w") as f:
        json.dump([{"login": "agent.sales", "key": showroom_key}, {"login": "agent.robo", "kind": "agent", "roles": ["agent_readonly"], "key": robo_key},
                   {"login": "e2e.rehearse", "kind": "internal", "key": rehearse_key, "showcase": "e2e_head"}], f)
    env2 = {k: v for k, v in env.items() if k != "SORLEAN_EMAIL_PROVIDER"}
    env2 = dict(env2, SORLEAN_PUBLIC_DEMO="1", SORLEAN_DEMO_KEYS=seats, SORLEAN_DSN=f"host=127.0.0.1 dbname={DB} user=erp_gateway password=e2e",
                SORLEAN_BASE_URL="https://e2e.test",   # a public address with no mail provider configured (see below)
                SORLEAN_JOBS_DSN=f"host={os.environ.get('PGHOST', '/tmp')} dbname={DB} user={os.environ.get('PGUSER', 'postgres')}", SORLEAN_JOBS_EVERY="1",
                SORLEAN_STOREFRONT_HOST="shop.e2e.test", SORLEAN_SITE_KEY=site_key, SORLEAN_SITE_ID=site, SORLEAN_SITE_SECURE="0",
                SORLEAN_SECRET_KEY="e2e-public-demo", SORLEAN_RATE_AI_DAILY="1/86400",
                SORLEAN_ALIVE="1", SORLEAN_ALIVE_EVERY="1", SORLEAN_PROVISION_DSN=f"host={os.environ.get('PGHOST', '/tmp')} dbname={DB} user={os.environ.get('PGUSER', 'postgres')}",
                SORLEAN_INSPECTOR_URL=f"http://127.0.0.1:{PORT + 1}", SORLEAN_WEBHOOK_ALLOW_PRIVATE="1", SORLEAN_WORKER_EVERY="1",
                SORLEAN_RATE_ALIVE_HAND="50/3600",   # this run asks for more seats and inspectors than one visitor may
                SORLEAN_CONTACT_TO="sales@e2e.test", SORLEAN_RATE_CONTACT="7/3600")   # the hub's enquiries: notified to the console mailer, 7 per address here
    code = (f"import sys; sys.path.insert(0, {os.path.join(ROOT, 'server')!r}); import sorlean_api as g; from wsgiref.simple_server import make_server; "
            f"make_server('127.0.0.1', {PORT + 1}, g.create_app(), server_class=g.ThreadingWSGIServer, handler_class=g.QuietHandler).serve_forever()")
    srv = subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env2)
    try:
        for _ in range(50):
            try:
                urllib.request.urlopen(base + "/health"); break
            except Exception:
                time.sleep(0.2)
        else:
            sys.exit("public demo server did not start: " + (srv.stdout.read() if srv.poll() is not None else ""))
        st, b, _ = raw(base, "GET", "/me", key=showroom_key)
        ok(st == 200 and json.loads(b)["showroom"] is True, f"public demo: a shared demo seat is marked as showroom in /me ({st} {b[:300]})")
        st, b, _ = raw(base, "POST", "/crm/leads", {"name": "Showroom lead"}, key=showroom_key)
        ok(st == 403 and json.loads(b)["code"] == "demo_showroom", "public demo: the database refuses a showroom seat's writes (403 demo_showroom)")
        ok(psql("select count(*) from crm.lead where name = 'Showroom lead'") == "0", "public demo: and nothing was written")
        st, b, _ = raw(base, "GET", "/sales/sales_orders?limit=1", key=showroom_key)
        ok(st == 200, "public demo: showroom seats still read")

        # an add-on's front end, its seats, and actions rehearsed by those seats
        st, b, _ = raw(base, "GET", "/demo/users")
        ok(st == 200 and "e2e.rehearse" not in [u["login"] for u in json.loads(b)], "heads: the sign-in list leaves an example's seats out")
        st, b, _ = raw(base, "GET", "/demo/users?showcase=e2e_head")
        ok(st == 200 and [u["login"] for u in json.loads(b)] == ["e2e.rehearse"], "heads: GET /demo/users?showcase=<name> gives that example's seats")
        st, b, _ = raw(base, "GET", "/heads/index.json")
        entry = next((e for e in json.loads(b) if e["slug"] == "e2e_head"), {}) if st == 200 else {}
        ok(entry.get("path") == "/heads/e2e_head/" and entry.get("name") == "E2E Head" and "seats" not in entry, "heads: /heads/index.json lists the front ends served, without their seats")
        st, b, hd = raw(base, "GET", "/heads/e2e_head", follow=False)
        ok(st == 301 and hd.get("Location") == "/heads/e2e_head/", "heads: /heads/<name> redirects to its folder")
        st, b, hd = raw(base, "GET", "/heads/e2e_head/")
        ok(st == 200 and "E2E head" in b and "text/html" in hd.get("Content-Type", "") and "script-src 'self'" in hd.get("Content-Security-Policy", ""),
           "heads: the front end is served with the site's content security policy")
        st, b, hd = raw(base, "GET", "/heads/e2e_head/app.js")
        ok(st == 200 and "javascript" in hd.get("Content-Type", ""), "heads: and its files")
        st, b, _ = raw(base, "GET", "/heads/e2e_head/nope.js")
        st2, b2, _ = raw(base, "GET", "/heads/e2e_head/%2e%2e/showcase.json")
        ok(st == 404 and st2 == 404, f"heads: a file it does not hold, or one outside its folder, is a 404 ({st} {st2})")
        st, b, _ = raw(base, "POST", "/crm/leads", {"name": "Rehearsed lead"}, key=rehearse_key)
        ok(st == 403 and json.loads(b)["code"] == "demo_showroom", "heads: an example's seat is a showroom seat: a plain write is refused")
        st, b, hd = raw(base, "POST", "/crm/leads", {"name": "Rehearsed lead"}, key=rehearse_key, headers={"Prefer": "dry-run"})
        ok(st == 201 and json.loads(b)["name"] == "Rehearsed lead" and hd.get("Preference-Applied") == "dry-run", f"heads: with Prefer: dry-run the write runs and answers ({st} {b[:200]})")
        st, b, _ = raw(base, "POST", "/sales/actions/order_confirm", {"order_id": 999999999}, key=rehearse_key, headers={"Prefer": "dry-run"})
        ok(st == 404 and json.loads(b)["code"] == "not_found", "heads: a rehearsed action is refused by the rules as any other")
        ok(psql("select count(*) from crm.lead where name = 'Rehearsed lead'") == "0", "heads: and nothing of the rehearsal was kept")
        st, b, _ = raw(base, "POST", "/crm/leads", {"name": "Rehearsed lead"}, key=showroom_key, headers={"Prefer": "dry-run"})
        ok(st == 403 and json.loads(b)["code"] == "demo_showroom", "heads: the other showroom seats stay read-only, dry-run or not")
        st, b, _ = raw(base, "GET", "/me", key=other_key)
        ok(json.loads(b)["showroom"] is False, "public demo: other users (visitors' own companies) are not showroom seats")
        first, _, _ = raw(base, "POST", "/assistant/query", {"question": "How many customers?"}, key=other_key)
        st, b, hd = raw(base, "POST", "/assistant/query", {"question": "How many customers?"}, key=other_key)
        ok(st == 429 and json.loads(b)["code"] == "ai_daily_limit" and hd.get("Retry-After"), "public demo: past the server's daily AI allowance the assistant answers 429 ai_daily_limit")
        st, b, _ = raw(base, "GET", "/prompt-builder")
        ok(st == 200 and "<title>Prompt builder" in b, "public demo: the prompt builder page is served")
        st, b, _ = raw(base, "GET", "/3d-immersive")
        ok(st == 200 and "<title>Schema world" in b and "/app/js/immersive.js" in b and b.count("<h1") == 1, "public demo: the 3D schema world page is served, with one h1 for crawlers")
        st, b, _ = raw(base, "GET", "/app/agentic-flow")
        ok(st == 200 and "<title>SORlean: deploy an ERP with one prompt" in b and "/app/js/agentic-flow.js" in b and 'content="noindex"' in b,
           "public demo: the agentic flow page is served at /app/agentic-flow, kept out of search")
        st, b, _ = raw(base, "GET", "/design-system")
        ok(st == 200 and "<title>Design system" in b and "/app/js/design-system.js" in b and b.count("<h1") == 1 and '"TechArticle"' in b,
           "public demo: the design system page is served, with one h1 and structured data for crawlers")
        st, _, _ = raw(base, "POST", "/prompt-builder/built", {"modules": ["sales", "not_a_module"], "country": "BE", "agent": "claude", "options": ["r2"], "description": "never kept"})
        ok(st == 204, "public demo: a built prompt is acknowledged (modules, country, agent and options only)")
        st, _, _ = raw(base, "POST", "/prompt-builder/built", ["not", "an", "object"])
        ok(st == 400, "public demo: anything but an object is refused")
        # what search engines and link previews see: every docs page with its own head, structured data and content
        man = json.load(open(os.path.join(ROOT, "client", "public", "docs", "manifest.json")))
        missing = [p["slug"] for p in man["pages"] if not os.path.isfile(os.path.join(ROOT, "client", "public", "docs", p["slug"] + ".md"))]
        ok(not missing, f"docs: every page in the manifest has its Markdown file ({missing})")
        for p in man["pages"]:
            path = "/docs" if p["slug"] == "start" else "/docs/" + p["slug"]
            st, b, _ = raw(base, "GET", path)
            desc = re.search(r'<meta name="description" content="([^"]*)">', b)
            ld = re.search(r'<script type="application/ld\+json">(.*?)</script>', b, re.S)
            graph = json.loads(ld.group(1).replace("<\\/", "</"))["@graph"] if ld else []
            ok(st == 200 and f'<link rel="canonical" href="https://e2e.test{path}">' in b and f'content="https://e2e.test{path}"' in b
               and desc and 0 < len(desc.group(1)) <= 160 and b.count("<h1") == 1 and graph and graph[0]["@type"] == "TechArticle",
               f"docs: {path} has its own description, canonical, og:url, one h1 and TechArticle data")
        st, b, _ = raw(base, "GET", "/docs/for-beginners")
        ld = re.search(r'<script type="application/ld\+json">(.*?)</script>', b, re.S)
        faq = next((n for n in json.loads(ld.group(1).replace("<\\/", "</"))["@graph"] if n["@type"] == "FAQPage"), {}) if ld else {}
        ok(st == 200 and any(q["name"] == "What is row-level security?" and "record by record" in q["acceptedAnswer"]["text"] for q in faq.get("mainEntity", []))
           and "Copy this for your agent" in b, "docs: a page with a faq block carries FAQPage data, and the beginners' page its block for agents")
        st, b, _ = raw(base, "GET", "/docs/ext-nis2")
        ok("Art. 23" in b or "Article 23" in b, "docs: an extension page's content is in the HTML, for crawlers that run no JavaScript")
        st, b, _ = raw(base, "GET", "/docs/no-such-page")
        ok(st == 404 and 'content="noindex"' in b, "docs: an unknown page is a real 404, kept out of search results")
        st, b, _ = raw(base, "GET", "/")
        exts = [p for p in man["pages"] if p["section"] == "Extension prompts" and p["slug"] != "extensions"]
        plib = json.load(open(os.path.join(ROOT, "client", "public", "hub", "prompts.json"), encoding="utf-8"))["prompts"]
        ok(all(any(e.get("docs") == f'/docs/{p["slug"]}' for e in plib) for p in exts)
           and all(f'href="/prompts#prompt-{e["slug"]}"' in b for e in plib if e["category"] == "Compliance")
           and '"SoftwareApplication"' in b and 'content="https://e2e.test/app/assets/og.png"' in b,
           f"landing: the Extensions menu links all {len(exts)} compliance extensions into the prompt library, with structured data and an absolute preview image")
        ok('<section id="showcase"' in b and b.count('href="/showcase"') >= 3, "landing: a section of the page opens the showcase, besides the links in the navigation and the footer")
        st, b, hd = raw(base, "GET", "/sitemap.xml")
        ok(st == 200 and "xml" in hd.get("Content-Type", "") and all(f"<loc>https://e2e.test/docs/{p['slug']}</loc>" in b for p in man["pages"] if p["slug"] != "start"),
           "sitemap.xml lists every docs page")
        ok("<loc>https://e2e.test/3d-immersive</loc>" in b and "<loc>https://e2e.test/design-system</loc>" in b, "sitemap.xml lists the 3D schema world and the design system")
        ok("<loc>https://e2e.test/showcase</loc>" in b, "sitemap.xml lists the showcase")
        st, b, _ = raw(base, "GET", "/robots.txt")
        ok(st == 200 and "Sitemap: https://e2e.test/sitemap.xml" in b and "Disallow: /app/" in b, "robots.txt points to the sitemap and keeps the app out")
        st, b, _ = raw(base, "GET", "/llms.txt")
        ok(st == 200 and "## Extension prompts" in b and "https://e2e.test/app/docs/api.md" in b and "/openapi/domains/sales.json" in b
           and "AGENTS.md" in b and "open-source" in b, "llms.txt says what SORlean is and indexes the docs, their Markdown, the specs and the agent instructions")
        st, b, hd = raw(base, "GET", "/llms-full.txt")
        ok(st == 200 and all(f"# {p['title']}" in b for p in man["pages"]) and hd.get("ETag"), "llms-full.txt holds every docs page as Markdown, revalidated by ETag")
        st, b, hd = raw(base, "GET", "/openapi/domains/sales.yaml")
        ok(st == 200 and "yaml" in hd.get("Content-Type", "") and hd.get("ETag") and "/sales/actions/order_confirm:" in b, "one domain's spec is served as YAML")
        st, b, hd = raw(base, "GET", "/openapi/domains/accounting.json")
        acc = json.loads(b)
        ok(st == 200 and acc["paths"]["/accounting/actions/einvoice_cii"]["post"].get("x-label") == "E-invoice (Factur-X)"
           and "[label:" not in acc["paths"]["/accounting/actions/einvoice_cii"]["post"]["description"],
           "an action's [label: …] is published as x-label and left out of its description")
        st, b, hd = raw(base, "GET", "/openapi/domains/sales.json")
        dom = json.loads(b)
        ok(st == 200 and dom["info"]["version"] == SPEC["info"]["version"] and "/sales/actions/order_confirm" in dom["paths"]
           and dom["paths"]["/sales/actions/order_confirm"]["post"].get("x-emits") == ["sales.sales_order.confirmed"]
           and dom["components"]["schemas"]["SalesSalesOrder"].get("x-access", {}).get("domain") == "sales"
           and "audited" in dom["components"]["schemas"]["SalesSalesOrder"].get("x-flags", []),
           "and as JSON, with the events an action emits, the access level a resource needs and its flags")
        st, b, hd = raw(base, "GET", "/openapi/actions.md")
        ok(st == 200 and "markdown" in hd.get("Content-Type", "") and "`sales/actions/order_confirm`" in b and "`sales_order_confirm`" not in b,
           "the actions index is served and names each action by its path")
        st, b, _ = raw(base, "GET", "/openapi/domains/../sorlean.yaml")
        ok(st == 404, "only the generated domain files are served")
        # /mcp: the Model Context Protocol over Streamable HTTP, the stdio server run in-process under the caller's key
        rpc = lambda body, key=None: raw(base, "POST", "/mcp", body, key=key, headers={"Accept": "application/json, text/event-stream"})
        st, b, hd = rpc({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "e2e", "version": "0"}}})
        ok(st == 200 and json.loads(b)["result"]["serverInfo"]["name"] == "sorlean" and hd.get("Cache-Control") == "no-store", "/mcp answers initialize over Streamable HTTP")
        st, b, _ = rpc({"jsonrpc": "2.0", "id": 2, "method": "tools/list"})
        ok(st == 200 and {t["name"] for t in json.loads(b)["result"]["tools"]} >= {"whoami", "describe", "list", "action"}, "and lists the tools")
        st, b, _ = rpc({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "whoami"}})
        me = json.loads(json.loads(b)["result"]["content"][0]["text"])
        ok(st == 200 and me["user"]["login"] == "agent.robo" and me["roles"] == ["agent_readonly"] and me["showroom"] is True, "without a key, a public demo answers as its read-only agent seat")
        st, b, _ = rpc({"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "whoami"}}, key=showroom_key)
        ok(st == 200 and json.loads(json.loads(b)["result"]["content"][0]["text"])["user"]["login"] == "agent.sales", "with a key, /mcp acts as that key's user")
        st, b, _ = rpc({"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "create", "arguments": {"resource": "crm/leads", "data": {"name": "MCP anonymous"}}}})
        r = json.loads(b)["result"]
        ok(st == 200 and r.get("isError") is True and json.loads(r["content"][0]["text"])["code"] in ("permission_denied", "demo_showroom"), "a write from the anonymous seat is refused by the database")
        st, b = call(showroom_key, "GET", "/crm/leads", query={"filter": json.dumps({"name": "MCP anonymous"}), "count": "true"}, expect=200)
        ok(b["total"] == 0, "and nothing was created")
        st, b, _ = rpc({"jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": {"name": "list", "arguments": {"resource": "sales/sales_orders", "limit": 1, "fields": "id,company_id"}}}, key=showroom_key)
        ok(st == 200 and json.loads(json.loads(b)["result"]["content"][0]["text"])["data"][0]["company_id"] == 1, "a read through /mcp is the API's answer")
        st, b, hd = raw(base, "GET", "/mcp", headers={"Accept": "text/html"})
        ok(st == 405 and hd.get("Allow") == "POST", "GET /mcp is 405: no server-initiated stream")
        st, b, _ = raw(base, "POST", "/mcp", "{not json")
        ok(st == 400 and json.loads(b)["error"]["code"] == -32700, "a body that is not JSON is a JSON-RPC parse error")
        st, b, hd = raw(base, "GET", "/capabilities.json")
        caps = json.loads(b)
        ok(st == 200 and caps["version"] == SPEC["info"]["version"] and caps["schema"]["domains"]["sales"]["actions"] > 0 and "MIT" == caps["license"]
           and caps["limitations"] and "Prefer: dry-run" == caps["interfaces"]["dry_run"], "capabilities.json is served, at the contract's version, with domains and limitations")
        st, b, _ = raw(base, "GET", "/docs/architecture")
        ok('<h2 id="the-gateway">' in b, "a prerendered docs page gives its headings the ids the browser gives them, so anchors work for crawlers")
        st, b, _ = raw(base, "GET", "/docs/schema")
        ok(st == 200 and b.count('href="/docs/schema/') >= 14 and '"TechArticle"' in b and '<link rel="canonical" href="https://e2e.test/docs/schema">' in b,
           "the schema reference index lists every domain, with structured data and a canonical address")
        st, b, _ = raw(base, "GET", "/docs/schema/sales")
        ok(st == 200 and '<h2 id="sales_order">' in b and "Order number, assigned on creation." in b and "<code>order_confirm</code>" in b
           and 'href="/docs/schema/core#party"' in b and "sales.sales_order.confirmed" in b and "/app/js/docs-public.js" in b,
           "a domain page shows its tables with the columns' own descriptions, references to other domains, and its actions with the events they emit")
        st, b, _ = raw(base, "GET", "/docs/schema/nope")
        ok(st == 404 and 'content="noindex"' in b, "an unknown schema domain is a real 404")
        st, b, _ = raw(base, "GET", "/sitemap.xml")
        ok("<loc>https://e2e.test/docs/schema</loc>" in b and "<loc>https://e2e.test/docs/schema/accounting</loc>" in b, "sitemap.xml lists the schema reference")
        st, b, _ = raw(base, "GET", "/llms.txt")
        ok("## Schema reference" in b and "/docs/schema/inventory" in b, "llms.txt lists the schema reference")
        # the buyers' hub: every page prerendered with its data, the menu on the landing page, the contact form end to end
        hub = json.load(open(os.path.join(ROOT, "client", "public", "hub", "manifest.json")))
        fams = {f["code"]: f for f in hub["families"]}
        hub_url = lambda p: ("" if p["lang"] == "en" else "/" + p["lang"]) + fams[p["section"]]["url"] + ("" if fams[p["section"]].get("single") else "/" + p["slug"])
        for p in hub["pages"]:
            path = hub_url(p)
            st, b, _ = raw(base, "GET", path)
            md = open(os.path.join(ROOT, "client", "public", "hub", p["path"]), encoding="utf-8").read()
            ld = re.search(r'<script type="application/ld\+json">(.*?)</script>', b, re.S)
            graph = json.loads(ld.group(1).replace("<\\/", "</"))["@graph"] if ld else []
            types = [n["@type"] for n in graph]
            h2 = re.search(r"^## (.*)$", md, re.M)
            slug_h2 = re.sub(r"^-+|-+$", "", re.sub(r"[^a-z0-9]+", "-", re.sub(r"[`*_\[\]()]", "", h2.group(1).lower()))) if h2 else None
            group = [q for q in hub["pages"] if q["section"] == p["section"] and (q.get("translation_of") or q["slug"]) == (p.get("translation_of") or p["slug"])]
            ok(st == 200 and f'<link rel="canonical" href="https://e2e.test{path}">' in b and b.count("<h1") == 1 and f'<html lang="{p["lang"]}">' in b
               and "Article" in types and "BreadcrumbList" in types and (slug_h2 is None or f'id="{slug_h2}"' in b)
               and (("FAQPage" in types) == (":::faq" in md)) and b.count("data-cta-card") == 2 and "/app/js/hub.js" in b
               and (len(group) < 2 or (f'hreflang="{p["lang"]}" href="https://e2e.test{path}"' in b and 'hreflang="x-default"' in b)),
               f"hub: {path} is prerendered with its title, canonical, language, structured data, anchors, FAQ and CTA card")
        st, b, _ = raw(base, "GET", "/guides/no-such-guide")
        ok(st == 404 and 'content="noindex"' in b, "hub: an unknown page is a real 404")
        agents = json.load(open(os.path.join(ROOT, "client", "public", "hub", "agents.json"), encoding="utf-8"))["agents"]
        for path in ("/why", "/", "/docs/deploy", "/fr/cost"):
            st, b, _ = raw(base, "GET", path)
            ok(st == 200 and b.count('role="tab"') == len(agents) and b.count("data-copy") == len(agents) and "railway config apply" in b
               and "{company}" in b and 'href="/deploy/claude"' in b, f"{path} carries the deploy widget with a prompt per agent")
        for a in agents:
            st, b, _ = raw(base, "GET", "/deploy/" + a["slug"])
            ok(st == 200 and f'data-prompt="{a["slug"]}"' in b and "data-copy" in b and a["preface"][:40].replace("'", "&#x27;") in b, f"/deploy/{a['slug']} carries its own prompt")
        st, b, _ = raw(base, "GET", "/guides/leaving-spreadsheets")
        ok(st == 200 and 'class="hub-figure hub-folder' in b and b.count("</li>") >= 6 and "data-copy-text" in b and "Prefer: dry-run" in b,
           "the spreadsheets guide carries the folder mockup and the copyable import prompt")
        lib = json.load(open(os.path.join(ROOT, "client", "public", "hub", "prompts.json"), encoding="utf-8"))
        st, b, _ = raw(base, "GET", "/prompts")
        ok(st == 200 and 'id="library-q"' in b and b.count("data-card") == len(lib["prompts"]) and b.count("data-copy-text") == len(lib["prompts"])
           and "/app/js/library.js" in b or "library.js" in open(os.path.join(ROOT, "client", "public", "js", "hub.js")).read(), "the prompt library renders every prompt with its copy button and the search box")
        st, b, _ = raw(base, "GET", "/deploy")
        ok(st == 200 and all(f'href="/deploy/{a["slug"]}"' in b for a in agents), "/deploy lists every agent")
        st, b, hd = raw(base, "GET", "/fr", follow=False)
        ok(st == 301 and hd.get("Location") == "/fr/for-companies", "hub: /fr opens the French hub")
        st, b, _ = raw(base, "GET", "/pricing", headers={"Accept": "text/html"})
        ok(st == 404 and "Page not found" in b and 'content="noindex"' in b, "a browser on a path that is neither a page nor a resource gets the 404 page, not the API's 401")
        st, b, _ = raw(base, "GET", "/pricing")
        ok(st == 401, "an API client on an unknown path is still asked for a key")
        st, b, _ = raw(base, "GET", "/sales/orders", headers={"Accept": "text/html"})
        ok(st == 401, "a browser on an API path is still asked for a key")
        st, b, _ = raw(base, "GET", "/")
        ok('id="co-menu"' in b and 'href="/why"' in b and 'href="/cost"' in b and 'href="/for-companies"' in b, "landing: the For companies menu lists the hub")
        ok('id="extend"' in b and b.count('href="/prompts#prompt-') >= 6 + 10 and "one prompt away" in b, "landing: the customisation section shows popular prompts from the library")
        ok('id="ext-menu"' in b and 'href="/prompts"' in b and 'href="/prompts?category=Sales"' in b and 'href="/prompts#prompt-gdpr"' in b, "landing: the Extensions menu links the prompt library")
        st, b, _ = raw(base, "GET", "/sitemap.xml")
        ok("<loc>https://e2e.test/why</loc>" in b and "<loc>https://e2e.test/cost</loc>" in b, "sitemap.xml lists the hub")
        st, b, _ = raw(base, "GET", "/llms.txt")
        ok("## For companies" in b and "/cost" in b, "llms.txt lists the hub")
        st, b, _ = raw(base, "GET", "/cost")
        ok('<form class="hub-cost" data-cost' in b and '<output name="alt_total"' in b and '<output name="sor_peak"' in b and '<output name="sor_total">£ ' in b
           and 'name="kickoff"' in b and 'name="monthly"' in b, "the cost page carries its worked example and comparator in the HTML")
        # the contact form: JSON (the page's script), a refusal naming its field, the honeypot, the plain form post, the caps
        hdr = {"Content-Type": "application/json", "Accept": "application/json"}
        st, b, _ = raw(base, "POST", "/contact", {"name": "Eva Owner", "email": "eva@e2e.test", "company_name": "Eva BV", "seats": "30", "message": "We run on spreadsheets.", "page": "/why", "lang": "en"}, headers=hdr)
        ok(st == 200 and json.loads(b)["received"] is True, "contact: a JSON enquiry is received")
        ok(psql("select count(*) from crm.lead where email = 'eva@e2e.test' and source = 'hub' and company_id = 1") == "1", "contact: it is a lead of the site's company")
        st, b, _ = raw(base, "POST", "/contact", {"name": "Eva Owner", "email": "not-an-address", "message": "hello"}, headers=hdr)
        ok(st == 422 and json.loads(b)["code"] == "email_invalid" and json.loads(b)["field"] == "email", "contact: a bad address is refused naming the field")
        st, b, _ = raw(base, "POST", "/contact", {"name": "Bot", "email": "bot@e2e.test", "message": "spam", "website": "http://spam"}, headers=hdr)
        ok(st == 200 and psql("select count(*) from crm.lead where email = 'bot@e2e.test'") == "0", "contact: the honeypot answers yes and writes nothing")
        st, b, hd = raw(base, "POST", "/contact", "name=Form+Poster&email=form%40e2e.test&message=plain+post&page=%2Fcontact&lang=en", headers={"Content-Type": "application/x-www-form-urlencoded", "Accept": "text/html"}, follow=False)
        ok(st == 303 and hd.get("Location", "").endswith("/contact?sent=1"), "contact: a form post without a script is redirected back with sent=1")
        st, b, _ = raw(base, "GET", "/contact?sent=1")
        ok(st == 200 and 'id="contact-sent"' in b and 'id="contact-sent" hidden' not in b, "contact: the page then shows the thanks line")
        for n in range(2):
            raw(base, "POST", "/contact", {"name": "Eva Owner", "email": "eva@e2e.test", "message": f"again {n}"}, headers=hdr)
        st, b, _ = raw(base, "POST", "/contact", {"name": "Eva Owner", "email": "eva@e2e.test", "message": "once more"}, headers=hdr)
        ok(st == 422 and json.loads(b)["code"] == "too_many_messages", "contact: the fourth message from one address in an hour is refused")
        st, b, hd = raw(base, "POST", "/contact", {"name": "Someone", "email": "x@e2e.test", "message": "over the limit"}, headers=hdr)
        ok(st == 429 and hd.get("Retry-After"), "contact: the gateway's limit per address answers 429 with Retry-After")
        st, b, _ = raw(base, "GET", "/")
        ok("open-source" in b and 'codeRepository' in b, "the landing page says open-source and names the repository in its structured data")
        st, b, hd = raw(base, "GET", "/", host="shop.e2e.test")
        ok("script-src 'none'" in hd.get("Content-Security-Policy", "") and "E2E Shop" in b, "public demo: the storefront host gets the storefront, from the same service")
        st, b, _ = raw(base, "GET", "/sales/sales_orders", key=showroom_key, host="shop.e2e.test")
        ok(st == 404, "public demo: the storefront host does not expose the API")
        st, b, hd = raw(base, "GET", "/", host="shop.e2e.test")
        ok(not hd.get("Strict-Transport-Security"), "public demo: no HSTS on the storefront while its cookies are not secure (SORLEAN_SITE_SECURE=0 here)")
        st, b, hd = raw(base, "GET", "/health")
        ok(hd.get("Strict-Transport-Security"), "public demo: HSTS on the gateway (https base address)")
        st, b, _ = raw(base, "POST", "/auth/signin", {"email": "someone@example.com"})
        ok(st == 503 and json.loads(b)["code"] == "signin_not_configured", "a public address with no mail provider refuses to pretend a link was sent")
        for _ in range(60):
            if psql("select last_run_at is not null from core.job where name = 'core.purge_trash'") == "t":
                break
            time.sleep(0.25)
        ok(psql("select last_status from core.job where name = 'core.purge_trash'") == "ok", "public demo: the job ticker runs due jobs on the owner connection")
        # It Is Alive: the living company is born, its team works, its seats only watch
        alive = {}
        for _ in range(120):
            st, b, _ = raw(base, "GET", "/demo/alive")
            alive = json.loads(b) if st == 200 else {}
            if alive.get("running") and len(alive.get("steps", [])) >= 3:
                break
            time.sleep(0.5)
        ok(alive.get("running") and len(alive.get("team", [])) == 7, f"alive: the living company is born with its team of seven ({str(alive)[:200]})")
        ok(len(alive.get("steps", [])) >= 3 and all(x["user_id"] for x in alive["steps"]), "alive: the team takes steps, each done by one of them")
        cid = alive["company"]["id"]
        ok(psql(f"select count(*) > 0 from core.audit_log a join core.app_user u on u.id = a.user_id where a.company_id = {cid} and u.company_id = {cid} and a.at > now() - interval '5 minutes'") == "t",
           "alive: their changes are in the audit trail, under their own users")
        seat = next(x for x in alive["seats"] if x["login"].endswith("_maria"))
        st, b, _ = raw(base, "GET", "/me", key=seat["key"])
        me = json.loads(b)
        ok(st == 200 and me["alive"] is True and me["showroom"] is True, "alive: a seat of the team is marked alive and read-only in /me")
        st, b, _ = raw(base, "POST", "/crm/leads", {"name": "Visitor lead"}, key=seat["key"])
        ok(st == 403 and json.loads(b)["code"] == "demo_showroom", "alive: the database refuses a watching visitor's writes (403 demo_showroom)")
        st, b, _ = raw(base, "POST", "/core/actions/notifications_since", {}, key=seat["key"])
        ok(st == 200 and "sales.%" in json.loads(b)["result"]["patterns"], "alive: a seat reads its notifications (read-only action), the head of sales hears about sales")
        st, b, _ = raw(base, "GET", "/demo/alive/world")
        w = json.loads(b)
        ok(st == 200 and len(w["map"]["scenery_actors"]) == 7 and all(a["id"].startswith("user:") for a in w["map"]["scenery_actors"]), "alive: the office has the team in it")
        st, b, _ = raw(base, "POST", "/demo/alive", {})
        ok(st == 405, "alive: the living company is watched, not changed (405)")
        # lending a hand: a writable seat for half an hour, whose writes say what caused them
        st, b, _ = raw(base, "POST", "/demo/alive/hand", {})
        hand = json.loads(b)
        ok(st == 201 and hand["key"] and hand["login"], "alive: a visitor gets a writable seat to lend a hand (201)")
        st, b, _ = raw(base, "GET", "/me", key=hand["key"])
        me = json.loads(b)
        ok(me["alive"] is True and me["guest"] is True and me["showroom"] is False, "alive: the helper is in the living company, and not read-only")
        st, b, _ = raw(base, "POST", "/crm/leads", {"name": "Helper lead"}, key=hand["key"])
        lead = json.loads(b)
        ok(st == 201, f"alive: the helper's writes go through ({st} {b[:200]})")
        ok(psql(f"select cause from core.audit_log where entity = 'crm.lead' and entity_id = {lead['id']} and operation = 'insert'") == "POST /crm/leads",
           "why: a change records the request that caused it")
        ok(psql(f"select count(*) > 0 from core.audit_log where company_id = {cid} and cause like 'team:%'") == "t", "why: the team's changes say which step made them")
        # the webhook inspector: a real webhook on the company, signed deliveries arriving back here
        st, b, _ = raw(base, "POST", "/demo/alive/webhook", {"topic": "nonsense"})
        ok(st == 422, "inspector: an unknown topic is refused (422)")
        st, b, _ = raw(base, "POST", "/demo/alive/webhook", {"topic": "%"})
        ins = json.loads(b)
        ok(st == 201 and ins["url"].endswith("/demo/hooks/" + ins["token"]), "inspector: registering one returns its address and secret")
        got = {}
        for _ in range(60):
            st, b, _ = raw(base, "GET", f"/demo/hooks/{ins['token']}")
            got = json.loads(b)
            if got.get("deliveries"):
                break
            time.sleep(0.5)
        d = (got.get("deliveries") or [None])[0]
        ok(d is not None, "inspector: the team's next events are delivered to it")
        import hmac as _hmac, hashlib as _hashlib
        sig = _hmac.new(ins["secret"].encode(), f"{d['headers']['x-sorlean-timestamp']}.".encode() + d["body"].encode(), _hashlib.sha256).hexdigest()
        ok(d["headers"]["x-sorlean-signature"] == "sha256=" + sig, "inspector: each delivery is signed with the inspector's secret")
        st, _, _ = raw(base, "POST", "/demo/hooks/not-a-token", {"x": 1})
        ok(st == 404, "inspector: unknown addresses receive nothing (404)")
        # ... or the visitor's own address: public only, whatever this server allows its own webhooks
        for bad in ("http://127.0.0.1:9/x", "http://10.0.0.5/hook", "ftp://example.com/x"):
            st, b, _ = raw(base, "POST", "/demo/alive/webhook", {"topic": "%", "url": bad})
            ok(st == 422 and json.loads(b)["code"] == "invalid_url", f"inspector: a visitor's address must be public http(s): {bad} refused")
        import socket as _socket
        try:
            _socket.getaddrinfo("example.com", 443)
            online = True
        except OSError:
            online = False
        if online:
            st, b, _ = raw(base, "POST", "/demo/alive/webhook", {"topic": "%", "url": "https://example.com/sorlean-e2e"})
            own = json.loads(b)
            ok(st == 201 and own["own"] is True and own["url"] == "https://example.com/sorlean-e2e", f"inspector: a public address of the visitor's own is registered as the webhook ({st} {b[:200]})")
            st, b, _ = raw(base, "GET", f"/demo/hooks/{own['token']}")
            ok(st == 200 and json.loads(b)["own"] is True, "inspector: and its page reports what was sent there")
    finally:
        srv.terminate()
        os.remove(seats)
        shutil.rmtree(head_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
