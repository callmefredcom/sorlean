"""A webhook receiver for SORlean events. Standard library only; the rules it follows are the contract:

1. Verify the signature before anything else: X-Sorlean-Signature is sha256=HMAC-SHA256(secret, "<timestamp>.<body>"),
   X-Sorlean-Timestamp the unix time it was signed. Compare in constant time; refuse stale timestamps (replays by a
   third party). Answer 401 to a bad signature: SORlean counts it as a failed attempt and tries again later.
2. Deliveries are at least once: the same event can arrive twice (a lost answer, a replay). Deduplicate on
   X-Sorlean-Event-Id before acting, in the same transaction as the action if you can.
3. Answer 2xx fast (within 10 seconds) and do slow work afterwards. Anything else is a failed attempt: SORlean retries
   with backoff (1, 2, 4 ... minutes, ten attempts in about eight and a half hours), then marks the delivery dead.
4. Order is not guaranteed across retries: use the event id (increasing) or the record itself, not arrival order.
5. After an outage, ask for what you missed: core.webhook_replay (dead deliveries, or a range of event ids), or read
   GET /core/events after the last id you processed (client.Sorlean.events_since).

    python examples/integration/receiver.py 8099 <secret>     # prints each new event
"""
import hashlib, hmac, json, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TOLERANCE = 300   # seconds a signature stays valid


def verify(secret, timestamp, body, signature, now=None):
    if not timestamp or not signature or not timestamp.isdigit():
        return False
    if abs((now or time.time()) - int(timestamp)) > TOLERANCE:
        return False
    expected = "sha256=" + hmac.new(secret.encode(), f"{timestamp}.".encode() + body, hashlib.sha256).hexdigest()
    return hmac.compare_digest(expected, signature)


class Receiver:
    """Keeps what it received in memory (use a table with a unique event id in real life)."""
    def __init__(self, secret, handle=None):
        self.secret, self.handle = secret, handle or (lambda event: None)
        self.seen, self.events, self.duplicates, self.refused = set(), [], 0, 0
        self.fail_next = 0   # tests: answer 503 to the next n deliveries
        self.lock = threading.Lock()

    def receive(self, headers, body):
        """(status, text) for one delivery."""
        if not verify(self.secret, headers.get("X-Sorlean-Timestamp"), body, headers.get("X-Sorlean-Signature")):
            with self.lock:
                self.refused += 1
            return 401, "bad signature"
        with self.lock:
            if self.fail_next:
                self.fail_next -= 1
                return 503, "busy"
            event_id = int(headers.get("X-Sorlean-Event-Id"))
            if event_id in self.seen:
                self.duplicates += 1
                return 200, "duplicate"
            self.seen.add(event_id)
            event = json.loads(body)
            self.events.append(event)
        self.handle(event)
        return 200, "ok"

    def serve(self, port, host="127.0.0.1"):
        receiver = self

        class Handler(BaseHTTPRequestHandler):
            def do_POST(self):
                body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
                status, text = receiver.receive(self.headers, body)
                self.send_response(status)
                self.send_header("Content-Type", "text/plain")
                self.end_headers()
                self.wfile.write(text.encode())

            def log_message(self, *a):
                pass
        server = ThreadingHTTPServer((host, port), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        return server


if __name__ == "__main__":
    port, secret = int(sys.argv[1]), sys.argv[2]
    Receiver(secret, lambda e: print(f"{e['id']} {e['topic']} {e['entity']}:{e['entity_id']}", flush=True)).serve(port, "0.0.0.0")
    print(f"listening on :{port}", flush=True)
    threading.Event().wait()
