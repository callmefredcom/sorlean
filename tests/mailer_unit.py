"""server/mailer.py without the network: provider selection, the transports' payloads,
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
ok(mailer._from_parts({"SORLEAN_MAIL_FROM": "SORlean <signin@sorlean.com>"}) == ("SORlean", "signin@sorlean.com"),
   "SORLEAN_MAIL_FROM with a display name parses")
ok(mailer._from_parts({"SORLEAN_MAIL_FROM": "signin@sorlean.com"}) == ("", "signin@sorlean.com"),
   "a bare address parses")

# --- resend payload
calls, opener = capture({"id": "re_123"})
env = {"RESEND_API_KEY": "rk", "SORLEAN_MAIL_FROM": "SORlean <signin@sorlean.com>"}
mid = mailer.send_signin_link("maria@northwind.example", "https://erp.example.com/app/signin?token=abc",
                              name="Maria Janssens", env=env, opener=opener)
req = calls[0]
body = json.loads(req.data)
ok(mid == "re_123", "resend returns the provider message id")
ok(req.full_url == "https://api.resend.com/emails" and req.get_header("Authorization") == "Bearer rk",
   "resend endpoint and bearer header")
ok(body["to"] == ["maria@northwind.example"] and body["from"] == "SORlean <signin@sorlean.com>",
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

# --- smtp: selection, settings, the message, and failures
ok(mailer.provider({"SORLEAN_SMTP_HOST": "smtp.example.com"}) == "smtp", "SORLEAN_SMTP_HOST -> smtp")
ok(mailer.provider({"SORLEAN_SMTP_HOST": "h", "RESEND_API_KEY": "k"}) == "resend", "a provider key comes before SORLEAN_SMTP_HOST")
ok(mailer.smtp_settings({"SORLEAN_SMTP_HOST": "h"}) == ("h", 587, "starttls"), "smtp defaults to STARTTLS on 587")
ok(mailer.smtp_settings({"SORLEAN_SMTP_HOST": "h", "SORLEAN_SMTP_PORT": "465"}) == ("h", 465, "ssl"), "port 465 means ssl")
ok(mailer.smtp_settings({"SORLEAN_SMTP_HOST": "h", "SORLEAN_SMTP_SECURITY": "ssl"}) == ("h", 465, "ssl"), "ssl defaults to 465")
try:
    mailer.smtp_settings({"SORLEAN_SMTP_HOST": "h", "SORLEAN_SMTP_SECURITY": "none"})
    ok(False, "an unencrypted connection is refused")
except RuntimeError as e:
    ok("SORLEAN_SMTP_SECURITY" in str(e), "an unencrypted connection is refused, naming the variable")


class FakeSmtp:
    def __init__(self, fail=None):
        self.fail, self.logins, self.sent, self.closed = fail, [], [], False
    def login(self, user, password):
        if self.fail == "auth":
            raise mailer.smtplib.SMTPAuthenticationError(535, b"bad credentials for hunter2")
        self.logins.append((user, password))
    def send_message(self, msg, from_addr=None, to_addrs=None):
        if self.fail == "refused":
            raise mailer.smtplib.SMTPSenderRefused(550, b"sender not allowed", from_addr)
        self.sent.append((msg, from_addr, to_addrs))
    def quit(self):
        self.closed = True


def smtp_capture(fail=None):
    server, seen = FakeSmtp(fail), []
    def connect(host, port, security):
        seen.append((host, port, security))
        if fail == "down":
            raise OSError("connection refused")
        return server
    return server, seen, connect


env = {"SORLEAN_EMAIL_PROVIDER": "smtp", "SORLEAN_SMTP_HOST": "smtp.example.com", "SORLEAN_SMTP_USER": "erp",
       "SORLEAN_SMTP_PASSWORD": "hunter2", "SORLEAN_MAIL_FROM": "Acme <erp@mail.acme.example>"}
server, seen, connect = smtp_capture()
mid = mailer.send("a@b.example", "Hello", "<p>x</p>", env=env, connect=connect)
msg, sender, to = server.sent[0]
ok(seen == [("smtp.example.com", 587, "starttls")] and server.logins == [("erp", "hunter2")] and server.closed,
   "smtp connects encrypted, signs in and closes")
ok(sender == "erp@mail.acme.example" and to == ["a@b.example"] and msg["From"] == "Acme <erp@mail.acme.example>"
   and msg["Subject"] == "Hello" and msg.get_content_type() == "text/html", "smtp message carries from, to, subject and the HTML body")
ok(mid == msg["Message-ID"] and mid.endswith("@mail.acme.example>"), "smtp returns the Message-ID, on the sender's domain")
server, seen, connect = smtp_capture()
mailer.send("a@b.example", "s", "<p>x</p>", env={k: v for k, v in env.items() if "USER" not in k and "PASSWORD" not in k}, connect=connect)
ok(server.logins == [] and len(server.sent) == 1, "smtp without a user name sends without signing in")
for fail, word in (("auth", "user name or password"), ("refused", "550"), ("down", "OSError")):
    server, seen, connect = smtp_capture(fail)
    try:
        mailer.send("a@b.example", "s", "<p>x</p>", env=env, connect=connect)
        ok(False, f"smtp {fail} raises")
    except RuntimeError as e:
        ok(word in str(e) and "a@b.example" not in str(e) and "hunter2" not in str(e),
           f"smtp {fail} raises without the recipient or the password in the message")
try:
    mailer.send("a@b.example", "s", "<p>x</p>", env={"SORLEAN_EMAIL_PROVIDER": "smtp", "SORLEAN_MAIL_FROM": "f@s.c"})
    ok(False, "missing host raises")
except RuntimeError as e:
    ok("SORLEAN_SMTP_HOST" in str(e), "missing SORLEAN_SMTP_HOST is named")

# --- a mail server of the database: the environment holds its password and says which host may have it
senv = {"SORLEAN_SMTP_PASSWORD_NEWS": "s3cret", "SORLEAN_SMTP_HOST_NEWS": "Smtp.News.example", "SORLEAN_MAIL_FROM": "Acme <erp@mail.acme.example>"}
srv = {"host": "smtp.news.example", "port": 587, "security": "starttls", "user": "news", "variable": "SORLEAN_SMTP_PASSWORD_NEWS", "sender": "news@acme.example"}
server, seen, connect = smtp_capture()
mailer.send_through(srv, "a@b.example", "Hello", "<p>x</p>", env=senv, connect=connect)
ok(seen == [("smtp.news.example", 587, "starttls")] and server.logins == [("news", "s3cret")] and server.sent[0][1] == "news@acme.example",
   "a mail server signs in with the password of its variable and sends from the message's own sender")
server, seen, connect = smtp_capture()
mailer.send_through({**srv, "sender": None}, "a@b.example", "Hello", "<p>x</p>", env=senv, connect=connect)
ok(server.sent[0][1] == "erp@mail.acme.example", "without a sender of its own the message leaves from SORLEAN_MAIL_FROM")
for change, envc, word in (({"host": "evil.example"}, senv, "SORLEAN_SMTP_HOST_NEWS"),
                           ({}, {k: v for k, v in senv.items() if "HOST" not in k}, "SORLEAN_SMTP_HOST_NEWS"),
                           ({}, {k: v for k, v in senv.items() if "PASSWORD" not in k}, "SORLEAN_SMTP_PASSWORD_NEWS is not set"),
                           ({"variable": "SORLEAN_ADMIN_KEY"}, {**senv, "SORLEAN_ADMIN_KEY": "k", "SORLEAN_SMTP_HOST_": "smtp.news.example"}, "secret_variable"),
                           ({"security": "none"}, senv, "unencrypted")):
    server, seen, connect = smtp_capture()
    try:
        mailer.send_through({**srv, **change}, "a@b.example", "s", "<p>x</p>", env=envc, connect=connect)
        ok(False, f"a mail server with {change or 'a variable missing'} is refused")
    except RuntimeError as e:
        ok(word in str(e) and seen == [] and "s3cret" not in str(e), f"no connection is opened and no password sent: {e}")

# --- the worker routes a delivery to its own mail server, and the others to the installation's account
import worker


class FakeConn:
    def __init__(self, rows):
        self.rows, self.results = rows, []
    def execute(self, sql, args=None):
        if "mail_claim" in sql:
            return self
        self.results.append(args)
        return self
    def fetchall(self):
        return self.rows


conn = FakeConn([(1, "a@b.example", "S", "<p>x</p>", "html", "news@acme.example", "smtp.news.example", 587, "news", "starttls", "SORLEAN_SMTP_PASSWORD_NEWS"),
                 (2, "c@d.example", "S", "<p>x</p>", "html", "news@acme.example", "evil.example", 587, "news", "starttls", "SORLEAN_SMTP_PASSWORD_NEWS"),
                 (3, "e@f.example", "S", "plain", "text", None, None, None, None, None, None)])
server, seen, connect = smtp_capture()
calls, opener = capture({"id": "re_1"})
out = worker.send_mail(conn, env={**senv, "RESEND_API_KEY": "rk"}, opener=opener, connect=connect)
ok(out == (2, 1) and len(server.sent) == 1 and len(calls) == 1, "one through its mail server, one through the provider, one refused")
ok(conn.results[1][0] == 2 and "SORLEAN_SMTP_HOST_NEWS" in conn.results[1][1] and "s3cret" not in conn.results[1][1],
   "the refused delivery is recorded as failed with the variable to set, never the password")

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
ok(body["subject"] == "Ada <Admin> invited you to SORlean" and "token" not in body["subject"], "the invitation's subject names the inviter, never the token")
ok("Ada &lt;Admin&gt;" in body["html"] and "Acme &amp; Co" in body["html"] and "Hi Grace" in body["html"], "inviter, company and name are shown, HTML-escaped")
ok(body["html"].count("token=tk") == 1 and 'href="https://erp.example.com/app/signin"' in body["html"],
   "one sign-in button, plus where to ask for a fresh link once it has expired")

print(f"\nall {passed} mailer checks passed")
