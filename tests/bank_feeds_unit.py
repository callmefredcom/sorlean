#!/usr/bin/env python3
"""Unit check of server/bank_feeds.py with fake Enable Banking answers (no network): python3 tests/bank_feeds_unit.py"""
import base64, io, json, os, sys, urllib.error, urllib.parse

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "server"))
import bank_feeds  # noqa: E402


class Problem(Exception):
    def __init__(self, status, code, detail, hint=None, field=None):
        super().__init__(detail)
        self.status, self.code, self.detail, self.hint, self.field = status, code, detail, hint, field

    def body(self):
        return {"status": self.status, "code": self.code, "detail": self.detail, "hint": self.hint}


bank_feeds.Problem = Problem
ENV = {"ENABLEBANKING_APP_ID": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee", "ENABLEBANKING_PRIVATE_KEY": "fake-key",
       "ENABLEBANKING_REDIRECT_URL": "https://erp.example.com/app/bank-feeds/callback", "ENABLEBANKING_API_URL": "https://eb.test"}


def fake_signer(key, message):
    assert key == b"fake-key"
    return b"signed:" + message[-8:]


class Resp(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


class Provider:
    """Answers by (method, path); records every request it got."""
    def __init__(self, routes):
        self.routes, self.seen = routes, []

    def __call__(self, req, timeout):
        u = urllib.parse.urlsplit(req.full_url)
        q = dict(urllib.parse.parse_qsl(u.query))
        self.seen.append((req.get_method(), u.path, q, json.loads(req.data) if req.data else None, req.get_header("Authorization")))
        assert u.scheme + "://" + u.netloc == "https://eb.test" and timeout <= 60
        answer = self.routes.get((req.get_method(), u.path), (404, {"message": "Not found", "code": 404, "error": "WRONG_REQUEST_PARAMETERS"}))
        if callable(answer):
            answer = answer(q)
        status, payload = answer if isinstance(answer, tuple) else (200, answer)
        raw = json.dumps(payload).encode()
        if status >= 400:
            raise urllib.error.HTTPError(req.full_url, status, "error", {}, io.BytesIO(raw))
        return Resp(raw)


def down(req, timeout):
    raise urllib.error.URLError("timed out")


class Cursor:
    """Stands in for the request cursor: answers the SQL actions with canned results and records the calls."""
    def __init__(self, answers):
        self.answers, self.calls = answers, []

    def execute(self, sql, params):
        self.calls.append((sql, params))
        if "core.require(" in sql:
            self.row = (None,)
            return self
        name = sql.split("accounting.")[1].split("(")[0]
        a = self.answers[name]
        if isinstance(a, Exception):
            raise a
        self.row = (json.dumps(a(params) if callable(a) else a),)
        return self

    def fetchone(self):
        return self.row


def expect_problem(fn, status, code, msg):
    try:
        fn()
    except Problem as p:
        assert (p.status, p.code) == (status, code), (p.status, p.code)
        print(f"ok  {msg}")
        return p
    raise AssertionError(f"expected {code}")


def called(cur, name):
    return [c for c in cur.calls if f"accounting.{name}(" in c[0]]


# ---------------------------------------------------------------- configuration
for missing in ("ENABLEBANKING_APP_ID", "ENABLEBANKING_PRIVATE_KEY", "ENABLEBANKING_REDIRECT_URL"):
    env = {k: v for k, v in ENV.items() if k != missing}
    p = expect_problem(lambda: bank_feeds.handle(Cursor({}), "7", "sync", {}, env=env), 503, "bank_feed_not_configured", f"503 without {missing}")
    assert missing in p.hint and "fake-key" not in (p.hint + p.detail), "the hint names the variable, never a value"
c = Cursor({})
expect_problem(lambda: bank_feeds.handle(c, "7", "connect", {}, env={}), 503, "bank_feed_not_configured", "nothing configured: 503 before any SQL")
assert not c.calls
cfg = bank_feeds.config({**{k: v for k, v in ENV.items() if k != "ENABLEBANKING_PRIVATE_KEY"}, "ENABLEBANKING_PRIVATE_KEY": "-----BEGIN-----\\nabc\\n-----END-----"})
assert cfg["key"] == b"-----BEGIN-----\nabc\n-----END-----" and cfg["api_url"] == "https://eb.test"
print("ok  PEM text with \\n escapes accepted")
expect_problem(lambda: bank_feeds.config({**ENV, "ENABLEBANKING_PRIVATE_KEY": "", "ENABLEBANKING_PRIVATE_KEY_FILE": "/nonexistent/key.pem"}),
               503, "bank_feed_not_configured", "unreadable key file: 503")
assert bank_feeds.config({k: v for k, v in ENV.items() if k != "ENABLEBANKING_API_URL"})["api_url"] == "https://api.enablebanking.com"
print("ok  default API URL")

# ---------------------------------------------------------------- JWT
token = bank_feeds.jwt(bank_feeds.config(ENV), now=1_800_000_000, signer=fake_signer)
pad = lambda s: base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))
head, body, sig = token.split(".")
assert json.loads(pad(head)) == {"typ": "JWT", "alg": "RS256", "kid": ENV["ENABLEBANKING_APP_ID"]}
assert json.loads(pad(body)) == {"iss": "enablebanking.com", "aud": "api.enablebanking.com", "iat": 1_800_000_000, "exp": 1_800_003_600}
assert "=" not in token
print("ok  JWT header and claims per the API reference")
try:
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import padding, rsa
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()).decode()
    token = bank_feeds.jwt(bank_feeds.config({**ENV, "ENABLEBANKING_PRIVATE_KEY": pem}), now=1_800_000_000)
    h, b, s = token.split(".")
    key.public_key().verify(pad(s), f"{h}.{b}".encode(), padding.PKCS1v15(), hashes.SHA256())
    print("ok  RS256 signature verifies with the public key")
    expect_problem(lambda: bank_feeds.jwt(bank_feeds.config({**ENV, "ENABLEBANKING_PRIVATE_KEY": "not a pem"})), 503, "bank_feed_not_configured",
                   "a key that is not PEM: 503")
