#!/usr/bin/env python3
"""Measure every figure the landing page, the README and the Help Docs quote, and write the measured value in.

Nothing is typed by hand: the schema figures come from the catalog of a scratch database loaded with the same SQL a
deploy loads, the API figures from tools/gen_openapi.py run against it, the demo figures from the demo data read as
each demo user (row security included), and the test figures from the suites. ./test.sh runs this after a clean pass,
so an iteration that adds a table, an action or an assertion also updates every sentence that counts them. The contract
it generates replaces openapi/ when it differs, so /openapi.json, /api-spec and the per-domain specs follow the schema.

Usage:  PGHOST=/tmp PGUSER=postgres python3 tools/gen_stats.py <scratch_db> <sql_assertions>
        (the scratch database is recreated; <sql_assertions> is the number of passing assertions test.sh counted)
Output: the phrases in PLACES rewritten in place, client/public/js/stats.js for the landing page's schema scene,
        client/public/capabilities.json (what is implemented, for agents: served at /capabilities.json) and openapi/
        regenerated when the schema changed it (check it with python3 tools/contract_check.py before committing).
A phrase that is no longer in its file stops the run: when the copy is reworded, reword its entry in PLACES too.
"""
import filecmp, json, os, re, shutil, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DB, SQL_ASSERTIONS = sys.argv[1], int(sys.argv[2])
NORTHWIND = "Northwind Trading"   # the demo's parent company, which the landing page describes


def psql(query, db=DB):
    out = subprocess.run(["psql", "-d", db, "-AtX", "-q", "-v", "ON_ERROR_STOP=1"], input=query, capture_output=True, text=True)
    if out.returncode:
        sys.exit(f"gen_stats: {out.stderr.strip()}")
    return out.stdout.strip()


def load():
    """The scratch database: the schema, then the demo, exactly as ./demo.sh loads them."""
    for cmd in (["sh", os.path.join(ROOT, "load.sh"), DB], ["psql", "-q", "-v", "ON_ERROR_STOP=1", "-d", DB, "-f", os.path.join(ROOT, "demo", "seed.sql")]):
        out = subprocess.run(cmd, capture_output=True, text=True, cwd=ROOT)
        if out.returncode:
            sys.exit(f"gen_stats: {' '.join(cmd[:2])} failed\n{out.stdout}{out.stderr}")


def api():
    """Paths, operations and actions, from the contract generated off the scratch database; the generated files replace
    the committed ones in openapi/ that differ (a fresh load with the demo gives the committed contract byte for byte)."""
    with tempfile.TemporaryDirectory() as out:
        res = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "gen_openapi.py"), DB, out], capture_output=True, text=True)
        if res.returncode:
            sys.exit(f"gen_stats: gen_openapi failed\n{res.stderr}")
        m = re.search(r"(\d+) paths, (\d+) operations, \d+ schemas, (\d+) actions", res.stdout)
        names = sorted(f[:-5] for f in os.listdir(os.path.join(out, "domains")) if f.endswith(".yaml"))
        contract = sync_contract(out)
    return {"paths": int(m[1]), "operations": int(m[2]), "actions": int(m[3]), "domains": len(names)}, names, contract


def sync_contract(out):
    """Copy the generated contract over openapi/, file by file, and remove domain specs no longer generated. Returns the
    paths it changed."""
    dest, changed = os.path.join(ROOT, "openapi"), []
    fresh = {os.path.relpath(os.path.join(d, f), out) for d, _, fs in os.walk(out) for f in fs}
    for rel in sorted(fresh):
        target = os.path.join(dest, rel)
        if not os.path.exists(target) or not filecmp.cmp(os.path.join(out, rel), target, shallow=False):
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copyfile(os.path.join(out, rel), target)
            changed.append("openapi/" + rel)
    for f in os.listdir(os.path.join(dest, "domains")):
        if f.endswith(".yaml") and os.path.join("domains", f) not in fresh:
            os.remove(os.path.join(dest, "domains", f))
            changed.append("openapi/domains/" + f)
    return changed


