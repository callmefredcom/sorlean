#!/usr/bin/env python3
"""The web client in a browser, over the demo: what the SQL and API suites cannot see. Loads the demo business into a
scratch database, starts the gateway as erp_gateway with the demo's seats, and clicks through it with Playwright's
Chromium as the demo users: the sales manager of three companies sees which company each row belongs to, edits a
product and a price list (saved, still there after a reload), narrows the scope to one company and edits there, meets a
read-only screen with locks and no New button; the salesperson's products are read-only; the accountant edits a payment
term and opens the invoices board, where nothing reads "null"; and the company switcher is still there after navigating
with one company selected. Every console error, every response of 400 or above and every failed check fails the run.

    PGHOST=/tmp PGUSER=postgres .venv/bin/python tests/browser.py [dbname]      (default sorlean_browser; port 8779)
    needs: pip install playwright && python -m playwright install chromium
    SORLEAN_SHOTS=<dir> keeps a screenshot of every step there.
"""
import json, os, re, shutil, subprocess, sys, tempfile, time, urllib.request

from playwright.sync_api import sync_playwright

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DB = sys.argv[1] if len(sys.argv) > 1 else "sorlean_browser"
PORT = 8779
BASE = f"http://127.0.0.1:{PORT}"
SHOTS = os.environ.get("SORLEAN_SHOTS")
passed = 0
problems = []   # console errors and failed responses, with the step they happened in
step_name = "setup"


def ok(cond, msg):
    global passed
    if not cond:
        sys.exit(f"FAIL {msg}")
    passed += 1
    print(f"ok  {msg}")


SPEC_DIR = tempfile.mkdtemp(prefix="sorlean_browser_spec_")


# a front end as an add-on ships one: it takes its own seat, rehearses an action and shows what the database answers
HEAD_DIR = os.path.join(ROOT, "addons", "browser_head")
HEAD_FILES = {
    "showcase.json": json.dumps({"name": "Browser Head", "business": "A fixture", "rules": ["A note needs a text"], "adds": {"tables": 1, "actions": 2}}),
    "public/index.html": '<!doctype html><html lang="en"><meta charset="utf-8"><title>Browser head</title><link rel="icon" href="data:,">'
                         '<button id="go">Add an empty note</button><p id="answer"></p><script src="app.js" defer></script></html>',
    "public/app.js": """document.getElementById("go").addEventListener("click", async () => {
  const seat = (await (await fetch("/demo/users?showcase=browser_head")).json())[0];
  const r = await fetch("/extensions/custom/actions/note_add", { method: "POST", body: JSON.stringify({ body: "" }),
    headers: { Authorization: "Bearer " + seat.key, "Content-Type": "application/json", Prefer: "dry-run" } });
  document.getElementById("answer").textContent = r.status + " " + (await r.json()).code;
});
""",
}


def psql(sql):
    out = subprocess.run(["psql", "-d", DB, "-AtX", "-q", "-v", "ON_ERROR_STOP=1"], input=sql, capture_output=True, text=True)
    if out.returncode:
        sys.exit(f"psql: {out.stderr.strip()}")
    return out.stdout.strip()


