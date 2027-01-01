"""What search engines, link previews and AI crawlers see of the public pages (/, /docs, /docs/<slug>,
/prompt-builder, /api-spec, /3d-immersive, /design-system), the buyers' hub (/why, /guides, /compare, /for, /cost, /contact, and their
/fr and /nl translations, from client/public/hub), plus /robots.txt, /sitemap.xml, /llms.txt and /llms-full.txt.

The pages are drawn in the browser, so without this a crawler sees one title, one description and an empty
skeleton everywhere. Here each page gets, at serve time:
  * its own <title>, description, Open Graph and Twitter tags, and a canonical URL;
  * JSON-LD structured data (Organization, WebSite, SoftwareApplication, TechArticle, BreadcrumbList, CollectionPage);
  * its content prerendered as plain HTML where the skeleton was (a Help Docs page's Markdown, the landing page's
    Extensions menu), which the page's own script replaces as it does today.

Everything comes from client/public/docs/manifest.json and the Markdown pages: adding a docs page (or an extension
prompt) updates the menu, the sitemap and the structured data by itself. Absolute URLs need SORLEAN_BASE_URL (the
deployment's public address); without it, canonical tags are left out and URLs stay relative.
"""
import html, json, os, re

SITE = "SORlean"
REPO = "https://github.com/callmefredcom/sorlean"
IDENTITY = ("SORlean is an open-source (MIT), schema-first, headless ERP: a system of record for business operations whose "
            "PostgreSQL schema holds every table, business rule, permission, state machine and derived value. The REST API is "
            "generated from that schema (OpenAPI 3.1), and every client (the web client, the storefront, AI agents, your own "
            "apps) is a replaceable head over it with no rules of its own. It is not a hosted service, not a finished suite "
            "to adapt to, and not an AI wrapper: you run it (PostgreSQL 15+, a Python gateway, optional Redis), and you "
            "extend it in SQL.")
EXT_SECTION = "Extension prompts"
LEGISLATION = ("Regulation", "Directive", "Act")   # frameworks that are law; the others (ISO, IFRS) are standards
PUBLIC = {   # the other public pages: their title, description and structured data
    "landing.html": ("/", None, None),
    "prompt-builder.html": ("/prompt-builder", "Prompt builder", "WebApplication"),
    "api-spec.html": ("/api-spec", "API specification", "TechArticle"),
    "3d-immersive.html": ("/3d-immersive", "Schema world", "WebApplication"),
    "design-system.html": ("/design-system", "Design system", "TechArticle"),
}


def esc(s):
    return html.escape(str(s), quote=True)



MENU_ICONS = {  # the same drawings as icon() in client/public/js/ui.js
    "search": "M10.5 18a7.5 7.5 0 1 0 0-15 7.5 7.5 0 0 0 0 15zM21 21l-5.2-5.2",
    "home": "M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z",
    "file": "M7 3h7l5 5v12a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1zM14 3v5h5M9 13h6M9 17h6",
    "columns": "M4 5h16v14H4zM10 5v14M15 5v14",
    "store": "M3 9l1.5-5h15L21 9M3 9h18M3 9a3 3 0 0 0 6 0 3 3 0 0 0 6 0 3 3 0 0 0 6 0M5 12v8h14v-8M10 20v-5h4v5",
    "sparkles": "M12 3l1.9 4.9L18.8 9.8l-4.9 1.9L12 16.6l-1.9-4.9L5.2 9.8l4.9-1.9zM19 14.5l.8 2.1 2.1.8-2.1.8-.8 2.1-.8-2.1-2.1-.8 2.1-.8zM5.5 15.5l.7 1.8 1.8.7-1.8.7-.7 1.8-.7-1.8-1.8-.7 1.8-.7z",
}
MENU_ICON = {"guides": "file", "compare": "columns", "for": "store", "deploy": "sparkles"}


def _svg(name, cls="w-3.5 h-3.5"):
    return (f'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" '
            f'aria-hidden="true" class="shrink-0 {cls}"><path d="{MENU_ICONS[name]}"/></svg>')


def _fam_text(fam, key, lang):
    """A family's label or intro in the page's language (manifest "labels"/"intros"), the English one otherwise."""
    return (fam.get(key + "s") or {}).get(lang) or fam.get(key, "")

