"""A SORlean API client that survives the real world: lost answers, rate limits, restarts and business refusals.
Standard library only; copy it into your integration and keep the rules it follows:

1. Every request that changes something carries an Idempotency-Key. When the answer is lost (timeout, reset,
   502/503/504), the very same request is sent again with the same key: the server replays the first answer instead of
   doing the work twice. A key is per user and kept two days.
2. Retry only what is safe to retry: reads, and writes with an Idempotency-Key. 429 waits Retry-After; 503 and other
   5xx back off exponentially; a connection that never got an answer counts like a 503.
3. Never retry a 4xx other than 429. 422 is a business rule saying no (its `code` is stable, its `hint` says what to
   do), 409 a conflict, 403 a permission, 404 something missing or not visible to you. Fix the cause, then call again.
4. A 500 carries a `reference` in its detail; the server log has the cause. With a key, retrying it is safe.

    from client import Sorlean, Problem
    api = Sorlean("https://erp.example.com/api/v1", "sor_...")
    order = api.post("/sales/sales_orders", {"party_id": 10})          # gets an Idempotency-Key of its own
    api.action("sales", "order_confirm", order_id=order["id"])
    for o in api.pages("/sales/sales_orders", state="confirmed"):     # every page, following the cursor
        ...
"""
import json, random, time, urllib.error, urllib.parse, urllib.request, uuid

RETRYABLE = {429, 500, 502, 503, 504}


class Problem(Exception):
    """An error answer (application/problem+json): status, code, detail, hint, field."""
    def __init__(self, status, body):
        body = body if isinstance(body, dict) else {}
        self.status, self.code = status, body.get("code") or f"http_{status}"
        self.detail, self.hint, self.field = body.get("detail"), body.get("hint"), body.get("field")
        super().__init__(f"{status} {self.code}: {self.detail}" + (f" (hint: {self.hint})" if self.hint else ""))


class Sorlean:
    def __init__(self, base, key, companies=None, retries=6, timeout=30, opener=None, sleep=time.sleep):
        self.base, self.key, self.companies = base.rstrip("/"), key, companies
        self.retries, self.timeout, self.sleep = retries, timeout, sleep
        self.open = opener or urllib.request.urlopen
        self.retried = 0   # how many times a request was sent again (for logs and tests)

    def request(self, method, path, body=None, query=None, idempotency_key=None):
        """One call, retried while it is safe. Writes get an Idempotency-Key unless one is given (pass the same key to
        retry a call across process restarts: store it with the job that makes the call)."""
        if method != "GET" and idempotency_key is None:
            idempotency_key = str(uuid.uuid4())
        url = self.base + path + ("?" + urllib.parse.urlencode(query, doseq=True) if query else "")
        headers = {"Authorization": f"Bearer {self.key}", "Accept": "application/json"}
        if body is not None:
            headers["Content-Type"] = "application/json"
        if idempotency_key:
            headers["Idempotency-Key"] = idempotency_key
        if self.companies:
            headers["X-Company-Ids"] = ",".join(map(str, self.companies))
        data = json.dumps(body).encode() if body is not None else None
        for attempt in range(self.retries + 1):
            wait = None
            try:
                with self.open(urllib.request.Request(url, data=data, method=method, headers=headers), timeout=self.timeout) as r:
                    raw = r.read()
                    return json.loads(raw) if raw else None
            except urllib.error.HTTPError as e:
                raw = e.read()
                try:
                    problem = Problem(e.code, json.loads(raw) if raw else {})
                except ValueError:
                    problem = Problem(e.code, {})
                if e.code not in RETRYABLE or attempt == self.retries:
                    raise problem from None
                if e.code == 429 or e.headers.get("Retry-After"):
                    wait = float(e.headers.get("Retry-After") or 1)
            except (urllib.error.URLError, TimeoutError, ConnectionError, OSError):
                # no answer: the server may or may not have done the work. Safe to send again only with a key.
                if attempt == self.retries or (method != "GET" and not idempotency_key):
                    raise
            self.retried += 1
            self.sleep(wait if wait is not None else min(30, 0.25 * 2 ** attempt) * random.uniform(0.5, 1.0))
        raise RuntimeError("unreachable")

    def get(self, path, **query):
        return self.request("GET", path, query=query or None)

    def post(self, path, body, idempotency_key=None):
        return self.request("POST", path, body, idempotency_key=idempotency_key)

    def patch(self, path, body, idempotency_key=None):
        return self.request("PATCH", path, body, idempotency_key=idempotency_key)

    def action(self, domain, name, idempotency_key=None, **args):
        """POST /{domain}/actions/{name}: the business operations (confirm, post, validate, pay ...)."""
        return (self.post(f"/{domain}/actions/{name}", args, idempotency_key) or {}).get("result")

    def pages(self, path, **query):
        """Every row of a list, page by page (keyset cursor: stable while rows are added)."""
        query = dict(query, limit=query.get("limit", 100))
        while True:
            page = self.get(path, **query)
            yield from page["data"]
            if not page.get("next_cursor"):
                return
            query["cursor"] = page["next_cursor"]

    def events_since(self, last_id, topic=None):
        """Catch up on events missed while a receiver was down (or instead of webhooks): every event after last_id."""
        flt = {"id": {"gt": last_id}}
        if topic:
            flt["topic"] = topic
        return self.pages("/core/events", filter=json.dumps(flt), order="id")
