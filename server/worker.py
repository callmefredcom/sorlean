"""Background worker: sends what the database has queued. Transport only: what to send, to whom, when to retry and when to
give up are decided in SQL (sql/33_operations.sql).

    python server/worker.py           run forever (every SORLEAN_WORKER_EVERY seconds, default 5)
    python server/worker.py once      one round, then exit (cron, tests)
    python server/worker.py status    print core.ops_status(true): queues, failures, and whether retrying is safe

It connects as the database owner (DATABASE_URL or SORLEAN_JOBS_DSN), like the job ticker: the claim and result
functions are not callable by API callers. The gateway runs the same rounds in a thread when SORLEAN_JOBS_DSN is set
(server/bootstrap.py serve sets it), so a single-service deployment needs nothing else. Several workers may run at once:
each claims different rows.

Webhooks (core.webhook_delivery): POST the event as JSON with
    X-Sorlean-Event       the topic, e.g. sales.sales_order.confirmed
    X-Sorlean-Event-Id    the event id: deliveries are at least once, so receivers deduplicate on it
    X-Sorlean-Delivery    the delivery id (the same across retries)
    X-Sorlean-Timestamp   unix seconds
    X-Sorlean-Signature   sha256=<hex HMAC-SHA256 of "<timestamp>.<body>" with the webhook's secret>
Any 2xx is a success; anything else (redirects included) or no answer within 10 seconds is a failed attempt. Endpoints
on private, loopback or link-local addresses are refused unless SORLEAN_WEBHOOK_ALLOW_PRIVATE=1.

E-mail (comms.delivery, channel email): through server/mailer.py (SORLEAN_EMAIL_PROVIDER). Not retried automatically.
"""
import hashlib, hmac, html, ipaddress, json, os, socket, sys, threading, time, urllib.error, urllib.parse, urllib.request

try:
    from . import mailer as mailer_mod
except ImportError:
    import mailer as mailer_mod

TIMEOUT = 10
RESERVED = {"content-type", "user-agent", "x-sorlean-event", "x-sorlean-event-id", "x-sorlean-delivery", "x-sorlean-timestamp", "x-sorlean-signature"}


def log(msg):
    print(f"[worker] {msg}", file=sys.stderr, flush=True)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **kw):   # a redirect is an answer, not a delivery
        return None


def _opener():
    return urllib.request.build_opener(NoRedirect).open


def public_endpoint(url, env=os.environ):
    """None when the URL may be called, else why not: http(s) only, and no private, loopback or link-local address
    (the cloud metadata service, the database, an admin panel on the same network) unless explicitly allowed."""
    u = urllib.parse.urlsplit(url)
    if u.scheme not in ("http", "https") or not u.hostname:
        return "only http and https endpoints are called"
    if env.get("SORLEAN_WEBHOOK_ALLOW_PRIVATE") == "1":
        return None
    try:
        addrs = {a[4][0] for a in socket.getaddrinfo(u.hostname, u.port or (443 if u.scheme == "https" else 80), proto=socket.IPPROTO_TCP)}
    except OSError:
        return f"{u.hostname} does not resolve"
    for a in addrs:
        ip = ipaddress.ip_address(a.split("%")[0])
        if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved or ip.is_multicast or ip.is_unspecified:
            return f"{u.hostname} resolves to a non-public address"
    return None


def sign(secret, timestamp, body):
    return "sha256=" + hmac.new((secret or "").encode(), f"{timestamp}.".encode() + body, hashlib.sha256).hexdigest()


