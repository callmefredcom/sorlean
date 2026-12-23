#!/usr/bin/env python3
"""The documentation is part of the product, so it is tested like one. Checks, and fails naming file:line on the first
kind that fails:

  * every internal link in the Help Docs, README.md and AGENTS.md resolves: /docs/<slug>, /docs/<slug>#anchor and
    #anchor against the pages and their headings (the same anchors client/public/js/docs.js gives them), relative paths
    against the repository;
  * docs/manifest.json and client/public/docs/*.md agree both ways;
  * AGENTS.md is the text of the base prompt in client/public/docs/agent-prompts.md, and CLAUDE.md imports it;
  * every /{domain}/{resources} path and /{domain}/actions/{name} the docs quote exists in openapi/sorlean.yaml.

With a database name it also reports (without failing) how many business columns of each domain still have no
comment: those get an invented description in the contract (tools/gen_openapi.py), which is what an agent reads.

Usage: python3 tools/check_docs.py [dbname]        (./test.sh runs it after the SQL suites)
"""
import json, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOCS = os.path.join(ROOT, "client", "public", "docs")
DOMAINS = ["core", "comms", "catalog", "crm", "sales", "accounting", "inventory", "purchasing", "mfg", "hr", "project", "pos", "web", "marketing"]
HUB = os.path.join(ROOT, "client", "public", "hub")
PRESETS = {"agency", "wholesaler", "manufacturer", "shop", "services", "full"}   # client/public/js/views/setup.js
failures = []


def hub_url(man, page):
    fam = next((f for f in man.get("families", []) if f["code"] == page["section"]), None)
    if fam is None:
        return None
    return ("" if page["lang"] == "en" else "/" + page["lang"]) + fam["url"] + ("" if fam.get("single") else "/" + page["slug"])


def hub_load():
    """The hub's manifest, its pages' Markdown and their URLs; manifest and files must agree both ways."""
    path = os.path.join(HUB, "manifest.json")
    if not os.path.isfile(path):
        return {}, {}, {}
    man = json.load(open(path, encoding="utf-8"))
    pages, urls, langs = {}, {}, set(man.get("languages", ["en"]))
    for p in man.get("pages", []):
        for key in ("slug", "path", "section", "lang", "title", "summary", "keywords"):
            if key not in p:
                fail(path, 1, f"hub page {p.get('slug')} lacks {key}")
        if p.get("lang") not in langs:
            fail(path, 1, f"hub page {p.get('slug')}: unknown language {p.get('lang')}")
        url = hub_url(man, p)
        if url is None:
            fail(path, 1, f"hub page {p.get('slug')}: unknown section {p.get('section')}")
            continue
        if url in urls:
            fail(path, 1, f"two hub pages share the address {url}")
        f = os.path.join(HUB, p["path"])
        if not os.path.isfile(f):
            fail(path, 1, f"hub page {url} has no file {p['path']}")
            continue
        if p.get("translation_of") and not any(q["section"] == p["section"] and q["slug"] == p["translation_of"] and q["lang"] == "en" for q in man["pages"]):
            fail(path, 1, f"hub page {url}: translation_of {p['translation_of']} is not an English page of the same section")
        if (p.get("cta") or {}).get("preset") and p["cta"]["preset"] not in PRESETS:
            fail(path, 1, f"hub page {url}: cta.preset {p['cta']['preset']} is not a wizard preset ({', '.join(sorted(PRESETS))})")
        md = open(f, encoding="utf-8").read()
        if not re.search(r"^# .+", md, re.M):
            fail(f, 1, "a hub page starts with a # title")
        pages[url] = (f, md)
        urls[url] = p
    listed = {os.path.normpath(p["path"]) for p in man.get("pages", [])}
    for d, _, fs in os.walk(HUB):
        for name in fs:
            rel = os.path.normpath(os.path.relpath(os.path.join(d, name), HUB))
            if name.endswith(".md") and rel not in listed:
                fail(os.path.join(d, name), 1, "not registered in hub/manifest.json")
    return man, pages, urls


def agent_slugs():
    try:
        with open(os.path.join(HUB, "agents.json"), encoding="utf-8") as f:
            return [a["slug"] for a in json.load(f).get("agents", [])]
    except (OSError, ValueError):
        return []


AGENTS = agent_slugs()