class Seo:
    def __init__(self, client_dir, base_url=None, spec_path=None, site=True):
        self.client_dir = client_dir
        self.site = site   # the public site is served (sorlean.com); off on a company's own installation, where the Help Docs carry no marketing
        self.base = (base_url if base_url is not None else os.environ.get("SORLEAN_BASE_URL", "")).strip().rstrip("/")
        self.spec_path = spec_path   # openapi/sorlean.yaml: its version, and the per-domain specs beside it
        self._cache = {}

    # ------------------------------------------------------------------ files, cached on their modification times
    def _path(self, *rel):
        return os.path.join(self.client_dir, *rel)

    def _stamp(self, *rels):
        out = []
        for rel in rels:
            try:
                st = os.stat(self._path(*rel.split("/")))
                out.append((rel, st.st_mtime_ns, st.st_size))
            except OSError:
                out.append((rel, None, None))
        return tuple(out)

    def _cached(self, key, rels, build):
        stamp = self._stamp(*rels)
        hit = self._cache.get(key)
        if hit and hit[0] == stamp:
            return hit[1]
        value = build()
        if len(self._cache) > 256:
            self._cache.clear()
        self._cache[key] = (stamp, value)
        return value

    def manifest(self):
        def load():
            try:
                with open(self._path("docs", "manifest.json"), encoding="utf-8") as f:
                    return json.load(f)
            except (OSError, ValueError):
                return {"sections": [], "pages": []}
        return self._cached("manifest", ["docs/manifest.json"], load)

    def url(self, path):
        return self.base + path if self.base else path

    @staticmethod
    def docs_path(slug):
        return "/docs" if slug == "start" else f"/docs/{slug}"

    def version(self):
        """The contract's version (openapi/sorlean.yaml info.version), or None without a spec."""
        if not self.spec_path:
            return None

        def read():
            try:
                with open(self.spec_path, encoding="utf-8") as f:
                    m = re.search(r"^  version: (\S+)", f.read(2000), re.M)
                return m.group(1).strip("'\"") if m else None
            except OSError:
                return None
        stamp = self._stamp_abs(self.spec_path)
        hit = self._cache.get("version")
        if not hit or hit[0] != stamp:
            self._cache["version"] = hit = (stamp, read())
        return hit[1]

    def domains(self):
        """The domains that have a spec of their own in openapi/domains/, in name order."""
        if not self.spec_path:
            return []
        try:
            return sorted(f[:-5] for f in os.listdir(os.path.join(os.path.dirname(self.spec_path), "domains")) if f.endswith(".yaml"))
        except OSError:
            return []

    @staticmethod
    def _stamp_abs(path):
        try:
            st = os.stat(path)
            return (st.st_mtime_ns, st.st_size)
        except OSError:
            return None

    # ------------------------------------------------------------------ pages
    def page(self, name):
        """One of the PUBLIC pages (landing.html, prompt-builder.html...) with its head completed (bytes), or None."""
        if name not in PUBLIC:
            return None
        return self._cached(("page", name), [name, "docs/manifest.json", "hub/manifest.json", "hub/agents.json", "hub/prompts.json"], lambda: self._page(name))

    def _page(self, name):
        try:
            with open(self._path(name), encoding="utf-8") as f:
                doc = f.read()
        except OSError:
            return None
        path, label, kind = PUBLIC[name]
        title = _meta(doc, "title") or SITE
        desc = _meta(doc, "description") or ""
        if name == "landing.html":
            doc = self.deploy_chrome(self.hub_chrome(doc, "en"), "en").replace("<!-- popular-prompts -->", self.popular_prompts(), 1)
            graph = self.site_graph(desc)
        else:
            node = {"@type": kind, "name": label, "headline": label, "description": desc, "url": self.url(path),
                    "isPartOf": {"@id": self.url("/#website")}, "inLanguage": "en"}
            if kind == "WebApplication":
                node.update(applicationCategory="DeveloperApplication", operatingSystem="Any (in the browser)",
                            offers={"@type": "Offer", "price": "0", "priceCurrency": "EUR"})
            graph = [node, self.breadcrumbs([(label, path)])]
            # the page's script replaces this with the full page; crawlers and previews read it as is
            doc = re.sub(r'(<main id="main"[^>]*>).*?(</main>)', lambda m: m.group(1) + (
                f'<h1 class="text-2xl sm:text-3xl font-semibold tracking-tight">{esc(label)}</h1>'
                f'<p class="mt-3 text-ink-2 max-w-2xl leading-7">{esc(desc)}</p>') + m.group(2), doc, count=1, flags=re.S)
        return self.head(doc, title=title, desc=desc, path=path, graph=graph).encode()

    def docs(self, slug):
        """/docs (slug "start") or /docs/<slug> as bytes, or None for a page that is not in the manifest."""
        man = self.manifest()
        page = next((p for p in man.get("pages", []) if p.get("slug") == slug), None)
        if page is None or not re.fullmatch(r"[a-z0-9-]+", slug):
            return None
        return self._cached(("docs", slug), ["docs.html", "docs/manifest.json", "hub/agents.json", f"docs/{slug}.md"], lambda: self._docs(man, page))

    def docs_missing(self):
        """The docs shell for an unknown page, kept out of search results."""
        def build():
            try:
                with open(self._path("docs.html"), encoding="utf-8") as f:
                    doc = f.read()
            except OSError:
                return None
            doc = re.sub(r"<title>.*?</title>", f"<title>Page not found | {SITE} Docs</title>", doc, count=1, flags=re.S)
            return doc.replace("</head>", '  <meta name="robots" content="noindex">\n</head>', 1).encode()
        return self._cached("docs-missing", ["docs.html"], build)

    def _docs(self, man, page):
        try:
            with open(self._path("docs.html"), encoding="utf-8") as f:
                doc = f.read()
        except OSError:
            return None
        try:
            with open(self._path("docs", page["slug"] + ".md"), encoding="utf-8") as f:
                md = f.read()
        except OSError:
            md = f"# {page['title']}\n\nThis page is being written. In the meantime: {page.get('summary', '')}"
        doc = self.deploy_chrome(doc, "en")
        path = self.docs_path(page["slug"])
        collect = {"lang": "en", "path": path, "seo": self}
        body_html, h1 = markdown(md, collect)
        title = h1 or page["title"]
        desc = _clip(page.get("summary", ""), 160)
        article = {"@type": "TechArticle", "@id": self.url(path) + "#article", "headline": title, "description": desc,
                   "url": self.url(path), "inLanguage": "en", "isPartOf": {"@id": self.url("/#website")},
                   "publisher": {"@id": self.url("/#organization")}, "articleSection": page.get("section", ""),
                   "keywords": ", ".join(page.get("keywords", []))}
        if page.get("updated"):
            article["dateModified"] = page["updated"]
        if page.get("framework"):
            law = any(w in page["framework"] for w in LEGISLATION)
            article["about"] = {"@type": "Legislation" if law else "CreativeWork", "name": page["framework"]}
        graph = [article]
        if collect.get("faq"):   # a page with a :::faq block: its questions and answers
            graph.append({"@type": "FAQPage", "@id": self.url(path) + "#faq", "mainEntity": [
                {"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": a}} for q, _, a in collect["faq"]]})
        crumbs = [("Help docs", "/docs")]
        if page["slug"] != "start":
            if page.get("section") == EXT_SECTION and page["slug"] != "extensions":
                crumbs.append((EXT_SECTION, "/docs/extensions"))
            crumbs.append((page["title"], path))
        graph.append(self.breadcrumbs(crumbs))
        if page["slug"] == "extensions":
            exts = self.extensions()
            graph.append({"@type": "CollectionPage", "name": title, "url": self.url(path), "description": desc,
                          "mainEntity": {"@type": "ItemList", "numberOfItems": len(exts), "itemListElement": [
                              {"@type": "ListItem", "position": i + 1, "name": p["title"], "url": self.url(self.docs_path(p["slug"]))}
                              for i, p in enumerate(exts)]}})
        # the prerendered page: the same article the browser draws, plus every page's link for crawlers
        nav = "".join(
            f'<li><a href="{self.docs_path(p["slug"])}">{esc(p["title"])}</a></li>' for p in man.get("pages", []))
        prerender = (f'<article class="max-w-[760px] docs-prerender"><p class="text-xs font-medium text-accent mb-2">{esc(page.get("section", ""))}</p>'
                     f'<h1 class="text-3xl sm:text-[34px] leading-tight font-semibold tracking-tight text-ink">{esc(title)}</h1>{body_html}</article>'
                     f'<nav aria-label="Help docs pages" class="mt-12 text-sm"><h2 class="font-semibold">All help pages</h2><ul>{nav}</ul></nav>')
        doc = re.sub(r'(<div id="docs"[^>]*>).*?(</div>\s*</main>)', lambda m: m.group(1) + prerender + m.group(2), doc, count=1, flags=re.S)
        full_title = f"{page['title']} | {SITE} Docs" if page["slug"] != "start" else f"{SITE} Help Docs: guides, API and the product approach"
        return self.head(doc, title=full_title, desc=desc, path=path, graph=graph, og_type="article").encode()

    # ------------------------------------------------------------------ the schema reference, from the per-domain specs
    def spec(self, domain):
        """openapi/domains/<domain>.yaml parsed, cached on the file's version; None when there is no such domain."""
        if not self.spec_path or not re.fullmatch(r"[a-z][a-z0-9_]*", domain or ""):
            return None
        path = os.path.join(os.path.dirname(self.spec_path), "domains", domain + ".yaml")
        stamp = self._stamp_abs(path)
        if stamp is None:
            return None
        hit = self._cache.get(("spec", domain))
        if not hit or hit[0] != stamp:
            import yaml
            with open(path, encoding="utf-8") as f:
                hit = self._cache[("spec", domain)] = (stamp, yaml.load(f, Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader)))
        return hit[1]

    def schema_overview(self, domain):
        """A domain's tables (with their fields) and actions, read from its spec: the material of the reference pages."""
        spec = self.spec(domain)
        if spec is None:
            return None
        tables, actions = [], []
        for path, ops in spec.get("paths", {}).items():
            m = re.fullmatch(rf"/{domain}/([a-z_]+)", path)
            if m and "get" in ops:
                ref = ((((ops["get"].get("responses") or {}).get("200") or {}).get("content") or {}).get("application/json", {}).get("schema", {})
                       .get("properties", {}).get("data", {}).get("items", {}).get("$ref", ""))
                comp = spec["components"]["schemas"].get(ref.rsplit("/", 1)[-1]) if ref else None
                if comp:
                    tables.append({"name": comp.get("x-table", f"{domain}.{m.group(1)}"), "path": path, "view": comp.get("x-view", False),
                                   "description": comp.get("description", ""), "flags": comp.get("x-flags", []), "access": comp.get("x-access"),
                                   "fields": comp.get("properties", {}), "writable": "post" in ops})
            m = re.fullmatch(rf"/{domain}/actions/([a-z_]+)", path)
            if m and "post" in ops:
                op = ops["post"]
                body = (((op.get("requestBody") or {}).get("content") or {}).get("application/json", {}).get("schema", {}))
                actions.append({"name": m.group(1), "summary": op.get("summary", ""), "read_only": op.get("x-read-only", False),
                                "when": op.get("x-when"), "emits": op.get("x-emits", []), "arguments": list((body.get("properties") or {}).keys()),
                                "required": body.get("required", [])})
        tables.sort(key=lambda x: x["name"])
        tag = next((x for x in spec.get("tags", []) if x.get("name") == domain), {})
        return {"domain": domain, "description": tag.get("description", ""), "tables": tables, "actions": actions, "version": spec.get("info", {}).get("version")}

    def schema(self, domain=None):
        """/docs/schema (every domain) or /docs/schema/<domain> (its tables, fields and actions) as bytes, or None."""
        if domain is not None and (self.spec(domain) is None or domain not in self.domains()):
            return None
        rels = ["docs.html", "docs/manifest.json"]
        key = ("schema", domain or "")
        stamp = (self._stamp(*rels), tuple(self._stamp_abs(os.path.join(os.path.dirname(self.spec_path), "domains", d + ".yaml")) for d in self.domains()))
        hit = self._cache.get(key)
        if hit and hit[0] == stamp:
            return hit[1]
        value = self._schema_index() if domain is None else self._schema_domain(domain)
        if len(self._cache) > 256:
            self._cache.clear()
        self._cache[key] = (stamp, value)
        return value

    def _schema_shell(self, title, desc, path, crumbs, body, nav_extra=""):
        try:
            with open(self._path("docs.html"), encoding="utf-8") as f:
                doc = f.read()
        except OSError:
            return None
        man = self.manifest()
        nav = f'<li><a href="/docs/schema">Schema reference</a></li>' + "".join(f'<li><a href="/docs/schema/{d}">Schema: {esc(d)}</a></li>' for d in self.domains())
        nav += "".join(f'<li><a href="{self.docs_path(p["slug"])}">{esc(p["title"])}</a></li>' for p in man.get("pages", []))
        prerender = (f'<article class="max-w-[960px] docs-prerender"><p class="text-xs font-medium text-accent mb-2">Schema reference</p>'
                     f'<h1 class="text-3xl sm:text-[34px] leading-tight font-semibold tracking-tight text-ink">{esc(title)}</h1>{body}</article>'
                     f'<nav aria-label="Help docs pages" class="mt-12 text-sm"><h2 class="font-semibold">All help pages</h2><ul>{nav}</ul></nav>')
        doc = re.sub(r'(<div id="docs"[^>]*>).*?(</div>\s*</main>)', lambda m: m.group(1) + prerender + m.group(2), doc, count=1, flags=re.S)
        article = {"@type": "TechArticle", "@id": self.url(path) + "#article", "headline": title, "description": desc, "url": self.url(path),
                   "inLanguage": "en", "isPartOf": {"@id": self.url("/#website")}, "publisher": {"@id": self.url("/#organization")},
                   "articleSection": "Schema reference", **({"version": self.version()} if self.version() else {})}
        return self.head(doc, title=f"{title} | {SITE} Docs", desc=desc, path=path, graph=[article, self.breadcrumbs(crumbs)], og_type="article").encode()

    def _schema_index(self):
        rows = []
        for d in self.domains():
            o = self.schema_overview(d)
            if o:
                rows.append(f'<tr><td><a href="/docs/schema/{d}"><code>{d}</code></a></td><td>{len(o["tables"])}</td><td>{len(o["actions"])}</td><td>{esc(o["description"])}</td></tr>')
        n_tables = sum(len(self.schema_overview(d)["tables"]) for d in self.domains())
        n_actions = sum(len(self.schema_overview(d)["actions"]) for d in self.domains())
        v = self.version()
        body = (f'<p>Every table, field and business action of SORlean, one page per domain, rendered from the generated API contract'
                f'{" (version " + esc(v) + ")" if v else ""}: {n_tables} tables and views, {n_actions} actions. Each field shows its type, its allowed '
                f'values, whether the database sets it, what it references and what it means, in the words of the schema\u2019s own comments. '
                f'Nothing here comes from anyone\u2019s data.</p>'
                f'<p>How the pieces fit is in <a href="/docs/architecture">How it is built</a>; how to call them in <a href="/docs/api">Using the API</a>; '
                f'the same material as machine-readable files at <a href="/openapi.json">/openapi.json</a>, <a href="/openapi/actions.md">/openapi/actions.md</a> '
                f'and <code>/openapi/domains/&lt;domain&gt;.json</code>.</p>'
                f'<div style="overflow-x:auto"><table><thead><tr><th>Domain</th><th>Tables</th><th>Actions</th><th>What it covers</th></tr></thead><tbody>{"".join(rows)}</tbody></table></div>')
        return self._schema_shell("Schema reference", f"Every table, field and action of SORlean\u2019s PostgreSQL schema, one page per domain, generated from the API contract.",
                                  "/docs/schema", [("Help docs", "/docs"), ("Schema reference", "/docs/schema")], body)

    def _schema_domain(self, domain):
        o = self.schema_overview(domain)
        if o is None:
            return None

        def typ(f):
            t = f.get("type", "")
            t = "|".join(x for x in t if x != "null") if isinstance(t, list) else (t or "object")
            if f.get("format") in ("date", "date-time", "int64", "duration", "uuid"):
                t = {"int64": "bigint", "date-time": "timestamp"}.get(f["format"], f["format"])
            if t == "array" and isinstance(f.get("items"), dict):
                t = typ(f["items"]) + "[]"
            if f.get("enum"):
                t += ": " + ", ".join(str(v) for v in f["enum"] if v is not None)
            return t

        def notes(f):
            out = []
            if f.get("x-references"):
                out.append(f'\u2192 <a href="{ref_href(f["x-references"])}"><code>{esc(f["x-references"])}</code></a>')
            if f.get("x-changed-by") == "action":
                out.append("changed by an action")
            elif f.get("readOnly"):
                out.append("set by the database")
            if f.get("writeOnly"):
                out.append("write-only")
            if f.get("deprecated"):
                out.append("deprecated")
            return " \u00b7 ".join(out)

        def ref_href(full):
            d, _, tbl = full.partition(".")
            return f"/docs/schema/{d}#{tbl}" if d in self.domains() else "/docs/schema"

        intro = (f'<p>{esc(o["description"])} {len(o["tables"])} tables and views, {len(o["actions"])} actions, rendered from '
                 f'<a href="/openapi/domains/{domain}.json">/openapi/domains/{domain}.json</a>{" (contract " + esc(o["version"]) + ")" if o["version"] else ""}. '
                 f'Resources are read and written at their path; a field marked as set by the database is derived (totals, numbers, statuses) and refused on a write; '
                 f'a field changed by an action moves only through the action its description names. <a href="/docs/schema">All domains</a>.</p>')
        BASE = ("id", "created_at", "updated_at", "created_by", "updated_by", "extra")
        base_fields = next((t["fields"] for t in o["tables"] if all(b in t["fields"] for b in BASE)), None)
        base_rows = "".join(f'<tr><td><code>{esc(b)}</code></td><td>{esc(typ(base_fields[b]))}</td><td>{esc(base_fields[b].get("description", ""))}'
                            + (f' <span class="text-ink-3">{notes(base_fields[b])}</span>' if notes(base_fields[b]) else "") + "</td></tr>" for b in BASE) if base_fields else ""
        common = (f'<h2 id="every-table">Fields every table has</h2><p>Each table starts with the same six fields, listed once here and left out of the tables below: '
                  f'the key, who created and last changed the row and when, all set by the database, and <code>extra</code>, the custom fields validated against '
                  f'<code>core.custom_field</code>.</p><div style="overflow-x:auto"><table><thead><tr><th>Field</th><th>Type</th><th>Meaning</th></tr></thead><tbody>{base_rows}</tbody></table></div>') if base_fields else ""
        toc = "<ul>" + "".join(f'<li><a href="#{t["name"].split(".", 1)[1]}"><code>{esc(t["name"])}</code></a>{" (view)" if t["view"] else ""}: {esc(_clip(t["description"], 120))}</li>' for t in o["tables"]) + "</ul>"
        parts = []
        for t in o["tables"]:
            tbl = t["name"].split(".", 1)[1]
            meta = []
            if t["view"]:
                meta.append("view, read-only")
            if t["flags"]:
                meta.append(", ".join(t["flags"]))
            if t["access"]:
                meta.append(f'read needs {t["access"]["read"]}, write needs {t["access"]["write"]} on {t["access"]["domain"]}')
            rows = []
            for name, f in t["fields"].items():
                if base_fields and name in BASE and f.get("description") == base_fields[name].get("description"):
                    continue   # listed once at the top of the page
                extra = notes(f)
                rows.append(f'<tr><td><code>{esc(name)}</code></td><td>{esc(typ(f))}</td><td>{esc(f.get("description", ""))}'
                            + (f' <span class="text-ink-3">{extra}</span>' if extra else "") + "</td></tr>")
            meta_text = f' \u00b7 {esc("; ".join(meta))}' if meta else ""
            parts.append(f'<h2 id="{esc(tbl)}"><code>{esc(t["name"])}</code></h2><p>{esc(t["description"])}</p>'
                         + f'<p class="text-sm text-ink-3">Resource <code>{esc(t["path"])}</code>{meta_text}</p>'
                         + f'<div style="overflow-x:auto"><table><thead><tr><th>Field</th><th>Type</th><th>Meaning</th></tr></thead><tbody>{"".join(rows)}</tbody></table></div>')
        act_rows = []
        for a in o["actions"]:
            when = "; ".join(f"{k} in {', '.join(v)}" for k, v in (a["when"] or {}).items()) if a["when"] else "\u2014"
            ro = ' <span class="text-ink-3">(read-only)</span>' if a["read_only"] else ""
            emits = f' <span class="text-ink-3">Emits {esc(", ".join(a["emits"]))}</span>' if a["emits"] else ""
            act_rows.append(f'<tr><td><code>{esc(a["name"])}</code>{ro}</td><td>{esc(", ".join(a["arguments"]))}</td><td>{esc(when)}</td><td>{esc(a["summary"])}{emits}</td></tr>')
        actions = (f'<h2 id="actions">Actions</h2><p>Business operations: <code>POST /{domain}/actions/&lt;name&gt;</code> with the arguments as JSON, '
                   f'one transaction each. Read-only ones change nothing. The states column is where the action applies; the database still checks.</p>'
                   f'<div style="overflow-x:auto"><table><thead><tr><th>Action</th><th>Arguments</th><th>Applies when</th><th>Does</th></tr></thead><tbody>{"".join(act_rows)}</tbody></table></div>') if o["actions"] else ""
        title = f"The {domain} domain: tables, fields and actions"
        desc = _clip(f"{o['description']} {len(o['tables'])} tables and {len(o['actions'])} actions of SORlean\u2019s {domain} domain, every field with its meaning, from the generated contract.", 160)
        return self._schema_shell(title, desc, f"/docs/schema/{domain}", [("Help docs", "/docs"), ("Schema reference", "/docs/schema"), (domain, f"/docs/schema/{domain}")],
                                  intro + "<h2>Tables</h2>" + toc + common + "".join(parts) + actions)

    # ------------------------------------------------------------------ the buyers' hub (client/public/hub)
    def hub_manifest(self):
        def load():
            try:
                with open(self._path("hub", "manifest.json"), encoding="utf-8") as f:
                    return json.load(f)
            except (OSError, ValueError):
                return {"families": [], "languages": ["en"], "strings": {}, "pages": []}
        return self._cached("hub-manifest", ["hub/manifest.json"], load)

    def agents(self):
        """client/public/hub/agents.json: the agents a visitor can hand the deployment to, and the prompt they are given."""
        def load():
            try:
                with open(self._path("hub", "agents.json"), encoding="utf-8") as f:
                    return json.load(f)
            except (OSError, ValueError):
                return {"agents": [], "prompt": {}, "defaults": {}}
        return self._cached("hub-agents", ["hub/agents.json"], load)

    def prompts(self):
        """client/public/hub/prompts.json: the extension prompt library, one ready-made prompt per request companies make."""
        def load():
            try:
                with open(self._path("hub", "prompts.json"), encoding="utf-8") as f:
                    return json.load(f)
            except (OSError, ValueError):
                return {"categories": [], "prompts": []}
        return self._cached("hub-prompts", ["hub/prompts.json"], load)

    def agent(self, slug):
        return next((a for a in self.agents().get("agents", []) if a["slug"] == slug), None)

    def deploy_prompt(self, agent):
        """The prompt for one agent, with {company} and {country} left as placeholders (the page fills them in, the script re-fills them)."""
        p = self.agents().get("prompt", {})
        routes = (p.get("terminal", ""), p.get("browser", "")) if agent.get("kind") == "terminal" else (p.get("browser", ""), p.get("terminal", ""))
        return "\n\n".join(x for x in (agent.get("preface", ""), p.get("intro", ""), routes[0], routes[1], p.get("after", "")) if x)

    def deploy_panel(self, agent, lang="en", single=False):
        """One agent's panel: how to hand it the prompt, the prompt itself (filled with the defaults), copy, and the page about it."""
        s, d = self.hub_strings(lang), self.agents().get("defaults", {})
        tpl = self.deploy_prompt(agent)
        shown = tpl.replace("{company}", d.get("company", "Your Company Ltd")).replace("{country}", d.get("country", "GB"))
        about = "" if single else f'<a class="btn" href="{("" if lang == "en" else "/" + lang) if self.hub_page(lang, "deploy", agent["slug"]) else ""}/deploy/{agent["slug"]}">{esc(s.get("deploy_about", "About deploying with {agent}").replace("{agent}", agent["name"]))}</a>'
        return (f'<div role="tabpanel" id="deploy-panel-{agent["slug"]}" aria-labelledby="deploy-tab-{agent["slug"]}" data-agent="{agent["slug"]}"{"" if single else " hidden"}>'
                f'<p class="mt-5 text-sm text-ink-2 leading-6">{_inline(agent.get("how", ""))}</p>'
                f'<pre class="hub-deploy-prompt" data-template="{esc(tpl)}" tabindex="0"><code>{esc(shown)}</code></pre>'
                f'<div class="mt-4 flex flex-wrap gap-2"><button type="button" class="btn btn-primary" data-copy data-copied="{esc(s.get("deploy_copied", "Copied"))}" '
                f'data-select="{esc(s.get("deploy_select", "Select the text and copy it"))}">{esc(s.get("deploy_copy", "Copy the prompt"))}</button>{about}</div></div>')

    def deploy_widget(self, lang="en"):
        """The card that ends every public page: pick your agent, copy the prompt, and SORlean runs on your own Railway account."""
        man, s, d = self.agents(), self.hub_strings(lang), self.agents().get("defaults", {})
        agents = man.get("agents", [])
        if not agents:
            return ""
        tabs = "".join(f'<button type="button" role="tab" id="deploy-tab-{a["slug"]}" aria-controls="deploy-panel-{a["slug"]}" aria-selected="{"true" if i == 0 else "false"}" '
                       f'data-agent="{a["slug"]}" class="btn btn-sm{" btn-primary" if i == 0 else ""}">{esc(a["name"])}</button>' for i, a in enumerate(agents))
        panels = "".join(self.deploy_panel(a, lang).replace(" hidden>", ">", 1) if i == 0 else self.deploy_panel(a, lang) for i, a in enumerate(agents))
        countries = "".join(f'<option value="{c}"{" selected" if c == d.get("country", "GB") else ""}>{c}</option>' for c in ("BE", "FR", "GB", "LU", "NL"))
        return (f'<section class="hub-deploy" data-deploy aria-labelledby="deploy-title">'
                f'<p class="text-xs font-semibold uppercase tracking-wider text-ink-3">{esc(s.get("deploy_eyebrow", "Ready to run it?"))}</p>'
                f'<h2 id="deploy-title" class="mt-2 text-2xl sm:text-3xl font-semibold tracking-tight text-ink">{esc(s.get("deploy_title", "Hand the deployment to your agent"))}</h2>'
                f'<p class="mt-3 text-ink-2 leading-7 max-w-2xl">{esc(s.get("deploy_text", "Pick the agent you use and copy its prompt. A few minutes later SORlean runs on your own Railway account, with your company created and your administrator account ready to sign in."))}</p>'
                f'<div class="mt-5 grid gap-3 sm:grid-cols-2 max-w-lg"><label class="block text-sm text-ink-2">{esc(s.get("deploy_company", "Your company"))}'
                f'<input class="input mt-1 w-full" name="company" value="{esc(d.get("company", "Your Company Ltd"))}" maxlength="80" autocomplete="organization"></label>'
                f'<label class="block text-sm text-ink-2">{esc(s.get("deploy_country", "Country of the books"))}<select class="input mt-1 w-full" name="country">{countries}</select></label></div>'
                f'<div role="tablist" aria-label="{esc(s.get("deploy_tabs", "Your agent"))}" class="mt-6 flex flex-wrap gap-2">{tabs}</div>{panels}'
                f'<p class="mt-6 text-sm text-ink-3">{esc(s.get("deploy_alt_before", "No agent at hand?"))} <a class="text-accent hover:underline underline-offset-2" href="{esc(man.get("railway_template", ""))}">{esc(s.get("deploy_alt_button", "Deploy on Railway in one click"))}</a>'
                f'{esc(s.get("deploy_alt_or", ", or read the "))}<a class="text-accent hover:underline underline-offset-2" href="/docs/deploy">{esc(s.get("deploy_alt_docs", "deployment guide"))}</a>.</p></section>')

    def deploy_chrome(self, doc, lang="en", omit=False):
        return doc.replace("<!-- deploy-widget -->", "" if omit or not self.site else self.deploy_widget(lang), 1)

    def hub_strings(self, lang):
        s = self.hub_manifest().get("strings", {})
        return {**s.get("en", {}), **s.get(lang, {})}

    def hub_family_of(self, code):
        return next((f for f in self.hub_manifest().get("families", []) if f["code"] == code), None)

    def hub_url(self, page):
        """The address of a hub page: an optional language prefix, the family's URL, and the slug unless the family is a single page."""
        fam = self.hub_family_of(page["section"]) or {"url": "/" + page["section"]}
        return ("" if page["lang"] == "en" else "/" + page["lang"]) + fam["url"] + ("" if fam.get("single") else "/" + page["slug"])

    def hub_family(self, parts):
        """(lang, family, slug or None) when parts address the hub (/why, /guides/x, /fr/cost ...), else None."""
        man = self.hub_manifest()
        p, lang = list(parts), "en"
        if p and p[0] in man.get("languages", []) and p[0] != "en":
            lang = p.pop(0)
        if not p:
            return None
        fam = next((f for f in man.get("families", []) if f["url"] == "/" + p[0]), None)
        if fam is None or not all(re.fullmatch(r"[a-z0-9-]+", x) for x in p):
            return None
        if fam.get("single"):
            return (lang, fam, None) if len(p) == 1 else None
        return (lang, fam, p[1] if len(p) == 2 else None) if len(p) <= 2 else None

    def hub_page(self, lang, section, slug=None):
        for p in self.hub_manifest().get("pages", []):
            if p["lang"] == lang and p["section"] == section and (slug is None or p["slug"] == slug):
                return p
        return None

    def hub_group(self, page):
        """Every language version of a page (itself included), for hreflang."""
        root = page.get("translation_of") or page["slug"]
        return [p for p in self.hub_manifest().get("pages", []) if p["section"] == page["section"]
                and (p.get("translation_of") or p["slug"]) == root]

    def hub(self, parts):
        """A hub page, a family index, or None (404)."""
        res = self.hub_family(parts)
        if res is None:
            return None
        lang, fam, slug = res
        if fam.get("single") or slug is not None:
            page = self.hub_page(lang, fam["code"], slug)
            if page is None:
                return None
            return self._cached(("hub", lang, fam["code"], slug or ""), ["hub.html", "hub/manifest.json", "hub/agents.json", "hub/prompts.json", "hub/" + page["path"]], lambda: self._hub(page))
        if not any(p["section"] == fam["code"] and p["lang"] == lang for p in self.hub_manifest().get("pages", [])):
            return None
        return self._cached(("hub-index", lang, fam["code"]), ["hub.html", "hub/manifest.json", "hub/agents.json", "hub/prompts.json"], lambda: self._hub_index(lang, fam))

    def hub_missing(self):
        def build():
            try:
                with open(self._path("hub.html"), encoding="utf-8") as f:
                    doc = f.read()
            except OSError:
                return None
            doc = re.sub(r"<title>.*?</title>", f"<title>Page not found | {SITE}</title>", doc, count=1, flags=re.S)
            doc = self.hub_chrome(doc, "en")
            doc = re.sub(r'(<div id="hub"[^>]*>).*?(</div>\s*<aside)', lambda m: m.group(1) + '<h1 class="text-3xl font-semibold tracking-tight">Page not found</h1>'
                         '<p class="mt-4 text-ink-2">This page does not exist. <a class="text-accent" href="/for-companies">Start from the overview</a>.</p>' + m.group(2), doc, count=1, flags=re.S)
            return doc.replace("</head>", '  <meta name="robots" content="noindex">\n</head>', 1).encode()
        return self._cached("hub-missing", ["hub.html", "hub/manifest.json"], build)

    def hub_chrome(self, doc, lang):
        """The For companies menu and the footer links, written into a shell (the landing page or hub.html)."""
        return (doc.replace("<!-- companies-menu -->", self.companies_menu(lang), 1).replace("<!-- hub-footer -->", self.hub_footer_links(lang), 1)
                .replace("<!-- extensions-menu -->", self.extensions_menu(), 1))

    def companies_menu(self, lang="en"):
        """The For companies menu: the single pages as one "Start here" column, then one column of short titles per family of pages."""
        man, s = self.hub_manifest(), self.hub_strings(lang)
        agents = {a["slug"]: a["name"] for a in self.agents().get("agents", [])}

        def pages_of(fam):
            return [p for p in man.get("pages", []) if p["section"] == fam["code"] and p["lang"] == lang] or \
                   [p for p in man.get("pages", []) if p["section"] == fam["code"] and p["lang"] == "en"]

        def short(p):
            """A menu label: the page's own `menu`, the agent's name, or the title without the "SORlean and/for" prefix."""
            if p.get("menu"):
                return p["menu"]
            if p["section"] == "deploy" and p["slug"] in agents:
                return agents[p["slug"]]
            label = re.sub(r"^SORlean (and|for|et|pour|en|voor) ", "", p["title"])
            return label[:1].upper() + label[1:]

        def item(p, label=None):
            return (f'<li><a href="{self.hub_url(p)}" class="block rounded-md px-2 py-1 text-sm text-ink-2 hover:text-ink hover:bg-subtle focus-visible:bg-subtle">'
                    f'{esc(label or short(p))}</a></li>')

        def column(icon, label, items):
            return (f'<div><p class="flex items-center gap-1.5 px-2 mb-1 text-2xs uppercase tracking-wide font-semibold text-ink-3">{_svg(icon)}{esc(label)}</p>'
                    f'<ul class="space-y-0.5">{items}</ul></div>')

        singles = [fam for fam in man.get("families", []) if fam.get("single") and pages_of(fam)]
        cols = [column("home", s.get("menu_start", "Start here"), "".join(item(pages_of(fam)[0], _fam_text(fam, "label", lang)) for fam in singles))]
        for fam in man.get("families", []):
            pages = [] if fam.get("single") else pages_of(fam)
            if pages:
                cols.append(column(MENU_ICON.get(fam["code"], "file"), _fam_text(fam, "label", lang), "".join(item(p) for p in pages[:10])))
        return "".join(cols)

    def hub_footer_links(self, lang="en"):
        man = self.hub_manifest()
        out = []
        for fam in man.get("families", []):
            if any(p["section"] == fam["code"] and p["lang"] == lang for p in man.get("pages", [])):
                out.append(f'<a href="{("" if lang == "en" else "/" + lang) + fam["url"]}" class="hover:text-ink">{esc(_fam_text(fam, "label", lang))}</a>')
        return "".join(out)

    def hub_cta(self, lang, page=None):
        """The card that ends every hub page: try the demo, set up a company (prefilled for the page), talk to the implementer."""
        s = self.hub_strings(lang)
        cta = (page or {}).get("cta") or {}
        setup = "/app/setup"
        if cta.get("preset") or cta.get("description"):
            q = {k: v for k, v in (("preset", cta.get("preset")), ("description", cta.get("description"))) if v}
            setup += "?" + "&".join(f"{k}={_q(v)}" for k, v in q.items())
        contact = self.hub_page(lang, "contact") or self.hub_page("en", "contact")
        talk = self.hub_url(contact) if contact else "/contact"
        return (f'<div class="card p-5 space-y-3" data-cta-card><p class="text-sm font-semibold text-ink">{esc(s.get("cta_title", "See it for yourself"))}</p>'
                f'<p class="text-xs text-ink-3 leading-5">{esc(s.get("cta_text", ""))}</p>'
                f'<a href="/app/start" class="btn btn-primary w-full" data-cta="try">{esc(s.get("cta_try", "Try it as nine users"))}</a>'
                f'<a href="{esc(setup)}" class="btn w-full" data-cta="setup">{esc(s.get("cta_setup", "Set up your company"))}</a>'
                f'<a href="{esc(talk)}" class="btn w-full" data-cta="talk">{esc(s.get("cta_talk", "Talk to the implementer"))}</a></div>')

    def _hub_shell(self, lang, title, desc, path, crumbs, body, graph, alternates, page=None, eyebrow=""):
        try:
            with open(self._path("hub.html"), encoding="utf-8") as f:
                doc = f.read()
        except OSError:
            return None
        doc = self.hub_chrome(doc, lang)
        doc = self.deploy_chrome(doc, lang, omit=bool(page and page.get("section") == "deploy"))
        doc = doc.replace("<!-- cta-card -->", self.hub_cta(lang, page))
        article = (f'<article class="docs-prerender hub-prerender">' + (f'<p class="text-xs font-medium text-accent mb-2">{esc(eyebrow)}</p>' if eyebrow else "")
                   + f'<h1 class="text-3xl sm:text-[40px] leading-tight font-semibold tracking-tight text-ink text-balance">{esc(title)}</h1>{body}</article>')
        doc = re.sub(r'(<div id="hub"[^>]*>).*?(</div>\s*<aside)', lambda m: m.group(1) + article + m.group(2), doc, count=1, flags=re.S)
        return self.head(doc, title=f"{title} | {SITE}", desc=desc, path=path, graph=graph + [self.breadcrumbs(crumbs)], og_type="article",
                         alternates=alternates, lang=lang).encode()

    def _hub(self, page):
        try:
            with open(self._path("hub", page["path"]), encoding="utf-8") as f:
                md = f.read()
        except OSError:
            return None
        s = self.hub_strings(page["lang"])
        fam = self.hub_family_of(page["section"]) or {"label": page["section"], "url": "/" + page["section"]}
        collect = {"lang": page["lang"], "path": self.hub_url(page), "seo": self}
        body, h1 = markdown(md, collect)
        title = h1 or page["title"]
        path = self.hub_url(page)
        desc = _clip(page.get("summary", ""), 160)
        lang_prefix = "" if page["lang"] == "en" else "/" + page["lang"]
        root = self.hub_page(page["lang"], "companies") or self.hub_page("en", "companies")
        crumbs = [(s.get("crumb_root", "For companies"), self.hub_url(root) if root else "/for-companies")]
        if not fam.get("single"):
            crumbs.append((_fam_text(fam, "label", page["lang"]), lang_prefix + fam["url"]))
        if page["section"] != "companies":
            crumbs.append((page["title"], path))
        article = {"@type": "Article", "@id": self.url(path) + "#article", "headline": title, "description": desc, "url": self.url(path),
                   "inLanguage": page["lang"], "isPartOf": {"@id": self.url("/#website")}, "publisher": {"@id": self.url("/#organization")},
                   "author": {"@id": self.url("/#organization")}, "articleSection": _fam_text(fam, "label", page["lang"]), "keywords": ", ".join(page.get("keywords", [])),
                   "about": {"@type": "SoftwareApplication", "name": SITE, "url": self.url("/")}}
        if page.get("updated"):
            article["dateModified"] = page["updated"]
        graph = [article]
        if collect.get("faq"):
            graph.append({"@type": "FAQPage", "@id": self.url(path) + "#faq", "mainEntity": [
                {"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": a}} for q, _, a in collect["faq"]]})
        alternates = [(p["lang"], self.hub_url(p)) for p in self.hub_group(page)]
        return self._hub_shell(page["lang"], title, desc, path, crumbs, body, graph, alternates, page=page, eyebrow=_fam_text(fam, "label", page["lang"]))

    def _hub_index(self, lang, fam):
        man = self.hub_manifest()
        s = self.hub_strings(lang)
        pages = [p for p in man.get("pages", []) if p["section"] == fam["code"] and p["lang"] == lang]
        path = ("" if lang == "en" else "/" + lang) + fam["url"]
        items = "".join(f'<li><a href="{self.hub_url(p)}"><strong>{esc(p["title"])}</strong></a><br>{esc(p.get("summary", ""))}</li>' for p in pages)
        label, intro = _fam_text(fam, "label", lang), _fam_text(fam, "intro", lang)
        body = f'<p>{esc(intro)}</p><ul>{items}</ul>'
        root = self.hub_page(lang, "companies") or self.hub_page("en", "companies")
        crumbs = [(s.get("crumb_root", "For companies"), self.hub_url(root) if root else "/for-companies"), (label, path)]
        graph = [{"@type": "CollectionPage", "@id": self.url(path) + "#page", "name": label, "url": self.url(path), "inLanguage": lang,
                  "description": _clip(intro, 160), "isPartOf": {"@id": self.url("/#website")},
                  "mainEntity": {"@type": "ItemList", "numberOfItems": len(pages), "itemListElement": [
                      {"@type": "ListItem", "position": i + 1, "name": p["title"], "url": self.url(self.hub_url(p))} for i, p in enumerate(pages)]}}]
        alternates = [(l, ("" if l == "en" else "/" + l) + fam["url"]) for l in man.get("languages", ["en"])
                      if any(p["section"] == fam["code"] and p["lang"] == l for p in man.get("pages", []))]
        return self._hub_shell(lang, label, _clip(intro, 160), path, crumbs, body, graph, alternates, eyebrow=s.get("crumb_root", "For companies"))

    # ------------------------------------------------------------------ head tags and structured data
    def head(self, doc, title, desc, path, graph, og_type=None, alternates=None, lang=None):
        """alternates: [(lang, path)] of every language version of the page (hreflang, with x-default on the English one);
        lang: the page's language, written into <html lang>."""
        doc = re.sub(r"<title>.*?</title>", lambda m: f"<title>{esc(title)}</title>", doc, count=1, flags=re.S)
        if lang:
            doc = re.sub(r'<html lang="[a-zA-Z-]+">', f'<html lang="{esc(lang)}">', doc, count=1)
        for attr, key, value in (("name", "description", desc), ("property", "og:title", title), ("property", "og:description", desc),
                                 ("property", "og:type", og_type)):
            if value:
                doc = re.sub(rf'<meta {attr}="{re.escape(key)}" content="[^"]*">', lambda m: f'<meta {attr}="{key}" content="{esc(value)}">', doc, count=1)
        doc = doc.replace('content="/app/assets/og.png"', f'content="{esc(self.url("/app/assets/og.png"))}"')
        extra = [f'  <meta name="twitter:title" content="{esc(title)}">', f'  <meta name="twitter:description" content="{esc(desc)}">',
                 f'  <meta name="twitter:image" content="{esc(self.url("/app/assets/og.png"))}">',
                 '  <meta property="og:image:alt" content="SORlean: schema first, interface optional">']
        if self.base:
            extra += [f'  <link rel="canonical" href="{esc(self.url(path))}">', f'  <meta property="og:url" content="{esc(self.url(path))}">']
            if alternates and len(alternates) > 1:
                extra += [f'  <link rel="alternate" hreflang="{esc(l)}" href="{esc(self.url(pth))}">' for l, pth in alternates]
                default = next((pth for l, pth in alternates if l == "en"), alternates[0][1])
                extra.append(f'  <link rel="alternate" hreflang="x-default" href="{esc(self.url(default))}">')
        ld = json.dumps({"@context": "https://schema.org", "@graph": graph}, ensure_ascii=False, separators=(",", ":"))
        extra.append('  <script type="application/ld+json">' + ld.replace("</", "<\\/") + "</script>")
        return doc.replace("</head>", "\n".join(extra) + "\n</head>", 1)

    def site_graph(self, desc):
        return [
            {"@type": "Organization", "@id": self.url("/#organization"), "name": SITE, "url": self.url("/"),
             "logo": self.url("/app/assets/logo.svg"), "sameAs": [REPO]},
            {"@type": "WebSite", "@id": self.url("/#website"), "name": SITE, "url": self.url("/"), "inLanguage": "en",
             "publisher": {"@id": self.url("/#organization")}},
            {"@type": "SoftwareApplication", "name": SITE, "url": self.url("/"), "description": desc,
             "applicationCategory": "BusinessApplication", "applicationSubCategory": "ERP",
             "operatingSystem": "Linux, macOS, Windows (PostgreSQL 15+)", "license": "https://opensource.org/licenses/MIT",
             "isAccessibleForFree": True, "codeRepository": REPO, "programmingLanguage": ["SQL", "Python", "JavaScript"],
             **({"softwareVersion": self.version()} if self.version() else {}),
             "offers": {"@type": "Offer", "price": "0", "priceCurrency": "EUR"}, "publisher": {"@id": self.url("/#organization")}},
        ]

    def breadcrumbs(self, crumbs):
        return {"@type": "BreadcrumbList", "itemListElement": [
            {"@type": "ListItem", "position": i + 1, "name": name, "item": self.url(path)} for i, (name, path) in enumerate(crumbs)]}

    # ------------------------------------------------------------------ the extensions, from the manifest
    def extensions(self):
        return [p for p in self.manifest().get("pages", []) if p.get("section") == EXT_SECTION and p.get("slug") != "extensions"]

    POPULAR_PROMPTS = ("delivery-window", "second-approval", "customer-returns", "credit-hold", "weekly-kpi-digest", "shop-order-import")

    def popular_prompts(self):
        """The landing page's sample of the prompt library: the popular prompts as cards, each opening its card in /prompts."""
        by_slug = {p["slug"]: p for p in self.prompts().get("prompts", [])}
        picks = [by_slug[x] for x in self.POPULAR_PROMPTS if x in by_slug]
        return "".join(f'<a href="/prompts#prompt-{esc(p["slug"])}" class="card p-5 block hover:border-accent/60 transition-colors">'
                       f'<p class="text-xs text-ink-3">{esc(p["category"])} · {esc(p.get("kind", ""))}</p><h3 class="mt-1 text-lg font-medium text-ink">{esc(p["title"])}</h3>'
                       f'<p class="mt-2 text-sm text-ink-2 leading-6">{esc(p["summary"])}</p></a>' for p in picks)

    def extensions_menu(self):
        """The Extensions menu, built from the prompt library: the areas with their counts, a few popular prompts, and the compliance
        add-ons, every link into /prompts (the docs page stays as "how they are built", in the shell's footer line)."""
        lib = self.prompts(); prompts = lib.get("prompts", [])
        if not prompts:
            return ""
        link = 'class="block rounded-md px-2 py-1 text-sm text-ink-2 hover:text-ink hover:bg-subtle focus-visible:bg-subtle"'
        def column(icon, label, items):
            return (f'<div><p class="flex items-center gap-1.5 px-2 mb-1 text-2xs uppercase tracking-wide font-semibold text-ink-3">{_svg(icon)}{esc(label)}</p>'
                    f'<ul class="space-y-0.5">{items}</ul></div>')
        areas = "".join(f'<li><a href="/prompts?category={_q(c)}" {link}>{esc(c)} <span class="text-ink-3">{sum(1 for p in prompts if p["category"] == c)}</span></a></li>'
                        for c in lib.get("categories", []) if c != "Compliance" and any(p["category"] == c for p in prompts))
        by_slug = {p["slug"]: p for p in prompts}
        popular = [by_slug[x] for x in self.POPULAR_PROMPTS if x in by_slug] or [p for p in prompts if p["category"] != "Compliance"][:6]
        pop = "".join(f'<li><a href="/prompts#prompt-{esc(p["slug"])}" {link}>{esc(p["title"])}</a></li>' for p in popular)
        comp = "".join(f'<li><a href="/prompts#prompt-{esc(p["slug"])}" {link}>{esc(p["title"])}</a></li>' for p in prompts if p["category"] == "Compliance")
        return column("columns", "By area", areas) + column("sparkles", "Popular prompts", pop) + column("file", "Compliance add-ons", comp)

    # ------------------------------------------------------------------ crawl files
    def robots(self):
        lines = ["User-agent: *", "Allow: /", "Disallow: /app/", "Allow: /app/assets/", "Allow: /app/js/", "Allow: /app/docs/",
                 "Disallow: /demo/", "Disallow: /auth/"]
        if self.base:
            lines.append(f"Sitemap: {self.base}/sitemap.xml")
        return ("\n".join(lines) + "\n").encode()

    def sitemap(self):
        man = self.manifest()
        rows = [("/", None), ("/docs", None), ("/prompt-builder", None), ("/api-spec", None), ("/3d-immersive", None), ("/design-system", None), ("/showcase", None)]
        rows += [(self.docs_path(p["slug"]), p.get("updated")) for p in man.get("pages", []) if p.get("slug") != "start"]
        rows += [("/docs/schema", None)] + [(f"/docs/schema/{d}", None) for d in self.domains()]
        rows += [(self.hub_url(p), p.get("updated")) for p in self.hub_manifest().get("pages", [])]
        rows += [(("" if lang == "en" else "/" + lang) + f["url"], None) for f in self.hub_manifest().get("families", []) if not f.get("single")
                 for lang in self.hub_manifest().get("languages", ["en"]) if any(p["section"] == f["code"] and p["lang"] == lang for p in self.hub_manifest().get("pages", []))]
        urls = "".join(f"<url><loc>{esc(self.url(path))}</loc>" + (f"<lastmod>{esc(mod)}</lastmod>" if mod else "") + "</url>"
                       for path, mod in rows)
        return ('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'
                + urls + "</urlset>\n").encode()

    def llms(self):
        """/llms.txt: what SORlean is, then every page of the docs with its HTML and Markdown address, then the machine-readable
        files (llmstxt.org). Everything comes from the manifest and the files beside the spec."""
        man = self.manifest()
        v = self.version()
        out = [f"# {SITE}", "", f"> Schema first. Interface optional. {IDENTITY}", "",
               f"Version {v}. " if v else "", f"Source: {REPO} (MIT). Agent instructions: {REPO}/blob/main/AGENTS.md. "
               f"Local start: clone, `python3 -m venv .venv && .venv/bin/pip install -r requirements.txt`, then `./demo.sh` "
               f"(PostgreSQL 15+ with citext, pg_trgm, btree_gist, pgcrypto and unaccent). Hosted start: {self.url('/docs/deploy')}.", "",
               f"Start with: the decision guide ({self.url('/docs/choosing')}), the limitations ({self.url('/docs/limitations')}), how it is built "
               f"({self.url('/docs/architecture')}), the API ({self.url('/docs/api')}) and how agents connect ({self.url('/docs/agents')}). Each page below "
               f"is also plain Markdown at its .md address; {self.url('/llms-full.txt')} is every page in one file.", ""]
        out[4:6] = ["".join(out[4:6])]
        for sec in man.get("sections", []):
            pages = [p for p in man.get("pages", []) if p.get("section") == sec]
            if pages:
                out.append(f"## {sec}")
                out += [f"- [{p['title']}]({self.url(self.docs_path(p['slug']))}): {p.get('summary', '')} "
                        f"(Markdown: {self.url('/app/docs/' + p['slug'] + '.md')})" for p in pages]
                out.append("")
        hub = [p for p in self.hub_manifest().get("pages", []) if p["lang"] == "en"]
        if hub:
            out += ["## For companies", "For owners and managers deciding how to run a 20-to-50-person company: why a system of record "
                    "you own, what it costs (the software is free; you pay for implementation and care), comparisons on documented facts, "
                    "one page per kind of business, and how to talk to the implementer."]
            out += [f"- [{p['title']}]({self.url(self.hub_url(p))}): {p.get('summary', '')}" for p in hub]
            out.append("")
        if self.domains():
            out += ["## Schema reference", f"- [Every domain]({self.url('/docs/schema')}): tables, fields and actions, one page per domain, from the generated contract"]
            out += [f"- [{d}]({self.url('/docs/schema/' + d)})" for d in self.domains()]
            out.append("")
        out += ["## Machine-readable",
                f"- [Capability description]({self.url('/capabilities.json')}): what is implemented, measured from the running schema (SORlean's own format)",
                f"- [OpenAPI 3.1, whole API]({self.url('/openapi.json')}): large; prefer one domain at a time",
                f"- [Actions index]({self.url('/openapi/actions.md')}): one line per business action, by domain",
                f"- [MCP server]({self.url('/mcp')}): the Model Context Protocol over Streamable HTTP (POST), the same tools as server/mcp.py; "
                f"without a key, a public demo answers as its read-only agent ({self.url('/docs/mcp')})"]
        out += [f"- [OpenAPI, {d} domain]({self.url('/openapi/domains/' + d + '.json')}) (also .yaml)" for d in self.domains()]
        out += ["", "## Optional", f"- [Showcase]({self.url('/showcase')}): example businesses, each with rules of its own in SQL and a front end of its own",
                f"- [API specification]({self.url('/api-spec')}): the OpenAPI 3.1 contract, readable",
                f"- [Prompt builder]({self.url('/prompt-builder')}): a build prompt for Claude Code or Codex",
                f"- [Schema world]({self.url('/3d-immersive')}): every table and relation of the schema in 3D, with its main flows",
                f"- [Design system]({self.url('/design-system')}): the web client's colour tokens, type and components (HTML, compiled Tailwind CSS, vanilla JS)", ""]
        return "\n".join(out).encode()

    def llms_full(self):
        """/llms-full.txt: every Help Docs page as Markdown, in the manifest's order, each under its title with its address."""
        man = self.manifest()
        rels = ["docs/manifest.json"] + [f"docs/{p['slug']}.md" for p in man.get("pages", [])]

        def build():
            out = [f"# {SITE} documentation", "", f"> {IDENTITY}", "", f"Source: {REPO}. Index: {self.url('/llms.txt')}.", ""]
            for p in man.get("pages", []):
                try:
                    with open(self._path("docs", p["slug"] + ".md"), encoding="utf-8") as f:
                        md = f.read().strip()
                except OSError:
                    continue
                md = re.sub(r"^# .*\n", "", md, count=1)   # the title is the section heading below
                out += ["", "---", "", f"# {p['title']}", "", f"Source: {self.url(self.docs_path(p['slug']))} · Section: {p.get('section', '')}", "", md, ""]
            return "\n".join(out).encode()
        return self._cached("llms-full", rels, build)