except ImportError:
    print("skip  RS256 signature check: the cryptography package is not installed")

# ---------------------------------------------------------------- connect: start
REQ = {"feed_id": 7, "provider": "enablebanking", "institution_id": "FI:Nordea", "aspsp": {"country": "FI", "name": "Nordea"},
       "authorization_state": "s3cr3t-state", "valid_until": "2027-03-16T10:00:00+00:00", "psu_type": "business"}
eb = Provider({("POST", "/auth"): {"url": "https://auth.enablebanking.com/ais/start?sessionid=73100c65", "authorization_id": "73100c65", "psu_id_hash": "x"}})
cur = Cursor({"bank_feed_consent_request": REQ})
status, out = bank_feeds.handle(cur, "7", "connect", {"valid_days": 60}, env=ENV, opener=eb, signer=fake_signer)
assert status == 200 and out["consent_url"].startswith("https://auth.enablebanking.com/") and out["feed_id"] == 7, out
assert called(cur, "bank_feed_consent_request")[0][1] == (7, 60)
method, path, q, sent, auth = eb.seen[0]
assert sent == {"access": {"valid_until": REQ["valid_until"]}, "aspsp": {"country": "FI", "name": "Nordea"}, "state": "s3cr3t-state",
                "redirect_url": ENV["ENABLEBANKING_REDIRECT_URL"], "psu_type": "business"}, sent