def setup():
    """The demo business, exactly as demo.sh loads it, with a key for each seat the test takes."""
    subprocess.run([os.path.join(ROOT, "load.sh"), DB], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(["psql", "-q", "-d", DB, "-v", "ON_ERROR_STOP=1", "-f", os.path.join(ROOT, "demo", "seed.sql")], check=True, stdout=subprocess.DEVNULL)
    owner = f"host={os.environ.get('PGHOST', '/tmp')} dbname={DB} user={os.environ.get('PGUSER', 'postgres')}"
    subprocess.run([sys.executable, os.path.join(ROOT, "server", "bootstrap.py"), "demo-media"], check=True, env={**os.environ, "DATABASE_URL": owner}, stdout=subprocess.DEVNULL)
    psql("alter role erp_gateway password 'browser'")
    # an extension, as an installation's add-on adds one: the Custom screen shows it
    subprocess.run(["psql", "-q", "-d", DB, "-v", "ON_ERROR_STOP=1", "-f", os.path.join(ROOT, "tests", "extension_fixture.sql")], check=True, stdout=subprocess.DEVNULL)
    seats = psql("""
      select json_agg(json_build_object('login', u.login, 'name', p.name, 'kind', u.kind, 'description', '', 'key', core.api_key_create(u.id, 'browser test'),
               'roles', (select json_agg(r.code order by r.code) from core.user_role ur join core.role r on r.id = ur.role_id where ur.user_id = u.id)))
        from core.app_user u join core.party p on p.id = u.party_id where u.login in ('admin', 'maria', 'sam', 'alex', 'will', 'hana')""")
    # an add-on with a front end of its own (addons/<name>/public/), and the seat that front end takes
    psql("with p as (insert into core.party (name, kind, company_id) values ('Head Seat', 'person', 1) returning id), "
         "u as (insert into core.app_user (login, party_id, kind, company_id) select 'head.seat', id, 'internal', 1 from p returning id) "
         "insert into core.user_role (user_id, role_id) select u.id, r.id from u, core.role r where r.code in ('employee', 'sales_manager')")
    head_key = psql("select core.api_key_create((select id from core.app_user where login = 'head.seat'), 'browser test head')")
    seats = json.dumps(json.loads(seats) + [{"login": "head.seat", "name": "Head Seat", "kind": "internal", "description": "", "key": head_key, "showcase": "browser_head"}])
    os.makedirs(os.path.join(HEAD_DIR, "public"), exist_ok=True)
    for name, text in HEAD_FILES.items():
        with open(os.path.join(HEAD_DIR, name), "w") as f:
            f.write(text)
    fd, path = tempfile.mkstemp(prefix="sorlean_browser_", suffix=".json")
    with os.fdopen(fd, "w") as f:   # mode 600: these keys sign in as the demo users
        f.write(seats)
    return owner, path


def start_server(owner, keys):
    env = {**os.environ, "SORLEAN_PROVISION_DSN": owner, "SORLEAN_PUBLIC_SITE": "1"}   # the landing page's links are part of the click-through
    # the contract with the secured extension of the fixture, as a deployment generates it when it starts
    sys.path.insert(0, os.path.join(ROOT, "server"))
    import bootstrap
    os.environ["SORLEAN_SPEC_DIR"] = SPEC_DIR
    spec = bootstrap.instance_spec(owner)
    srv = subprocess.Popen([sys.executable, os.path.join(ROOT, "server", "sorlean_api.py"), "--port", str(PORT), "--spec", spec,
                            "--dsn", f"host=127.0.0.1 dbname={DB} user=erp_gateway password=browser", "--demo", keys],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env)
    for _ in range(100):
        try:
            urllib.request.urlopen(BASE + "/health"); return srv
        except Exception:
            if srv.poll() is not None:
                break
            time.sleep(0.2)
    sys.exit("server did not start: " + (srv.stdout.read() if srv.poll() is not None else ""))


# --------------------------------------------------------------------------------------------------- the browser side
ROWS = ".kcard[role=link], table tbody tr"
COMPANIES = ("Northwind Trading", "Northwind France SAS", "Northwind Trading UK Ltd")
SWITCHER = 'button[aria-label="Switch company"]'


def step(page, name):
    """Name the step for the problem log and keep a screenshot of the screen as it is."""
    global step_name
    step_name = name
    if SHOTS:
        os.makedirs(SHOTS, exist_ok=True)
        page.screenshot(path=os.path.join(SHOTS, f"{len(os.listdir(SHOTS)) + 1:02d}-{name.replace(' ', '-')}.png"))


def expected(url, status):
    """The client asks whether a living company runs (GET /demo/alive); this server runs none, and says so with a 404.
    Switching off a domain that holds entered records is refused once (422), and the Domains screen then asks. The
    add-on's front end trips a rule on purpose (422)."""
    return (status == 404 and url.endswith("/demo/alive")) or (status == 422 and url.endswith(("/core/actions/domain_deactivate", "/extensions/custom/actions/note_add")))


def watch(page):
    page.on("console", lambda m: problems.append(f"[{step_name}] console {m.type}: {m.text}")
            if m.type == "error" and not any(expected(m.location.get("url", ""), s) for s in (404, 422)) else None)
    page.on("pageerror", lambda e: problems.append(f"[{step_name}] page error: {e}"))
    page.on("response", lambda r: problems.append(f"[{step_name}] {r.status} {r.request.method} {r.url}")
            if r.status >= 400 and not expected(r.url, r.status) else None)


def sign_in(page, login, path):
    """The landing page's links: /app/signin?as=<login>&next=<path> signs in as that seat and opens the path."""
    page.goto(f"{BASE}/app/signin?as={login}&next={path}")
    page.wait_for_url(f"{BASE}{path}**")
    page.wait_for_selector(SWITCHER + ", main h1")


def rows(page):
    page.wait_for_selector(ROWS)
    return page.locator(ROWS)


def company_labelled(page):
    """How many rows name one of the demo's companies."""
    texts = page.locator(ROWS).all_inner_texts()
    return sum(1 for t in texts if any(c in t for c in COMPANIES))


def scope_to(page, company):
    """The company switcher: keep only the named company in scope."""
    page.click(SWITCHER)
    dialog = page.locator("[role=dialog]").last
    for box in dialog.locator("label.menu-item").all():
        want = box.inner_text().strip() == company
        if box.locator("input").is_checked() != want:
            box.locator("input").click()
    dialog.get_by_role("button", name="Apply").click()
    page.wait_for_selector(ROWS)


def edit_first(page, field, value):
    """Open the first row, change one field, save, reload: the value must be what was saved. Returns the record URL."""
    rows(page).first.click()
    page.wait_for_selector(f'input[id^="f-{field}-"]')
    box = page.locator(f'input[id^="f-{field}-"]').first
    ok(box.is_enabled(), f"{field} is editable here")
    box.fill(value)
    box.dispatch_event("input")
    with page.expect_response(lambda r: r.request.method == "PATCH" and r.status == 200, timeout=10000):
        page.get_by_role("region", name="Unsaved changes").get_by_role("button", name="Save").click()
    page.wait_for_timeout(300)
    url = page.url
    page.reload()
    page.wait_for_selector(f'input[id^="f-{field}-"]')
    ok(page.locator(f'input[id^="f-{field}-"]').first.input_value() == value, f"the saved {field} is there after a reload")
    return url


def read_only_record(page):
    """A record the user may read but not change: no editable field, a lock on at least one."""
    rows(page).first.click()
    page.wait_for_selector("main h1")
    page.wait_for_timeout(500)
    enabled = page.locator('main input[id^="f-"]:enabled, main textarea[id^="f-"]:enabled, main select[id^="f-"]:enabled').count()
    locks = page.locator("main span.cursor-help").count()
    ok(enabled == 0 and locks > 0, f"the record shows locks ({locks}) and no editable field")


def run(page):
    # --- maria: sales manager of three companies
    sign_in(page, "maria", "/app/r/catalog/products")
    step(page, "maria products all companies")
    ok(page.locator(SWITCHER).inner_text().strip().startswith("All companies"), "maria starts with all her companies in scope")
    n = rows(page).count()
    ok(n > 0 and company_labelled(page) == n, f"every one of the {n} rows says which company it belongs to")
    scope_to(page, "Northwind Trading")
    step(page, "maria products one company")
    ok(page.locator(SWITCHER).inner_text().strip().startswith("Northwind Trading"), "the switcher names the one company in scope")
    ok(company_labelled(page) == 0, "with one company in scope the rows drop the company line")
    one = rows(page).count()
    ok(0 < one <= n, f"and the list is the company's own ({one} of {n})")
    edit_first(page, "name", "Browser test product")
    step(page, "maria product edited")
    page.goto(f"{BASE}/app/r/catalog/price_lists")
    edit_first(page, "name", "Browser test price list")
    step(page, "maria price list edited")
    page.goto(f"{BASE}/app/r/catalog/products")
    scope_to(page, "Northwind France SAS")
    step(page, "maria products france")
    ok(page.locator(SWITCHER).inner_text().strip().startswith("Northwind France"), "the scope moves to the second company")
    edit_first(page, "name", "Produit test navigateur")
    step(page, "maria french product edited")
    page.goto(f"{BASE}/app/r/accounting/payment_terms")
    scope_to(page, "Northwind Trading")   # the subsidiaries have none of their own
    step(page, "maria payment terms")
    ok(page.get_by_role("button", name="New payment term").count() == 0, "a sales manager gets no New button on payment terms")
    read_only_record(page)
    step(page, "maria payment term read-only")
    # the switcher is still there, and still works, after navigating with one company selected
    page.goto(f"{BASE}/app/r/sales/sales_orders")
    page.wait_for_selector(ROWS)
    ok(page.locator(SWITCHER).count() == 1 and page.locator(SWITCHER).inner_text().strip().startswith("Northwind Trading"),
       "after navigating, the switcher is still there and still shows the chosen company")
    page.click(SWITCHER)
    ok(page.locator("[role=dialog] label.menu-item").count() == 3, "and it still opens on the three companies")
    page.keyboard.press("Escape")
    step(page, "maria orders switcher")

    # --- sam: a salesperson reads products
    sign_in(page, "sam", "/app/r/catalog/products")
    page.wait_for_selector(ROWS)
    step(page, "sam products")
    ok(page.get_by_role("button", name="New product").count() == 0, "a salesperson gets no New button on products")
    read_only_record(page)
    step(page, "sam product read-only")

    # --- alex: the accountant keeps payment terms
    sign_in(page, "alex", "/app/r/accounting/payment_terms")
    page.wait_for_selector(ROWS)
    step(page, "alex payment terms")
    ok(page.get_by_role("button", name="New payment term").count() == 1, "the accountant may add a payment term")
    edit_first(page, "name", "Browser test term")
    step(page, "alex payment term edited")
    # the invoices board: tiles and aging columns, and no word the client wrote by mistake (a null child once showed as "null")
    page.goto(f"{BASE}/app/r/accounting/journal_entries?view=invoices")
    page.wait_for_selector(ROWS)
    step(page, "alex invoices board")
    ok(page.get_by_text("Outstanding", exact=True).count() == 1, "the invoices board shows its Outstanding tile")
    stray = page.locator("main").evaluate("""el => {
      const w = document.createTreeWalker(el, NodeFilter.SHOW_TEXT); const found = [];
      while (w.nextNode()) if (["null", "undefined", "NaN"].includes(w.currentNode.textContent.trim())) found.push(w.currentNode.textContent.trim());
      return found; }""")
    ok(not stray, f"nothing on the board reads null, undefined or NaN ({stray})")
    # a posted invoice's actions menu: an action with a [label: …] shows it, not its humanised function name
    inv = psql("select id from accounting.journal_entry where type = 'customer_invoice' and state = 'posted' order by id limit 1")
    page.goto(f"{BASE}/app/r/accounting/journal_entries/{inv}")
    page.wait_for_selector('button[aria-label="More actions"]')
    page.locator('button[aria-label="More actions"]').click()
    page.wait_for_selector("[role=menu] [role=menuitem]")
    items = [t.strip().split("\n")[0] for t in page.locator("[role=menu] [role=menuitem]").all_inner_texts()]
    step(page, "alex invoice actions menu")
    ok("E-invoice (Peppol)" in items and "E-invoice (Factur-X)" in items and not any(i.startswith("Einvoice") for i in items),
       f"the e-invoice actions are named by their label in the menu ({items})")
    page.keyboard.press("Escape")

    # --- Insights: a shared board of maria's, with a filter, opened by maria then by sam, on a phone in dark mode
    board = psql("""
      with q as (insert into core.insight_question (title, prompt, sql_text, chart, params, is_shared, owner_id, company_id)
                 select 'Orders by state', 'How many orders per state?', 'select state, count(*) as n from sales.sales_order where created_at >= :since group by state order by 2 desc',
                        '{"type": "bar", "x": "state", "y": "n"}', '[{"name": "since", "kind": "date", "default": "-5y"}]', true, u.id, u.company_id
                   from core.app_user u where u.login = 'maria' returning id, owner_id, company_id),
           b as (insert into core.insight_board (title, description, is_shared, owner_id, company_id) select 'Browser review', 'Orders at a glance', true, owner_id, company_id from q returning id),
           f as (insert into core.insight_board_filter (board_id, name, label, kind, default_value) select id, 'since', 'Since', 'date', '-5y' from b),
           c as (insert into core.insight_board_card (board_id, question_id, width, param_map) select b.id, q.id, 2, '{"since": "filter:since"}' from b, q)
      select b.id from b""")
    sign_in(page, "maria", "/app/insights")
    page.wait_for_selector(f'a[href="/app/insights/boards/{board}"]')
    step(page, "maria insights boards")
    ok(page.get_by_text("Browser review", exact=True).count() == 1, "insights: maria finds her shared board in the list")
    page.goto(f"{BASE}/app/insights/boards/{board}")
    page.wait_for_selector("[data-card] svg")
    step(page, "maria insights board")
    ok(page.locator("[data-card]").count() == 1 and page.get_by_role("button", name="Edit layout").count() == 1,
       "insights: the board draws its card as a chart, and its owner may edit the layout")
    page.get_by_label("Since").fill("start_of_year")
    page.get_by_role("button", name="Apply").click()
    page.wait_for_url("**since=start_of_year**")
    page.wait_for_selector("[data-card]")
    step(page, "maria insights board filtered")
    ok("since=start_of_year" in page.url, "insights: a filter applies to every card and stays in the address")
    page.set_viewport_size({"width": 390, "height": 844})
    page.evaluate("document.documentElement.classList.add('dark')")
    page.wait_for_timeout(200)
    step(page, "maria insights board phone dark")
    ok(page.evaluate("document.documentElement.scrollWidth") <= 390, "insights: the board fits a 390 px screen in dark mode, nothing scrolls sideways")
    page.evaluate("document.documentElement.classList.remove('dark')")
    page.set_viewport_size({"width": 1280, "height": 900})
    sign_in(page, "sam", f"/app/insights/boards/{board}")
    page.wait_for_selector("[data-card]")
    step(page, "sam insights board")
    ok(page.get_by_role("button", name="Edit layout").count() == 0 and page.get_by_role("button", name="Subscribe").count() == 1,
       "insights: a salesperson opens the shared board, may subscribe to it, but not change it")
    # an answer in the assistant (staged as the conversation, no model needed) is saved as a question
    sign_in(page, "maria", "/app/insights")
    page.evaluate("""sessionStorage.setItem('sorlean.assistant.thread', JSON.stringify([{role: 'user', text: 'Orders per state'},
      {role: 'assistant', data: {question: 'Orders per state', title: 'Orders per state', sql: 'select state, count(*) as n from sales.sales_order group by state',
       chart: {type: 'bar', x: 'state', y: 'n'}, columns: ['state', 'n'], rows: [{state: 'sale', n: 3}], kinds: {}, links: {}, answer: 'Three orders.', followups: [], ms: 5}}]))""")
    page.goto(f"{BASE}/app/assistant")
    page.wait_for_selector("[data-insight-actions]")
    page.locator("[data-insight-actions]").get_by_role("button", name="Save").click()
    page.get_by_role("button", name="Save question").click()
    page.wait_for_selector("[data-insight-actions] a[href^='/app/insights/questions/']")
    step(page, "maria assistant answer saved")
    ok(psql("select count(*) from core.insight_question where title = 'Orders per state' and prompt = 'Orders per state'") == "1",
       "insights: Save under an answer keeps it as a question, with the words it was asked in")
    # the design system page: tokens read from the shipped stylesheet, snippets that match their previews, copy, toast, modal
    page.context.grant_permissions(["clipboard-read", "clipboard-write"])
    page.goto(f"{BASE}/design-system")
    page.wait_for_selector("[data-token]")
    step(page, "design system")
    ok(page.locator("[data-token]").count() == 12 and page.locator("[data-token] .font-mono.text-2xs").first.inner_text().startswith("#"),
       "design system: all twelve colour tokens are read from app.css, light and dark")
    ok(page.locator("[data-type='text-sm'] .tabular-nums").inner_text() == "13px / 20px", "design system: a type size shows what the stylesheet measures")
    ok('class="btn btn-primary">Confirm order</button>' in page.locator("#buttons pre").inner_text(), "design system: a component's snippet is its preview's HTML")
    page.locator("#buttons").get_by_role("button", name="Copy").click()
    ok("btn-primary" in page.evaluate("navigator.clipboard.readText()"), "design system: Copy puts the snippet on the clipboard")
    page.locator("#copy-agents").click()
    page.locator("#toasts").get_by_text("Design system copied as Markdown").wait_for()
    doc = page.evaluate("navigator.clipboard.readText()")
    ok(doc.startswith("# SORlean design system") and "Never use alert()" in doc and "| --accent | Primary actions, links, focus rings | bg-accent | #4f46e5 | #818cf8 |" in doc
       and "| text-sm | 13px / 20px |" in doc and 'class="btn btn-primary">Confirm order</button>' in doc and "### Modals and confirmations" in doc and "chevronDown" in doc,
       "design system: Copy for agents hands over the rules, the tokens, the measured sizes, every component and the icons as one Markdown document")
    page.locator("#toast").get_by_role("button", name="Success").click()
    page.locator("#toasts").get_by_text("Order confirmed").wait_for()
    ok(True, "design system: the toast example shows a toast")
    page.get_by_role("button", name="Delete draft…").click()
    page.wait_for_selector("[role=dialog]")
    step(page, "design system confirm")
    page.keyboard.press("Escape")
    ok(page.locator("[role=dialog]").count() == 0, "design system: the confirmation is a modal that Escape closes")
    page.set_viewport_size({"width": 390, "height": 844})
    page.evaluate("document.documentElement.classList.add('dark')")
    page.wait_for_timeout(200)
    step(page, "design system phone dark")
    ok(page.evaluate("document.documentElement.scrollWidth") <= 390, "design system: the page fits a 390 px screen in dark mode, nothing scrolls sideways")
    page.evaluate("document.documentElement.classList.remove('dark')")
    page.set_viewport_size({"width": 1280, "height": 900})

    # --- maria: what the installation adds to SORlean (the extension of tests/extension_fixture.sql)
    sign_in(page, "maria", "/app/extensions")
    page.wait_for_selector('[data-extension="custom"]')
    step(page, "maria custom")
    ok(page.locator('nav a[href="/app/extensions"]').count() == 1, "the sidebar offers Custom on an installation with an extension")
    ok(page.locator('[data-extension-action]').count() == 2 and page.locator('[data-extension-table="custom.note"]').count() == 1,
       "the screen lists the extension's two actions and its table")
    page.click('[data-extension-action="custom.note_add"]')
    page.fill('[role="dialog"] [id^="f-body-"]', "A note from the browser")
    page.click('[role="dialog"] button:has-text("Run")')
    page.wait_for_selector('[data-extension-result]:not([hidden])')
    step(page, "maria custom action result")
    ok(page.locator('[data-extension-result]').inner_text().split()[-1].isdigit(), "an extension's action runs from a form built from its arguments and shows its result")
    page.click('[role="dialog"] button:has-text("Close")')
    page.wait_for_selector('[data-extension-table="custom.note"] td:has-text("A note from the browser")')
    ok(True, "and the extension's table shows the new row")
    ok(page.locator('[data-extension-table="custom.note"] tbody tr[tabindex]').count() == 0,
       "rows without a record screen stay out of the tab order")
    page.set_viewport_size({"width": 390, "height": 844})
    page.evaluate("document.documentElement.classList.add('dark')")
    page.wait_for_timeout(200)
    step(page, "maria custom phone dark")
    ok(page.evaluate("document.documentElement.scrollWidth") <= 390, "the Custom screen fits a 390 px screen in dark mode, nothing scrolls sideways")
    page.evaluate("document.documentElement.classList.remove('dark')")
    page.set_viewport_size({"width": 1280, "height": 900})
    ok(page.locator('[data-extension="workshop"]').count() == 0, "an extension SORlean secures is not shown to a role without a grant on it")

    # --- admin: the extension SORlean's conventions secure (workshop): who may use it, then its table as a list to create and change rows
    sign_in(page, "admin", "/app/extensions")
    page.wait_for_selector('[data-extension-access="workshop.sales_manager"]')
    step(page, "admin custom access")
    ok(page.locator('[data-extension-open="workshop.job"]').get_attribute("href") == "/app/r/workshop/jobs", "a secured table opens as a list")
    with page.expect_response(lambda r: r.request.method == "POST" and "/core/role_grants" in r.url and r.status == 201, timeout=10000):
        page.select_option('[data-extension-access="workshop.sales_manager"]', "read")
    page.wait_for_selector('[data-extension-access="workshop.sales_manager"]:enabled')
    ok(psql("select level from core.role_grant g join core.role r on r.id = g.role_id where r.code = 'sales_manager' and g.domain = 'workshop'") == "read",
       "an administrator gives a role read access to the extension from the Custom screen")
    page.click('[data-extension-action="workshop.job_close"]')
    page.wait_for_selector('[role="dialog"] [id^="f-job_id-"]')
    step(page, "admin custom action picker")
    ok(page.locator('[role="dialog"] input[type="number"]').count() == 0, "an action's argument that names a record is a record picker, not a number to type")
    page.click('[role="dialog"] button:has-text("Close")')
    page.click('[data-extension-open="workshop.job"]')
    page.wait_for_url(f"{BASE}/app/r/workshop/jobs**")
    page.get_by_role("button", name=re.compile("^New")).first.click()
    page.wait_for_selector('[role="dialog"] [id^="f-title-"]')
    page.fill('[role="dialog"] [id^="f-title-"]', "Fit the new blade")
    step(page, "admin workshop new job")
    with page.expect_response(lambda r: r.request.method == "POST" and r.url.endswith("/workshop/jobs") and r.status == 201, timeout=10000):
        page.locator('[role="dialog"] button.btn-primary').click()
    page.wait_for_url(re.compile(r"/app/r/workshop/jobs/\d+"))
    page.wait_for_selector('input[id^="f-title-"]')
    page.wait_for_timeout(800)
    job_url = page.url
    step(page, "admin workshop job record")
    ok(page.locator('input[id^="f-title-"]').first.input_value() == "Fit the new blade", "a row of the extension is created from the list's form and opens as a record")
    page.get_by_role("button", name="More actions").click()
    item = page.locator('[role="menu"] >> text=/close/i').first
    item.wait_for()
    step(page, "admin workshop job actions")
    item.click()
    with page.expect_response(lambda r: r.request.method == "POST" and r.url.endswith("/workshop/actions/job_close") and r.status == 200, timeout=10000):
        page.locator('[role="dialog"] button.btn-primary').click()
    page.wait_for_selector('main :text("Done")')
    ok(psql("select state from workshop.job where title = 'Fit the new blade'") == "done", "the record's menu runs the extension's action, which moves its state")
    page.set_viewport_size({"width": 390, "height": 844})
    page.evaluate("document.documentElement.classList.add('dark')")
    page.wait_for_timeout(200)
    step(page, "admin workshop job phone dark")
    ok(page.evaluate("document.documentElement.scrollWidth") <= 390, "the extension's record fits a 390 px screen in dark mode")
    page.evaluate("document.documentElement.classList.remove('dark')")
    page.set_viewport_size({"width": 1280, "height": 900})
    # --- admin: the installation's domains (sql/37_domains.sql): manufacturing switched off leaves the sidebar, then comes back
    page.goto(f"{BASE}/app/domains")
    page.wait_for_selector('[data-domain="mfg"][data-active="true"]')
    step(page, "admin domains")
    ok(page.locator("[data-domain]").count() == 14 and page.locator('[data-domain-switch="core"]').count() == 0 and page.locator('nav a[href="/app/floor"]').count() == 1,
       "the Domains screen lists every domain, offers no switch for the platform's own, and the sidebar shows the plant floor")
    page.click('[data-domain-switch="mfg"]')
    page.locator('[role="dialog"] button:has-text("Switch off")').click()
    page.wait_for_selector('[data-domain="mfg"][data-active="false"], [role="dialog"] button:has-text("Hide them and switch off")')
    if page.locator('[role="dialog"] button:has-text("Hide them and switch off")').count():   # the demo's production orders were entered by its users
        step(page, "admin domains holds records")
        page.locator('[role="dialog"] button:has-text("Hide them and switch off")').click()
    page.wait_for_selector('[data-domain="mfg"][data-active="false"]')
    step(page, "admin domains mfg off")
    ok(psql("select is_active from core.domain where code = 'mfg'") == "f" and page.locator('nav a[href="/app/floor"]').count() == 0,
       "an administrator switches manufacturing off from the Domains screen, and its entry leaves the sidebar")
    page.set_viewport_size({"width": 390, "height": 844})
    page.evaluate("document.documentElement.classList.add('dark')")
    page.wait_for_timeout(200)
    step(page, "admin domains phone dark")
    ok(page.evaluate("document.documentElement.scrollWidth") <= 390, "the Domains screen fits a 390 px screen in dark mode")
    page.evaluate("document.documentElement.classList.remove('dark')")
    page.set_viewport_size({"width": 1280, "height": 900})
    page.click('[data-domain-switch="mfg"]')
    page.wait_for_selector('[data-domain="mfg"][data-active="true"]')
    ok(psql("select is_active from core.domain where code = 'mfg'") == "t" and page.locator('nav a[href="/app/floor"]').count() == 1,
       "switched on again, it is back in the sidebar")
    # --- maria, a sales manager, now reads it
    sign_in(page, "maria", "/app/extensions")
    page.wait_for_selector('[data-extension-table="workshop.job"] td:has-text("Fit the new blade")')
    step(page, "maria workshop read")
    ok(page.locator('[data-extension-access-card]').count() == 0, "with read access the role sees the extension's rows, and not who may use it")
    job = page.locator('[data-extension-table="workshop.job"] tbody tr').filter(has_text="Fit the new blade")
    job.locator("td").first.click()
    page.wait_for_url(job_url)
    ok(page.url == job_url, "clicking a Custom table cell opens that record for a reader")
    page.go_back()
    job.press("Enter")
    page.wait_for_url(job_url)
    ok(page.url == job_url, "Enter on the Custom row opens the same record")

    # --- a visitor: the showcase page lists the add-on's front end, which opens and rehearses an action
    page.set_viewport_size({"width": 390, "height": 844})
    page.goto(f"{BASE}/")
    page.locator('#showcase a[href="/showcase"]').click()
    page.wait_for_url(f"{BASE}/showcase")
    ok(True, "on a phone, the landing page's showcase section opens the showcase")
    page.set_viewport_size({"width": 1280, "height": 900})
    page.wait_for_selector('#cards .card')
    step(page, "showcase")
    card = page.locator('#cards .card').filter(has_text="Browser Head")
    ok(card.count() == 1 and "1 table · 2 actions" in card.inner_text(), "the showcase page has a card for each front end the installation serves, with what it adds")
    page.set_viewport_size({"width": 390, "height": 844})
    page.wait_for_timeout(200)
    step(page, "showcase phone")
    ok(page.evaluate("document.documentElement.scrollWidth") <= 390, "the showcase page fits a 390 px screen")
    page.set_viewport_size({"width": 1280, "height": 900})
    card.locator('a:has-text("Open it")').click()
    page.wait_for_url(f"{BASE}/heads/browser_head/")
    notes = psql("select count(*) from custom.note")
    page.click("#go")
    page.wait_for_selector('#answer:has-text("note_empty")')
    step(page, "head refusal")
    ok(page.inner_text("#answer") == "422 note_empty", "an add-on's front end, served at /heads/<name>/, rehearses an action as its own seat and shows the rule's refusal")
    ok(psql("select count(*) from custom.note") == notes, "and the rehearsal left nothing behind")


def main():
    owner, keys = setup()
    srv = start_server(owner, keys)
    try:
        with sync_playwright() as p:
            browser = p.chromium.launch()
            page = browser.new_page(viewport={"width": 1280, "height": 900})
            watch(page)
            try:
                run(page)
            except Exception:
                step(page, "failed")   # the screen as it was, when screenshots are kept
                raise
            finally:
                browser.close()
    finally:
        srv.terminate()
        os.unlink(keys)
        shutil.rmtree(SPEC_DIR, ignore_errors=True)
        shutil.rmtree(HEAD_DIR, ignore_errors=True)
    if problems:
        print("\n".join(problems))
        sys.exit(f"FAIL {len(problems)} console errors or failed responses")
    print(f"browser: {passed} checks passed, no console error, no response of 400 or above")


if __name__ == "__main__":
    main()
