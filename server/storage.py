"""Object storage for attachment bytes: Cloudflare R2, or any other S3-compatible store.

Transport only: what may be stored, how large, of which type and whether it is public is decided in SQL
(core.attachment_slot, sql/32_media.sql) before anything reaches a bucket. The gateway writes the row first, inside the
request's transaction, then the object; an object that fails rolls the row back. Objects that rows no longer use are
listed in core.storage_purge and deleted by the job ticker.

Two buckets keep private files private: R2 serves a bucket's public address for every object in it, so files that
must stay behind sign-in (receipts, contracts, CVs) go to R2_BUCKET, which is never public and is read through the
gateway after row-level security; public files (product images) go to R2_PUBLIC_BUCKET and their public address is
stored on the row. Without a public bucket, public files go to R2_BUCKET too and are served through the gateway.

Requests are signed with AWS Signature Version 4 (the standard library only: no SDK).

Environment:
    SORLEAN_STORAGE          r2 (the default when R2_BUCKET is set) or db (bytes in core.attachment.content)
    R2_ACCOUNT_ID            Cloudflare account id: the endpoint is https://<id>.r2.cloudflarestorage.com
    R2_ENDPOINT              another S3-compatible endpoint instead (AWS S3, MinIO ...)
    R2_ACCESS_KEY_ID         an R2 API token's access key, with Object Read & Write on the buckets
    R2_SECRET_ACCESS_KEY     its secret
    R2_BUCKET                private files
    R2_PUBLIC_BUCKET         public files (optional)
    R2_PUBLIC_URL            the public bucket's address: its custom domain (https://media.example.com) or r2.dev URL
    R2_REGION                signing region (default auto, which R2 expects)
"""
import datetime, hashlib, hmac, os, re, urllib.error, urllib.request

TIMEOUT = 30
KEY_RE = re.compile(r"[A-Za-z0-9/._-]{1,900}")   # keys the gateway makes: no encoding question when signing


class StorageError(RuntimeError):
    """A bucket refused or could not be reached. The message never holds a key or a secret."""


class Storage:
    def __init__(self, endpoint, access_key, secret_key, bucket, public_bucket=None, public_url=None, region="auto", opener=None, clock=None):
        self.endpoint, self.access_key, self.secret_key = endpoint.rstrip("/"), access_key, secret_key
        self.bucket, self.public_bucket = bucket, public_bucket or None
        self.public_url = (public_url or "").rstrip("/") or None
        self.region = region or "auto"
        self.opener = opener or urllib.request.urlopen
        self.clock = clock or (lambda: datetime.datetime.now(datetime.timezone.utc))

    # --- where a file goes
    def bucket_for(self, is_public):
        return self.public_bucket if is_public and self.public_bucket else self.bucket

    def public_address(self, key, is_public):
        """The address anyone can fetch the object at, or None when it is only served through the gateway."""
        return f"{self.public_url}/{key}" if is_public and self.public_bucket and self.public_url else None

    # --- the three operations
    def put(self, key, data, content_type, is_public):
        headers = {"content-type": content_type, "content-length": str(len(data))}
        if is_public:   # keys are unique per upload: the object never changes
            headers["cache-control"] = "public, max-age=31536000, immutable"
        self._call("PUT", self.bucket_for(is_public), key, data, headers)

    def get(self, key, is_public):
        return self._call("GET", self.bucket_for(is_public), key)

    def delete(self, key, is_public):
        self._call("DELETE", self.bucket_for(is_public), key, ok=(200, 204, 404))

    # --- signing (AWS Signature Version 4, path-style addressing)
    def sign(self, method, url, headers, payload_hash):
        """The headers to send: the given ones plus host, x-amz-date, x-amz-content-sha256 and Authorization."""
        u = urllib.request.urlparse(url)
        now = self.clock()
        amz, day = now.strftime("%Y%m%dT%H%M%SZ"), now.strftime("%Y%m%d")
        h = {k.lower(): str(v).strip() for k, v in headers.items()}
        h.update({"host": u.netloc, "x-amz-date": amz, "x-amz-content-sha256": payload_hash})
        names = sorted(h)
        canonical = "\n".join([method, u.path or "/", u.query, "".join(f"{k}:{h[k]}\n" for k in names), ";".join(names), payload_hash])
        scope = f"{day}/{self.region}/s3/aws4_request"
        to_sign = "\n".join(["AWS4-HMAC-SHA256", amz, scope, hashlib.sha256(canonical.encode()).hexdigest()])
        k = hmac.new(("AWS4" + self.secret_key).encode(), day.encode(), hashlib.sha256).digest()
        for part in (self.region, "s3", "aws4_request"):
            k = hmac.new(k, part.encode(), hashlib.sha256).digest()
        signature = hmac.new(k, to_sign.encode(), hashlib.sha256).hexdigest()
        h["authorization"] = f"AWS4-HMAC-SHA256 Credential={self.access_key}/{scope}, SignedHeaders={';'.join(names)}, Signature={signature}"
        return h

    def _call(self, method, bucket, key, data=b"", headers=None, ok=(200, 204)):
        if not KEY_RE.fullmatch(key) or ".." in key:
            raise StorageError("refusing an object key outside the gateway's format")
        url = f"{self.endpoint}/{bucket}/{key}"
        signed = self.sign(method, url, headers or {}, hashlib.sha256(data or b"").hexdigest())
        req = urllib.request.Request(url, data=data if method == "PUT" else None, method=method, headers=signed)
        try:
            with self.opener(req, timeout=TIMEOUT) as r:
                body = r.read()
                status = getattr(r, "status", 200)
        except urllib.error.HTTPError as e:
            if e.code in ok:
                return b""
            raise StorageError(f"object storage refused the {method} (HTTP {e.code})") from None
        except Exception as e:
            raise StorageError(f"object storage could not be reached ({type(e).__name__})") from None
        if status not in ok:
            raise StorageError(f"object storage answered HTTP {status} to the {method}")
        return body


