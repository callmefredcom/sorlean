#!/usr/bin/env python3
"""Object storage (server/storage.py) against a bucket that runs in this process: a small S3-compatible server that checks
every request's AWS Signature Version 4 the way a real bucket does, then stores, serves and deletes objects.

    .venv/bin/python tests/storage_unit.py              the checks
    .venv/bin/python tests/storage_unit.py --serve 9900  the fake bucket alone, for an end-to-end run with the gateway connected to it:
        SORLEAN_STORAGE=r2 R2_ENDPOINT=http://127.0.0.1:9900 R2_ACCESS_KEY_ID=test R2_SECRET_ACCESS_KEY=secret R2_BUCKET=private \\
        R2_PUBLIC_BUCKET=public R2_PUBLIC_URL=http://127.0.0.1:9900/public .venv/bin/python tests/e2e_api.py
"""
import hashlib, hmac, http.server, os, sys, threading, urllib.parse, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "server"))
import storage  # noqa: E402

passed = 0


def ok(cond, msg):
    global passed
    if not cond:
        print(f"FAIL {msg}"); sys.exit(1)
    passed += 1
    print(f"ok  {msg}")


class Bucket(http.server.BaseHTTPRequestHandler):
    """Path-style S3: /{bucket}/{key}. Refuses a request whose signature does not match (403), as a bucket would."""
    objects, requests = {}, []
    access_key, secret_key = "test", "secret"

    def log_message(self, *a):
        pass

    def signature_ok(self, body):
        auth = self.headers.get("Authorization", "")
        if not auth.startswith("AWS4-HMAC-SHA256 "):
            return False
        parts = dict(p.strip().split("=", 1) for p in auth[len("AWS4-HMAC-SHA256 "):].split(","))
        access, day, region, service, _ = parts["Credential"].split("/")
        if access != self.access_key or service != "s3":
            return False
        names = parts["SignedHeaders"].split(";")
        if not {"host", "x-amz-date", "x-amz-content-sha256"} <= set(names):
            return False
        if self.headers["x-amz-content-sha256"] != hashlib.sha256(body).hexdigest():
            return False
        u = urllib.parse.urlparse(self.path)
        canonical = "\n".join([self.command, u.path, u.query, "".join(f"{n}:{self.headers[n].strip()}\n" for n in names), ";".join(names),
                               self.headers["x-amz-content-sha256"]])
        scope = f"{day}/{region}/s3/aws4_request"
        to_sign = "\n".join(["AWS4-HMAC-SHA256", self.headers["x-amz-date"], scope, hashlib.sha256(canonical.encode()).hexdigest()])
        k = hmac.new(("AWS4" + self.secret_key).encode(), day.encode(), hashlib.sha256).digest()
        for part in (region, "s3", "aws4_request"):
            k = hmac.new(k, part.encode(), hashlib.sha256).digest()
        return hmac.compare_digest(hmac.new(k, to_sign.encode(), hashlib.sha256).hexdigest(), parts["Signature"])

    def handle_one(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        bucket, _, key = self.path.lstrip("/").partition("/")
        self.requests.append((self.command, bucket, key, {k.lower(): v for k, v in self.headers.items()}))
        if not self.signature_ok(body):
            return self.answer(403, b"<Error><Code>SignatureDoesNotMatch</Code></Error>")
        if "boom" in key:
            return self.answer(500, b"<Error><Code>InternalError</Code></Error>")
        if self.command == "PUT":
            self.objects[(bucket, key)] = (body, self.headers.get("Content-Type"), self.headers.get("Cache-Control"))
            return self.answer(200, b"")
        if self.command == "GET":
            o = self.objects.get((bucket, key))
            return self.answer(200, o[0], o[1]) if o else self.answer(404, b"<Error><Code>NoSuchKey</Code></Error>")
        if self.command == "DELETE":
            return self.answer(204, b"") if self.objects.pop((bucket, key), None) is not None else self.answer(404, b"")
        self.answer(405, b"")

    do_GET = do_PUT = do_DELETE = handle_one

    def answer(self, status, body, ctype="application/xml"):
        self.send_response(status)
        self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)


def serve(port=0):
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", port), Bucket)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv


if "--serve" in sys.argv:
    Bucket.access_key = os.environ.get("R2_ACCESS_KEY_ID", Bucket.access_key)
    Bucket.secret_key = os.environ.get("R2_SECRET_ACCESS_KEY", Bucket.secret_key)
    srv = serve(int(sys.argv[sys.argv.index("--serve") + 1]))
    print(f"fake bucket on http://127.0.0.1:{srv.server_address[1]} (access key {Bucket.access_key})", flush=True)
    threading.Event().wait()

# --- configuration
ok(storage.from_env({}) is None and storage.from_env({"SORLEAN_STORAGE": "db", "R2_BUCKET": "x"}) is None, "no bucket configured: files stay in the database")
try:
    storage.from_env({"SORLEAN_STORAGE": "r2"}); ok(False, "missing variables")
except SystemExit as e:
    ok("R2_ACCESS_KEY_ID" in str(e) and "R2_BUCKET" in str(e) and "R2_ENDPOINT" in str(e), "object storage on without its variables: refused at start, naming them")