def _meta(doc, name):
    if name == "title":
        m = re.search(r"<title>(.*?)</title>", doc, re.S)
    else:
        m = re.search(rf'<meta name="{name}" content="([^"]*)">', doc)
    return html.unescape(m.group(1)) if m else None


def _clip(text, n):
    text = " ".join(str(text).split())
    return text if len(text) <= n else text[: n - 1].rsplit(" ", 1)[0].rstrip(",;:") + "…"


# ------------------------------------------------------------------ Markdown -> HTML (the docs subset, for crawlers)
def slugify(s):
    """The id a heading gets in the browser (client/public/js/docs.js slugify), so links to anchors work before any script runs."""
    s = re.sub(r"[`*_\[\]()]", "", str(s).lower())
    return re.sub(r"^-+|-+$", "", re.sub(r"[^a-z0-9]+", "-", s))


def _anchor(text, used):
    base = slugify(text) or "section"
    a, n = base, 2
    while a in used:
        a, n = f"{base}-{n}", n + 1
    used.add(a)
    return a


def _inline(text):
    out, last = [], 0
    for m in re.finditer(r"(`+)(.+?)\1|\*\*([^*]+)\*\*|\*([^*\s][^*]*)\*|\[([^\]]+)\]\(([^)\s]+)\)", text):
        out.append(esc(text[last:m.start()]))
        if m.group(1):
            out.append(f"<code>{esc(m.group(2))}</code>")
        elif m.group(3) is not None:
            out.append(f"<strong>{_inline(m.group(3))}</strong>")
        elif m.group(4) is not None:
            out.append(f"<em>{_inline(m.group(4))}</em>")
        else:
            href = m.group(6)
            safe = href if re.match(r"(https?://|/|#)", href) else "#"
            out.append(f'<a href="{esc(safe)}">{_inline(m.group(5))}</a>')
        last = m.end()
    out.append(esc(text[last:]))
    return "".join(out)