assert auth.startswith("Bearer ") and auth.count(".") == 2
print("ok  connect returns the bank's consent link; POST /auth carries the SQL's state, validity and bank")
expect_problem(lambda: bank_feeds.handle(Cursor({"bank_feed_consent_request": REQ}), "7", "connect", {}, env=ENV, signer=fake_signer,
                                         opener=Provider({("POST", "/auth"): (400, {"message": "Wrong ASPSP name provided", "code": 400, "error": "WRONG_ASPSP_PROVIDED"})})),
               422, "institution_invalid", "unknown bank at the provider: 422 institution_invalid")
expect_problem(lambda: bank_feeds.handle(Cursor({}), "7", "connect", {"valid_days": "90"}, env=ENV, signer=fake_signer), 400, "bad_request", "valid_days must be an integer")
expect_problem(lambda: bank_feeds.handle(Cursor({}), "7", "connect", {"redirect": "x"}, env=ENV, signer=fake_signer), 400, "bad_request", "unknown body field refused")
expect_problem(lambda: bank_feeds.handle(Cursor({}), "x7", "sync", {}, env=ENV, signer=fake_signer), 400, "bad_request", "non-numeric feed id refused")

# ---------------------------------------------------------------- connect: back from the bank
SESSION = {"session_id": "sess-42", "access": {"valid_until": "2027-03-16T10:00:00+00:00"}, "aspsp": {"name": "Nordea", "country": "FI"},
           "accounts": [{"uid": "u-1", "account_id": {"iban": "FI2112345600000785"}, "currency": "EUR", "name": "Current"},
                        {"uid": "u-2", "account_id": {"other": {"identification": "123456", "scheme_name": "BBAN"}}, "currency": "EUR", "product": "Savings"}]}
eb = Provider({("POST", "/sessions"): SESSION})
cur = Cursor({"bank_feed_activate": lambda p: {"feed_id": 7, "state": "active", "account_external_id": "u-1", "needs_account": False}})
status, out = bank_feeds.handle(cur, "7", "connect", {"code": "c0de", "state": "s3cr3t-state"}, env=ENV, opener=eb, signer=fake_signer)
assert status == 200 and out["state"] == "active"
assert eb.seen[0][3] == {"code": "c0de"}
args = called(cur, "bank_feed_activate")[0][1]
assert args[:4] == (7, "s3cr3t-state", "sess-42", "2027-03-16T10:00:00+00:00") and args[5] is None, args
assert json.loads(args[4]) == [{"uid": "u-1", "iban": "FI2112345600000785", "currency": "EUR", "name": "Current"},
                               {"uid": "u-2", "iban": "123456", "currency": "EUR", "name": "Savings"}], args[4]
print("ok  the bank's code is exchanged for the consent; SQL receives state, session, validity and the accounts")


class Refused(Exception):
    pass


eb = Provider({("POST", "/sessions"): SESSION, ("DELETE", "/sessions/sess-42"): {"message": "ok"}})
try:
    bank_feeds.handle(Cursor({"bank_feed_activate": Refused("consent_state_mismatch")}), "7", "connect", {"code": "c0de", "state": "forged"},
                      env=ENV, opener=eb, signer=fake_signer)
    raise AssertionError("expected the SQL refusal")
except Refused:
    pass
assert [s[:2] for s in eb.seen] == [("POST", "/sessions"), ("DELETE", "/sessions/sess-42")]
print("ok  a consent refused in SQL closes the provider session and the refusal goes through")
expect_problem(lambda: bank_feeds.handle(Cursor({}), "7", "connect", {"code": "c0de"}, env=ENV, signer=fake_signer), 400, "missing_argument", "state is required with code")
expect_problem(lambda: bank_feeds.handle(Cursor({}), "7", "connect", {"code": "old", "state": "s"}, env=ENV, signer=fake_signer,
                                         opener=Provider({("POST", "/sessions"): (400, {"message": "Authorization code is expired", "error": "EXPIRED_AUTHORIZATION_CODE"})})),
               422, "consent_code_invalid", "expired code from the bank: 422")

