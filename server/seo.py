"""What search engines, link previews and AI crawlers see of the public pages (/, /docs, /docs/<slug>,
/prompt-builder, /api-spec, /3d-immersive), plus /robots.txt, /sitemap.xml, /llms.txt and /llms-full.txt.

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
}


def esc(s):
    return html.escape(str(s), quote=True)


class Seo:
    def __init__(self, client_dir, base_url=None, spec_path=None):
        self.client_dir = client_dir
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
        return self._cached(("page", name), [name, "docs/manifest.json"], lambda: self._page(name))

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
            doc = doc.replace("<!-- extensions-menu -->", self.extensions_menu(), 1)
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
        return self._cached(("docs", slug), ["docs.html", "docs/manifest.json", f"docs/{slug}.md"], lambda: self._docs(man, page))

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
        body_html, h1 = markdown(md)
        title = h1 or page["title"]
        path = self.docs_path(page["slug"])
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

    # ------------------------------------------------------------------ head tags and structured data
    def head(self, doc, title, desc, path, graph, og_type=None):
        doc = re.sub(r"<title>.*?</title>", lambda m: f"<title>{esc(title)}</title>", doc, count=1, flags=re.S)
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

    def extensions_menu(self):
        """The landing page's Extensions menu: one column per group, each extension with its summary."""
        groups = {}
        for p in self.extensions():
            groups.setdefault(p.get("group") or "More", []).append(p)
        cols = []
        for name, pages in groups.items():
            items = "".join(
                f'<li><a href="{self.docs_path(p["slug"])}" class="block rounded-md px-2 py-1.5 hover:bg-subtle focus-visible:bg-subtle">'
                f'<span class="block text-sm font-medium text-ink">{esc(p["title"])}</span>'
                f'<span class="block text-xs text-ink-3 leading-5 line-clamp-2">{esc(p.get("summary", ""))}</span></a></li>' for p in pages)
            cols.append(f'<div><p class="px-2 mb-1 text-2xs uppercase tracking-wide font-semibold text-ink-3">{esc(name)}</p><ul class="space-y-0.5">{items}</ul></div>')
        return "".join(cols)

    # ------------------------------------------------------------------ crawl files
    def robots(self):
        lines = ["User-agent: *", "Allow: /", "Disallow: /app/", "Allow: /app/assets/", "Allow: /app/js/", "Allow: /app/docs/",
                 "Disallow: /demo/", "Disallow: /auth/"]
        if self.base:
            lines.append(f"Sitemap: {self.base}/sitemap.xml")
        return ("\n".join(lines) + "\n").encode()

    def sitemap(self):
        man = self.manifest()
        rows = [("/", None), ("/docs", None), ("/prompt-builder", None), ("/api-spec", None), ("/3d-immersive", None)]
        rows += [(self.docs_path(p["slug"]), p.get("updated")) for p in man.get("pages", []) if p.get("slug") != "start"]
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
        out += ["## Machine-readable",
                f"- [Capability description]({self.url('/capabilities.json')}): what is implemented, measured from the running schema (SORlean's own format)",
                f"- [OpenAPI 3.1, whole API]({self.url('/openapi.json')}): large; prefer one domain at a time",
                f"- [Actions index]({self.url('/openapi/actions.md')}): one line per business action, by domain"]
        out += [f"- [OpenAPI, {d} domain]({self.url('/openapi/domains/' + d + '.json')}) (also .yaml)" for d in self.domains()]
        out += ["", "## Optional", f"- [API specification]({self.url('/api-spec')}): the OpenAPI 3.1 contract, readable",
                f"- [Prompt builder]({self.url('/prompt-builder')}): a build prompt for Claude Code or Codex",
                f"- [Schema world]({self.url('/3d-immersive')}): every table and relation of the schema in 3D, with its main flows", ""]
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


def markdown(md):
    """The docs Markdown as simple semantic HTML. Returns (html, title of the "# " heading)."""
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
        if m:   # flow, steps, schema-map: their lines as a plain list
            buf, i = [], i + 1
            while i < len(lines) and not re.match(r"^:::\s*$", lines[i]):
                buf.append(lines[i])
                i += 1
            i += 1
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