def _q(v):
    import urllib.parse
    return urllib.parse.quote(str(v), safe="")


def _num(s):
    m = re.search(r"-?[\d][\d,]*(?:\.\d+)?", str(s).replace(" ", ""))
    return float(m.group(0).replace(",", "")) if m else 0.0


def _money(v):
    return f"{int(round(v)):,}"


def _cells(line):
    return [c.strip() for c in line.strip()[2:].split("|")]


def _bars(caption, rows):
    """:::bars Caption / - Label | value | note: themed bars with a hidden table, readable without scripts or styles."""
    data = [(c[0], _num(c[1]) if len(c) > 1 else 0.0, c[1] if len(c) > 1 else "", c[2] if len(c) > 2 else "") for c in rows]
    top = max([abs(v) for _, v, _, _ in data] + [1.0])
    body = "".join(
        f'<div class="hub-bar"><span class="hub-bar-label">{_inline(label)}</span>'
        f'<span class="hub-bar-track"><span class="hub-bar-fill" style="width:{max(0, round(abs(v) / top * 100))}%"></span></span>'
        f'<span class="hub-bar-value">{esc(raw)}</span></div>' + (f'<p class="hub-bar-note">{_inline(note)}</p>' if note else "")
        for label, v, raw, note in data)
    table = "".join(f"<tr><td>{esc(label)}</td><td>{esc(raw)}</td><td>{esc(note)}</td></tr>" for label, v, raw, note in data)
    return (f'<figure class="hub-figure"><figcaption>{_inline(caption)}</figcaption><div class="hub-bars" aria-hidden="true">{body}</div>'
            f'<table class="sr-only"><caption>{esc(caption)}</caption><thead><tr><th>Item</th><th>Value</th><th>Note</th></tr></thead><tbody>{table}</tbody></table></figure>')