# ---------------------------------------------------------------- sync
TARGET = {"feed_id": 7, "provider": "enablebanking", "journal_id": 3, "consent_reference": "sess-42", "account_external_id": "u-1",
          "iban": "FI2112345600000785", "currency": "EUR", "date_from": "2026-09-17", "date_to": "2026-12-16"}
T1 = {"entry_reference": "5561990681", "transaction_amount": {"currency": "EUR", "amount": "1210.00"}, "credit_debit_indicator": "CRDT",
      "status": "BOOK", "booking_date": "2026-12-01", "value_date": "2026-11-30", "debtor": {"name": "Globex"},
      "debtor_account": {"iban": "BE71096123456769"}, "reference_number": "RF18539007547034",
      "remittance_information": ["RF18539007547034", " Invoice INV/2026/00012 "], "bank_transaction_code": {"code": "12", "sub_code": "32"}}
T2 = {"entry_reference": "5561990682", "transaction_amount": {"currency": "EUR", "amount": "12.30"}, "credit_debit_indicator": "DBIT",
      "status": "BOOK", "booking_date": "2026-12-02", "creditor": {"name": "Nordea"}, "bank_transaction_code": {"description": "Service fee"}}
T3 = {"transaction_amount": {"currency": "EUR", "amount": "99.99"}, "credit_debit_indicator": "DBIT", "status": "PDNG", "booking_date": "2026-12-03"}
T4 = {"transaction_amount": {"currency": "USD", "amount": "0.10"}, "credit_debit_indicator": "CRDT", "status": "BOOK", "value_date": "2026-12-04",
      "creditor_account": {"iban": "FI2112345600000785"}}


def pages(q):
    return {"transactions": [T3, T4], "continuation_key": None} if q.get("continuation_key") == "k2" else {"transactions": [T1, T2], "continuation_key": "k2"}


eb = Provider({("GET", "/accounts/u-1/transactions"): pages})
cur = Cursor({"bank_feed_sync_request": TARGET, "bank_feed_record_sync": lambda p: {"imported": 3, "duplicates": 0, "feed_id": 7, "state": "active"}})
status, out = bank_feeds.handle(cur, "7", "sync", {}, env=ENV, opener=eb, signer=fake_signer)
assert status == 200 and out["imported"] == 3 and out["fetched"] == 4, out
assert [s[1] for s in eb.seen] == ["/accounts/u-1/balances", "/accounts/u-1/transactions", "/accounts/u-1/transactions"]
assert [s[2] for s in eb.seen[1:]] == [{"date_from": "2026-09-17", "date_to": "2026-12-16"}, {"date_from": "2026-09-17", "date_to": "2026-12-16", "continuation_key": "k2"}]
print("ok  sync follows continuation keys over the window the SQL chose")
fid, payload = called(cur, "bank_feed_record_sync")[0][1]
payload = json.loads(payload)
assert fid == 7 and payload["account"] == {"iban": "FI2112345600000785", "currency": "EUR"} and "statement" not in payload
print("ok  no balances from the bank: the statement carries none and the sync goes on")
tx = payload["transactions"]
assert len(tx) == 3, tx
assert tx[0] == {"external_id": "5561990681", "booking_date": "2026-12-01", "value_date": "2026-11-30", "amount": 1210.0, "currency": "EUR",
                 "label": "RF18539007547034 Invoice INV/2026/00012", "counterparty_name": "Globex", "counterparty_account": "BE71096123456769",
                 "structured_reference": "RF18539007547034",
                 "details": {"provider": "enablebanking", "bank_transaction_code": {"code": "12", "sub_code": "32"}}}, tx[0]
