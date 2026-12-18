"""SORlean storefront — the public website, as a second, independent head.

It renders a company's site (pages, shop, cart, checkout, blog, jobs, contact form) as plain
server-side HTML, with no JavaScript at all, and knows nothing about the database: every byte
of data comes from the SORlean API, signed in as the company's `public` user, through the
storefront actions of sql/29_storefront.sql. Those actions check what an anonymous visitor
proves (the visitor token kept in a cookie here, or an order's access token), so one shared
API user never lets a visitor see someone else's cart.

    python3 storefront/server.py --port 8091          # development (./site.sh does the setup)
    gunicorn 'storefront.server:create_app()'          # production

Environment:
    SORLEAN_API_URL      the gateway, default http://127.0.0.1:8090
    SORLEAN_SITE_KEY     API key of the site company's `public` user (required; never logged)
    SORLEAN_SITE_ID      the web.site to serve, default 1
    SORLEAN_SITE_SECRET  signs the CSRF tokens; random per process when unset
    SORLEAN_SITE_SECURE  1 behind HTTPS: cookies get the Secure flag
"""
import argparse, hashlib, hmac, html, json, os, re, secrets, sys, urllib.error, urllib.parse, urllib.request
from html.parser import HTMLParser
from socketserver import ThreadingMixIn
from wsgiref.simple_server import WSGIRequestHandler, WSGIServer, make_server

HERE = os.path.dirname(os.path.abspath(__file__))
COOKIE, UTM_COOKIE = "sv", "su"
COUNTRIES = [("BE", "Belgium"), ("FR", "France"), ("LU", "Luxembourg"), ("NL", "Netherlands"), ("GB", "United Kingdom"),
             ("DE", "Germany"), ("IE", "Ireland"), ("ES", "Spain"), ("IT", "Italy"), ("PT", "Portugal")]
SYMBOL = {"EUR": "€", "GBP": "£", "USD": "$"}
_SVG = '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">{}</svg>'
ICONS = {
    "pin": _SVG.format('<path d="M12 21s-7-6.2-7-11a7 7 0 1 1 14 0c0 4.8-7 11-7 11z"/><circle cx="12" cy="10" r="2.5"/>'),
    "mail": _SVG.format('<rect x="3" y="5" width="18" height="14" rx="2"/><path d="m3 7 9 6 9-6"/>'),
    "phone": _SVG.format('<path d="M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2"/>'),
    "clock": _SVG.format('<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>'),
    "check": _SVG.format('<path d="m5 12 5 5L20 7"/>'),
}
E = html.escape


class ApiError(Exception):
    def __init__(self, status, code, detail, field=None):
        super().__init__(detail)
        self.status, self.code, self.detail, self.field = status, code, detail, field


class NotFound(Exception):
    pass


# ------------------------------------------------------------------ API
class Api:
    def __init__(self, base, key, opener=None):
        self.base, self.key, self.opener = base.rstrip("/"), key, opener or urllib.request.urlopen

    def act(self, _action, /, **args):
        """POST /web/actions/<_action> with the arguments (p_ prefix dropped). Returns the result.
        The action name is positional-only: several actions take an argument called `name`."""
        req = urllib.request.Request(f"{self.base}/web/actions/{_action}", data=json.dumps(args).encode(), method="POST",
                                     headers={"Authorization": f"Bearer {self.key}", "Content-Type": "application/json",
                                              "Idempotency-Key": secrets.token_hex(12)})
        try:
            with self.opener(req, timeout=15) as r:
                return json.loads(r.read() or b"{}").get("result")
        except urllib.error.HTTPError as e:
            try:
                p = json.loads(e.read() or b"{}")
            except ValueError:
                p = {}
            raise ApiError(e.code, p.get("code", "error"), p.get("detail", "the shop could not do that"), p.get("field")) from None
        except urllib.error.URLError:
            raise ApiError(503, "api_unreachable", "the shop is unavailable right now") from None

    def file(self, attachment_id):
        """A public attachment's bytes and type (GET /media/{id}: public files need no key)."""
        req = urllib.request.Request(f"{self.base}/media/{int(attachment_id)}")
        try:
            with self.opener(req, timeout=30) as r:
                return r.read(), r.headers.get("Content-Type", "application/octet-stream")
        except urllib.error.HTTPError as e:
            raise ApiError(e.code, "file", "the image is not available") from None
        except urllib.error.URLError:
            raise ApiError(503, "api_unreachable", "the shop is unavailable right now") from None


