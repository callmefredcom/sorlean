"""Bank feeds: POST /accounting/bank_feeds/{id}/connect and POST /accounting/bank_feeds/{id}/sync.

Transport only. Every rule (who may connect a feed, which account it fetches, from which date, what happens to
the transactions, the feed's state) lives in SQL, sql/27_bank_feeds.sql; this module signs the provider's requests,
moves data between the provider and those actions, and turns the provider's transactions into the neutral json
statement format of accounting.bank_statement_import.

Provider: Enable Banking, a PSD2 account information aggregator with self-service sign-up (sandbox, and restricted
production access for your own accounts) and a public REST API. Sources used:
    API reference  https://enablebanking.com/docs/api/reference/
                   (JWT format and signature; POST /auth; POST /sessions; GET /accounts/{id}/transactions;
                    DELETE /sessions/{id}; ErrorResponse and ErrorCode; Transaction schema)
    Quick start    https://enablebanking.com/docs/api/quick-start/

Flow
    connect, body {} or {"valid_days": 90}:
        accounting.bank_feed_consent_request -> POST /auth -> {"consent_url": ...}; send the person there.
        The bank sends them back to ENABLEBANKING_REDIRECT_URL with ?code=...&state=...
    connect, body {"code": ..., "state": ...[, "account_external_id": ...]}:
        POST /sessions (the consent and the accounts it covers) -> accounting.bank_feed_activate.
    sync, body {}:
        accounting.bank_feed_sync_request -> GET /accounts/{uid}/transactions (all pages)
        -> neutral json -> accounting.bank_feed_record_sync. A provider failure is recorded on the feed with
        accounting.bank_feed_record_error and answered with an error status; the record is kept (the gateway commits
        whatever dispatch returns), so the feed shows why it stopped.

There is no SQL job for syncing (it needs HTTP): call the sync endpoint on demand or from an external scheduler.
Banks allow 4 fetches a day without the account holder present (PSD2 RTS, Delegated Regulation (EU) 2018/389, art. 36(5)).

Configuration (environment only; values are never logged or returned):
    ENABLEBANKING_APP_ID            application id from the Enable Banking control panel (the JWT "kid")
    ENABLEBANKING_PRIVATE_KEY       the application's private RSA key, PEM text (\\n escapes accepted), or
    ENABLEBANKING_PRIVATE_KEY_FILE  path of the .pem file the control panel downloaded
    ENABLEBANKING_REDIRECT_URL      where the bank sends the person back; must be whitelisted on the application
    ENABLEBANKING_API_URL           optional, default https://api.enablebanking.com
Without them every endpoint answers 503 bank_feed_not_configured. Signing needs the `cryptography` package.

Also:
    GET  /accounting/bank_feeds/institutions?country=BE   banks of a country (GET /aspsps), cached an hour per country
    POST /accounting/bank_feeds/{id}/revoke                accounting.bank_feed_revoke, then DELETE /sessions/{id} at the
                                                           provider (best effort: a failure is recorded on the feed)
Balances: a sync also reads GET /accounts/{uid}/balances and gives the statement a closing balance (see BOOKED_BALANCES)
so accounting.bank_statement_confirm can check the chain; without a booked balance the statement has none.
"""
import base64, hashlib, json, os, re, threading, time, urllib.error, urllib.parse, urllib.request
from decimal import Decimal, InvalidOperation

Problem = None   # injected by leanerp_api, like vies.Problem

API_URL = "https://api.enablebanking.com"
TIMEOUT = 30          # seconds; transaction fetches go through to the bank and can be slow
MAX_PAGES = 50        # continuation_key pages followed in one sync
CACHE_TTL = 3600      # seconds the bank list of a country is kept in memory
# Balance used as the statement's closing balance, in order of preference (BalanceStatus, ISO 20022 codes):
#   CLBD closing booked: the booked balance at the end of its reference_date, final. Only transactions booked up to that
#        date go on the statement, so the balance and the lines describe the same period exactly; later bookings come
#        with the next sync (its window overlaps the last one).
#   ITBD interim booked: booked balance during the day, used when the bank gives no closing booked balance; the statement
#        then runs to today.
# Available balances (CLAV, ITAV, FWAV), expected (XPCD) and information balances include pending items or credit lines
# and never match booked transactions, so they are not used. Without a booked balance the statement carries none.
BOOKED_BALANCES = ("CLBD", "ITBD")
JWT_TTL = 3600        # the API accepts at most 86400
ENV_APP_ID, ENV_KEY, ENV_KEY_FILE, ENV_REDIRECT, ENV_API_URL = (
    "ENABLEBANKING_APP_ID", "ENABLEBANKING_PRIVATE_KEY", "ENABLEBANKING_PRIVATE_KEY_FILE", "ENABLEBANKING_REDIRECT_URL", "ENABLEBANKING_API_URL")