def schema(domains):
    """Catalog figures over the API's domains (the demo schema is tooling, not product)."""
    names = "array[" + ",".join(f"'{d}'" for d in domains) + "]"
    row = json.loads(psql(f"""
      with rel as (select c.oid, c.relkind, n.nspname, c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
                    where n.nspname = any({names}))
      select json_build_object(
        'tables', (select count(*) from rel where relkind in ('r', 'p')),
        'views', (select count(*) from rel where relkind in ('v', 'm')),
        'columns', (select count(*) from pg_attribute a join rel on rel.oid = a.attrelid where rel.relkind in ('r', 'p') and a.attnum > 0 and not a.attisdropped),
        'policies', (select count(*) from pg_policies where schemaname = any({names})),
        'countries', (select count(*) from core.country),
        'currencies', (select count(*) from core.currency),
        'languages', (select count(*) from core.language),
        'party_refs', (select count(distinct k.conrelid) from pg_constraint k join rel on rel.oid = k.conrelid
                        where k.contype = 'f' and k.confrelid = 'core.party'::regclass),
        'domain_tables', (select json_object_agg(nspname, n order by nspname) from (select nspname, count(*) n from rel where relkind in ('r', 'p') group by 1) d),
        'table_columns', (select json_object_agg(nspname || '.' || relname, n order by nspname, relname) from (
                           select rel.nspname, rel.relname, count(*) n from rel join pg_attribute a on a.attrelid = rel.oid
                            where rel.relkind in ('r', 'p') and a.attnum > 0 and not a.attisdropped group by 1, 2) t))"""))
    return row


def demo():
    """The demo's figures, counted as each demo user sees them: the app's default scope is all of the user's companies."""
    co = f"(select id from core.company where name = '{NORTHWIND}')"
    out = json.loads(psql(f"""
      select json_build_object(
        'customers_suppliers', (select count(*) from core.party where company_id = {co} and kind = 'company' and (is_customer or is_supplier)
                                  and id not in (select party_id from core.company)),
        'orders', (select count(*) from sales.sales_order where company_id = {co}),
        'employees', (select count(*) from hr.employee where company_id = {co} and active),
        'projects', (select count(*) from project.project where company_id = {co}),
        'companies', (select count(*) from core.company),
        'demo_users', (select count(*) from core.app_user where kind <> 'public'))"""))   # the storefront's user signs nobody in
    seen = {
        "maria": "json_build_object('orders', (select count(*) from sales.sales_order), 'leads', (select count(*) from crm.lead))",
        "sam": "json_build_object('orders', (select count(*) from sales.sales_order), 'leads', (select count(*) from crm.lead))",
        "hana": "json_build_object('contracts', (select count(*) from hr.contract))",
        "globex": "json_build_object('orders', (select count(*) from sales.sales_order), "
                  "'invoices', (select count(*) from accounting.journal_entry where type = 'customer_invoice'))",
    }
    for login, expr in seen.items():
        res = json.loads(psql(f"""
          select set_config('app.user_id', u.id::text, false),
                 set_config('app.company_ids', (select string_agg(company_id::text, ',') from core.user_company where user_id = u.id), false)
            from core.app_user u where u.login = '{login}' \\g /dev/null
          select core.request_role() as role \\gset
          set role :role;
          select {expr};"""))
        out.update({f"{login}_{k}": v for k, v in res.items()})
    return out


def repo():
    with open(os.path.join(ROOT, "tests", "e2e_api.py")) as f:
        checks = len(re.findall(r"\bok\(", f.read())) - 1   # every call of ok(), less its definition
    with open(os.path.join(ROOT, "server", "sorlean_api.py")) as f:
        code = sum(1 for line in f if line.strip() and not line.strip().startswith("#"))
    with open(os.path.join(ROOT, "client", "public", "landing.html"), encoding="utf-8") as f:
        page = f.read()
    try_it = page[page.index('id="try"'):page.index('id="how"')]
    scenarios = try_it.count("<h3") - 1   # every card but the last, which is the API rather than a scenario
    return {"api_checks": checks, "scenarios": scenarios, "gateway_lines": round(code / 50) * 50, "sql_assertions": SQL_ASSERTIONS}