# ------------------------------------------------------------------ HTML hygiene
class Sanitizer(HTMLParser):
    """Allowlist sanitizer for page and blog content written in the CMS. Editors are trusted
    staff, but content is data: no scripts, no event handlers, no forms, no foreign URL schemes."""
    TAGS = {"h1", "h2", "h3", "h4", "p", "a", "ul", "ol", "li", "strong", "em", "b", "i", "br", "hr", "section",
            "div", "span", "img", "blockquote", "small", "figure", "figcaption", "table", "thead", "tbody", "tr", "th", "td"}
    DROP_CONTENT = {"script", "style", "iframe", "object", "embed", "template", "noscript", "form", "button", "select", "textarea", "svg"}
    ATTRS = {"a": {"href", "title"}, "img": {"src", "alt", "width", "height"}, "*": {"class"}}
    VOID = {"br", "hr", "img"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.out, self.skip = [], 0

    @staticmethod
    def safe_url(v, img=False):
        v = (v or "").strip()
        return bool(re.match(r"^(https?:|/|#)" if img else r"^(https?:|mailto:|tel:|/|#)", v, re.I))

    def handle_starttag(self, tag, attrs):
        if tag in self.DROP_CONTENT:
            self.skip += 1; return
        if self.skip or tag not in self.TAGS:
            return
        kept = []
        for k, v in attrs:
            if k not in self.ATTRS.get(tag, set()) | self.ATTRS["*"]:
                continue
            if k in ("href", "src") and not self.safe_url(v, img=(k == "src")):
                continue
            kept.append(f' {k}="{E(v or "", quote=True)}"')
        if tag == "a":
            kept.append(' rel="noopener"')
        self.out.append(f"<{tag}{''.join(kept)}>")

    def handle_endtag(self, tag):
        if tag in self.DROP_CONTENT:
            self.skip = max(0, self.skip - 1); return
        if not self.skip and tag in self.TAGS and tag not in self.VOID:
            self.out.append(f"</{tag}>")

    def handle_data(self, data):
        if not self.skip:
            self.out.append(E(data, quote=False))


def clean(content):
    s = Sanitizer(); s.feed(content or ""); s.close()
    return "".join(s.out)


def money(v, cur):
    try:
        n = float(v or 0)
    except (TypeError, ValueError):
        n = 0.0
    sym = SYMBOL.get(cur)
    return f"{sym}{n:,.2f}" if sym else f"{n:,.2f} {E(cur or '')}"


def color(v, default):
    return v if isinstance(v, str) and re.fullmatch(r"#[0-9a-fA-F]{3,8}", v) else default


# ------------------------------------------------------------------ app
class App:
    def __init__(self, api, site_id, secret, secure=False):
        self.api, self.site_id, self.secret, self.secure = api, site_id, secret.encode(), secure
        self.css = open(os.path.join(HERE, "static", "site.css"), "rb").read()

    # --- plumbing
    def __call__(self, environ, start_response):
        req = Request(environ)
        try:
            status, body, headers = self.route(req)
        except NotFound:
            status, body, headers = 404, self.page(req, "Page not found", '<section class="narrow"><h1>Page not found</h1><p>That page does not exist (any more). <a href="/">Go to the home page</a>.</p></section>'), []
        except ApiError as e:
            if e.status == 429:   # the shop's own limit, per visitor: say so instead of "something went wrong"
                status, headers = 503, [("Retry-After", "30")]
                body = self.page(req, "One moment", '<section class="narrow"><h1>One moment</h1><p>You are going a little fast for us. Please try again in a few seconds.</p><p><a href="/">Back to the home page</a></p></section>', bare=True)
            else:
                status = 503 if e.status >= 500 else 400
                body, headers = self.page(req, "Something went wrong", f'<section class="narrow"><h1>Sorry</h1><p>{E(e.detail)}</p><p><a href="/">Back to the home page</a></p></section>', bare=e.status >= 500), []
        except Exception as e:   # never leak internals
            print(f"[site] {type(e).__name__}: {e}", file=sys.stderr, flush=True)
            status, body, headers = 500, b"Server error", [("Content-Type", "text/plain; charset=utf-8")]
        if isinstance(body, str):
            body = body.encode()
            headers = [("Content-Type", "text/html; charset=utf-8")] + headers
        headers += [("Content-Length", str(len(body))), ("X-Content-Type-Options", "nosniff"), ("X-Frame-Options", "DENY"),
                    ("Referrer-Policy", "strict-origin-when-cross-origin"),
                    ("Content-Security-Policy", "default-src 'self'; script-src 'none'; style-src 'self' 'unsafe-inline'; img-src 'self' https: data:; "
                                                "frame-src https://www.openstreetmap.org; form-action 'self'; frame-ancestors 'none'; base-uri 'none'; object-src 'none'")]
        if self.secure:
            headers.append(("Strict-Transport-Security", "max-age=31536000"))
        headers += req.set_cookies
        start_response(f"{status} {STATUS.get(status, 'OK')}", headers)
        return [body]

    def visitor(self, req, page_id=None, product_id=None):
        """Record the view and keep the visitor token in its cookie (tracking happens server-side, with consent of the site's cookie policy)."""
        token = req.cookies.get(COOKIE)
        if req.method == "GET":
            utm = {k: v[:80] for k, v in req.query.items() if k in ("utm_source", "utm_medium", "utm_campaign") and v}
            if utm:
                req.set_cookie(UTM_COOKIE, urllib.parse.urlencode(utm), max_age=30 * 86400, secure=self.secure)
            new = self.api.act("visit", site_id=self.site_id, url=(req.path + (("?" + req.qs) if req.qs else ""))[:2000],
                               visitor_token=token, page_id=page_id, product_id=product_id,
                               referrer=(req.headers.get("referer") or "")[:2000] or None)
            if new != token:
                req.set_cookie(COOKIE, new, max_age=365 * 86400, secure=self.secure)
                token = new
        return token

    def csrf(self, token):
        return hmac.new(self.secret, (token or "").encode(), hashlib.sha256).hexdigest()[:32]

    def check_csrf(self, req):
        token = req.cookies.get(COOKIE)
        sent = req.form.get("csrf", "")
        if not token or not hmac.compare_digest(sent, self.csrf(token)):
            raise ApiError(400, "csrf", "This form expired. Reload the page and try again.")
        return token

    # --- routes
    def route(self, req):
        p = req.path
        if p == "/assets/site.css":
            return 200, self.css, [("Content-Type", "text/css; charset=utf-8"), ("Cache-Control", "max-age=300")]
        if p == "/health":
            return 200, b"ok", [("Content-Type", "text/plain")]
        if req.method == "POST":
            return self.post(req)
        if p == "/shop":
            return self.shop(req)
        if p.startswith("/shop/"):
            return self.product(req, p[len("/shop/"):])
        m = re.fullmatch(r"/media/(\d+)", p)
        if m:
            return self.media(int(m.group(1)))
        if p == "/cart":
            return self.cart(req)
        if p == "/checkout":
            return self.checkout(req)
        if p.startswith("/order/"):
            return self.order(req, p[len("/order/"):])
        m = re.fullmatch(r"/blog/(\d+)(?:-[\w-]*)?", p)
        if m:
            return self.blog_post(req, int(m.group(1)))
        return self.cms(req, p)

    def post(self, req):
        token = self.check_csrf(req)
        f = req.form
        if req.path == "/cart/add":
            try:
                self.api.act("cart_add", site_id=self.site_id, variant_id=int(f.get("variant_id", "0")),
                             quantity=max(1, min(99, int(f.get("quantity", "1") or 1))), visitor_token=token)
            except ValueError:
                raise ApiError(400, "bad_request", "Choose a product and a quantity.")
            return redirect("/cart?added=1")
        if req.path == "/cart/update":
            try:
                self.api.act("cart_set_quantity", site_id=self.site_id, visitor_token=token,
                             line_id=int(f.get("line_id", "0")), quantity=max(0, min(9999, int(f.get("quantity", "0") or 0))))
            except ValueError:
                raise ApiError(400, "bad_request", "Enter a quantity.")
            return redirect("/cart?removed=1" if f.get("quantity") == "0" else "/cart")
        if req.path == "/checkout":
            return self.checkout_submit(req, token)
        if req.path == "/contact":
            return self.contact_submit(req, token)
        raise NotFound()

    # --- page chrome
    def store(self):
        return self.api.act("storefront", site_id=self.site_id)

    def page(self, req, title, body, description=None, bare=False):
        try:
            st = None if bare else self.store()
        except ApiError:
            st = None
        site = (st or {}).get("site", {"name": "Shop", "theme": {}})
        theme = site.get("theme") or {}
        token = req.cookies.get(COOKIE)
        count = 0
        if st and token:
            try:
                count = int(float((self.api.act("cart_view", site_id=self.site_id, visitor_token=token) or {}).get("count") or 0))
            except ApiError:
                count = 0
        menu = "".join(f'<a href="{E(m.get("url") or "/", quote=True)}"{" aria-current=page" if m.get("url") == req.path else ""}>{E(m["name"])}</a>'
                       for m in (st or {}).get("menu", []))
        co = (st or {}).get("company", {})
        social = "".join(f'<a href="{E(v, quote=True)}" rel="noopener">{E(k.title())}</a>' for k, v in ((site.get("social") or {}).items())
                         if isinstance(v, str) and Sanitizer.safe_url(v))
        return f"""<!doctype html>
<html lang="{E(site.get('lang') or 'en', quote=True)}">
<head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{E(title)} — {E(site['name'])}</title>
<meta name="description" content="{E(description or site['name'], quote=True)}">
<meta property="og:title" content="{E(title, quote=True)}"><meta property="og:site_name" content="{E(site['name'], quote=True)}">
<link rel="stylesheet" href="/assets/site.css">
<style>:root{{--primary:{color(theme.get('primary'), '#1f4e79')};--accent:{color(theme.get('accent'), '#e8a33d')}}}</style>
</head>
<body>
<a class="skip" href="#main">Skip to content</a>
<header class="top"><div class="wrap">
  <a class="brand" href="/">{E(site['name'])}</a>
  <nav aria-label="Main">{menu}</nav>
  <a class="cartlink" href="/cart" aria-label="Cart, {count} items">Cart<span class="badge">{count}</span></a>
</div></header>
<main id="main" class="wrap">{body}</main>
<footer class="foot"><div class="wrap">
  <div><strong>{E(co.get('name') or site['name'])}</strong><br>{E(co.get('address') or '').replace(chr(10), '<br>')}</div>
  <div>{f'<a href="mailto:{E(co["email"], quote=True)}">{E(co["email"])}</a><br>' if co.get('email') else ''}{E(co.get('phone') or '')}</div>
  <div class="social">{social}</div>
  <div class="powered">Powered by <a href="https://sorlean.com" rel="noopener">SORlean</a> — this site is one more head on the same API.</div>
</div></footer>
</body></html>"""

    # --- CMS pages with placeholders
    def cms(self, req, path):
        pg = self.api.act("page_render", site_id=self.site_id, url=path or "/")
        if not pg:
            raise NotFound()
        token = self.visitor(req, page_id=pg["id"])
        body = clean(pg["content"])
        if "{{contact_form}}" in body:
            body = self.contact_layout(body, self.contact_form(token, req))
        for key, fn in (("{{shop_categories}}", lambda: ""), ("{{shop_products}}", lambda: self.catalog_html(req)),
                        ("{{blog_posts}}", self.blog_html), ("{{open_positions}}", self.jobs_html),
                        ("{{menu}}", lambda: ""), ("{{content}}", lambda: "")):
            if key in body:
                body = body.replace(key, fn())
        seo = pg.get("seo") or {}
        return 200, self.page(req, seo.get("title") or pg["name"], f'<article class="cms">{body}</article>', seo.get("description")), []

    # --- shop
    def catalog_html(self, req):
        q = (req.query.get("q") or "").strip()[:80] or None
        try:
            cat = int(req.query.get("c")) if req.query.get("c") else None
        except ValueError:
            cat = None
        data = self.api.act("shop_catalog", site_id=self.site_id, category_id=cat, q=q, limit=48)
        cur = data.get("currency")
        cats = "".join(f'<a class="chip{" on" if c["id"] == cat else ""}" href="/shop?c={c["id"]}">{E(c["name"])} <span>{c["count"]}</span></a>'
                       for c in data["categories"] if c["count"])
        cards = "".join(
            f'''<a class="card" href="/shop/{E(urllib.parse.quote(p["slug"]), quote=True)}">
                  {self.picture(p.get("image"), p)}
                  {f'<span class="ribbon">{E(p["ribbon"])}</span>' if p.get("ribbon") else ""}
                  <h3>{E(p["name"])}</h3><p>{E(p.get("teaser") or "")}</p>
                  <strong>{"from " if (p.get("variants") or 1) > 1 else ""}{money(p.get("price"), cur)}</strong></a>'''
            for p in data["products"])
        search = f'''<form class="search" method="get" action="/shop" role="search"><label class="sr" for="q">Search the shop</label>
                     <input id="q" name="q" value="{E(q or "", quote=True)}" placeholder="Search the shop"><button>Search</button></form>'''
        return f'''{search}<div class="chips"><a class="chip{"" if cat else " on"}" href="/shop">All</a>{cats}</div>
                   <p class="muted">{data["total"]} products</p><div class="grid">{cards or '<p>No products match.</p>'}</div>'''

    def shop(self, req):
        pg = self.api.act("page_render", site_id=self.site_id, url="/shop")
        if pg:
            return self.cms(req, "/shop")
        self.visitor(req)
        return 200, self.page(req, "Shop", f'<h1>Shop</h1>{self.catalog_html(req)}'), []

    # --- product images: the public bucket's address when there is one, else served here (/media/<id>)
    @staticmethod
    def image_src(img):
        return img["url"] or f"/media/{int(img['id'])}"

    def picture(self, img, p, big=False):
        """The product's main image, or its initials on a colour tile when it has none."""
        if img:
            lazy = "" if big else ' loading="lazy"'   # the first image of a product page loads at once
            return (f'<img class="shot{" big" if big else ""}" src="{E(self.image_src(img), quote=True)}" alt="{E(img.get("alt") or p["name"], quote=True)}"'
                    f'{lazy} decoding="async">')
        return f'<div class="tile{" big" if big else ""} t{p["id"] % 8}" aria-hidden="true">{E("".join(w[0] for w in p["name"].split()[:2]).upper())}</div>'

    def gallery(self, p):
        """The main image, then thumbnails linking to the others (no script: each opens full size)."""
        imgs = p.get("images") or []
        if not imgs:
            return f'<div>{self.picture(None, p, big=True)}</div>'
        thumbs = "".join(f'<a href="{E(self.image_src(i), quote=True)}"><img src="{E(self.image_src(i), quote=True)}" alt="{E(i.get("alt") or p["name"], quote=True)}" loading="lazy" decoding="async"></a>'
                         for i in imgs[1:8])
        return f'<div>{self.picture(imgs[0], p, big=True)}{f"<div class=thumbs>{thumbs}</div>" if thumbs else ""}</div>'

    def media(self, attachment_id):
        """A product image that is not in a public bucket, served only when it belongs to a product this shop sells."""
        if not self.api.act("shop_image", site_id=self.site_id, attachment_id=attachment_id):
            raise NotFound()
        data, ctype = self.api.file(attachment_id)
        if not ctype.startswith("image/"):
            raise NotFound()
        return 200, data, [("Content-Type", ctype), ("Cache-Control", "public, max-age=86400")]

    def product(self, req, slug):
        slug = urllib.parse.unquote(slug)[:200]
        p = self.api.act("shop_product_detail", site_id=self.site_id, slug=slug)
        if not p:
            raise NotFound()
        token = self.visitor(req, product_id=p["id"])
        cur = p.get("currency")
        variants = p["variants"]
        if len(variants) > 1:
            choose = '<label for="variant">Option</label><select id="variant" name="variant_id">' + "".join(
                f'<option value="{v["id"]}"{" disabled" if not v["in_stock"] else ""}>{E(v["label"])} — {money(v["price"], cur)}{"" if v["in_stock"] else " (out of stock)"}</option>'
                for v in variants) + "</select>"
        elif variants:
            choose = f'<input type="hidden" name="variant_id" value="{variants[0]["id"]}">'
        else:
            choose = ""
        price = money(variants[0]["price"], cur) if variants else ""
        stock = "In stock" if any(v["in_stock"] for v in variants) else "Out of stock"
        rating = f'<p class="muted">★ {p["rating"]} · {p["rating_count"]} reviews</p>' if p.get("rating_count") else ""
        crumbs = "".join(f' / <a href="/shop?c={c["id"]}">{E(c["name"])}</a>' for c in p["categories"][:1])
        body = f'''<p class="crumbs"><a href="/shop">Shop</a>{crumbs}</p>
          <div class="pdp">{self.gallery(p)}
          <div><h1>{E(p["name"])}</h1>{rating}<p class="price">{price}</p><p class="muted">{stock}</p>
          <div class="desc">{E(p.get("description") or "").replace(chr(10), "<br>")}</div>
          <form method="post" action="/cart/add" class="buy">
            <input type="hidden" name="csrf" value="{self.csrf(token)}">{choose}
            <label for="qty">Quantity</label><input id="qty" name="quantity" type="number" min="1" max="99" value="1">
            <button class="primary"{" disabled" if not variants else ""}>Add to cart</button></form></div></div>'''
        return 200, self.page(req, p["name"], body, (p.get("description") or "")[:160]), []

    def cart(self, req):
        token = self.visitor(req)
        c = self.api.act("cart_view", site_id=self.site_id, visitor_token=token) or {}
        cur = c.get("currency")
        if not c.get("lines"):
            note = '<p class="notice" role="status">Removed from your cart.</p>' if req.query.get("removed") else ""
            return 200, self.page(req, "Your cart", f'<section class="narrow"><h1>Your cart</h1>{note}<p>Your cart is empty. <a href="/shop">Browse the shop</a>.</p></section>'), []
        rows = "".join(
            f'''<tr><td>{E(l["name"])}{f'<br><small>{E(l["variant"])}</small>' if l.get("variant") else ""}</td>
                <td>{"" if l["is_delivery"] else self.line_controls(token, l)}</td>
                <td class="num">{money(l["gross_amount"], cur)}</td></tr>''' for l in c["lines"])
        added = ('<p class="notice" role="status">Added to your cart.</p>' if req.query.get("added") else
                 '<p class="notice" role="status">Removed from your cart.</p>' if req.query.get("removed") else "")
        body = f'''<section class="narrow"><h1>Your cart</h1>{added}
          <table class="lines"><thead><tr><th>Item</th><th>Quantity</th><th class="num">Amount</th></tr></thead><tbody>{rows}</tbody>
          <tfoot><tr><td colspan="2">Subtotal</td><td class="num">{money(c["net_total"], cur)}</td></tr>
                 <tr><td colspan="2">VAT</td><td class="num">{money(c["tax_total"], cur)}</td></tr>
                 <tr class="total"><td colspan="2">Total</td><td class="num">{money(c["gross_total"], cur)}</td></tr></tfoot></table>
          <p class="actions"><a href="/shop">Keep shopping</a> <a class="button primary" href="/checkout">Checkout</a></p></section>'''
        return 200, self.page(req, "Your cart", body), []

    def line_controls(self, token, line):
        """Quantity update and Remove for one cart line: two small forms side by side (forms cannot nest, and there is no script)."""
        csrf, lid = self.csrf(token), line["id"]
        return (f'<div class="line-actions">'
                f'<form method="post" action="/cart/update" class="qty"><input type="hidden" name="csrf" value="{csrf}">'
                f'<input type="hidden" name="line_id" value="{lid}"><label class="sr" for="q{lid}">Quantity of {E(line["name"])}</label>'
                f'<input id="q{lid}" name="quantity" type="number" min="1" max="9999" value="{int(float(line["quantity"]))}"><button>Update</button></form>'
                f'<form method="post" action="/cart/update" class="remove"><input type="hidden" name="csrf" value="{csrf}">'
                f'<input type="hidden" name="line_id" value="{lid}"><input type="hidden" name="quantity" value="0">'
                f'<button aria-label="Remove {E(line["name"], quote=True)} from the cart">Remove</button></form></div>')

    def checkout(self, req, errors=None, values=None):
        token = self.visitor(req)
        c = self.api.act("cart_view", site_id=self.site_id, visitor_token=token) or {}
        if not c.get("lines"):
            return redirect("/cart")
        st = self.store()
        v = values or {}
        err = errors or {}
        cur = c.get("currency")

        def field(name, label, kind="text", required=True, auto=""):
            msg = f'<span class="err" role="alert">{E(err[name])}</span>' if name in err else ""
            return (f'<label for="{name}">{label}{"" if required else " <small>(optional)</small>"}</label>'
                    f'<input id="{name}" name="{name}" type="{kind}" value="{E(v.get(name, ""), quote=True)}"'
                    f'{" required" if required else ""}{f" autocomplete={auto}" if auto else ""}{" aria-invalid=true" if name in err else ""}>{msg}')
        countries = "".join(f'<option value="{k}"{" selected" if v.get("country", "BE") == k else ""}>{n}</option>' for k, n in COUNTRIES)
        providers = "".join(
            f'<label class="radio"><input type="radio" name="provider" value="{E(p["code"], quote=True)}"{" checked" if p["test"] and i == 0 else ""}'
            f'{"" if p["test"] else " disabled"}> {E(p["name"])}{" <small>(test mode: payment succeeds instantly)</small>" if p["test"] else " <small>(not connected in this demo)</small>"}</label>'
            for i, p in enumerate(st.get("payment_providers", [])))
        general = f'<p class="notice error" role="alert">{E(err["_"])}</p>' if "_" in err else ""
        body = f'''<section class="narrow"><h1>Checkout</h1>{general}
          <form method="post" action="/checkout" class="stack" novalidate>
            <input type="hidden" name="csrf" value="{self.csrf(token)}">
            <fieldset><legend>Your details</legend>
              {field("email", "E-mail", "email", auto="email")}{field("name", "Full name", auto="name")}{field("phone", "Phone", "tel", False, "tel")}</fieldset>
            <fieldset><legend>Delivery address</legend>
              {field("street", "Street and number", auto="street-address")}{field("zip", "Postcode", auto="postal-code")}{field("city", "City", auto="address-level2")}
              <label for="country">Country</label><select id="country" name="country">{countries}</select></fieldset>
            <fieldset><legend>Payment</legend>{providers or "<p>No payment method is available.</p>"}</fieldset>
            <p class="total">Total {money(c["gross_total"], cur)}</p>
            <button class="primary">Place order and pay</button></form></section>'''
        return (400 if errors else 200), self.page(req, "Checkout", body), []

    def checkout_submit(self, req, token):
        f = req.form
        v = {k: (f.get(k) or "").strip()[:200] for k in ("email", "name", "phone", "street", "zip", "city", "country")}
        errors = {k: "Required." for k in ("email", "name", "street", "zip", "city") if not v[k]}
        if errors:
            return self.checkout(req, errors, v)
        c = self.api.act("cart_view", site_id=self.site_id, visitor_token=token) or {}
        if not c.get("id"):
            return redirect("/cart")
        try:
            self.api.act("cart_checkout", order_id=c["id"], email=v["email"], name=v["name"], phone=v["phone"] or None,
                         street=v["street"], zip=v["zip"], city=v["city"], country_code=v["country"], visitor_token=token)
            paid = self.api.act("cart_pay", site_id=self.site_id, visitor_token=token, provider_code=f.get("provider") or "")
        except ApiError as e:
            if e.status >= 500:
                raise
            key = {"email": "email", "provider": "_"}.get(e.field or "", "_")
            return self.checkout(req, {key: e.detail}, v)
        return redirect(f"/order/{urllib.parse.quote(paid['access_token'])}")

    def order(self, req, access_token):
        self.visitor(req)
        o = self.api.act("order_view", access_token=urllib.parse.unquote(access_token)[:200])
        if not o:
            raise NotFound()
        cur = o.get("currency")
        rows = "".join(f'<tr><td>{E(l["name"])}</td><td class="num">{E(str(int(float(l["quantity"]))))}</td><td class="num">{money(l["gross_amount"], cur)}</td></tr>' for l in o["lines"])
        delivery = (o.get("delivery") or {}).get("state")
        status = {"confirmed": "Confirmed", "done": "Completed", "draft": "Awaiting payment", "sent": "Awaiting payment", "cancelled": "Cancelled"}.get(o["state"], o["state"])
        body = f'''<section class="narrow"><h1>Thank you, {E((o.get("customer") or "").split(" ")[0])}!</h1>
          <p class="notice" role="status">Order <strong>{E(o["name"])}</strong> · {E(status)} · {"paid" if o["paid"] else "not paid yet"}{f" · delivery {E(delivery)}" if delivery else ""}</p>
          <table class="lines"><thead><tr><th>Item</th><th class="num">Qty</th><th class="num">Amount</th></tr></thead><tbody>{rows}</tbody>
          <tfoot><tr class="total"><td colspan="2">Total</td><td class="num">{money(o["gross_total"], cur)}</td></tr></tfoot></table>
          <p class="muted">Keep this page's address to follow your order.</p><p><a href="/shop">Continue shopping</a></p></section>'''
        return 200, self.page(req, f"Order {o['name']}", body), [("Cache-Control", "no-store"), ("Referrer-Policy", "no-referrer")]

    # --- content lists
    def blog_html(self):
        posts = self.api.act("blog_feed", site_id=self.site_id, limit=12) or []
        return '<div class="posts">' + "".join(
            f'''<article><h2><a href="/blog/{p["id"]}-{E(re.sub(r"[^a-z0-9]+", "-", p["title"].lower()).strip("-"), quote=True)}">{E(p["title"])}</a></h2>
                <p class="muted">{E((p.get("published_at") or "")[:10])}{f" · {E(p['author'])}" if p.get("author") else ""}</p>
                <p>{E(p.get("teaser") or p.get("subtitle") or "")}</p></article>''' for p in posts) + "</div>"

    def blog_post(self, req, post_id):
        p = self.api.act("blog_post_view", site_id=self.site_id, post_id=post_id)
        if not p:
            raise NotFound()
        self.visitor(req)
        body = f'''<article class="cms narrow"><p class="crumbs"><a href="/blog">Blog</a></p><h1>{E(p["title"])}</h1>
                   {f'<p class="lead">{E(p["subtitle"])}</p>' if p.get("subtitle") else ""}
                   <p class="muted">{E((p.get("published_at") or "")[:10])}{f" · {E(p['author'])}" if p.get("author") else ""}</p>{clean(p["content"])}</article>'''
        seo = p.get("seo") or {}
        return 200, self.page(req, seo.get("title") or p["title"], body, seo.get("description") or p.get("subtitle")), []

    def jobs_html(self):
        jobs = self.api.act("jobs_list", site_id=self.site_id) or []
        if not jobs:
            return "<p>No open positions right now.</p>"
        return '<div class="posts">' + "".join(
            f'''<article><h2>{E(j["name"])}</h2><p class="muted">{E(j.get("department") or "")}{f" · {E(j['contract_kind'])}" if j.get("contract_kind") else ""}</p>
                <p>{E((j.get("description") or "")[:400])}</p><p><a href="/contact">Get in touch</a></p></article>''' for j in jobs) + "</div>"

    # --- contact form -> CRM lead
    def contact_layout(self, body, form):
        """Two columns under the page's own intro: how to reach the company (address, e-mail, phone, hours, map)
        beside the form. Everything comes from data: the company's party, its coordinates, the site's opening hours."""
        intro, _, rest = body.partition("{{contact_form}}")
        st = self.store()
        co, site = st.get("company", {}), st.get("site", {})
        items = []
        if co.get("address"):
            lat, lon = co.get("latitude"), co.get("longitude")
            directions = (f'<a href="https://www.openstreetmap.org/directions?to={float(lat)}%2C{float(lon)}" rel="noopener">Get directions</a>'
                          if lat is not None and lon is not None else "")
            items.append(("pin", "Visit us", E(co["address"]).replace(chr(10), "<br>") + (f"<br>{directions}" if directions else "")))
        if co.get("email"):
            items.append(("mail", "Write to us", f'<a href="mailto:{E(co["email"], quote=True)}">{E(co["email"])}</a>'))
        if co.get("phone"):
            tel = re.sub(r"[^+0-9]", "", co["phone"])
            items.append(("phone", "Call us", f'<a href="tel:{E(tel, quote=True)}">{E(co["phone"])}</a>'))
        hours = site.get("opening_hours")
        if isinstance(hours, list) and hours:
            items.append(("clock", "Opening hours", "<br>".join(E(str(h)) for h in hours[:7])))
        info = "".join(f'<li><span class="ico" aria-hidden="true">{ICONS[ic]}</span><div><h3>{E(t)}</h3><p>{html_}</p></div></li>'
                       for ic, t, html_ in items)
        return (f'<header class="contact-head">{intro}</header>'
                f'<div class="contact-grid"><aside class="contact-info" aria-label="Contact details"><ul>{info}</ul>{self.map_html(co)}</aside>'
                f'<section class="panel" aria-labelledby="form-title"><h2 id="form-title">Send us a message</h2>'
                f'<p class="muted">We reply within one working day.</p>{form}</section></div>{rest}')

    @staticmethod
    def map_html(co):
        """An OpenStreetMap embed centred on the company, or nothing when it has no coordinates."""
        try:
            lat, lon = float(co.get("latitude")), float(co.get("longitude"))
        except (TypeError, ValueError):
            return ""
        if not (-90 <= lat <= 90 and -180 <= lon <= 180):
            return ""
        bbox = f"{lon - 0.008:.5f}%2C{lat - 0.004:.5f}%2C{lon + 0.008:.5f}%2C{lat + 0.004:.5f}"
        src = f"https://www.openstreetmap.org/export/embed.html?bbox={bbox}&layer=mapnik&marker={lat:.5f}%2C{lon:.5f}"
        big = f"https://www.openstreetmap.org/?mlat={lat:.5f}&mlon={lon:.5f}#map=17/{lat:.5f}/{lon:.5f}"
        return (f'<figure class="map"><iframe src="{src}" title="Map: {E(co.get("name") or "our location", quote=True)}" loading="lazy" '
                f'referrerpolicy="no-referrer"></iframe><figcaption><a href="{big}" rel="noopener">View larger map</a></figcaption></figure>')

    def contact_form(self, token, req, errors=None, values=None):
        v, err = values or {}, errors or {}
        if req.query.get("sent"):
            return ('<div class="sent" role="status"><span class="ico ok" aria-hidden="true">' + ICONS["check"] + '</span>'
                    '<div><h3>Message sent</h3><p>Thank you — it reached our team, and the right person will get back to you within one working day.</p>'
                    '<p><a href="/shop">Browse the shop meanwhile</a></p></div></div>')

        def field(name, label, kind="text", required=True, auto=""):
            msg = f'<span class="err" role="alert">{E(err[name])}</span>' if name in err else ""
            return (f'<label for="c_{name}">{label}{"" if required else " <small>(optional)</small>"}</label>'
                    f'<input id="c_{name}" name="{name}" type="{kind}" value="{E(v.get(name, ""), quote=True)}"{" required" if required else ""}'
                    f'{f" autocomplete={auto}" if auto else ""}{" aria-invalid=true" if name in err else ""}>{msg}')
        general = f'<p class="notice error" role="alert">{E(err["_"])}</p>' if "_" in err else ""
        msg_err = f'<span class="err" role="alert">{E(err["message"])}</span>' if "message" in err else ""
        return f'''<form method="post" action="/contact" class="stack" novalidate>{general}
            <input type="hidden" name="csrf" value="{self.csrf(token)}">
            <div class="hp" aria-hidden="true"><label for="c_website">Leave empty</label><input id="c_xf9a" name="xf_9a" tabindex="-1" autocomplete="off"></div>
            <div class="row2"><div>{field("name", "Your name", auto="name")}</div><div>{field("email", "E-mail", "email", auto="email")}</div></div>
            <div class="row2"><div>{field("phone", "Phone", "tel", False, "tel")}</div><div>{field("company", "Company", required=False, auto="organization")}</div></div>
            <label for="c_message">How can we help?</label><textarea id="c_message" name="message" rows="6" required placeholder="A few words about your project, quantities, timing…">{E(v.get("message", ""))}</textarea>{msg_err}
            <button class="primary wide">Send message</button>
            <p class="fineprint">We use your details only to answer this message.</p></form>'''

    def contact_submit(self, req, token):
        f = req.form
        if f.get("xf_9a"):   # honeypot (a name browsers never autofill): bots fill every field; pretend it worked
            return redirect("/contact?sent=1")
        v = {k: (f.get(k) or "").strip() for k in ("name", "email", "phone", "company", "message")}
        utm = dict(urllib.parse.parse_qsl(req.cookies.get(UTM_COOKIE, "")))
        missing = {k: m for k, m in (("name", "Tell us your name."), ("email", "We need an address to answer you."),
                                     ("message", "Write a few words about what you need.")) if not v[k]}
        if missing:   # every missing field at once; the API still validates everything it receives
            pg = self.api.act("page_render", site_id=self.site_id, url="/contact")
            body = self.contact_layout(clean(pg["content"]) if pg else "<h1>Contact</h1>{{contact_form}}", self.contact_form(token, req, missing, v))
            return 400, self.page(req, "Contact", f'<article class="cms">{body}</article>'), []
        try:
            self.api.act("contact_submit", site_id=self.site_id, visitor_token=token, name=v["name"][:200], email=v["email"][:254],
                         message=v["message"][:5000], phone=v["phone"][:60] or None, company_name=v["company"][:200] or None,
                         source=utm.get("utm_source"), medium=utm.get("utm_medium"), campaign=utm.get("utm_campaign"))
        except ApiError as e:
            if e.status >= 500:
                raise
            pg = self.api.act("page_render", site_id=self.site_id, url="/contact")
            form = self.contact_form(token, req, {e.field if e.field in v else "_": e.detail}, v)
            body = self.contact_layout(clean(pg["content"]) if pg else "<h1>Contact</h1>{{contact_form}}", form)
            return 400, self.page(req, "Contact", f'<article class="cms">{body}</article>'), []
        return redirect("/contact?sent=1")


# ------------------------------------------------------------------ request plumbing
class Request:
    def __init__(self, environ):
        self.environ = environ
        self.method = environ.get("REQUEST_METHOD", "GET").upper()
        self.path = re.sub(r"/{2,}", "/", environ.get("PATH_INFO") or "/")
        if len(self.path) > 1:
            self.path = self.path.rstrip("/")
        self.qs = environ.get("QUERY_STRING", "")[:2000]
        self.query = dict(urllib.parse.parse_qsl(self.qs))
        self.headers = {k[5:].replace("_", "-").lower(): v for k, v in environ.items() if k.startswith("HTTP_")}
        self.cookies = {}
        for part in (environ.get("HTTP_COOKIE") or "").split(";"):
            if "=" in part:
                k, v = part.strip().split("=", 1)
                self.cookies[k] = urllib.parse.unquote(v)
        self.set_cookies = []
        self._form = None

    @property
    def form(self):
        if self._form is None:
            n = min(int(self.environ.get("CONTENT_LENGTH") or 0), 64 * 1024)
            raw = self.environ["wsgi.input"].read(n).decode("utf-8", "replace") if n else ""
            self._form = dict(urllib.parse.parse_qsl(raw))
        return self._form

    def set_cookie(self, name, value, max_age, secure=False):
        self.set_cookies.append(("Set-Cookie", f"{name}={urllib.parse.quote(value)}; Path=/; Max-Age={max_age}; HttpOnly; SameSite=Lax"
                                               + ("; Secure" if secure else "")))


def redirect(location):
    return 303, b"", [("Location", location)]


STATUS = {200: "OK", 303: "See Other", 400: "Bad Request", 404: "Not Found", 500: "Internal Server Error", 503: "Service Unavailable"}


def create_app(api_url=None, key=None, site_id=None):
    key = key or os.environ.get("SORLEAN_SITE_KEY", "")
    if not key:
        sys.exit("SORLEAN_SITE_KEY is not set: the storefront signs in as the site company's public user (./site.sh creates the key)")
    return App(Api(api_url or os.environ.get("SORLEAN_API_URL", "http://127.0.0.1:8090"), key),
               int(site_id or os.environ.get("SORLEAN_SITE_ID", "1")),
               os.environ.get("SORLEAN_SITE_SECRET") or secrets.token_hex(32),
               secure=os.environ.get("SORLEAN_SITE_SECURE") == "1")


class ThreadingWSGIServer(ThreadingMixIn, WSGIServer):
    daemon_threads = True


class QuietHandler(WSGIRequestHandler):
    def log_message(self, *a):
        pass


def main():
    ap = argparse.ArgumentParser(description="SORlean storefront head (development server; use gunicorn in production)")
    ap.add_argument("--port", type=int, default=int(os.environ.get("PORT", 8091)))
    ap.add_argument("--host", default="127.0.0.1")
    a = ap.parse_args()
    app = create_app()
    print(f"SORlean storefront on http://{a.host}:{a.port}  (site {app.site_id}, API {app.api.base})", flush=True)
    make_server(a.host, a.port, app, server_class=ThreadingWSGIServer, handler_class=QuietHandler).serve_forever()


if __name__ == "__main__":
    main()
