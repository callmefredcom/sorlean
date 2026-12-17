"""server/mailer.py without the network: provider selection, both transports' payloads,
the console fallback, and failure behaviour. Run: .venv/bin/python tests/mailer_unit.py"""
import io, json, os, sys, urllib.error

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "server"))
import mailer

passed = 0


def ok(cond, msg):
    global passed
    if not cond:
        print(f"FAIL {msg}"); sys.exit(1)
    passed += 1
    print(f"ok  {msg}")


class FakeResponse:
    def __init__(self, body):
        self._body = json.dumps(body).encode()
    def read(self):
        return self._body
    def __enter__(self):
        return self
    def __exit__(self, *a):
        return False


def capture(response):
    calls = []
    def opener(req, timeout=None):
        calls.append(req)
        if isinstance(response, Exception):
            raise response
        return FakeResponse(response)
    return calls, opener


# --- provider selection
ok(mailer.provider({}) == "console", "no keys -> console")
ok(mailer.provider({"RESEND_API_KEY": "k"}) == "resend", "RESEND_API_KEY -> resend")
ok(mailer.provider({"BREVO_API_KEY": "k"}) == "brevo", "BREVO_API_KEY -> brevo")
ok(mailer.provider({"RESEND_API_KEY": "k", "BREVO_API_KEY": "k", "SORLEAN_EMAIL_PROVIDER": "brevo"}) == "brevo",
   "SORLEAN_EMAIL_PROVIDER wins over key detection")

# --- From parsing
ok(mailer._from_parts({"SORLEAN_MAIL_FROM": "Sorlean <signin@sorlean.com>"}) == ("Sorlean", "signin@sorlean.com"),
   "SORLEAN_MAIL_FROM with a display name parses")
ok(mailer._from_parts({"SORLEAN_MAIL_FROM": "signin@sorlean.com"}) == ("", "signin@sorlean.com"),
   "a bare address parses")

# --- resend payload
calls, opener = capture({"id": "re_123"})
env = {"RESEND_API_KEY": "rk", "SORLEAN_MAIL_FROM": "Sorlean <signin@sorlean.com>"}
mid = mailer.send_signin_link("maria@northwind.example", "https://erp.example.com/app/signin?token=abc",
                              name="Maria Janssens", env=env, opener=opener)
req = calls[0]
body = json.loads(req.data)
ok(mid == "re_123", "resend returns the provider message id")
ok(req.full_url == "https://api.resend.com/emails" and req.get_header("Authorization") == "Bearer rk",
   "resend endpoint and bearer header")
ok(body["to"] == ["maria@northwind.example"] and body["from"] == "Sorlean <signin@sorlean.com>",
   "resend payload carries to and from")
ok("token=abc" in body["html"] and "token" not in body["subject"].lower() and "abc" not in body["subject"],
   "the link is in the body and the token never reaches the subject")
ok("Hi Maria" in body["html"], "the mail greets the person by first name")

# --- brevo payload
calls, opener = capture({"messageId": "br_9"})
env = {"BREVO_API_KEY": "bk", "SORLEAN_MAIL_FROM": "signin@sorlean.com"}
mid = mailer.send_signin_link("x@y.example", "https://e/app/signin?token=t", env=env, opener=opener)
req = calls[0]
body = json.loads(req.data)
ok(mid == "br_9", "brevo returns the provider message id")
ok(req.full_url == "https://api.brevo.com/v3/smtp/email" and req.get_header("Api-key") == "bk",
   "brevo endpoint and api-key header")
ok(body["sender"] == {"email": "signin@sorlean.com"} and body["to"] == [{"email": "x@y.example"}]
   and "token=t" in body["htmlContent"], "brevo payload shape")

# --- console mode logs and succeeds
old = sys.stderr; sys.stderr = io.StringIO()
try:
    mid = mailer.send_signin_link("dev@local", "http://127.0.0.1:8080/app/signin?token=zz", env={})
    logged = sys.stderr.getvalue()
finally:
    sys.stderr = old
ok(mid == "console" and "token=zz" in logged, "console mode prints the link and reports success")

# --- failures raise without leaking the recipient
calls, opener = capture(urllib.error.HTTPError("u", 422, "nope", {}, io.BytesIO(b"{}")))
try:
    mailer.send("a@b.example", "s", "<p>x</p>", env={"RESEND_API_KEY": "rk", "SORLEAN_MAIL_FROM": "f@s.c"}, opener=opener)
    ok(False, "HTTP error raises")
except RuntimeError as e:
    ok("a@b.example" not in str(e) and "422" in str(e), "HTTP error raises without the recipient in the message")
try:
    mailer.send("a@b.example", "s", "<p>x</p>", env={"RESEND_API_KEY": "rk"})
    ok(False, "missing From raises")
except RuntimeError as e:
    ok("SORLEAN_MAIL_FROM" in str(e), "missing SORLEAN_MAIL_FROM is named")

# --- the HTML escapes what the person controls
calls, opener = capture({"id": "x"})
mailer.send_signin_link("x@y.example", 'https://e/app/signin?token=a"<img>',
                        name='<b>Eve</b>', env={"RESEND_API_KEY": "rk", "SORLEAN_MAIL_FROM": "f@s.c"}, opener=opener)
body = json.loads(calls[0].data)
ok("<img>" not in body["html"] and "<b>Eve</b>" not in body["html"], "name and link are HTML-escaped")

# --- the invitation
calls, opener = capture({"id": "re_inv"})
mailer.send_invitation("grace@users.example", "https://erp.example.com/app/signin?token=tk", name="Grace Hopper", inviter="Ada <Admin>",
                       company="Acme & Co", signin_url="https://erp.example.com/app/signin",
                       env={"RESEND_API_KEY": "rk", "SORLEAN_MAIL_FROM": "f@s.c"}, opener=opener)
body = json.loads(calls[0].data)
ok(body["subject"] == "Ada <Admin> invited you to Sorlean" and "token" not in body["subject"], "the invitation's subject names the inviter, never the token")
ok("Ada &lt;Admin&gt;" in body["html"] and "Acme &amp; Co" in body["html"] and "Hi Grace" in body["html"], "inviter, company and name are shown, HTML-escaped")
ok(body["html"].count("token=tk") == 1 and 'href="https://erp.example.com/app/signin"' in body["html"],
   "one sign-in button, plus where to ask for a fresh link once it has expired")

print(f"\nall {passed} mailer checks passed")