# Enable Banking ErrorCode values meaning the consent is gone: the feed turns expired and must be connected again
CONSENT_GONE = {"EXPIRED_SESSION": "consent_expired", "CLOSED_SESSION": "consent_expired", "SESSION_DOES_NOT_EXIST": "consent_expired",
                "REVOKED_SESSION": "consent_revoked", "ASPSP_PSU_ACTION_REQUIRED": "consent_expired"}
RETRY_LATER = {"ASPSP_RATE_LIMIT_EXCEEDED", "ASPSP_TIMEOUT", "ASPSP_ERROR"}


class ProviderError(Exception):
    """A provider failure: the HTTP answer we give (status, code, detail, hint) and the code recorded on the feed."""
    def __init__(self, status, code, detail, hint=None, feed_code=None):
        super().__init__(detail)
        self.status, self.code, self.detail, self.hint, self.feed_code = status, code, detail, hint, feed_code or code

    def problem(self):
        return Problem(self.status, self.code, self.detail, self.hint)


# ------------------------------------------------------------------ configuration and signing
def config(env=None):
    """The provider settings from the environment, or 503 bank_feed_not_configured naming the missing variables."""
    env = os.environ if env is None else env
    key = env.get(ENV_KEY) or ""
    if not key and env.get(ENV_KEY_FILE):
        try:
            with open(env[ENV_KEY_FILE], "rb") as f:
                key = f.read().decode()
        except OSError:
            raise Problem(503, "bank_feed_not_configured", f"the private key file named by {ENV_KEY_FILE} cannot be read",
                          f"Check the path in {ENV_KEY_FILE} and that the server may read it.")
    missing = [n for n, v in ((ENV_APP_ID, env.get(ENV_APP_ID)), (f"{ENV_KEY} or {ENV_KEY_FILE}", key), (ENV_REDIRECT, env.get(ENV_REDIRECT))) if not v]
    if missing:
        raise Problem(503, "bank_feed_not_configured", "bank feeds are not configured on this server",
                      f"Register an application at https://enablebanking.com/cp/applications and set {', '.join(missing)} in the server's environment.")
    return {"app_id": env[ENV_APP_ID], "key": key.replace("\\n", "\n").encode(), "redirect_url": env[ENV_REDIRECT],
            "api_url": (env.get(ENV_API_URL) or API_URL).rstrip("/")}


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def rs256(pem, message):
    """RSASSA-PKCS1-v1_5 with SHA-256 (JWT alg RS256), the only algorithm the API accepts."""
    try:
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import padding
    except ImportError:
        raise Problem(503, "bank_feed_not_configured", "the server cannot sign provider requests",
                      "Install the Python package cryptography on the server (pip install cryptography).")
    try:
        key = serialization.load_pem_private_key(pem, password=None)
    except (ValueError, TypeError):
        raise Problem(503, "bank_feed_not_configured", "the bank feed private key is not a readable PEM RSA key",
                      f"Set {ENV_KEY} or {ENV_KEY_FILE} to the .pem file the Enable Banking control panel downloaded.")
    return key.sign(message, padding.PKCS1v15(), hashes.SHA256())


def jwt(cfg, now=None, signer=rs256):
    """Bearer token: header {typ, alg RS256, kid = application id}, body {iss, aud, iat, exp} (API reference, JWT format)."""
    iat = int(now if now is not None else time.time())
    head = b64url(json.dumps({"typ": "JWT", "alg": "RS256", "kid": cfg["app_id"]}, separators=(",", ":")).encode())
    body = b64url(json.dumps({"iss": "enablebanking.com", "aud": "api.enablebanking.com", "iat": iat, "exp": iat + JWT_TTL},
                             separators=(",", ":")).encode())
    return f"{head}.{body}." + b64url(signer(cfg["key"], f"{head}.{body}".encode()))