# --------------------------------------------------------------------- where each figure is quoted
# (file, phrase): {name} is a measured figure, the rest must match the file word for word.
_N = 'whitespace-nowrap">'
_SUB = '</span><span class="block text-xs text-ink-3">'
PLACES = [
    ("client/public/landing.html", f"{_N}{{tables}}{_SUB}plus {{views}} views"),
    ("client/public/landing.html", f"{_N}{{columns}}{_SUB}typed"),
    ("client/public/landing.html", f"{_N}{{actions}}{_SUB}SQL functions"),
    ("client/public/landing.html", f"{_N}{{operations}}{_SUB}generated"),
    ("client/public/landing.html", f"{_N}~{{gateway_lines}}{_SUB}generic lines"),
    ("client/public/landing.html", "Try the {scenarios} scenarios"),
    ("client/public/landing.html", "{demo_users} demo users, {companies} companies and a year"),
    ("client/public/landing.html", "{tables} tables cover the structure"),
    ("client/public/landing.html", "with {sql_assertions} database assertions and {api_checks} API checks to tell it"),
    ("client/public/landing.html", "<li>{tables} tables, one per real concept</li>"),
    ("client/public/landing.html", "<li>{actions} actions: the only way"),
    ("client/public/landing.html", "its {operations} operations and the index"),
    ("client/public/landing.html", "{actions} actions as SQL functions"),
    ("client/public/landing.html", "{actions} actions (SQL functions)"),
    ("client/public/landing.html", "The {actions} business operations are SQL functions"),
    ("client/public/landing.html", "{actions} actions</span>"),
    ("client/public/landing.html", "{customers_suppliers} customers and suppliers, {orders} sales orders from quotation to payment, "
                                   "{employees} employees and {projects} projects"),
    ("client/public/landing.html", "sees {sam_orders} of the {orders} orders: their own and the unassigned ones. Maria Janssens, "
                                   "sales manager, sees all of them and the subsidiaries' too: {maria_orders} orders"),
    ("client/public/landing.html", "sees all {hana_contracts} employment contracts"),
    ("client/public/landing.html", "sees Globex's {globex_orders} orders and {globex_invoices} invoices"),
    ("client/public/landing.html", "returns {maria_leads} leads to the sales manager and {sam_leads} to the salesperson"),
    ("client/public/landing.html", "returns {maria_leads} rows to a manager and {sam_leads} to a salesperson"),
    ("client/public/landing.html", "same question: {maria_leads} rows vs {sam_leads}"),
    ("client/public/landing.html", "~{gateway_lines} generic lines, zero per-resource code — and every one of the {sql_assertions} database assertions"),
    ("README.md", "{tables} tables · {views} views · {columns} columns · {actions} business actions · "
                  "{policies} row-level security policies · {operations} API operations"),
    ("README.md", "{countries} countries, {currencies} currencies, {languages} languages"),
    ("README.md", "the whole API ({paths} paths, {operations} operations)"),
    ("README.md", "index of the {actions} business actions"),
    ("README.md", "{api_checks} checks over HTTP"),
    ("client/public/docs/api.md", "The contract covers {paths} paths and {operations} operations across {domains} domains"),
    ("client/public/docs/api.md", "The full list of {actions} actions"),
    ("client/public/docs/demo.md", "`test.sh` runs {sql_assertions} SQL assertions"),
    ("client/public/docs/demo.md", "over HTTP as AI agents ({api_checks} checks)"),
    ("client/public/docs/localisation.md", "That gives {countries} countries, {currencies} currencies and {languages} languages."),
    ("client/public/docs/choosing.md", "a PostgreSQL schema of {tables} tables across {domains} domains"),
    ("README.md", "{actions} SQL functions whose comment starts with `@action`"),
    ("client/public/landing.html", "the OpenAPI contract — {operations} operations — is generated"),
    ("client/public/hub/en/why.md", "{tables} tables and {actions} business actions cover"),
    ("client/public/hub/fr/why.md", "{tables} tables et {actions} actions métier couvrent"),
    ("client/public/hub/nl/why.md", "{tables} tabellen en {actions} bedrijfsacties dekken"),
    ("client/public/docs/manifesto.md", "about {gateway_lines} lines of generic Python"),
    ("client/public/docs/manifesto.md", "The result is {operations} operations over {tables} tables, {views} views and {actions} actions"),
    ("client/public/agentic-flow.html", "{tables} tables across {domains} domains, {actions} business actions, {policies} row-level security policies"),
    ("client/public/agentic-flow.html", "<b>{tables}</b><span>tables in {domains} domains</span>"),
    ("client/public/agentic-flow.html", "<b>{actions}</b><span>business actions</span>"),
    ("client/public/agentic-flow.html", "<b>{policies}</b><span>row-level security policies</span>"),
    ("client/public/agentic-flow.html", "<b>{sql_assertions}</b><span>SQL assertions"),
]


