"""Shared, short-lived state for the gateway: rate limits, caches and browser sessions.

Business data never lives here — it stays in PostgreSQL. This module only holds what must be shared between the
gateway's worker processes and must expire by itself:

- rate-limit counters (fixed windows, INCR + EXPIRE);
- read-through caches for slow, public or per-user lookups (the provider's bank list, the demo users ...);
- browser sessions: an opaque token handed to the browser in exchange for an API key, so the key itself is not kept
  in the browser; sessions slide on use, expire, and can be listed and revoked.

Backend: Redis when REDIS_URL is set (shared by every worker and instance), otherwise an in-process store (fine for a
single process, e.g. the local demo). When Redis is unreachable the gateway keeps working: rate limits fail open and
caches miss, and the problem is logged once per minute.

Environment:
    REDIS_URL                  redis://[:password@]host:port[/db]  (Railway: the Redis service's REDIS_URL)
    SORLEAN_SECRET_KEY         encrypts the API key stored with each session (Fernet, key derived with SHA-256).
                               Without it a random key is drawn per process: sessions then end on restart and are not
                               shared between processes.
    SORLEAN_SESSION_IDLE       seconds of inactivity before a session ends (default 43200 = 12 h)
    SORLEAN_SESSION_MAX        absolute lifetime in seconds (default 604800 = 7 days)
    SORLEAN_RATE_<NAME>        "<count>/<seconds>" overrides a rate limit, e.g. SORLEAN_RATE_API=1200/60
"""
import base64, hashlib, json, os, secrets, sys, threading, time

try:
    import redis as redis_lib
except ImportError:   # redis-py is optional: the in-process store covers a single process
    redis_lib = None

# name -> (count, window seconds); the key is the principal (user, key or IP) the gateway passes in
DEFAULT_LIMITS = {
    "api": (600, 60),              # every authenticated request, per user
    "auth_fail": (20, 600),        # unknown keys / expired sessions, per client IP (brute force)
    "session_create": (10, 60),    # sign-ins, per client IP
    "signin": (20, 3600),          # magic-link requests, per client IP (SQL holds the durable caps)
    "assistant": (30, 60),         # LLM-backed endpoints, per user (cost)
    "assistant_answer": (30, 60),  # POST /assistant/answer, the summary of a question already counted above
    "demo": (60, 60),              # public demo endpoints, per client IP
    "alive": (240, 60),            # the living company's page and office (GET /demo/alive, polled), per client IP
    "alive_hand": (6, 3600),       # writable seats and webhook inspectors on the living company, per client IP
    "provision": (5, 3600),        # setup wizard provisioning, per client IP
    "media": (600, 60),            # public files (GET /media/{id}), per client IP
    "bank_feed": (30, 600),        # calls to the bank feed provider, per user
    "vies": (30, 600),             # VAT number checks against the EU's VIES service, per user
    "invite": (30, 3600),          # invitations sent, per administrator
    "contact": (5, 3600),          # the hub's contact form (POST /contact), per client IP (SQL caps per address)
    "insights_share": (120, 60),   # public snapshots and embedded boards (GET /s/{token}, /embed/{token}), per client IP
    "storefront": (300, 60),       # the storefront's in-process API calls, per shop visitor (3-4 per page view)
    "ai_daily": (1_000_000, 86400),  # AI requests for the whole server per day (assistant + wizard); public demos set a real ceiling
}


def limit_of(name):
    raw = os.environ.get(f"SORLEAN_RATE_{name.upper()}")
    if raw and "/" in raw:
        n, w = raw.split("/", 1)
        try:
            return max(1, int(n)), max(1, int(w))
        except ValueError:
            pass
    return DEFAULT_LIMITS[name]


class MemoryStore:
    """Process-local stand-in for Redis: values with expiry, counters, sets. Thread-safe."""
    kind = "memory"

    def __init__(self):
        self._d, self._exp, self._lock = {}, {}, threading.Lock()

    def _alive(self, k, now):
        e = self._exp.get(k)
        if e is not None and e <= now:
            self._d.pop(k, None); self._exp.pop(k, None)
            return False
        return k in self._d

    def get(self, k):
        with self._lock:
            return self._d.get(k) if self._alive(k, time.time()) else None

    def set(self, k, v, ttl=None):
        with self._lock:
            self._d[k] = v
            if ttl:
                self._exp[k] = time.time() + ttl
            else:
                self._exp.pop(k, None)

    def delete(self, *ks):
        with self._lock:
            for k in ks:
                self._d.pop(k, None); self._exp.pop(k, None)

    def take(self, k):
        """Get and delete in one step (a single-use token can be redeemed once)."""
        with self._lock:
            v = self._d.get(k) if self._alive(k, time.time()) else None
            self._d.pop(k, None); self._exp.pop(k, None)
            return v

    def expire(self, k, ttl):
        with self._lock:
            if self._alive(k, time.time()):
                self._exp[k] = time.time() + ttl

    def incr_window(self, k, window):
        """(count after increment, seconds until the window resets)."""
        with self._lock:
            now = time.time()
            if not self._alive(k, now):
                self._d[k], self._exp[k] = 0, now + window
            self._d[k] += 1
            return self._d[k], max(1, int(self._exp[k] - now))

    def sadd(self, k, v, ttl=None):
        with self._lock:
            if not self._alive(k, time.time()):
                self._d[k] = set()
            self._d[k].add(v)
            if ttl:
                self._exp[k] = time.time() + ttl

    def srem(self, k, v):
        with self._lock:
            if self._alive(k, time.time()):
                self._d[k].discard(v)

    def smembers(self, k):
        with self._lock:
            return set(self._d[k]) if self._alive(k, time.time()) else set()

    def ping(self):
        return True


