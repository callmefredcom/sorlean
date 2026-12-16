"""storefront/server.py without the network: HTML sanitising, CSRF, cookies, routing and the checkout
form, against a fake API. Run: .venv/bin/python tests/storefront_unit.py"""
import io, os, sys, urllib.parse

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "storefront"))
import server as site

passed = 0


def ok(cond, msg):
    global passed
    if not cond:
        print(f"FAIL {msg}"); sys.exit(1)
    passed += 1
    print(f"ok  {msg}")


# --- sanitizer
dirty = ('<h1 onclick="x()">Hi</h1><script>alert(1)</script><p>a <a href="javascript:alert(1)">bad</a> '
         '<a href="/ok">good</a></p><img src="data:text/html;base64,xx" onerror="y()"><img src="/i.png">'
         '<form action="//evil"><input name=x><button>Send</button></form><style>body{}</style>{{contact_form}}')
c = site.clean(dirty)
ok("<script" not in c and "alert(1)" not in c, "scripts and their content are dropped")
ok("onclick" not in c and "onerror" not in c, "event handlers are dropped")
ok("javascript:" not in c and 'href="/ok"' in c, "script URLs are dropped, relative links kept")
ok("data:text/html" not in c and 'src="/i.png"' in c, "data: images are dropped, local images kept")
ok("<form" not in c and "Send" not in c, "forms and their controls are dropped entirely")
ok("<style" not in c and "body{}" not in c, "style blocks are dropped")
ok("{{contact_form}}" in c, "placeholders survive for the head to fill")
ok(site.clean("<p>Tom &amp; Jerry <b>&lt;3</b></p>") == "<p>Tom &amp; Jerry <b>&lt;3</b></p>", "entities stay escaped")

# --- helpers
ok(site.money(1234.5, "EUR") == "€1,234.50" and site.money("7", "CHF") == "7.00 CHF", "money formats known and unknown currencies")
ok(site.color("#abc", "#000") == "#abc" and site.color("red;}body{x", "#000") == "#000", "theme colours are validated before reaching CSS")


# --- fake API and requests
class FakeApi:
    def __init__(self):
        self.calls, self.base = [], "fake"
        self.cart = {"id": 7, "lines": [{"id": 70, "name": "Desk", "variant": None, "quantity": "2", "gross_amount": "242", "is_delivery": False}],
                     "count": "2", "net_total": "200", "tax_total": "42", "gross_total": "242", "currency": "EUR"}

    def act(self, _action, /, **a):
        self.calls.append((_action, a))
        if _action == "visit":
            return a.get("visitor_token") or "tok123"
        if _action == "storefront":
            return {"site": {"name": "T <Shop>", "theme": {"primary": "#123"}, "lang": "en"}, "menu": [{"name": "Home", "url": "/"}],
                    "company": {"name": "T Co"}, "payment_providers": [{"code": "test", "name": "Card", "test": True}]}
        if _action == "page_render":
            return {"id": 1, "name": "Home", "content": "<h1>Welcome</h1><script>x</script>{{contact_form}}", "seo": {}} if a["url"] in ("/", "/contact") else None
        if _action == "cart_view":
            return self.cart
        if _action == "cart_checkout":
            return 99
        if _action == "cart_pay":
            return {"access_token": "abc def", "name": "S1", "state": "confirmed"}
        if _action == "contact_submit":
            if "@" not in a["email"]:
                raise site.ApiError(422, "email_invalid", "not a valid e-mail address", "email")
            return {"received": True}
        return None


def call(app, method, path, form=None, cookie=None, query=""):
    body = urllib.parse.urlencode(form or {}).encode()
    env = {"REQUEST_METHOD": method, "PATH_INFO": path, "QUERY_STRING": query, "wsgi.input": io.BytesIO(body),
           "CONTENT_LENGTH": str(len(body)), "HTTP_COOKIE": cookie or ""}
    out = {}
    def start(status, headers):
        out["status"], out["headers"] = int(status.split()[0]), headers
    b = b"".join(app(env, start))
    return out["status"], dict((k.lower(), v) for k, v in out["headers"] if k != "Set-Cookie"), [v for k, v in out["headers"] if k == "Set-Cookie"], b.decode()


api = FakeApi()
app = site.App(api, 1, "unit-secret")