def hub_blocks(path, md):
    """The hub's blocks are well formed: bars rows have a numeric value, matrix rows match the header, faq has questions."""
    lines, i = md.splitlines(), 0
    while i < len(lines):
        m = re.match(r"^:::(\w+)(?:\s+(.*))?$", lines[i])
        if not m:
            i += 1
            continue
        kind, start, buf = m.group(1), i + 1, []
        i += 1
        while i < len(lines) and not re.match(r"^:::\s*$", lines[i]):
            buf.append(lines[i])
            i += 1
        i += 1
        rows = [[c.strip() for c in b.strip()[2:].split("|")] for b in buf if b.strip().startswith("- ")]
        if kind == "bars":
            for r in rows:
                if len(r) < 2 or not re.search(r"\d", r[1]):
                    fail(path, start, f"bars row needs `Label | value`: {' | '.join(r)}")
        elif kind == "matrix":
            body = [b.strip().lstrip("- ") for b in buf if b.strip()]
            if len(body) < 2:
                fail(path, start, "matrix needs a header line of columns and at least one row")
            else:
                header = body[0].split("|")
                for b in body[1:]:
                    if len(b.split("|")) != len(header):
                        fail(path, start, f"matrix row has {len(b.split('|'))} cells, the header {len(header)}: {b}")
        elif kind == "cost":
            keys = {r[0] for r in rows if len(r) >= 2 and re.search(r"\d", r[1])}
            need = ("seats", "alt_per_seat", "alt_setup", "alt_support", "kickoff", "monthly", "months", "after", "hosting", "years", "ceiling")
            for k in need:
                if k not in keys:
                    fail(path, start, f"cost block needs a numeric `{k}` line")
        elif kind == "folder":
            if not rows or any(len(r) < 1 or not r[0] for r in rows):
                fail(path, start, "folder block needs `- file | detail | what it becomes` rows")
        elif kind == "copy":
            if not any(b.strip() for b in buf) or not (m.group(2) or "").strip():
                fail(path, start, "copy block needs a title and text")
        elif kind == "prompt":
            if (m.group(2) or "").strip() not in AGENTS:
                fail(path, start, f"prompt block names no agent of client/public/hub/agents.json: {m.group(2)!r}")
        elif kind == "faq":
            if not any(b.startswith("### ") for b in buf):
                fail(path, start, "faq needs at least one ### question")


def fail(path, line, msg):
    failures.append(f"{os.path.relpath(path, ROOT)}:{line}: {msg}")


def slugify(s):
    """client/public/js/docs.js slugify, so the anchors checked here are the ones the browser gives headings."""
    s = re.sub(r"[`*_\[\]()]", "", str(s).lower())
    return re.sub(r"^-+|-+$", "", re.sub(r"[^a-z0-9]+", "-", s))


def anchors(md):
    """The ids the docs renderer gives the headings of a page, de-duplicated as it does (docs.js anchor())."""
    used, out, fenced = set(), set(), False
    for line in md.splitlines():
        if re.match(r"^```", line):
            fenced = not fenced
            continue
        m = re.match(r"^(#{2,3})\s+(.*)$", line) if not fenced else None   # h2 and h3, as docs.js
        if m:
            base = slugify(m.group(2).strip()) or "section"
            a, n = base, 2
            while a in used:
                a, n = f"{base}-{n}", n + 1
            used.add(a)
            out.add(a)
    return out


def code_spans_removed(line):
    return re.sub(r"`[^`]*`", "", line)