class RedisStore:
    kind = "redis"

    def __init__(self, url):
        self.r = redis_lib.Redis.from_url(url, decode_responses=True, socket_timeout=1.0, socket_connect_timeout=1.0,
                                          health_check_interval=30)

    def get(self, k): return self.r.get(k)
    def set(self, k, v, ttl=None): self.r.set(k, v, ex=int(ttl) if ttl else None)
    def delete(self, *ks): ks and self.r.delete(*ks)
    def take(self, k): return self.r.getdel(k)
    def expire(self, k, ttl): self.r.expire(k, int(ttl))

    def incr_window(self, k, window):
        p = self.r.pipeline()
        p.incr(k); p.expire(k, window, nx=True); p.ttl(k)
        n, _, ttl = p.execute()
        return n, (ttl if ttl and ttl > 0 else window)

    def sadd(self, k, v, ttl=None):
        p = self.r.pipeline(); p.sadd(k, v)
        if ttl:
            p.expire(k, int(ttl))
        p.execute()

    def srem(self, k, v): self.r.srem(k, v)
    def smembers(self, k): return set(self.r.smembers(k))
    def ping(self): return bool(self.r.ping())


class KV:
    """The gateway's shared state. Every method swallows backend errors (logged at most once a minute)."""

    PREFIX = "sorlean:"

    def __init__(self, url=None):
        url = url if url is not None else os.environ.get("REDIS_URL", "")
        self.store = MemoryStore()
        self.url_set = bool(url)
        if url:
            if redis_lib is None:
                self._log("REDIS_URL is set but the redis package is missing (pip install redis): using the in-process store")
            else:
                self.store = RedisStore(url)
        secret = os.environ.get("SORLEAN_SECRET_KEY", "")
        self.ephemeral_secret = not secret
        if self.ephemeral_secret and self.url_set:
            self._log("SORLEAN_SECRET_KEY is not set: sessions are sealed with a key private to this process, so another "
                      "worker or a restart cannot read them (set it to keep people signed in across workers and deploys)")
        self._fallback = MemoryStore()   # counts requests while the shared store is unreachable, rather than not at all
        raw = hashlib.sha256((secret or secrets.token_hex(32)).encode()).digest()
        try:
            from cryptography.fernet import Fernet
            self._fernet = Fernet(base64.urlsafe_b64encode(raw))
        except ImportError:   # without cryptography, keys are stored obfuscated only — log it
            self._fernet = None
            self._log("the cryptography package is missing: session secrets are stored without encryption")
        self._last_log = 0.0

    # --- plumbing
    def _log(self, msg):
        now = time.time()
        if now - getattr(self, "_last_log", 0) > 60:
            self._last_log = now
            print(f"[kv] {msg}", file=sys.stderr, flush=True)

    def _k(self, *parts):
        return self.PREFIX + ":".join(str(p) for p in parts)

    def _safe(self, fn, default=None):
        try:
            return fn()
        except Exception as e:   # redis down, timeout ...: never fail the request because of shared state
            self._log(f"{self.store.kind} unavailable ({type(e).__name__}: {e}); continuing without it")
            return default

    def health(self):
        ok = self._safe(self.store.ping, False)
        return {"backend": self.store.kind, "ok": bool(ok)}

    # --- rate limiting
    def hit(self, name, principal):
        """Count one request against limit `name` for `principal`. Returns (allowed, limit, remaining, reset_seconds)."""
        limit, window = limit_of(name)
        k = self._k("rl", name, principal, int(time.time() // window))
        res = self._safe(lambda: self.store.incr_window(k, window))
        if res is None:   # backend down: this process keeps counting on its own, so sign-in guessing is still capped
            res = self._fallback.incr_window(k, window)
        n, reset = res
        return n <= limit, limit, max(0, limit - n), reset

    # --- caching
    def cached(self, key, ttl, compute):
        """Read-through JSON cache. `compute()` runs on a miss; its result is stored for `ttl` seconds."""
        k = self._k("cache", key)
        hit = self._safe(lambda: self.store.get(k))
        if hit is not None:
            try:
                return json.loads(hit)
            except ValueError:
                pass
        value = compute()
        self._safe(lambda: self.store.set(k, json.dumps(value, default=str), ttl))
        return value

    def invalidate(self, key):
        self._safe(lambda: self.store.delete(self._k("cache", key)))

    # --- sessions
    # --- short-lived secrets kept under a token's hash, for add-ons: single-use links, their own sessions
    def stash(self, name, token, value, ttl):
        """Keep `value` for `ttl` seconds under the hash of `token`. False when the store is unreachable."""
        return self._safe(lambda: (self.store.set(self._k(name, self._hash(token)), json.dumps(value), ttl), True)[1], False)

    def peek(self, name, token):
        raw = self._safe(lambda: self.store.get(self._k(name, self._hash(token))))
        return json.loads(raw) if raw else None

    def take(self, name, token):
        """The value kept under `token`, removed in the same step: it can be taken once."""
        raw = self._safe(lambda: self.store.take(self._k(name, self._hash(token))))
        return json.loads(raw) if raw else None

    def drop(self, name, token):
        self._safe(lambda: self.store.delete(self._k(name, self._hash(token))))

    TOKEN_PREFIX = "sorsess_"

    @staticmethod
    def _hash(token):
        return hashlib.sha256(token.encode()).hexdigest()

    def _seal(self, text):
        return self._fernet.encrypt(text.encode()).decode() if self._fernet else base64.b64encode(text.encode()).decode()

    def _open(self, sealed):
        return self._fernet.decrypt(sealed.encode()).decode() if self._fernet else base64.b64decode(sealed).decode()

    def session_create(self, api_key, ident, ip, user_agent):
        """New session for an authenticated key. Returns (token, record without the key)."""
        idle = int(os.environ.get("SORLEAN_SESSION_IDLE", 43200))
        maxlife = int(os.environ.get("SORLEAN_SESSION_MAX", 604800))
        token = self.TOKEN_PREFIX + secrets.token_urlsafe(32)
        h, now = self._hash(token), int(time.time())
        rec = {"id": h[:16], "user_id": ident.get("user_id"), "login": ident.get("login"), "created_at": now, "last_seen_at": now,
               "expires_at": now + maxlife, "idle_seconds": idle, "ip": ip, "user_agent": (user_agent or "")[:200]}
        stored = dict(rec, key=self._seal(api_key))
        ok = self._safe(lambda: (self.store.set(self._k("sess", h), json.dumps(stored), idle),
                                 self.store.sadd(self._k("user_sess", rec["user_id"]), h, maxlife)), None)
        if ok is None:
            raise RuntimeError("session store unavailable")
        return token, rec

    def session_resolve(self, token):
        """(api_key, record) for a live session token, sliding its idle expiry; None when unknown or expired."""
        h = self._hash(token)
        raw = self._safe(lambda: self.store.get(self._k("sess", h)))
        if not raw:
            return None
        rec = json.loads(raw)
        now = int(time.time())
        if now >= rec["expires_at"]:
            self.session_delete(h, rec.get("user_id"))
            return None
        if now - rec.get("last_seen_at", 0) > 60:   # write at most once a minute per session
            rec["last_seen_at"] = now
            ttl = min(rec["idle_seconds"], rec["expires_at"] - now)
            self._safe(lambda: self.store.set(self._k("sess", h), json.dumps(rec), ttl))
        else:
            self._safe(lambda: self.store.expire(self._k("sess", h), min(rec["idle_seconds"], rec["expires_at"] - now)))
        try:
            key = self._open(rec.pop("key"))
        except Exception:   # sealed by another secret (rotated, or private to another worker): the session is simply over
            self.session_delete(h, rec.get("user_id"))
            return None
        return key, rec

    def session_delete(self, token_hash, user_id=None):
        self._safe(lambda: self.store.delete(self._k("sess", token_hash)))
        if user_id is not None:
            self._safe(lambda: self.store.srem(self._k("user_sess", user_id), token_hash))

    def sessions_of(self, user_id):
        """The live sessions of a user (records without keys), newest first."""
        out = []
        for h in self._safe(lambda: self.store.smembers(self._k("user_sess", user_id)), set()) or set():
            raw = self._safe(lambda: self.store.get(self._k("sess", h)))
            if not raw:
                self._safe(lambda: self.store.srem(self._k("user_sess", user_id), h))
                continue
            rec = json.loads(raw); rec.pop("key", None); rec["hash"] = h
            out.append(rec)
        return sorted(out, key=lambda r: -r.get("last_seen_at", 0))