def _matrix(caption, header, rows):
    """:::matrix Caption / a header line of columns / - Row | yes | partial | no | text: a table with glyphs that also reads as text."""
    glyph = {"yes": ('<span class="hub-yes" aria-hidden="true">&#10003;</span><span class="sr-only">yes</span>'),
             "partial": ('<span class="hub-partial" aria-hidden="true">&#9680;</span><span class="sr-only">partly</span>'),
             "no": ('<span class="hub-no" aria-hidden="true">&#8211;</span><span class="sr-only">no</span>')}
    head = "".join(f"<th>{_inline(h)}</th>" for h in header)
    body = "".join("<tr>" + "".join(f"<{'th' if j == 0 else 'td'}>{glyph.get(c.lower(), None) or _inline(c)}</{'th' if j == 0 else 'td'}>"
                                    for j, c in enumerate(cells)) + "</tr>" for cells in rows)
    return (f'<figure class="hub-figure"><figcaption>{_inline(caption)}</figcaption><div class="hub-matrix relative" style="overflow-x:auto">'
            f'<table><thead><tr>{head}</tr></thead><tbody>{body}</tbody></table></div></figure>')


def _faq(block, used, collect):
    """:::faq with ### questions: sections with anchors, collected for FAQPage structured data."""
    out, q, ans = [], None, []

    def flush():
        if q is not None:
            html_a, _ = markdown("\n".join(ans))
            text_a = " ".join(re.sub(r"<[^>]+>", "", html_a).split())
            aid = _anchor(q, used)
            out.append(f'<section class="hub-faq-item"><h3 id="{aid}">{_inline(q)}</h3>{html_a}</section>')
            if collect is not None:
                collect.setdefault("faq", []).append((re.sub(r"[`*_]", "", q), html_a, text_a))
    for line in block:
        m = re.match(r"^###\s+(.*)$", line)
        if m:
            flush()
            q, ans = m.group(1).strip(), []
        else:
            ans.append(line)
    flush()
    return '<section class="hub-faq">' + "".join(out) + "</section>"