def main():
    man = json.load(open(os.path.join(DOCS, "manifest.json"), encoding="utf-8"))
    slugs = {p["slug"] for p in man["pages"]}
    pages = {}
    for slug in slugs:
        path = os.path.join(DOCS, slug + ".md")
        if not os.path.isfile(path):
            fail(os.path.join(DOCS, "manifest.json"), 1, f"page {slug} has no {slug}.md")
            continue
        pages[slug] = open(path, encoding="utf-8").read()
    for name in sorted(os.listdir(DOCS)):
        if name.endswith(".md") and name[:-3] not in slugs:
            fail(os.path.join(DOCS, name), 1, "not registered in manifest.json")
    heads = {slug: anchors(md) for slug, md in pages.items()}
    hub_man, hub_pages, hub_urls = hub_load()
    hub_heads = {url: anchors(md) for url, (f, md) in hub_pages.items()}
    try:   # the extension prompt library: one entry per request, complete and unique
        lib = json.load(open(os.path.join(HUB, "prompts.json"), encoding="utf-8"))
        seen = set()
        for e in lib.get("prompts", []):
            for k in ("slug", "title", "category", "kind", "summary", "tags", "prompt"):
                if not e.get(k):
                    fail(os.path.join(HUB, "prompts.json"), 0, f"prompt {e.get('slug')!r} lacks {k}")
            if e.get("category") not in lib.get("categories", []):
                fail(os.path.join(HUB, "prompts.json"), 0, f"prompt {e.get('slug')!r} has an unknown category {e.get('category')!r}")
            if e.get("slug") in seen:
                fail(os.path.join(HUB, "prompts.json"), 0, f"prompt slug {e.get('slug')!r} is used twice")
            seen.add(e.get("slug"))
            if len(e.get("summary", "")) > 160:
                fail(os.path.join(HUB, "prompts.json"), 0, f"prompt {e.get('slug')!r} has a summary over 160 characters")
            if e.get("docs") and not (e["docs"].startswith("/docs/") and e["docs"][6:] in slugs):
                fail(os.path.join(HUB, "prompts.json"), 0, f"prompt {e.get('slug')!r} links an unknown docs page {e['docs']}")
    except (OSError, ValueError) as ex:
        fail(os.path.join(HUB, "prompts.json"), 0, f"unreadable: {ex}")
    for slug in AGENTS:   # the deploy widget links /deploy/<agent> on every page
        if "/deploy/" + slug not in hub_urls:
            fail(os.path.join(HUB, "agents.json"), 0, f"agent {slug} has no page /deploy/{slug} in the hub manifest")
    hub_family_urls = {(("" if pg["lang"] == "en" else "/" + pg["lang"]) + f["url"]) for f in hub_man.get("families", [])
                       for pg in hub_man.get("pages", []) if pg["section"] == f["code"]}   # a language's index exists once it has pages
    for url, (f, md) in hub_pages.items():
        hub_blocks(f, md)

    # --- links
    files = [(os.path.join(DOCS, s + ".md"), s) for s in sorted(pages)] + [(os.path.join(ROOT, "README.md"), None), (os.path.join(ROOT, "AGENTS.md"), None)]
    files += [(f, "hub:" + url) for url, (f, md) in sorted(hub_pages.items())]
    link_re = re.compile(r"\]\(([^)\s]+)\)")
    for path, slug in files:
        fenced = False
        for n, line in enumerate(open(path, encoding="utf-8").read().splitlines(), 1):
            if re.match(r"^\s*```", line):
                fenced = not fenced
            if fenced:
                continue
            for href in link_re.findall(code_spans_removed(line)):
                if href.startswith(("http://", "https://", "mailto:")):
                    continue
                target, _, anchor = href.partition("#")
                if target in hub_urls or target in hub_family_urls:   # the buyers' hub, from client/public/hub/manifest.json
                    if anchor and target in hub_heads and anchor not in hub_heads[target]:
                        fail(path, n, f"link to missing anchor {href}")
                    continue
                if re.match(r"^(/(fr|nl))?/(why|guides|compare|for|cost|contact|for-companies)(/|$)", target):
                    fail(path, n, f"link to unknown hub page {href}")
                m = re.fullmatch(r"/docs/schema(?:/([a-z]+))?", target)
                if m:   # the schema reference, rendered from openapi/domains/<domain>.yaml: the domain must have a spec, the anchor a table
                    if m.group(1) and not os.path.isfile(os.path.join(ROOT, "openapi", "domains", m.group(1) + ".yaml")):
                        fail(path, n, f"link to unknown schema domain {href}")
                    elif anchor and (not m.group(1) or f"x-table: {m.group(1)}.{anchor}\n" not in open(os.path.join(ROOT, "openapi", "domains", m.group(1) + ".yaml"), encoding="utf-8").read()):
                        fail(path, n, f"link to missing table anchor {href}")
                    continue
                if target.startswith("/docs"):
                    page = target[len("/docs"):].strip("/") or "start"
                    if page not in pages:
                        fail(path, n, f"link to unknown docs page {href}")
                    elif anchor and anchor not in heads[page]:
                        fail(path, n, f"link to missing anchor {href} (headings of {page}: no '{anchor}')")
                elif target == "" and anchor:
                    if slug is None or slug.startswith("hub:"):   # README, AGENTS.md and the hub pages: their own headings
                        own = anchors(open(path, encoding="utf-8").read())
                    else:
                        own = heads[slug]
                    if anchor not in own:
                        fail(path, n, f"link to missing anchor #{anchor} on this page")
                elif target.startswith("/"):
                    continue   # /app/..., /api-spec, /openapi.json ...: routes of the running server, checked by tests/e2e_api.py
                elif slug is None:   # a relative path in the repository
                    if not os.path.exists(os.path.join(os.path.dirname(path), target)):
                        fail(path, n, f"link to missing file {target}")
                elif slug.startswith("hub:"):
                    fail(path, n, f"hub pages link to addresses, not files: {target}")

    # --- AGENTS.md is the base prompt
    agents = open(os.path.join(ROOT, "AGENTS.md"), encoding="utf-8").read().rstrip("\n")
    ap = pages.get("agent-prompts", "")
    m = re.search(r"## The base prompt.*?```text\n(.*?)\n```", ap, re.S)
    if not m:
        fail(os.path.join(DOCS, "agent-prompts.md"), 1, "no ```text block under '## The base prompt'")
    elif m.group(1).rstrip("\n") != agents:
        first = next((i for i, (a, b) in enumerate(zip(m.group(1).splitlines(), agents.splitlines()), 1) if a != b), min(len(m.group(1).splitlines()), len(agents.splitlines())) + 1)
        fail(os.path.join(DOCS, "agent-prompts.md"), 1, f"the base prompt differs from AGENTS.md (first difference at line {first} of the block): copy AGENTS.md into the block")
    claude = open(os.path.join(ROOT, "CLAUDE.md"), encoding="utf-8").read().strip() if os.path.exists(os.path.join(ROOT, "CLAUDE.md")) else ""
    if claude != "@AGENTS.md":
        fail(os.path.join(ROOT, "CLAUDE.md"), 1, "CLAUDE.md must be the single line @AGENTS.md")

    # --- quoted endpoints exist in the contract
    spec = open(os.path.join(ROOT, "openapi", "sorlean.yaml"), encoding="utf-8").read()
    spec_paths = set(re.findall(r"^  (/[a-z_/{}]+):$", spec, re.M))
    ep_re = re.compile(r"(?<![\w./])/(" + "|".join(DOMAINS) + r")/([a-z_]+)(?:/(actions)/([a-z_]+)|/(\d+|\{id\}|<id>)(?:/([a-z_]+))?)?(?![\w<])")
    for path, slug in files:
        for n, line in enumerate(open(path, encoding="utf-8").read().splitlines(), 1):
            for d, res, act, name, rid, sub in ep_re.findall(line):
                if res == "actions" and not act:
                    continue   # "/sales/actions" alone: the family, not one action
                if act:
                    want = f"/{d}/actions/{name}"
                elif rid:
                    want = f"/{d}/{res}/{{id}}" + (f"/{sub}" if sub else "")
                else:
                    want = f"/{d}/{res}"
                if want not in spec_paths:
                    fail(path, n, f"{want} is not in openapi/sorlean.yaml")

    if failures:
        print("\n".join(failures))
        print(f"check_docs: {len(failures)} problem(s)")
        sys.exit(1)

    # --- business columns without a comment, per domain (a report, not a failure)
    if len(sys.argv) > 1:
        q = """select n.nspname, count(*) filter (where col_description(c.oid, a.attnum) is null), count(*)
                 from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
                where c.relkind = 'r' and n.nspname = any(%s) and a.attnum > 0 and not a.attisdropped
                  and a.attname not in ('id','created_at','updated_at','created_by','updated_by','extra','deleted_at','search_vector')
                group by 1 order by 2 desc""" % ("array[" + ",".join(f"'{d}'" for d in DOMAINS) + "]")
        r = subprocess.run(["psql", "-d", sys.argv[1], "-AtXq", "-v", "ON_ERROR_STOP=1", "-c", q], capture_output=True, text=True)
        if r.returncode == 0 and r.stdout.strip():
            rows = [l.split("|") for l in r.stdout.strip().splitlines()]
            total = sum(int(x[1]) for x in rows)
            print("columns without a comment (their contract description is invented): " + ", ".join(f"{d} {m}/{t}" for d, m, t in rows) + f"; {total} in all")
    print(f"check_docs: {len(pages)} docs pages and {len(hub_pages)} hub pages: every link, anchor, quoted endpoint, block and the base prompt check out")


if __name__ == "__main__":
    main()