try:
    storage.from_env({"R2_ACCOUNT_ID": "acc", "R2_ACCESS_KEY_ID": "k", "R2_SECRET_ACCESS_KEY": "s", "R2_BUCKET": "b", "R2_PUBLIC_BUCKET": "p"}); ok(False, "public bucket without url")
except SystemExit as e:
    ok("R2_PUBLIC_URL" in str(e), "a public bucket needs the address its files are served at")
st = storage.from_env({"R2_ACCOUNT_ID": "acc", "R2_ACCESS_KEY_ID": "k", "R2_SECRET_ACCESS_KEY": "s", "R2_BUCKET": "b"})
ok(st.endpoint == "https://acc.r2.cloudflarestorage.com" and st.region == "auto" and st.public_bucket is None, "R2 by account id: endpoint and region derived")

# --- against the bucket
srv = serve()
base = f"http://127.0.0.1:{srv.server_address[1]}"
S = storage.Storage(base, "test", "secret", "private", "public", f"{base}/public")
S.put("1/core/party/7-abcd.pdf", b"%PDF-1.4 receipt", "application/pdf", False)
ok(("private", "1/core/party/7-abcd.pdf") in Bucket.objects, "a private file lands in the private bucket")
ok(Bucket.objects[("private", "1/core/party/7-abcd.pdf")][2] is None, "with no public cache header")
ok(S.get("1/core/party/7-abcd.pdf", False) == b"%PDF-1.4 receipt", "and is read back")
ok(S.public_address("1/core/party/7-abcd.pdf", False) is None, "a private file has no public address")
S.put("1/catalog/product/3-ef01.png", b"\x89PNG\r\n\x1a\n" + b"\0" * 16, "image/png", True)
o = Bucket.objects[("public", "1/catalog/product/3-ef01.png")]
ok(o[1] == "image/png" and o[2] == "public, max-age=31536000, immutable", "a public file lands in the public bucket, typed, cacheable for ever (keys never change)")
ok(S.public_address("1/catalog/product/3-ef01.png", True) == f"{base}/public/1/catalog/product/3-ef01.png", "and its public address is the public URL plus the key")
ok(all(h["x-amz-date"].endswith("Z") and "SignedHeaders=" in h["authorization"] for _, _, _, h in Bucket.requests), "every request is signed (AWS Signature Version 4): the bucket accepted them all")
S.delete("1/core/party/7-abcd.pdf", False)
ok(("private", "1/core/party/7-abcd.pdf") not in Bucket.objects, "a deleted object is gone")
S.delete("1/core/party/7-abcd.pdf", False)
ok(True, "deleting it again is not an error (the purge job may run twice)")
no_public = storage.Storage(base, "test", "secret", "private")
no_public.put("1/catalog/product/9-ab.png", b"\x89PNG", "image/png", True)
ok(("private", "1/catalog/product/9-ab.png") in Bucket.objects and no_public.public_address("1/catalog/product/9-ab.png", True) is None,
   "without a public bucket, public files go to the private one and are served through the gateway")

# --- refusals, and what the error says
bad = storage.Storage(base, "test", "wrong-secret", "private")
try:
    bad.put("1/x.pdf", b"x", "application/pdf", False); ok(False, "wrong secret accepted")
except storage.StorageError as e:
    ok("HTTP 403" in str(e) and "wrong-secret" not in str(e) and "1/x.pdf" not in str(e), "a wrong secret is refused by the bucket; the error names neither key nor secret")
for key in ("../etc/passwd", "a b.pdf", "x" * 901, "1/ok/../y"):
    try:
        S.put(key, b"x", "text/plain", False); ok(False, f"key accepted: {key}")
    except storage.StorageError as e:
        ok("refusing" in str(e) and key not in str(e), f"a key outside the gateway's format is refused before any request ({key[:12]!r}...)")
try:
    S.get("1/boom.pdf", False); ok(False, "server error ignored")
except storage.StorageError as e:
    ok("HTTP 500" in str(e) and "boom" not in str(e), "a bucket error is reported with its status, without the key")
try:
    storage.Storage("http://127.0.0.1:9", "k", "s", "b").get("1/a.pdf", False); ok(False, "unreachable ignored")
except storage.StorageError as e:
    ok("could not be reached" in str(e), "an unreachable endpoint is reported as such")

# --- the bytes tell their type
ok(storage.sniff(b"\x89PNG\r\n\x1a\n...") == "image/png" and storage.sniff(b"\xff\xd8\xff\xe0") == "image/jpeg" and storage.sniff(b"%PDF-1.7") == "application/pdf"
   and storage.sniff(b"RIFF\0\0\0\0WEBPVP8 ") == "image/webp" and storage.sniff(b"\0\0\0\x1cftypavif") == "image/avif", "PNG, JPEG, PDF, WebP and AVIF are recognised by their first bytes")
ok(storage.sniff(b"hello") is None and storage.sniff(b"") is None, "anything else proves nothing (the declared type stands)")

srv.shutdown()
print(f"\n{passed} storage checks passed")