COST_KEYS = ("seats", "alt_per_seat", "alt_setup", "alt_support", "kickoff", "monthly", "months", "after", "hosting", "years", "ceiling", "start")


def _cost_totals(n):
    """The comparator's arithmetic, mirrored in hub.js. The per-seat route: seats × price × months, its implementation and its yearly
    support plan. The SORlean route: the kickoff in month 1, the monthly plan from month `start` (2 by default) for its term, the
    continued plan after the term, and hosting on the company's own account every month.
    Returns (years, alt_total, sor_total, plan_total, alt_year_one, sor_by_year)."""
    years = max(1, int(n["years"] or 5)); months = 12 * years
    start = max(1, int(n.get("start") or 2))
    alt = n["seats"] * n["alt_per_seat"] * months + n["alt_setup"] + n["alt_support"] * years
    by_year, plan = [], 0.0
    for y in range(years):
        in_plan = sum(1 for m in range(12 * y + 1, 12 * y + 13) if start <= m < start + n["months"])
        in_after = sum(1 for m in range(12 * y + 1, 12 * y + 13) if m >= start + n["months"])
        plan += n["monthly"] * in_plan + n["after"] * in_after
        by_year.append((n["kickoff"] if y == 0 else 0) + n["monthly"] * in_plan + n["after"] * in_after + n["hosting"] * 12)
    sor = n["kickoff"] + plan + n["hosting"] * months
    return years, alt, sor, plan, n["seats"] * n["alt_per_seat"] * 12 + n["alt_setup"] + n["alt_support"], by_year