print("ok  a credit becomes a positive line with the debtor as counterparty and the creditor reference")
assert tx[1]["amount"] == -12.3 and tx[1]["counterparty_name"] == "Nordea" and tx[1]["label"] == "Nordea" and tx[1]["external_id"] == "5561990682"
print("ok  a debit becomes a negative line with the creditor as counterparty")
assert tx[2]["external_id"] is None and tx[2]["booking_date"] == "2026-12-04" and tx[2]["currency"] == "USD" and tx[2]["label"] == "Bank transaction"
print("ok  no entry reference: external_id left to the import's hash; value date stands in for the booking date")
assert all(t["amount"] != -99.99 for t in tx)
print("ok  pending transactions are not imported")
assert '"amount": 1210.0' in json.dumps(payload) and json.loads(json.dumps(1234567.89)) == 1234567.89
print("ok  amounts travel as JSON numbers")

for (status_code, err), (want_status, want_code, feed_code) in {
        (401, "EXPIRED_SESSION"): (409, "bank_feed_consent_expired", "consent_expired"),
        (401, "REVOKED_SESSION"): (409, "bank_feed_consent_expired", "consent_revoked"),
        (429, "ASPSP_RATE_LIMIT_EXCEEDED"): (503, "bank_feed_unavailable", "provider_unavailable"),
        (401, "UNAUTHORIZED_ACCESS"): (502, "bank_feed_provider_refused", "provider_refused"),
        (500, None): (502, "bank_feed_provider_error", "provider_error")}.items():
    eb = Provider({("GET", "/accounts/u-1/transactions"): (status_code, {"message": "nope", "code": status_code, "error": err})})
    cur = Cursor({"bank_feed_sync_request": TARGET, "bank_feed_record_error": lambda p: {"feed_id": 7, "state": "error", "last_error": p[1]}})
    status, out = bank_feeds.handle(cur, "7", "sync", {}, env=ENV, opener=eb, signer=fake_signer)
    assert (status, out["code"]) == (want_status, want_code), (status, out)
    assert called(cur, "bank_feed_record_error")[0][1][:2] == (7, feed_code) and out["feed"]["state"] == "error"
    assert not called(cur, "bank_feed_record_sync")
    print(f"ok  provider {err or status_code}: {want_status} {want_code}, recorded on the feed as {feed_code}")
cur = Cursor({"bank_feed_sync_request": TARGET, "bank_feed_record_error": lambda p: {"feed_id": 7, "state": "error"}})
status, out = bank_feeds.handle(cur, "7", "sync", {}, env=ENV, opener=down, signer=fake_signer)
assert (status, out["code"]) == (502, "bank_feed_unreachable") and called(cur, "bank_feed_record_error")[0][1][1] == "provider_unreachable"
print("ok  provider unreachable: 502, recorded on the feed")
eb = Provider({("GET", "/accounts/u-1/transactions"): {"transactions": [T1]}})
cur = Cursor({"bank_feed_sync_request": TARGET,
              "bank_feed_record_sync": {"feed_id": 7, "state": "error", "imported": 0,
                                        "error": {"code": "statement_account_mismatch", "detail": "the file is for another account", "hint": "Check the journal."}}})
status, out = bank_feeds.handle(cur, "7", "sync", {}, env=ENV, opener=eb, signer=fake_signer)
assert status == 422 and out["code"] == "statement_account_mismatch" and out["feed"]["state"] == "error" and "error" not in out["feed"], out
print("ok  data refused by the import: 422 with the import's code, the feed's error state returned")
expect_problem(lambda: bank_feeds.handle(Cursor({}), "7", "sync", {"date_from": "2026-01-01"}, env=ENV, signer=fake_signer), 400, "bad_request",
               "the sync body is empty: SQL decides the window")


class SqlRefusal(Exception):
    pass


eb = Provider({})
try:
    bank_feeds.handle(Cursor({"bank_feed_sync_request": SqlRefusal("bank_feed_not_active")}), "7", "sync", {}, env=ENV, opener=eb, signer=fake_signer)
    raise AssertionError("expected the SQL refusal")
except SqlRefusal:
    pass
assert eb.seen == []
print("ok  nothing is fetched when SQL refuses the sync (rights, state, consent)")

