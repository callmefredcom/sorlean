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
failures = []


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

    # --- links
    files = [(os.path.join(DOCS, s + ".md"), s) for s in sorted(pages)] + [(os.path.join(ROOT, "README.md"), None), (os.path.join(ROOT, "AGENTS.md"), None)]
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
                    if slug is None:   # README and AGENTS.md: their own headings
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
    print(f"check_docs: {len(pages)} pages, every link, anchor, quoted endpoint and the base prompt check out")


if __name__ == "__main__":
    main()