def _cost(rows):
    """:::cost with `- key | value | label` lines: the comparator's inputs and a worked example computed here, so the page is complete
    without a script (hub.js recomputes the same figures as the reader changes the inputs)."""
    vals, labels = {}, {}
    for c in rows:
        if len(c) >= 2:
            vals[c[0]] = c[1]
            if len(c) > 2:
                labels[c[0]] = c[2]
    n = {k: _num(vals.get(k, 0)) for k in COST_KEYS}
    years, alt, sor, plan, alt_y1, by_year = _cost_totals(n)
    cur = vals.get("currency", "£")
    L = lambda k, d: esc(labels.get(k) or vals.get(k) or d)
    M = lambda v: f"{cur} {_money(v)}"

    def field(k, step="1"):
        return (f'<label class="hub-field"><span>{L(k, k)}</span><input class="input" type="number" min="0" step="{step}" name="{k}" id="cost-{k}" '
                f'value="{int(n[k]) if n[k] == int(n[k]) else n[k]}"></label>')
    form = ('<form class="hub-cost" data-cost novalidate><fieldset><legend>' + L("legend_alt", "The alternative, priced per seat") + "</legend>"
            + field("seats") + field("alt_per_seat") + field("alt_setup", "100") + field("alt_support", "100") + "</fieldset><fieldset><legend>"
            + L("legend_sor", "SORlean: free software, paid work") + "</legend>" + field("kickoff", "100") + field("monthly", "100") + field("months")
            + field("after", "100") + field("hosting") + field("start") + "</fieldset>"
            + '<fieldset><legend>' + L("legend_horizon", "Horizon") + "</legend>" + field("years") + field("ceiling", "100") + "</fieldset>"
            f'<div class="hub-cost-out"><p><span>{L("l_alt_total", "Alternative, total")}</span><output name="alt_total" for="cost-seats">{M(alt)}</output></p>'
            f'<p><span>{L("l_sor_total", "SORlean, total")}</span><output name="sor_total">{M(sor)}</output></p>'
            f'<p><span>{L("l_alt_year", "Alternative, per year")}</span><output name="alt_year">{M(alt / years)}</output></p>'
            f'<p><span>{L("l_sor_year", "SORlean, per year")}</span><output name="sor_year">{M(sor / years)}</output></p>'
            f'<p><span>{L("l_sor_peak", "SORlean, highest year")}</span><output name="sor_peak">{M(max(by_year))}</output></p>'
            f'<p class="hub-cost-ceiling"><span>{L("l_ceiling_check", "Within the junior-employee ceiling")}</span><output name="ceiling_ok" data-yes="{esc(vals.get("yes", "yes"))}" data-no="{esc(vals.get("no", "no"))}">'
            f'{esc(vals.get("yes", "yes") if max(by_year) <= n["ceiling"] or not n["ceiling"] else vals.get("no", "no"))}</output></p></div></form>')
    rows_html = (f'<tr><th>{L("l_software", "Software")}</th><td>{M(n["seats"] * n["alt_per_seat"] * 12 * years)}</td><td>{M(0)}</td></tr>'
                 f'<tr><th>{L("l_setup", "Implementation")}</th><td>{M(n["alt_setup"])}</td><td>{M(n["kickoff"])}</td></tr>'
                 f'<tr><th>{L("l_care", "Support, iterations and maintenance")}</th><td>{M(n["alt_support"] * years)}</td><td>{M(plan)}</td></tr>'
                 f'<tr><th>{L("l_hosting", "Hosting")}</th><td>{L("l_included", "included")}</td><td>{M(n["hosting"] * 12 * years)}</td></tr>'
                 f'<tr><th>{L("l_total", "Total")}</th><td><strong>{M(alt)}</strong></td><td><strong>{M(sor)}</strong></td></tr>'
                 f'<tr><th>{L("l_year_one", "The first year")}</th><td>{M(alt_y1)}</td><td>{M(by_year[0])}</td></tr>')
    example = (f'<figure class="hub-figure"><figcaption>{L("caption", f"A worked example over {years} years")}</figcaption><div style="overflow-x:auto"><table>'
               f'<thead><tr><th></th><th>{L("h_alt", "Per-seat software")}</th><th>{L("h_sor", "SORlean")}</th></tr></thead><tbody>{rows_html}</tbody></table></div>'
               + (f'<p class="hub-figure-note">{_inline(vals["note"])}</p>' if vals.get("note") else "") + "</figure>")
    return example + form


SHEET_ICON = "M6 3h9l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1zM15 3v5h5M8 12h8M8 16h8M12 12v8"


def _folder(caption, rows):
    """:::folder <window title> with `- file | detail | what it becomes` lines: a mockup of a folder of spreadsheets, drawn in HTML."""
    tiles = []
    for c in rows:
        name, detail, becomes = (c + ["", ""])[:3]
        tone = "text-emerald-600 dark:text-emerald-400" if name.lower().endswith((".xlsx", ".xls", ".ods", ".numbers")) else "text-ink-3"
        tiles.append(f'<li class="min-w-0 flex flex-col gap-1 rounded-lg border border-line bg-surface p-3">'
                     f'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" class="w-8 h-8 {tone}"><path d="{SHEET_ICON}"/></svg>'
                     f'<span class="text-sm font-medium text-ink break-all">{esc(name)}</span>'
                     + (f'<span class="text-xs text-ink-3">{esc(detail)}</span>' if detail else "")
                     + (f'<span class="text-xs text-accent">→ {esc(becomes)}</span>' if becomes else "") + "</li>")
    return (f'<figure class="hub-figure hub-folder p-0 sm:p-0 overflow-hidden"><div class="flex items-center gap-2 px-3 py-2 border-b border-line bg-subtle text-xs text-ink-3">'
            f'<span class="flex gap-1" aria-hidden="true"><i class="w-2.5 h-2.5 rounded-full bg-red-400"></i><i class="w-2.5 h-2.5 rounded-full bg-amber-400"></i><i class="w-2.5 h-2.5 rounded-full bg-emerald-400"></i></span>'
            f'<figcaption class="font-medium text-ink-2 !mb-0 !text-xs">{_inline(caption)}</figcaption><span class="ml-auto">{len(tiles)} files</span></div>'
            f'<ul class="grid grid-cols-2 sm:grid-cols-3 gap-3 p-4 list-none m-0">{"".join(tiles)}</ul></figure>')


def _copy_block(caption, buf, collect):
    """:::copy <title> with the text as is: a prompt the reader copies in one click (deploy.js), complete without a script."""
    s = (collect or {}).get("seo"); words = s.hub_strings((collect or {}).get("lang", "en")) if s else {}
    text = "\n".join(buf).strip("\n")
    return (f'<figure class="hub-figure" data-copy-block><figcaption>{_inline(caption)}</figcaption><pre class="hub-deploy-prompt !mt-0" tabindex="0"><code>{esc(text)}</code></pre>'
            f'<p class="mt-3 mb-0"><button type="button" class="btn btn-primary btn-sm" data-copy-text data-copied="{esc(words.get("deploy_copied", "Copied"))}" '
            f'data-select="{esc(words.get("deploy_select", "Select the text and copy it"))}">{esc(words.get("deploy_copy", "Copy the prompt"))}</button></p></figure>')


def _search_key(*parts):
    import unicodedata
    s = " ".join(p for p in parts if p).lower()
    return "".join(c for c in unicodedata.normalize("NFD", s) if unicodedata.category(c) != "Mn")