# ---------------------------------------------------------------- balances
def sync_with(balances):
    eb = Provider({("GET", "/accounts/u-1/transactions"): {"transactions": [T1, T2, T3, T4]},
                   ("GET", "/accounts/u-1/balances"): {"balances": balances}})
    cur = Cursor({"bank_feed_sync_request": TARGET, "bank_feed_record_sync": {"imported": 1, "feed_id": 7, "state": "active"}})
    bank_feeds.handle(cur, "7", "sync", {}, env=ENV, opener=eb, signer=fake_signer)
    return json.loads(called(cur, "bank_feed_record_sync")[0][1][1])


bal = lambda kind, amt, on=None, ccy="EUR": {"name": kind, "balance_amount": {"currency": ccy, "amount": amt}, "balance_type": kind, "reference_date": on}
pl = sync_with([bal("CLAV", "9999.00"), bal("ITBD", "5100.00", "2026-12-16"), bal("CLBD", "5000.00", "2026-12-01")])
assert pl["statement"] == {"reference": "FEED 7 2026-09-17..2026-12-01", "date": "2026-12-01", "opening_balance": 3790.0, "closing_balance": 5000.0,
                           "balance_type": "CLBD"}, pl["statement"]
assert [t["external_id"] for t in pl["transactions"]] == ["5561990681"]
print("ok  closing booked balance preferred; lines bounded to its date; opening = closing - lines")
pl = sync_with([bal("ITBD", "5100.00", "2026-12-16"), bal("XPCD", "1.00")])
assert pl["statement"]["date"] == "2026-12-16" and pl["statement"]["balance_type"] == "ITBD" and len(pl["transactions"]) == 3
assert abs(pl["statement"]["opening_balance"] - (5100.0 - 1210.0 + 12.3 - 0.10)) < 1e-9 and pl["statement"]["closing_balance"] == 5100.0, pl["statement"]
print("ok  interim booked balance when there is no closing booked one; the statement runs to today")
pl = sync_with([bal("CLAV", "9999.00"), bal("XPCD", "1.00"), bal("CLBD", "5000.00", "2026-12-01", ccy="USD")])
assert "statement" not in pl and len(pl["transactions"]) == 3
print("ok  available, expected and other-currency balances are not used")

# ---------------------------------------------------------------- revoke
REVOKED = {"feed_id": 7, "state": "revoked", "consent_reference": "sess-42"}
eb = Provider({("DELETE", "/sessions/sess-42"): {"message": "ok"}})
cur = Cursor({"bank_feed_revoke": REVOKED})
status, out = bank_feeds.handle(cur, "7", "revoke", {}, env=ENV, opener=eb, signer=fake_signer)
assert status == 200 and out["state"] == "revoked" and out["provider_session_closed"] is True and [s[:2] for s in eb.seen] == [("DELETE", "/sessions/sess-42")]
assert cur.calls[0][0].find("bank_feed_revoke") > 0
print("ok  revoke: SQL first, then the consent is closed at the provider")
cur = Cursor({"bank_feed_revoke": REVOKED, "bank_feed_record_error": lambda p: {**REVOKED, "last_error": p[1] + ": " + p[2]}})
status, out = bank_feeds.handle(cur, "7", "revoke", {}, env=ENV, signer=fake_signer,
                                opener=Provider({("DELETE", "/sessions/sess-42"): (500, {"message": "boom", "error": "ASPSP_ERROR"})}))
assert status == 200 and out["state"] == "revoked" and out["provider_session_closed"] is False and out["provider_error"]["code"] == "bank_feed_unavailable"
assert called(cur, "bank_feed_record_error")[0][1][:2] == (7, "provider_unavailable") and out["last_error"].startswith("provider_unavailable: revoke:")
print("ok  a provider failure on revoke is recorded on the feed and does not block it")
cur = Cursor({"bank_feed_revoke": REVOKED})
status, out = bank_feeds.handle(cur, "7", "revoke", {}, env=ENV, signer=fake_signer,
                                opener=Provider({("DELETE", "/sessions/sess-42"): (404, {"message": "No session", "error": "SESSION_DOES_NOT_EXIST"})}))