# ------------------------------------------------------------------ HTTP
class Client:
    def __init__(self, cfg, opener=None, signer=rs256, now=None):
        self.cfg, self.opener, self.signer, self.now = cfg, opener or urllib.request.urlopen, signer, now
        self._token = None

    def call(self, method, path, body=None, query=None):
        if self._token is None:
            self._token = jwt(self.cfg, self.now, self.signer)
        url = self.cfg["api_url"] + path + ("?" + urllib.parse.urlencode(query) if query else "")
        req = urllib.request.Request(url, data=None if body is None else json.dumps(body).encode(), method=method,
                                     headers={"Authorization": "Bearer " + self._token, "Accept": "application/json",
                                              **({"Content-Type": "application/json"} if body is not None else {})})
        try:
            with self.opener(req, timeout=TIMEOUT) as resp:
                raw = resp.read()
        except urllib.error.HTTPError as e:
            raise refusal(e.code, e.read() or b"")
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            raise ProviderError(502, "bank_feed_unreachable", f"Enable Banking could not be reached ({getattr(e, 'reason', e)})",
                                "Try again in a few minutes.", "provider_unreachable")
        if not raw:
            return {}
        try:
            data = json.loads(raw)
        except (ValueError, UnicodeDecodeError):
            raise ProviderError(502, "bank_feed_provider_error", "Enable Banking returned an answer that is not JSON",
                                "Try again in a few minutes.", "provider_error")
        if not isinstance(data, dict):
            raise ProviderError(502, "bank_feed_provider_error", "Enable Banking returned an unexpected answer", None, "provider_error")
        return data


def refusal(status, raw):
    """An HTTP error of the provider (ErrorResponse {message, code, error, detail}) as a ProviderError."""
    try:
        err = json.loads(raw) if raw else {}
    except (ValueError, UnicodeDecodeError):
        err = {}
    err = err if isinstance(err, dict) else {}
    code = str(err.get("error") or "")
    message = str(err.get("message") or f"HTTP {status}")[:300]
    if code in CONSENT_GONE:
        return ProviderError(409, "bank_feed_consent_expired", f"the bank's consent is no longer valid ({code}: {message})",
                             "Connect the feed again with POST /accounting/bank_feeds/{id}/connect.", CONSENT_GONE[code])
    if status == 429 or code in RETRY_LATER:
        return ProviderError(503, "bank_feed_unavailable", f"the bank cannot answer now ({code or status}: {message})",
                             "Banks limit unattended fetches (4 a day under PSD2); try again later.", "provider_unavailable")
    if status == 401 or code in ("UNAUTHORIZED_ACCESS", "AUTHORIZATION_NOT_PROVIDED", "UNAUTHORIZED_IP"):
        return ProviderError(502, "bank_feed_provider_refused", f"Enable Banking refused the server's credentials ({code or status})",
                             f"Check {ENV_APP_ID} and the private key, and that the application is active.", "provider_refused")
    if code in ("WRONG_ASPSP_PROVIDED",):
        return ProviderError(422, "institution_invalid", f"the provider does not know this bank ({message})",
                             "Revoke the feed and create one with the bank's exact name, as GET /aspsps lists it.", "institution_invalid")
    if code in ("WRONG_AUTHORIZATION_CODE", "EXPIRED_AUTHORIZATION_CODE", "ALREADY_AUTHORIZED"):
        return ProviderError(422, "consent_code_invalid", f"the code from the bank cannot be used ({code})",
                             "Start again with POST /accounting/bank_feeds/{id}/connect and complete the consent once.", "consent_code_invalid")
    if code == "REDIRECT_URI_NOT_ALLOWED":
        return ProviderError(503, "bank_feed_not_configured", "the redirect URL is not whitelisted on the Enable Banking application",
                             f"Add the value of {ENV_REDIRECT} to the application's redirect URLs.", "provider_refused")
    return ProviderError(502, "bank_feed_provider_error", f"Enable Banking refused the request ({code or status}: {message})",
                         "Try again later; if it persists, check the feed's bank and consent.", "provider_error")