def from_env(env=None):
    """The configured store, or None when files stay in the database."""
    env = env if env is not None else os.environ
    mode = (env.get("SORLEAN_STORAGE") or ("r2" if env.get("R2_BUCKET") else "db")).strip().lower()
    if mode == "db":
        return None
    if mode not in ("r2", "s3"):
        raise SystemExit(f"SORLEAN_STORAGE={mode}: use r2 or db")
    endpoint = env.get("R2_ENDPOINT") or (f"https://{env['R2_ACCOUNT_ID']}.r2.cloudflarestorage.com" if env.get("R2_ACCOUNT_ID") else "")
    missing = [n for n, v in (("R2_ACCOUNT_ID or R2_ENDPOINT", endpoint), ("R2_ACCESS_KEY_ID", env.get("R2_ACCESS_KEY_ID")),
                              ("R2_SECRET_ACCESS_KEY", env.get("R2_SECRET_ACCESS_KEY")), ("R2_BUCKET", env.get("R2_BUCKET"))) if not v]
    if missing:
        raise SystemExit(f"object storage is on (SORLEAN_STORAGE={mode}) but {', '.join(missing)} is not set")
    if env.get("R2_PUBLIC_BUCKET") and not env.get("R2_PUBLIC_URL"):
        raise SystemExit("R2_PUBLIC_BUCKET is set without R2_PUBLIC_URL, the address its files are served at")
    return Storage(endpoint, env["R2_ACCESS_KEY_ID"], env["R2_SECRET_ACCESS_KEY"], env["R2_BUCKET"],
                   env.get("R2_PUBLIC_BUCKET"), env.get("R2_PUBLIC_URL"), env.get("R2_REGION") or "auto")


# --- what the bytes really are: the declared type is the client's word, the first bytes are the file's
SIGNATURES = [
    (b"\x89PNG\r\n\x1a\n", "image/png"), (b"\xff\xd8\xff", "image/jpeg"), (b"GIF87a", "image/gif"), (b"GIF89a", "image/gif"),
    (b"%PDF-", "application/pdf"),
]


def sniff(data):
    """The MIME type the content proves, for the types the slots care about; None when it proves nothing."""
    for magic, mime in SIGNATURES:
        if data.startswith(magic):
            return mime
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    if data[4:8] == b"ftyp" and data[8:12] in (b"avif", b"avis"):
        return "image/avif"
    return None


EXTENSIONS = {"image/png": ".png", "image/jpeg": ".jpg", "image/gif": ".gif", "image/webp": ".webp", "image/avif": ".avif", "application/pdf": ".pdf"}