st, h, cookies, body = call(app, "GET", "/")
ok(st == 200 and "Welcome" in body, "the home page renders the CMS content")
ok("<script>x</script>" not in body, "CMS content is sanitised on the way out")
ok("T &lt;Shop&gt;" in body and "<Shop>" not in body, "site names are escaped in the chrome")
ok(any(c.startswith("sv=tok123") and "HttpOnly" in c and "SameSite=Lax" in c for c in cookies), "the visitor cookie is HttpOnly and SameSite=Lax")
ok("script-src 'none'" in h["content-security-policy"] and h["x-frame-options"] == "DENY", "pages carry a no-script CSP and frame denial")
ok('name="csrf"' in body and 'name="xf_9a"' in body and 'name="website"' not in body, "the contact form carries a CSRF token and a honeypot browsers will not autofill")

st, _, _, body = call(app, "GET", "/nope")
ok(st == 404 and "Page not found" in body, "unknown pages are a styled 404")

# --- CSRF
st, _, _, body = call(app, "POST", "/cart/add", {"variant_id": "5", "quantity": "1"}, cookie="sv=tok123")
ok(st == 400 and "expired" in body, "a POST without the CSRF token is refused")
st, _, _, _ = call(app, "POST", "/cart/add", {"variant_id": "5", "quantity": "1", "csrf": app.csrf("other")}, cookie="sv=tok123")
ok(st == 400, "a CSRF token minted for another visitor is refused")
st, h, _, _ = call(app, "POST", "/cart/add", {"variant_id": "5", "quantity": "1", "csrf": app.csrf("tok123")}, cookie="sv=tok123")
ok(st == 303 and h["location"] == "/cart?added=1" and api.calls[-1] == ("cart_add", {"site_id": 1, "variant_id": 5, "quantity": 1, "visitor_token": "tok123"}),
   "a valid POST adds to the cart with the visitor's own token")
call(app, "POST", "/cart/add", {"variant_id": "5", "quantity": "500", "csrf": app.csrf("tok123")}, cookie="sv=tok123")
ok(api.calls[-1][1]["quantity"] == 99, "quantities are clamped before they reach the API")

# --- removing a line
st, _, _, body = call(app, "GET", "/cart", cookie="sv=tok123")
ok('class="remove"' in body and 'value="0"' in body and 'aria-label="Remove Desk from the cart"' in body, "each cart line has its own labelled Remove form")
st, h, _, _ = call(app, "POST", "/cart/update", {"line_id": "70", "quantity": "0", "csrf": app.csrf("tok123")}, cookie="sv=tok123")
ok(st == 303 and h["location"] == "/cart?removed=1" and api.calls[-1] == ("cart_set_quantity", {"site_id": 1, "visitor_token": "tok123", "line_id": 70, "quantity": 0}),
   "Remove sets the line to zero and confirms on the cart page")
st, _, _, body = call(app, "GET", "/cart", cookie="sv=tok123", query="removed=1")
ok("Removed from your cart." in body, "the cart page acknowledges the removal")

# --- checkout
st, _, _, body = call(app, "POST", "/checkout", {"csrf": app.csrf("tok123"), "email": "", "name": ""}, cookie="sv=tok123")
ok(st == 400 and body.count('class="err"') == 5, "missing checkout fields are reported inline, one message each")
st, h, _, _ = call(app, "POST", "/checkout", {"csrf": app.csrf("tok123"), "email": "a@b.example", "name": "A B", "street": "S 1",
                                              "zip": "1000", "city": "C", "country": "BE", "provider": "test"}, cookie="sv=tok123")
ok(st == 303 and h["location"] == "/order/abc%20def", "a complete checkout pays and redirects to the order page")
names = [c[0] for c in api.calls[-3:]]
ok(names[-2:] == ["cart_checkout", "cart_pay"], "checkout identifies the customer, then pays")

# --- contact
st, h, _, _ = call(app, "POST", "/contact", {"csrf": app.csrf("tok123"), "xf_9a": "spam.example", "name": "Bot", "email": "b@b.example", "message": "x"}, cookie="sv=tok123")
ok(st == 303 and api.calls[-1][0] != "contact_submit", "the honeypot silently drops bots")
st, _, _, body = call(app, "POST", "/contact", {"csrf": app.csrf("tok123"), "name": "Ann", "email": "nope", "message": "Hi"}, cookie="sv=tok123")
ok(st == 400 and "not a valid e-mail address" in body and 'aria-invalid' in body, "an API refusal comes back as an inline field error")
st, h, _, _ = call(app, "POST", "/contact", {"csrf": app.csrf("tok123"), "name": "Ann", "email": "ann@x.example", "message": "Hi"},
                   cookie="sv=tok123; su=" + urllib.parse.quote("utm_source=news&utm_medium=email"))
ok(st == 303 and api.calls[-1][1]["source"] == "news" and api.calls[-1][1]["medium"] == "email", "the contact form carries the visit's UTM attribution")

print(f"\nall {passed} storefront checks passed")