# ------------------------------------------------------------------ conversion to the neutral json statement
def amount(value):
    """A provider amount string as a JSON number with its exact decimals (Decimal -> float is exact to 15 digits)."""
    try:
        d = Decimal(str(value))
    except (InvalidOperation, ValueError):
        raise ProviderError(502, "bank_feed_provider_error", f"the bank sent an amount that is not a number ({value!r})", None, "provider_error")
    return float(d)


def account_number(acc):
    acc = acc or {}
    return acc.get("iban") or (acc.get("other") or {}).get("identification") or None


def transaction(t):
    """One Enable Banking Transaction as a transaction of the json statement format, or None when it is not booked."""
    if t.get("status") not in (None, "BOOK"):   # pending, scheduled, rejected ... are not on the statement yet
        return None
    booked = t.get("booking_date") or t.get("value_date") or t.get("transaction_date")
    money = t.get("transaction_amount") or {}
    if not booked or money.get("amount") is None:
        return None
    credit = t.get("credit_debit_indicator") != "DBIT"
    value = abs(amount(money["amount"]))
    party = (t.get("debtor") if credit else t.get("creditor")) or {}
    remittance = " ".join(s.strip() for s in t.get("remittance_information") or [] if isinstance(s, str) and s.strip())
    code = t.get("bank_transaction_code") or {}
    details = {k: v for k, v in {"provider": "enablebanking", "transaction_date": t.get("transaction_date"),
                                 "bank_transaction_code": code or None, "merchant_category_code": t.get("merchant_category_code"),
                                 "reference_number_schema": t.get("reference_number_schema"), "exchange_rate": t.get("exchange_rate"),
                                 "balance_after_transaction": t.get("balance_after_transaction"), "note": t.get("note")}.items() if v}
    return {"external_id": t.get("entry_reference") or None,   # stable across sessions; transaction_id is not
            "booking_date": booked, "value_date": t.get("value_date") or booked,
            "amount": value if credit else -value, "currency": money.get("currency"),
            "label": remittance or party.get("name") or code.get("description") or t.get("note") or "Bank transaction",
            "counterparty_name": party.get("name"),
            "counterparty_account": account_number(t.get("debtor_account") if credit else t.get("creditor_account")),
            "structured_reference": t.get("reference_number") or None,
            "details": details}


def booked_balance(balances, currency):
    """The balance the statement closes on: (type, amount, reference date or None), or None (see BOOKED_BALANCES)."""
    for kind in BOOKED_BALANCES:
        for b in balances or []:
            money = (b or {}).get("balance_amount") or {}
            if b.get("balance_type") == kind and money.get("amount") is not None and (not currency or money.get("currency") in (None, currency)):
                return kind, amount(money["amount"]), b.get("reference_date") or None
    return None


def statement(target, transactions, balances=None):
    """The json statement accounting.bank_statement_import reads: {account: {iban, currency}, statement?, transactions: [...]}.
    With a booked balance: statement {reference, date, opening_balance, closing_balance}; a closing booked balance of an
    earlier day also bounds the lines to that day. The opening balance is the closing balance less the lines; SQL
    (accounting.bank_feed_record_sync) corrects it when some lines were imported before."""
    lines = [x for x in (transaction(t) for t in transactions if isinstance(t, dict)) if x]
    out = {"account": {"iban": target.get("iban"), "currency": target.get("currency")}}
    bal = booked_balance(balances, target.get("currency"))
    if bal:
        kind, close, on = bal
        on = on if kind == "CLBD" and on else target["date_to"]
        lines = [x for x in lines if x["booking_date"] <= on]
        total = sum(Decimal(str(x["amount"])) for x in lines)
        out["statement"] = {"reference": f"FEED {target['feed_id']} {target['date_from']}..{on}", "date": on,
                            "opening_balance": float(Decimal(str(close)) - total), "closing_balance": close, "balance_type": kind}
    out["transactions"] = lines
    return out


# ------------------------------------------------------------------ endpoints
def action(cur, sql, params):
    """Run one SQL action on the request's cursor (as the caller) and decode its jsonb result."""
    return json.loads(cur.execute(sql, params).fetchone()[0])