assert out["provider_session_closed"] is True and not called(cur, "bank_feed_record_error")
print("ok  a session already gone at the provider counts as closed")
eb = Provider({})
status, out = bank_feeds.handle(Cursor({"bank_feed_revoke": {"feed_id": 7, "state": "revoked", "consent_reference": None}}), "7", "revoke", {},
                                env=ENV, opener=eb, signer=fake_signer)
assert out["provider_session_closed"] is None and eb.seen == []
print("ok  a feed never connected is revoked without calling the provider")
eb = Provider({})
try:
    bank_feeds.handle(Cursor({"bank_feed_revoke": SqlRefusal("bank_feed_revoked")}), "7", "revoke", {}, env=ENV, opener=eb, signer=fake_signer)
    raise AssertionError("expected the SQL refusal")
except SqlRefusal:
    pass
assert eb.seen == []
print("ok  nothing is closed at the provider when SQL refuses the revoke")
expect_problem(lambda: bank_feeds.handle(Cursor({}), "7", "revoke", {"x": 1}, env=ENV, signer=fake_signer), 400, "bad_request", "the revoke body is empty")

# ---------------------------------------------------------------- bank list
ASPSPS = {"aspsps": [{"name": "KBC", "country": "BE", "logo": "https://enablebanking.com/brands/BE/KBC/", "psu_types": ["personal", "business"],
                      "maximum_consent_validity": 15552000, "beta": False, "bic": "KREDBEBB", "auth_methods": []},
                     {"name": "Belfius", "country": "BE", "logo": "https://enablebanking.com/brands/BE/Belfius/", "psu_types": ["business"],
                      "maximum_consent_validity": 7776000, "beta": True}]}
bank_feeds._cache.clear()
t = [1000.0]
eb = Provider({("GET", "/aspsps"): ASPSPS})
cur = Cursor({})
status, banks = bank_feeds.institutions(cur, [("country", "be")], env=ENV, opener=eb, signer=fake_signer, clock=lambda: t[0])
assert status == 200 and [b["id"] for b in banks] == ["BE:Belfius", "BE:KBC"], banks
assert banks[1] == {"id": "BE:KBC", "name": "KBC", "country": "BE", "logo": "https://enablebanking.com/brands/BE/KBC/", "psu_types": ["personal", "business"],
                    "bic": "KREDBEBB", "beta": False, "maximum_consent_days": 180}, banks[1]
assert eb.seen[0][2] == {"country": "BE", "service": "AIS"} and "core.require('accounting', 'read')" in cur.calls[0][0]
print("ok  bank list: ids <country>:<name>, sorted, AIS banks of the country, accounting read checked")
t[0] += 3599
bank_feeds.institutions(Cursor({}), [("country", "BE")], env=ENV, opener=eb, signer=fake_signer, clock=lambda: t[0])
assert len(eb.seen) == 1
t[0] += 2
bank_feeds.institutions(Cursor({}), [("country", "BE")], env=ENV, opener=eb, signer=fake_signer, clock=lambda: t[0])
assert len(eb.seen) == 2
print("ok  bank list cached for an hour per country")
expect_problem(lambda: bank_feeds.institutions(Cursor({}), [("country", "BE")], env={}), 503, "bank_feed_not_configured", "bank list: 503 without credentials")
expect_problem(lambda: bank_feeds.institutions(Cursor({}), [], env=ENV, signer=fake_signer), 400, "missing_argument", "bank list: country required")
expect_problem(lambda: bank_feeds.institutions(Cursor({}), [("country", "Belgium")], env=ENV, signer=fake_signer), 400, "missing_argument",
               "bank list: country is a two-letter code")
print("all bank feed checks passed")