def capabilities(stats, domains):
    """client/public/capabilities.json: what SORlean is and what is implemented, measured from the scratch database, the
    generated contract, the packs and the pinned requirements, plus the limitations page's headings. SORlean's own format,
    for an agent deciding whether and how to use it; no timestamp, so a run that changes nothing changes no file."""
    sys.path.insert(0, os.path.join(ROOT, "server"))
    from seo import IDENTITY, REPO
    with open(os.path.join(ROOT, "openapi", "sorlean.yaml"), encoding="utf-8") as f:
        version = re.search(r"^  version: (\S+)", f.read(2000), re.M).group(1).strip("'\"")
    actions = {d: {"actions": 0, "read_only_actions": 0} for d in domains}
    with open(os.path.join(ROOT, "openapi", "ACTIONS.md"), encoding="utf-8") as f:
        cur = None
        for line in f:
            if line.startswith("## "):
                cur = line[3:].strip()
            elif line.startswith("- `") and cur in actions:
                actions[cur]["actions"] += 1
                actions[cur]["read_only_actions"] += "*(read)*" in line
    with open(os.path.join(ROOT, "client", "public", "docs", "limitations.md"), encoding="utf-8") as f:
        limits, section = {}, None
        for line in f:
            if line.startswith("## "):
                section = line[3:].strip()
                limits[section] = []
            elif section and line.startswith("- **"):
                limits[section].append(re.match(r"- \*\*(.*?)\*\*", line).group(1).rstrip(".:"))
    with open(os.path.join(ROOT, "requirements.txt"), encoding="utf-8") as f:
        pins = dict(re.match(r"([\w\[\],-]+)==([\w.]+)", l).groups() for l in f if re.match(r"[\w\[\],-]+==", l))
    packs = sorted(f[:-5].upper() for f in os.listdir(os.path.join(ROOT, "packs")) if f.endswith(".json"))
    db = json.loads(psql("""
      select json_build_object(
        'roles', (select json_agg(code order by code) from core.role),
        'event_topics', (select count(*) from core.event_topics()),
        'audited_tables', (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
                            where c.relkind = 'r' and obj_description(c.oid) ~ '\\| flags:.*\\maudited\\M'),
        'field_permissions', (select count(*) from core.field_permission),
        'domains', (select json_object_agg(code, json_build_object('name', name, 'covers', description, 'needs', requires, 'always_on', is_always_on)) from core.domain),
        'workflow_step_modes', (select json_agg(m[1] order by m[1]) from pg_constraint k,
                                 regexp_matches(pg_get_constraintdef(k.oid), $q$'([a-z_]+)'$q$, 'g') m
                                where k.conrelid = 'core.workflow_step'::regclass and k.contype = 'c'
                                  and k.conname = 'workflow_step_mode_check'))"""))
    out = {
        "name": "SORlean", "version": version, "license": "MIT", "repository": REPO, "homepage": "https://sorlean.com",
        "description": IDENTITY,
        "architecture": ["schema-first", "headless", "API-first (generated OpenAPI 3.1)", "database-centred system of record", "rules enforced in PostgreSQL",
                         "multi-company", "multi-currency", "multi-country", "event outbox and webhooks", "workflows as data"],
        "not": ["a hosted service", "a finished suite to adapt to", "an AI wrapper", "a low-code studio"],
        "docs": {"index": "/llms.txt", "full": "/llms-full.txt", "decision_guide": "/docs/choosing", "limitations": "/docs/limitations",
                 "agents": "/docs/agents", "mcp_guide": "/docs/mcp", "api": "/docs/api", "agent_instructions": REPO + "/blob/main/AGENTS.md"},
        "interfaces": {"rest": "/api/v1 (and the root)", "openapi": "/openapi.json", "openapi_by_domain": "/openapi/domains/{domain}.json",
                       "actions_index": "/openapi/actions.md", "events": "/core/events", "webhooks": "/core/webhooks",
                       "dry_run": "Prefer: dry-run", "mcp": "/mcp (Streamable HTTP; a public demo answers without a key as its read-only agent) and server/mcp.py (stdio)", "assistant": "optional: an OpenAI-compatible model",
                       "pdf": "/{domain}/{resources}/{id}/pdf"},
        "schema": {"tables": stats["tables"], "views": stats["views"], "columns": stats["columns"], "actions": stats["actions"],
                   "api_operations": stats["operations"], "rls_policies": stats["policies"], "audited_tables": db["audited_tables"],
                   "event_topics": db["event_topics"], "domains": {d: {**db["domains"].get(d, {}), "tables": stats["domain_tables"].get(d, 0), **actions[d]} for d in domains},
                   "domains_note": "An installation switches off the domains it has no use for: GET /core/domains, POST /core/actions/domain_keep."},
        "security": {"roles": db["roles"], "row_level_security": "every table, deny by default, generated from role grants",
                     "column_privileges": f"{db['field_permissions']} field permission rows, enforced by profile roles",
                     "key_scopes": True, "agent_principals": True, "audit_log": "append-only", "authentication": ["API key", "magic link to a browser session"],
                     "people_only": ["approving a vendor bill", "confirming a vendor bank account", "approving a workflow step one requested"]},
        "localisation": {"packs": packs, "countries": stats["countries"], "currencies": stats["currencies"], "languages": stats["languages"]},
        "workflows": {"step_modes": db["workflow_step_modes"]},
        "requirements": {"postgresql": ">=15", "extensions": ["citext", "pg_trgm", "btree_gist", "pgcrypto", "unaccent"], "python": ">=3.10",
                         "optional": {"redis": "shared rate limits, sessions and caches", "typst": "PDF documents", "tailwind standalone": "rebuilding the client's CSS"},
                         "python_packages": pins},
        "deployment": ["./demo.sh on a laptop", "docker compose (compose.yaml)", "Dockerfile on any container platform", "Railway template (.railway/railway.ts)"],
        "tests": {"sql_assertions": stats["sql_assertions"], "api_checks": stats["api_checks"],
                  "suites": ["sql", "docs", "units", "api end to end (validated against the contract)", "upgrade", "contention", "integrations", "living company", "browser"]},
        "limitations": limits,
    }
    text = json.dumps(out, indent=1, ensure_ascii=False) + "\n"
    path = os.path.join(ROOT, "client", "public", "capabilities.json")
    if not os.path.exists(path) or open(path, encoding="utf-8").read() != text:
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
        return ["client/public/capabilities.json"]
    return []