def connect(cur, feed_id, body, client):
    if set(body) - {"valid_days", "code", "state", "account_external_id"}:
        raise Problem(400, "bad_request", "the body is {} or {\"valid_days\": n} to start, {\"code\", \"state\"} when the bank sends the person back",
                      field=sorted(set(body) - {"valid_days", "code", "state", "account_external_id"})[0])
    if "code" not in body:
        days = body.get("valid_days", 90)
        if isinstance(days, bool) or not isinstance(days, int):
            raise Problem(400, "bad_request", "valid_days must be an integer", field="valid_days")
        req = action(cur, "select accounting.bank_feed_consent_request(%s, %s)::text", (feed_id, days))
        try:
            auth = client.call("POST", "/auth", {"access": {"valid_until": req["valid_until"]}, "aspsp": req["aspsp"],
                                                 "state": req["authorization_state"], "redirect_url": client.cfg["redirect_url"],
                                                 "psu_type": req["psu_type"]})
        except ProviderError as e:
            raise e.problem()
        if not auth.get("url"):
            raise Problem(502, "bank_feed_provider_error", "Enable Banking returned no consent link", "Try again in a few minutes.")
        return 200, {"feed_id": feed_id, "consent_url": auth["url"], "authorization_id": auth.get("authorization_id"),
                     "valid_until": req["valid_until"], "redirect_url": client.cfg["redirect_url"]}
    code, state = body.get("code"), body.get("state")
    if not isinstance(code, str) or not code or not isinstance(state, str) or not state:
        raise Problem(400, "missing_argument", "code and state (the query parameters the bank sent back) are required", field="state" if code else "code")
    try:
        session = client.call("POST", "/sessions", {"code": code})
    except ProviderError as e:
        raise e.problem()
    accounts = [{"uid": a.get("uid"), "iban": account_number(a.get("account_id")), "currency": a.get("currency"),
                 "name": a.get("name") or a.get("product")} for a in session.get("accounts") or [] if isinstance(a, dict)]
    try:
        result = action(cur, "select accounting.bank_feed_activate(%s, %s, %s, %s, %s::jsonb, %s)::text",
                        (feed_id, state, session.get("session_id"), (session.get("access") or {}).get("valid_until"),
                         json.dumps(accounts), body.get("account_external_id")))
    except Exception:
        # refused in SQL (wrong state, revoked feed ...): close the session we just opened, then report the refusal
        if session.get("session_id"):
            try:
                client.call("DELETE", "/sessions/" + urllib.parse.quote(str(session["session_id"]), safe=""))
            except ProviderError:
                pass
        raise
    return 200, result


def sync(cur, feed_id, body, client):
    if body:
        raise Problem(400, "bad_request", "the sync body is empty: the feed decides what to fetch", field=sorted(body)[0])
    target = action(cur, "select accounting.bank_feed_sync_request(%s)::text", (feed_id,))
    path = "/accounts/" + urllib.parse.quote(str(target["account_external_id"]), safe="") + "/transactions"
    query, transactions, balances = {"date_from": target["date_from"], "date_to": target["date_to"]}, [], None
    try:   # balances first, best effort: a bank that gives none still syncs (a lapsed consent fails on the transactions below)
        balances = client.call("GET", path.rsplit("/", 1)[0] + "/balances").get("balances")
    except ProviderError:
        pass
    try:
        for _ in range(MAX_PAGES):
            page = client.call("GET", path, query=query)
            transactions += page.get("transactions") or []
            if not page.get("continuation_key"):
                break
            query = {**query, "continuation_key": page["continuation_key"]}
    except ProviderError as e:
        feed = action(cur, "select accounting.bank_feed_record_error(%s, %s, %s)::text", (feed_id, e.feed_code, e.detail))
        return e.status, {**e.problem().body(), "feed": feed}   # returned, not raised: the error stays recorded on the feed
    result = action(cur, "select accounting.bank_feed_record_sync(%s, %s::jsonb)::text", (feed_id, json.dumps(statement(target, transactions, balances))))
    if result.get("error"):   # the bank's data was refused by the import; the feed records why
        err = result["error"]
        return 422, {**Problem(422, err.get("code") or "import_failed", err.get("detail") or "the import refused the bank's data", err.get("hint")).body(),
                     "feed": {k: v for k, v in result.items() if k != "error"}}
    return 200, {**result, "fetched": len(transactions)}


