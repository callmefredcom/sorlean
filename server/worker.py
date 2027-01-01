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
that resolve to any address not on the public internet (private, loopback, link-local, shared 100.64.0.0/10, unique local
IPv6...) are refused unless SORLEAN_WEBHOOK_ALLOW_PRIVATE=1. The host name is resolved once per delivery and the request
goes to the address that was checked, with the Host header and the TLS certificate check still on the name.

E-mail (comms.delivery, channel email): through server/mailer.py (SORLEAN_EMAIL_PROVIDER), or through the delivery's own
mail server when comms.mail_claim names one (its password in SORLEAN_SMTP_PASSWORD_<NAME>). Not retried automatically.

Insights (core.insight_subscription, core.insight_alert): digests and alert checks, each run as its recipient
(server/insights.py deliver), sent by e-mail, to a Slack incoming webhook through deliver() below, or filed as a to-do.
"""
import hashlib, hmac, html, http.client, ipaddress, json, os, socket, ssl, sys, threading, time, urllib.parse

try:
    from . import mailer as mailer_mod
    from . import insights as insights_mod
except ImportError:
    import mailer as mailer_mod
    import insights as insights_mod

TIMEOUT = 10
RESERVED = {"content-type", "user-agent", "x-sorlean-event", "x-sorlean-event-id", "x-sorlean-delivery", "x-sorlean-timestamp", "x-sorlean-signature"}


def log(msg):
    print(f"[worker] {msg}", file=sys.stderr, flush=True)


def resolve_endpoint(url, env=os.environ):
    """(addresses, None) when the URL may be called, else (None, why): http(s) only, and every address the name
    resolves to is on the public internet (not private, loopback, link-local, shared 100.64.0.0/10, unique local
    fc00::/7, reserved...: the cloud metadata service, the database, a private service on the same network) unless
    SORLEAN_WEBHOOK_ALLOW_PRIVATE=1. The name is resolved once: deliver() connects to these very addresses."""
    u = urllib.parse.urlsplit(url)
    if u.scheme not in ("http", "https") or not u.hostname:
        return None, "only http and https endpoints are called"
    try:
        port = u.port or (443 if u.scheme == "https" else 80)
        infos = socket.getaddrinfo(u.hostname, port, proto=socket.IPPROTO_TCP)
    except (OSError, ValueError):
        return None, f"{u.hostname} does not resolve"
    addrs = list(dict.fromkeys(a[4][0].split("%")[0] for a in infos))
    if not addrs:
        return None, f"{u.hostname} does not resolve"
    if env.get("SORLEAN_WEBHOOK_ALLOW_PRIVATE") != "1":
        for a in addrs:
            ip = ipaddress.ip_address(a)
            ip = getattr(ip, "ipv4_mapped", None) or ip
            if not ip.is_global or ip.is_multicast:
                return None, f"{u.hostname} resolves to a non-public address"
    return addrs, None


def public_endpoint(url, env=os.environ):
    """None when the URL may be called, else why not (resolve_endpoint)."""
    return resolve_endpoint(url, env)[1]


class Pinned:
    """An http.client connection to addresses already checked: the Host header, TLS SNI and certificate check still
    use the URL's host name, but the socket goes to one of these addresses and the name is never resolved again."""
    def __init__(self, host, port=None, addresses=(), **kw):
        super().__init__(host, port, **kw)
        self.addresses = addresses
        self._create_connection = self.pinned_connection

    def pinned_connection(self, address, timeout=None, source_address=None):
        error = None
        for a in self.addresses:
            try:
                return socket.create_connection((a, address[1]), timeout, source_address)
            except OSError as e:
                error = e
        raise error or OSError(f"no address for {address[0]}")


class PinnedHTTP(Pinned, http.client.HTTPConnection):
    pass


class PinnedHTTPS(Pinned, http.client.HTTPSConnection):
    pass


def deliver(url, body, headers, env=os.environ, context=None):
    """POST body to url, connecting only to the addresses resolve_endpoint checked. Returns (status, error): any
    answer that is not 2xx (a redirect is an answer, not a delivery: it is never followed) carries its body or reason
    as the error; no answer at all has no status."""
    addrs, error = resolve_endpoint(url, env)
    if error:
        return None, error
    u = urllib.parse.urlsplit(url)
    path = (u.path or "/") + (f"?{u.query}" if u.query else "")
    if u.scheme == "https":
        conn = PinnedHTTPS(u.hostname, u.port, addresses=addrs, timeout=TIMEOUT, context=context or ssl.create_default_context())
    else:
        conn = PinnedHTTP(u.hostname, u.port, addresses=addrs, timeout=TIMEOUT)
    try:
        conn.request("POST", path, body=body, headers=headers)
        r = conn.getresponse()
        if 200 <= r.status < 300:
            return r.status, None
        return r.status, (r.read(300) or b"").decode("utf-8", "replace") or r.reason
    except Exception as e:   # unreachable, refused, timed out, a certificate that does not match: no status
        return None, f"{type(e).__name__}: {str(e)[:200]}"
    finally:
        conn.close()


def sign(secret, timestamp, body):
    return "sha256=" + hmac.new((secret or "").encode(), f"{timestamp}.".encode() + body, hashlib.sha256).hexdigest()


def deliver_webhooks(conn, limit=20, env=os.environ, post=deliver):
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
        t0 = time.monotonic()
        code, error = post(url, body, hdrs, env)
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


def send_mail(conn, limit=20, env=os.environ, opener=None, connect=None):
    """One round of e-mail. Returns (sent, failed). A message is marked sending before it goes to the provider, so a
    crash in between leaves it visible as an unknown outcome (core.ops_status), never silently sent twice."""
    rows = conn.execute("select delivery_id, address, subject, body, body_format, mail_from, smtp_host, smtp_port, smtp_user,"
                        " smtp_security, smtp_variable from comms.mail_claim(%s)", (limit,)).fetchall()
    sent = failed = 0
    for delivery_id, address, subject, body, fmt, sender, host, port, user, security, variable in rows:
        if not address:
            conn.execute("select comms.mail_result(%s, null, %s)", (delivery_id, "no e-mail address for this recipient"))
            failed += 1
            continue
        try:
            if host:   # the delivery's own mail server (comms.mail_server); its password stays in the environment
                ref = mailer_mod.send_through({"host": host, "port": port, "user": user, "security": security, "variable": variable,
                                               "sender": sender}, address, subject or "", as_html(body, fmt), env=env, connect=connect)
            else:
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
    i = insights_mod.deliver(conn, env=env, post=deliver, send_mail=mailer_mod.send)
    if any(w) or any(m) or any(i):
        log(f"webhooks {w[0]} delivered, {w[1]} failed; e-mail {m[0]} sent, {m[1]} failed; insights {i[0]} sent, {i[1]} quiet, {i[2]} failed")
    return {"webhooks": w, "mail": m, "insights": i}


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