def fmt(v):
    return f"{v:,}"


def rewrite(stats):
    changed = {}
    for path in dict.fromkeys(p for p, _ in PLACES):
        full = os.path.join(ROOT, path)
        with open(full, encoding="utf-8") as f:
            text = original = f.read()
        for _, phrase in (e for e in PLACES if e[0] == path):
            names = re.findall(r"\{(\w+)\}", phrase)
            pattern = "".join(r"[\d,]+" if part in names and i % 2 else re.escape(part)
                              for i, part in enumerate(re.split(r"\{(\w+)\}", phrase)))
            if not re.search(pattern, text):
                sys.exit(f"gen_stats: {path} no longer says “{phrase}”: update PLACES in tools/gen_stats.py with the new wording")
            text = re.sub(pattern, lambda _m: phrase.format(**{k: fmt(stats[k]) for k in names}), text)
        if text != original:
            with open(full, "w", encoding="utf-8") as f:
                f.write(text)
            changed[path] = True
    with open(os.path.join(ROOT, "client", "public", "js", "landing-hero.js"), encoding="utf-8") as f:   # the tables it draws must exist
        drawn = [f"{d}.{t}" for d, ts in re.findall(r'key: "(\w+)",[^\n]*tables: \[([^\]]*)\]', f.read()) for t in re.findall(r'"(\w+)"', ts)]
    missing = [t for t in drawn if t not in stats["table_columns"]]
    if missing:
        sys.exit(f"gen_stats: the landing page's schema scene draws tables that do not exist: {', '.join(missing)}")
    js = ("// Generated by tools/gen_stats.py (run by ./test.sh): the schema figures the landing page draws. Do not edit.\n"
          f"export const STATS = {json.dumps({k: stats[k] for k in ('tables', 'views', 'domains', 'party_refs', 'domain_tables', 'table_columns')}, separators=(',', ':'))};\n")
    path = os.path.join(ROOT, "client", "public", "js", "stats.js")
    if not os.path.exists(path) or open(path, encoding="utf-8").read() != js:
        with open(path, "w", encoding="utf-8") as f:
            f.write(js)
        changed["client/public/js/stats.js"] = True
    return list(changed)


if __name__ == "__main__":
    load()
    stats, domains, contract = api()
    stats.update(schema(domains))
    stats.update(demo())
    stats.update(repo())
    changed = contract + rewrite(stats) + capabilities(stats, domains)
    print(f"stats: {stats['tables']} tables, {stats['actions']} actions, {stats['operations']} operations, {SQL_ASSERTIONS} assertions"
          + (f"; updated {', '.join(changed)}" if changed else "; every quoted figure and the contract are current"))
    if contract:
        print("== openapi/ was regenerated: run python3 tools/contract_check.py and commit it with the SQL that changed it")