def deliver_webhooks(conn, limit=20, opener=None, env=os.environ):
    """One round of webhook deliveries. Returns (delivered, failed)."""
    rows = conn.execute("select delivery_id, url, secret, headers, attempt, body from core.webhook_claim(%s)", (limit,)).fetchall()
    done = failed = 0
    for delivery_id, url, secret, headers, attempt, event in rows:
        body = json.dumps(event, separators=(",", ":"), default=str).encode()
        ts = str(int(time.time()))
        hdrs = {k: str(v) for k, v in (headers or {}).items() if isinstance(k, str) and k.lower() not in RESERVED}
        hdrs.update({"Content-Type": "application/json", "User-Agent": "SORlean-Webhooks/1", "X-Sorlean-Event": event["topic"],
                     "X-Sorlean-Event-Id": str(event["id"]), "X-Sorlean-Delivery": str(delivery_id), "X-Sorlean-Timestamp": ts,
                     "X-Sorlean-Signature": sign(secret, ts, body)})
        code, error, t0 = None, public_endpoint(url, env), time.monotonic()
        if error is None:
            try:
                with (opener or _opener())(urllib.request.Request(url, data=body, method="POST", headers=hdrs), timeout=TIMEOUT) as r:
                    code = r.status
            except urllib.error.HTTPError as e:
                code, error = e.code, (e.read(300) or b"").decode("utf-8", "replace") or e.reason
            except Exception as e:   # unreachable, refused, timed out: no status
                error = f"{type(e).__name__}: {str(e)[:200]}"
        ms = int((time.monotonic() - t0) * 1000)
        status = conn.execute("select core.webhook_result(%s, %s, %s, %s)", (delivery_id, code, error, ms)).fetchone()[0]
        if status == "delivered":
            done += 1
        else:
            failed += 1
            if status == "dead":
                log(f"webhook delivery {delivery_id} is dead after {attempt} attempts (last: {code or error})")
    return done, failed


def as_html(body, fmt):
    return body if fmt == "html" else "<div style=\"white-space:pre-wrap\">" + html.escape(body or "") + "</div>"


def send_mail(conn, limit=20, env=os.environ, opener=None):
    """One round of e-mail. Returns (sent, failed). A message is marked sending before it goes to the provider, so a
    crash in between leaves it visible as an unknown outcome (core.ops_status), never silently sent twice."""
    rows = conn.execute("select delivery_id, address, subject, body, body_format from comms.mail_claim(%s)", (limit,)).fetchall()
    sent = failed = 0
    for delivery_id, address, subject, body, fmt in rows:
        if not address:
            conn.execute("select comms.mail_result(%s, null, %s)", (delivery_id, "no e-mail address for this recipient"))
            failed += 1
            continue
        try:
            ref = mailer_mod.send(address, subject or "", as_html(body, fmt), env=env, opener=opener)
            conn.execute("select comms.mail_result(%s, %s, null)", (delivery_id, ref))
            sent += 1
        except RuntimeError as e:   # the provider refused it or could not be reached: nothing was sent
            conn.execute("select comms.mail_result(%s, null, %s)", (delivery_id, str(e)))
            failed += 1
    return sent, failed


def run_once(conn, env=os.environ):
    """One round of every queue; each claim and each result is its own short transaction (autocommit)."""
    w = deliver_webhooks(conn, env=env)
    m = send_mail(conn, env=env)
    if any(w) or any(m):
        log(f"webhooks {w[0]} delivered, {w[1]} failed; e-mail {m[0]} sent, {m[1]} failed")
    return {"webhooks": w, "mail": m}


def start(dsn, every):
    """The gateway's background thread (create_app, when SORLEAN_JOBS_DSN is set)."""
    import psycopg

    def loop():
        while True:
            try:
                with psycopg.connect(dsn, autocommit=True, connect_timeout=10) as c:
                    while True:
                        run_once(c)
                        time.sleep(every)
            except Exception as e:   # the database restarted, a network blip: start over
                log(f"round failed: {type(e).__name__}: {str(e).splitlines()[0][:200] if str(e) else ''}")
                time.sleep(every)
    threading.Thread(target=loop, name="sorlean-worker", daemon=True).start()


def main():
    import psycopg
    dsn = os.environ.get("DATABASE_URL") or os.environ.get("SORLEAN_JOBS_DSN")
    if not dsn:
        sys.exit("set DATABASE_URL (the owner connection)")
    cmd = sys.argv[1] if len(sys.argv) > 1 else "loop"
    with psycopg.connect(dsn, autocommit=True) as c:
        if cmd == "status":
            c.execute("select set_config('app.user_id', '', false), set_config('app.company_ids', '', false)")   # maintenance: every company
            st = c.execute("select core.ops_status(true)").fetchone()[0]
            print(json.dumps(st, indent=2, default=str))
            sys.exit(0 if st["status"] == "ok" else 2 if st["status"] == "degraded" else 1)
        if cmd == "once":
            print(json.dumps(run_once(c)))
            return
    start(dsn, int(os.environ.get("SORLEAN_WORKER_EVERY", "5")))
    while True:
        time.sleep(3600)


if __name__ == "__main__":
    main()