def revoke(cur, feed_id, body, client):
    """accounting.bank_feed_revoke first (rights, state), then close the consent at the provider, best effort."""
    if body:
        raise Problem(400, "bad_request", "the revoke body is empty", field=sorted(body)[0])
    result = action(cur, "select accounting.bank_feed_revoke(%s)::text", (feed_id,))
    closed, error = None, None
    if result.get("consent_reference"):
        try:
            client.call("DELETE", "/sessions/" + urllib.parse.quote(str(result["consent_reference"]), safe=""))
            closed = True
        except ProviderError as e:
            if e.feed_code in ("consent_expired", "consent_revoked"):   # already closed, expired or withdrawn at the bank
                closed = True
            else:
                closed, error = False, {"code": e.code, "detail": e.detail}
                result = action(cur, "select accounting.bank_feed_record_error(%s, %s, %s)::text", (feed_id, e.feed_code, "revoke: " + e.detail))
    return 200, {**result, "provider_session_closed": closed, **({"provider_error": error} if error else {})}


_cache, _cache_lock = {}, threading.Lock()


def institutions(cur, query, env=None, opener=None, signer=rs256, now=None, clock=time.monotonic, kv=None):
    """GET /accounting/bank_feeds/institutions?country=BE: the banks Enable Banking connects in a country.
    `kv` (server/kv.py) shares the list between workers through Redis; without it the list is kept in this process."""
    cfg = config(env)
    cur.execute("select core.require('accounting', 'read')", ())   # raises 403 for callers without accounting access
    params = dict(query)
    if set(params) - {"country"}:
        raise Problem(400, "bad_request", "the only parameter is country", field=sorted(set(params) - {"country"})[0])
    country = (params.get("country") or "").strip().upper()
    if not re.fullmatch(r"[A-Z]{2}", country):
        raise Problem(400, "missing_argument", "country (an ISO 3166 two-letter code, e.g. BE) is required", field="country")
    if kv is not None:
        ck = "bank_institutions:" + hashlib.sha256(f"{cfg['api_url']}|{cfg['app_id']}|{country}".encode()).hexdigest()[:24]
        return 200, kv.cached(ck, CACHE_TTL, lambda: fetch_institutions(cfg, country, opener, signer, now))
    key = (cfg["api_url"], cfg["app_id"], country)
    with _cache_lock:
        hit = _cache.get(key)
    if hit and clock() - hit[0] < CACHE_TTL:
        return 200, hit[1]
    banks = fetch_institutions(cfg, country, opener, signer, now)
    with _cache_lock:
        _cache[key] = (clock(), banks)
    return 200, banks


def fetch_institutions(cfg, country, opener, signer, now):
    try:
        data = Client(cfg, opener=opener, signer=signer, now=now).call("GET", "/aspsps", query={"country": country, "service": "AIS"})
    except ProviderError as e:
        raise e.problem()
    banks = sorted(({"id": f"{a['country']}:{a['name']}", "name": a["name"], "country": a["country"], "logo": a.get("logo"),
                     "psu_types": a.get("psu_types") or [], "bic": a.get("bic"), "beta": bool(a.get("beta")),
                     "maximum_consent_days": (a["maximum_consent_validity"] // 86400) if isinstance(a.get("maximum_consent_validity"), int) else None}
                    for a in data.get("aspsps") or [] if isinstance(a, dict) and a.get("name") and a.get("country")),
                   key=lambda b: b["name"].lower())
    return banks


def handle(cur, feed_id, verb, body, env=None, opener=None, signer=rs256, now=None):
    """POST /accounting/bank_feeds/{id}/connect | sync | revoke. Returns (status, body)."""
    if not feed_id.isdigit():
        raise Problem(400, "bad_request", "the feed id must be an integer")
    if not isinstance(body, dict):
        raise Problem(400, "bad_request", "the request body must be a JSON object")
    client = Client(config(env), opener=opener, signer=signer, now=now)
    return {"connect": connect, "sync": sync, "revoke": revoke}[verb](cur, int(feed_id), body, client)