def _library(collect):
    """:::library: the extension prompt library from hub/prompts.json, complete in the HTML; library.js filters it as you type."""
    seo = (collect or {}).get("seo")
    if seo is None:
        return '<p class="hub-bar-note">The prompt library is on <a href="/prompts">/prompts</a>.</p>'
    lib = seo.prompts(); words = seo.hub_strings((collect or {}).get("lang", "en"))
    prompts = lib.get("prompts", []); cats = [c for c in lib.get("categories", []) if any(p["category"] == c for p in prompts)]
    copy_btn = (f'<button type="button" class="btn btn-sm btn-primary" data-copy-text data-copied="{esc(words.get("deploy_copied", "Copied"))}" '
                f'data-select="{esc(words.get("deploy_select", "Select the text and copy it"))}">{esc(words.get("deploy_copy", "Copy the prompt"))}</button>')
    cards = []
    for p in prompts:
        docs = f'<a class="btn btn-sm" href="{esc(p["docs"])}">{esc(words.get("library_docs", "Read the extension"))}</a>' if p.get("docs") else ""
        cards.append(f'<article class="card p-4 flex flex-col gap-2 min-w-0" id="prompt-{esc(p["slug"])}" data-card data-category="{esc(p["category"])}" '
                     f'data-search="{esc(_search_key(p["title"], p["summary"], p["category"], p.get("kind", ""), " ".join(p.get("tags", []))))}" data-copy-block>'
                     f'<p class="flex items-center gap-2 text-2xs uppercase tracking-wide font-semibold text-ink-3 !my-0 !text-2xs !leading-5"><span>{esc(p["category"])}</span><span aria-hidden="true">·</span><span>{esc(p.get("kind", ""))}</span></p>'
                     f'<h3 class="text-base font-semibold text-ink leading-6 !mt-0 !mb-0">{esc(p["title"])}</h3>'
                     f'<p class="text-sm text-ink-2 !leading-6 !my-0 !text-sm">{esc(p["summary"])}</p>'
                     f'<details class="mt-1"><summary class="cursor-pointer text-sm text-accent select-none">{esc(words.get("library_show", "Show the prompt"))}</summary>'
                     f'<pre class="hub-deploy-prompt !mt-2 max-h-72 !text-xs"><code>{esc(p["prompt"])}</code></pre></details>'
                     f'<div class="mt-auto pt-1 flex flex-wrap items-center gap-2">{copy_btn}{docs}</div></article>')
    chips = "".join(f'<button type="button" class="btn btn-sm" data-filter="{esc(c)}" aria-pressed="false">{esc(c)} <span class="text-ink-3">{sum(1 for p in prompts if p["category"] == c)}</span></button>' for c in cats)
    return (f'<div class="hub-library" data-library><div class="sticky top-14 z-10 -mx-1 px-1 py-3 bg-bg/95 backdrop-blur">'
            f'<label class="sr-only" for="library-q">{esc(words.get("library_search", "Search the prompts"))}</label>'
            f'<div class="relative">{_svg("search", "w-5 h-5 absolute left-3 top-1/2 -translate-y-1/2 text-ink-3 pointer-events-none")}'
            f'<input id="library-q" type="search" class="input w-full !pl-10 !h-12 !text-base" placeholder="{esc(words.get("library_placeholder", "Search: approval, returns, Shopify, VAT, Ireland…"))}" autocomplete="off" spellcheck="false"></div>'
            f'<div class="mt-3 flex flex-wrap gap-2">{chips}</div>'
            f'<p class="text-xs text-ink-3 !mt-4 !mb-0 !text-xs">{esc(words.get("library_showing", "Showing")) } <span data-count>{len(prompts)}</span> {esc(words.get("library_of", "of"))} {len(prompts)} {esc(words.get("library_count", "prompts"))}</p></div>'
            f'<div class="grid gap-4 sm:grid-cols-2 mt-4">{"".join(cards)}</div>'
            f'<p class="text-ink-3 mt-6" data-empty hidden>{esc(words.get("library_empty", "No prompt matches. Try another word, or write your own with the guide below."))}</p></div>')


def _prompt(slug, collect):
    seo = (collect or {}).get("seo")
    agent = seo.agent(slug) if seo else None
    if agent is None:
        return f'<p class="hub-bar-note">The prompt for {esc(slug)} is on <a href="/deploy">/deploy</a>.</p>'
    d = seo.agents().get("defaults", {})
    countries = "".join(f'<option value="{c}"{" selected" if c == d.get("country", "GB") else ""}>{c}</option>' for c in ("BE", "FR", "GB", "LU", "NL"))
    s = seo.hub_strings((collect or {}).get("lang", "en"))
    return (f'<div class="hub-deploy" data-deploy data-prompt="{esc(slug)}"><div class="grid gap-3 sm:grid-cols-2 max-w-lg">'
            f'<label class="block text-sm text-ink-2">{esc(s.get("deploy_company", "Your company"))}<input class="input mt-1 w-full" name="company" value="{esc(d.get("company", "Your Company Ltd"))}" maxlength="80" autocomplete="organization"></label>'
            f'<label class="block text-sm text-ink-2">{esc(s.get("deploy_country", "Country of the books"))}<select class="input mt-1 w-full" name="country">{countries}</select></label></div>'
            + seo.deploy_panel(agent, (collect or {}).get("lang", "en"), single=True) + "</div>")


def _contact(rows, collect):
    """:::contact with `- field | label` lines: the enquiry form, posted to /contact (a script enhances it, the plain post works too)."""
    L = {c[0]: (c[1] if len(c) > 1 else c[0]) for c in rows}
    lang = (collect or {}).get("lang", "en")
    page = (collect or {}).get("path", "/contact")

    def inp(name, kind="text", extra=""):
        return (f'<label class="hub-field"><span>{esc(L.get(name, name))}</span><{"textarea" if kind == "textarea" else "input"} class="input" name="{name}" id="contact-{name}" '
                f'{"" if kind == "textarea" else f"type={chr(34)}{kind}{chr(34)}"} {extra}>' + ("</textarea>" if kind == "textarea" else "") + "</label>")
    return (f'<form class="hub-contact card" method="post" action="/contact" data-contact novalidate>'
            f'<input type="hidden" name="page" value="{esc(page)}"><input type="hidden" name="lang" value="{esc(lang)}">'
            f'<div class="sr-only" aria-hidden="true"><label>Website<input type="text" name="website" tabindex="-1" autocomplete="off"></label></div>'
            + inp("name", "text", 'required maxlength="200" autocomplete="name"') + inp("email", "email", 'required maxlength="254" autocomplete="email"')
            + inp("company_name", "text", 'maxlength="200" autocomplete="organization"') + inp("seats", "number", 'min="1" max="500" inputmode="numeric"')
            + inp("message", "textarea", 'required maxlength="5000" rows="5"')
            + f'<p class="field-error" id="contact-error" hidden role="alert">{esc(L.get("error", "Something went wrong. Please try again, or write to us."))}</p>'
            f'<p class="hub-sent" id="contact-sent" hidden role="status">{esc(L.get("sent", "Thank you. We will answer within two working days."))}</p>'
            f'<button type="submit" class="btn btn-primary">{esc(L.get("submit", "Send"))}</button></form>')


def markdown(md, collect=None):
    """The docs Markdown as simple semantic HTML. Returns (html, title of the "# " heading). collect, when given, receives what
    the hub needs beyond the HTML: the FAQ questions and answers ("faq"), and carries the page's "lang" and "path" to the blocks."""
    lines = md.replace("\r\n", "\n").split("\n")
    out, title, i, used = [], None, 0, set()
    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
            continue
        m = re.match(r"^```(\w*)\s*$", line)
        if m:
            buf, i = [], i + 1
            while i < len(lines) and not re.match(r"^```\s*$", lines[i]):
                buf.append(lines[i])
                i += 1
            i += 1
            out.append(f"<pre><code>{esc(chr(10).join(buf))}</code></pre>")
            continue
        m = re.match(r"^:::(\S+)(?:\s+(.*))?$", line)
        if m:   # flow, steps, schema-map: their lines as a plain list; the hub blocks draw themselves
            buf, i = [], i + 1
            while i < len(lines) and not re.match(r"^:::\s*$", lines[i]):
                buf.append(lines[i])
                i += 1
            i += 1
            kind, caption = m.group(1), (m.group(2) or "").strip()
            rows = [_cells(b) for b in buf if b.strip().startswith("- ")]
            if kind == "bars":
                out.append(_bars(caption, rows))
                continue
            if kind == "matrix":
                body = [b.strip() for b in buf if b.strip()]
                header = [c.strip() for c in body[0].lstrip("- ").split("|")] if body else []
                out.append(_matrix(caption, header, [[c.strip() for c in b.lstrip("- ").split("|")] for b in body[1:]]))
                continue
            if kind == "faq":
                out.append(_faq(buf, used, collect))
                continue
            if kind == "cost":
                out.append(_cost(rows))
                continue
            if kind == "contact":
                out.append(_contact(rows, collect))
                continue
            if kind == "library":   # :::library: the extension prompt library
                out.append(_library(collect))
                continue
            if kind == "folder":   # :::folder <title>: a mockup of a folder of spreadsheets
                out.append(_folder(caption, rows))
                continue
            if kind == "copy":   # :::copy <title>: text with a copy button
                out.append(_copy_block(caption, buf, collect))
                continue
            if kind == "prompt":   # :::prompt <agent slug>: that agent's deployment prompt, from hub/agents.json (the page about the agent)
                out.append(_prompt(caption, collect))
                continue
            items = []
            for b in buf:
                b = b.strip()
                if b.startswith("- "):
                    cells = [c.strip() for c in b[2:].split("|")]
                    items.append(" — ".join(_inline(c) for c in (cells[1:] if len(cells) > 1 else cells) if c and not c.startswith("/")))
            if m.group(2):
                out.append(f"<p><strong>{_inline(m.group(2))}</strong></p>")
            if items:
                out.append("<ol>" + "".join(f"<li>{x}</li>" for x in items) + "</ol>")
            continue
        m = re.match(r"^(#{1,3})\s+(.*)$", line)
        if m:
            level, text = len(m.group(1)), m.group(2).strip()
            i += 1
            if level == 1:
                title = title or text
                continue
            out.append(f'<h{level} id="{_anchor(text, used)}">{_inline(text)}</h{level}>')
            continue
        if re.match(r"^---+\s*$", line):
            out.append("<hr>")
            i += 1
            continue
        if line.startswith(">"):
            buf = []
            while i < len(lines) and lines[i].startswith(">"):
                buf.append(re.sub(r"^>\s?", "", lines[i]))
                i += 1
            buf = [b for b in buf if not re.match(r"^\[!(NOTE|TIP|WARNING)\]\s*$", b)]
            out.append("<blockquote><p>" + _inline(" ".join(b.strip() for b in buf if b.strip())) + "</p></blockquote>")
            continue
        if re.match(r"^\|.*\|\s*$", line) and re.match(r"^\|\s*:?-{2,}", lines[i + 1] if i + 1 < len(lines) else ""):
            rows = []
            while i < len(lines) and re.match(r"^\|.*\|\s*$", lines[i]):
                rows.append([c.strip() for c in lines[i].strip().strip("|").split("|")])
                i += 1
            head = "".join(f"<th>{_inline(c)}</th>" for c in rows[0])
            body = "".join("<tr>" + "".join(f"<td>{_inline(c)}</td>" for c in r) + "</tr>" for r in rows[2:])
            out.append(f"<table><thead><tr>{head}</tr></thead><tbody>{body}</tbody></table>")
            continue
        m = re.match(r"^\s*(-|\d+\.)\s+", line)
        if m:
            tag = "ol" if m.group(1) != "-" else "ul"
            items = []
            while i < len(lines) and (re.match(r"^\s*(-|\d+\.)\s+", lines[i]) or (re.match(r"^\s{2,}\S", lines[i]) and items)):
                lm = re.match(r"^\s*(?:-|\d+\.)\s+(.*)$", lines[i])
                if lm:
                    items.append(lm.group(1))
                else:
                    items[-1] += " " + lines[i].strip()
                i += 1
            out.append(f"<{tag}>" + "".join(f"<li>{_inline(x)}</li>" for x in items) + f"</{tag}>")
            continue
        buf = []
        while i < len(lines) and lines[i].strip() and not re.match(r"^(#{1,3}\s|```|>|\||:::|---+\s*$|\s*(-|\d+\.)\s)", lines[i]):
            buf.append(lines[i].strip())
            i += 1
        if not buf:
            buf.append(lines[i].strip())
            i += 1
        out.append(f"<p>{_inline(' '.join(buf))}</p>")
    return "".join(out), title
