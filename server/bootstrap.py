"""Start-up for hosted deployments (Railway, or any platform that gives a container a PostgreSQL URL).

    python server/bootstrap.py fetch-typst   build step: the pinned PDF engine (same binary and checksums as tools/get-typst.sh)
    python server/bootstrap.py prepare       load the schema when the database is empty, set the gateway's password,
                                             create the first company and administrator (or load the demo and its images)
    python server/bootstrap.py demo-media    attach the demo's images (demo/media) to a demo database (DATABASE_URL)
    python server/bootstrap.py serve         install typst if the build did not and any private add-ons, prepare, then replace this
                                             process with gunicorn on $PORT

Everything runs on the owner connection (DATABASE_URL) under an advisory lock, so replicas starting together wait for
each other. The gateway itself never uses that connection: it signs in as erp_gateway, a role with no privileges of
its own (see server/sorlean_api.py). Nothing secret is printed.

Environment:
    DATABASE_URL               owner connection (Railway: the Postgres service's DATABASE_URL)
    SORLEAN_GATEWAY_PASSWORD   password given to erp_gateway on every start (16+ characters); the gateway connects with it
    SORLEAN_ADMIN_KEY          API key of the first administrator (32+ characters), registered once on an empty database
    SORLEAN_COMPANY_NAME       first company's name (default "My Company")
    SORLEAN_COUNTRY            its country: BE, FR, GB, LU or NL (default BE), whose localisation pack is loaded
    SORLEAN_SEED_DEMO=1        load the Northwind demo (demo/seed.sql) instead of an empty company. A demo database
                               is reloaded from scratch when the SQL files change, since there are no migrations yet.
    SORLEAN_PUBLIC_DEMO=1      with the demo: the sign-in page offers the demo users and the setup wizard provisions
                               visitor companies. Anyone who reaches the site can sign in, so use it for showcases only.
    SORLEAN_STOREFRONT_HOST    host name of the public storefront (e.g. shop.example.com), served by this same service: requests
                               for that host get the storefront, all others the API and client. Needs a web.site with a public user.
    SORLEAN_SITE_ID            the web.site the storefront shows (default 1)
    SORLEAN_JOBS_EVERY         seconds between runs of core.run_due_jobs() on the owner connection (default 600; 0 = off)
    SORLEAN_RATE_AI_DAILY      AI requests per day for the whole server, e.g. 1000/86400 (default for a public demo: 1000/86400)
    WEB_CONCURRENCY            gunicorn workers (default 2; always 1 for a public demo, whose wizard jobs live in memory)
    PORT                       port to listen on (Railway sets it)
    SORLEAN_ADDONS             private add-ons to install at start, owner/repo[@ref],... (see fetch_addons)
    SORLEAN_ADDONS_TOKEN       a GitHub token that may read those repositories
"""
import glob, hashlib, io, json, lzma, os, re, shutil, subprocess, sys, tarfile, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCK = 7_270_001                     # advisory lock id held while preparing
SCHEMAS = ["web", "pos", "project", "mfg", "marketing", "hr", "purchasing", "inventory", "accounting", "sales", "crm",
           "catalog", "comms", "demo", "core"]
TYPST = "0.13.1"
TYPST_BUILDS = {   # platform -> (release target, sha256), as in tools/get-typst.sh
    ("Linux", "x86_64"): ("x86_64-unknown-linux-musl", "7d214bfeffc2e585dc422d1a09d2b144969421281e8c7f5d784b65fc69b5673f"),
    ("Linux", "aarch64"): ("aarch64-unknown-linux-musl", "4f5b7ee6e57fb639019ee0f6bffcf940edad228ede6ff5269a9f05a1544ceed4"),
    ("Darwin", "arm64"): ("aarch64-apple-darwin", "541e4f9eaca3f34ee865f81fc663e4839cb84d6253f71a372cd855b0a7283213"),
    ("Darwin", "x86_64"): ("x86_64-apple-darwin", "4dabfe647f7f01ed9cc13ad8196a6c7f5e16f0732821b522d50740d3a9f5207b"),
}


def say(msg):
    print(f"[bootstrap] {msg}", flush=True)


def fail(msg):
    say(msg)
    sys.exit(1)


def flag(name):
    return os.environ.get(name, "").strip().lower() in ("1", "true", "yes", "on")


# ------------------------------------------------------------------ typst
def fetch_typst():
    """Download the pinned typst release for this platform into .bin/ and verify its checksum."""
    target = os.path.join(ROOT, ".bin", f"typst-{TYPST}")
    if os.access(target, os.X_OK):
        say(f"typst {TYPST} already present")
        return
    u = os.uname()
    build = TYPST_BUILDS.get((u.sysname, "aarch64" if u.machine == "arm64" and u.sysname == "Linux" else u.machine))
    if not build:
        say(f"no typst build for {u.sysname}-{u.machine}: PDF documents will answer 503 pdf_unavailable")
        return
    name, sha = build
    url = f"https://github.com/typst/typst/releases/download/v{TYPST}/typst-{name}.tar.xz"
    data = urllib.request.urlopen(url, timeout=120).read()
    if hashlib.sha256(data).hexdigest() != sha:
        fail(f"checksum mismatch for typst-{name}; refusing to install it")
    with tarfile.open(fileobj=io.BytesIO(lzma.decompress(data))) as tar:
        member = tar.extractfile(f"typst-{name}/typst")
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "wb") as f:
            f.write(member.read())
    os.chmod(target, 0o755)
    say(f"typst {TYPST} installed")


def ensure_typst():
    """serve: install the PDF engine when no build step did (a deploy from a Railway template keeps no build command).
    Download trouble only disables PDFs; a checksum mismatch still stops the start (fail exits)."""
    try:
        fetch_typst()
    except Exception as e:
        say(f"typst could not be installed ({type(e).__name__}): PDF documents will answer 503 pdf_unavailable")


# ------------------------------------------------------------------ demo images
def attach_demo_media(conn):
    """The demo's product photos and staff photos (demo/media/manifest.json), attached to every product and employee of
    that name that has none yet: after a demo load all of them, after a plain restart none. Product images are public (the
    shop shows them), staff photos private, as their slots say. With object storage the bytes go to the bucket under a
    key made of the record and the image's hash (demo/<entity>/<id>-<n>-<hash>.jpg): a rebuild writes the same objects
    again instead of leaving copies behind, and a redrawn image gets a new address (public objects are cached for a
    year). Without object storage they go in the rows. Runs as the owner: the slot rules (types, size, count) still apply."""
    path = os.path.join(ROOT, "demo", "media", "manifest.json")
    if not os.path.exists(path):
        return
    sys.path.insert(0, os.path.join(ROOT, "server"))
    import storage as storage_mod
    try:
        store = storage_mod.from_env()
    except SystemExit as e:   # misconfigured: the gateway will say so at start; the demo keeps its pictures in the rows
        say(f"demo images kept in the database: {e}")
        store = None
    m = json.load(open(path, encoding="utf-8"))
    wanted = [("catalog.product", "image", name, imgs) for name, imgs in m["products"].items()]
    wanted += [("hr.employee", "photo", name, [p]) for name, p in m["people"].items()]
    added = 0
    for entity, field, name, imgs in wanted:
        table = "catalog.product" if entity == "catalog.product" else "hr.employee"
        rows = conn.execute(f"select t.id, t.company_id from {table} t where t.name = %s and not exists "
                            f"(select 1 from core.attachment a where a.entity = %s and a.entity_id = t.id and a.field = %s)",
                            (name, entity, field)).fetchall()
        for rid, company in rows:
            for n, img in enumerate(imgs, 1):
                data = open(os.path.join(ROOT, "demo", "media", img["file"]), "rb").read()
                digest = hashlib.sha256(data).hexdigest()
                public = entity == "catalog.product"
                key = url = None
                if store:
                    key = f"demo/{entity.replace('.', '/')}/{rid}-{n}-{digest[:12]}.jpg"
                    try:
                        store.put(key, data, "image/jpeg", public)
                    except storage_mod.StorageError as e:
                        say(f"demo images: {e}; the rest stay in the database")
                        store = None
                        key = None
                    else:
                        url = store.public_address(key, public)
                conn.execute("insert into core.attachment (entity, entity_id, field, name, mime_type, size_bytes, sha256, content, storage_key, storage_url, "
                             "alt_text, sequence, company_id) values (%s, %s, %s, %s, 'image/jpeg', %s, %s, %s, %s, %s, %s, %s, %s)",
                             (entity, rid, field, os.path.basename(img["file"]), len(data), digest,
                              None if key else data, key, url, img.get("alt") or name, n * 10, company))
                added += 1
    if added:
        say(f"demo images attached: {added}" + (" (object storage)" if store else " (in the database)"))


# ------------------------------------------------------------------ private add-ons
def fetch_addons():
    """SORLEAN_ADDONS=owner/repo[@ref],...: download each add-on from GitHub into addons/<repo>/, where the gateway loads
    it (server/sorlean_api.py, load_addons). SORLEAN_ADDONS_TOKEN reads private repositories (a fine-grained token with
    read access to their contents only). A download that fails is logged and the server starts without that add-on."""
    token = os.environ.get("SORLEAN_ADDONS_TOKEN", "").strip()
    for item in [x.strip() for x in os.environ.get("SORLEAN_ADDONS", "").split(",") if x.strip()]:
        repo, _, ref = item.partition("@")
        name = repo.rsplit("/", 1)[-1]
        try:
            req = urllib.request.Request(f"https://api.github.com/repos/{repo}/tarball" + (f"/{ref}" if ref else ""),
                                         headers={"Accept": "application/vnd.github+json", "User-Agent": "sorlean-bootstrap",
                                                  **({"Authorization": f"Bearer {token}"} if token else {})})
            data = urllib.request.urlopen(req, timeout=60).read()
            dest = os.path.join(ROOT, "addons", name)
            shutil.rmtree(dest, ignore_errors=True)
            with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as tar:
                for m in tar.getmembers():   # files and folders only, below the archive's top folder, never outside dest
                    rel = m.name.split("/", 1)[1] if "/" in m.name else ""
                    if not rel or not (m.isfile() or m.isdir()) or rel.startswith("/") or ".." in rel.split("/"):
                        continue
                    out = os.path.join(dest, rel)
                    if m.isdir():
                        os.makedirs(out, exist_ok=True)
                        continue
                    os.makedirs(os.path.dirname(out), exist_ok=True)
                    with open(out, "wb") as f:
                        f.write(tar.extractfile(m).read())
            say(f"add-on {name} installed from {repo}" + (f"@{ref}" if ref else ""))
        except Exception as e:   # no token or URL in the message
            say(f"add-on {repo} could not be installed ({type(e).__name__}{f' {e.code}' if hasattr(e, 'code') else ''}): starting without it")


def install_addon_requirements():
    """An add-on's own Python packages (addons/<name>/requirements.txt), installed with pip into this environment, so
    they never enter this repository's requirements. Already installed packages make it a no-op. A failure is logged
    and the server starts; the add-on decides what to do without the package."""
    for path in sorted(glob.glob(os.path.join(ROOT, "addons", "*", "requirements.txt"))):
        name = os.path.basename(os.path.dirname(path))
        res = subprocess.run([sys.executable, "-m", "pip", "install", "--quiet", "--disable-pip-version-check", "-r", path],
                             capture_output=True, text=True)
        say(f"add-on {name}: requirements installed" if res.returncode == 0 else
            f"add-on {name}: requirements could not be installed (pip exit {res.returncode}): {res.stderr.strip().splitlines()[-1][:200] if res.stderr.strip() else ''}")


# ------------------------------------------------------------------ database
def sql_files():
    return sorted(glob.glob(os.path.join(ROOT, "sql", "[0-9]*.sql")))


def sql_hash():
    h = hashlib.sha256()
    for path in sql_files() + [os.path.join(ROOT, "demo", "seed.sql")] + sorted(glob.glob(os.path.join(ROOT, "packs", "*.json"))):
        h.update(os.path.basename(path).encode() + b"\0" + open(path, "rb").read())
    return h.hexdigest()


def load_schema(conn):
    for path in sql_files():
        try:
            conn.execute(open(path, encoding="utf-8").read())
        except Exception as e:
            fail(f"loading {os.path.relpath(path, ROOT)} failed: {type(e).__name__}: {str(e).splitlines()[0] if str(e) else ''}")
    say(f"schema loaded ({len(sql_files())} files)")


def drop_schema(conn):
    """Demo databases only: remove every SORlean schema and the profile roles left without privileges."""
    for s in SCHEMAS:
        conn.execute(f'drop schema if exists "{s}" cascade')
    roles = conn.execute("select rolname from pg_roles r where rolname like 'erp\\_api\\_%' "
                         "and not exists (select 1 from pg_shdepend d where d.refobjid = r.oid)").fetchall()
    for (r,) in roles:
        conn.execute(f'drop role if exists "{r}"')
    conn.execute("drop table if exists public.sorlean_install")


def seed_demo(conn):
    """demo/seed.sql without its psql meta-commands: the packs are inlined and the summary is left out."""
    text = open(os.path.join(ROOT, "demo", "seed.sql"), encoding="utf-8").read()
    body = text[text.index("\nbegin;"):text.index("\ncommit;")]
    for code in re.findall(r":'pack_(\w+)'", body):
        pack = open(os.path.join(ROOT, "packs", f"{code}.json"), encoding="utf-8").read()
        assert "$sorlean_pack$" not in pack
        body = body.replace(f":'pack_{code}'", f"$sorlean_pack${pack}$sorlean_pack$")
    with conn.transaction():
        conn.execute(body.replace("\nbegin;", "\n", 1))
    say("demo data loaded (Northwind Trading and its subsidiaries)")


def first_company(conn, admin_key):
    """An empty install: the first company with its localisation pack, and an administrator holding SORLEAN_ADMIN_KEY."""
    from psycopg.types.json import Jsonb
    name = os.environ.get("SORLEAN_COMPANY_NAME", "").strip() or "My Company"
    country = (os.environ.get("SORLEAN_COUNTRY", "").strip() or "BE").upper()
    pack_path = os.path.join(ROOT, "packs", f"{country.lower()}.json")
    if not os.path.isfile(pack_path):
        fail(f"SORLEAN_COUNTRY={country}: no localisation pack (choose one of "
             + ", ".join(sorted(os.path.basename(p)[:2].upper() for p in glob.glob(os.path.join(ROOT, "packs", "*.json")))) + ")")
    with conn.transaction():
        conn.execute("select set_config('app.user_id', '', true), set_config('app.company_ids', '', true)")   # maintenance mode
        cid = conn.execute("select core.company_open(%s, %s)", (name, country)).fetchone()[0]
        conn.execute("select accounting.load_pack(%s, %s)", (cid, Jsonb(json.load(open(pack_path, encoding="utf-8")))))
        pid = conn.execute("insert into core.party (name, kind, company_id) values ('Administrator', 'person', %s) returning id", (cid,)).fetchone()[0]
        uid = conn.execute("insert into core.app_user (login, party_id, kind, company_id) values ('admin', %s, 'internal', %s) returning id",
                           (pid, cid)).fetchone()[0]
        conn.execute("insert into core.user_role select %s, id from core.role where code = 'admin'", (uid,))
        conn.execute("insert into core.user_company values (%s, %s) on conflict do nothing", (uid, cid))
        conn.execute("insert into core.credential (user_id, kind, name, secret_hash) values (%s, 'api_key', 'SORLEAN_ADMIN_KEY', "
                     "encode(digest(%s, 'sha256'), 'hex'))", (uid, admin_key))
    say(f"first company created: {name} ({country}), with the administrator 'admin' (API key: the SORLEAN_ADMIN_KEY variable)")


def demo_keys(conn, path):
    """Public demo: fresh keys for the demo users, handed out by GET /demo/users (the previous start's keys are revoked)."""
    with conn.transaction():
        conn.execute("delete from core.credential where kind = 'api_key' and name = 'demo'")
        rows = conn.execute(open(os.path.join(ROOT, "demo.sh"), encoding="utf-8").read().split("<<'SQL' || exit 1\n", 1)[1].split("\nSQL\n", 1)[0]).fetchone()
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(rows[0], f)
    say(f"demo sign-in list ready ({len(rows[0])} users)")


def storefront_key(conn, host, site_id):
    """A fresh API key for the site company's public user (the storefront's only credential; earlier ones are revoked),
    and the site's address set to the storefront host so the admin dashboard links to it. Kept in memory, never printed."""
    with conn.transaction():
        conn.execute("delete from core.credential c using core.app_user u, web.site s where c.user_id = u.id and c.name = 'storefront head' "
                     "and u.kind = 'public' and u.company_id = s.company_id and s.id = %s", (site_id,))
        row = conn.execute("select core.api_key_create(u.id, 'storefront head') from core.app_user u join web.site s on s.company_id = u.company_id "
                           "and s.id = %s and s.active where u.kind = 'public' and u.active order by u.id limit 1", (site_id,)).fetchone()
        if not row:
            fail(f"SORLEAN_STOREFRONT_HOST is set but site {site_id} has no active public user: load the demo, or create the site's public user first")
        conn.execute("update web.site set domain = %s where id = %s", (f"https://{host}", site_id))
    say(f"storefront ready on https://{host} (site {site_id})")
    return row[0]


def prepare():
    import psycopg
    from psycopg import sql as S
    owner = os.environ.get("DATABASE_URL") or os.environ.get("SORLEAN_OWNER_DSN")
    if not owner:
        fail("DATABASE_URL is not set: link a PostgreSQL database (Railway: DATABASE_URL = ${{Postgres.DATABASE_URL}})")
    gw_pass = os.environ.get("SORLEAN_GATEWAY_PASSWORD", "")
    if len(gw_pass) < 16 or gw_pass == "change-me":
        fail("SORLEAN_GATEWAY_PASSWORD must be set to a random value of 16 characters or more")
    demo, public_demo = flag("SORLEAN_SEED_DEMO"), flag("SORLEAN_PUBLIC_DEMO")
    admin_key = os.environ.get("SORLEAN_ADMIN_KEY", "")
    current = sql_hash()
    with psycopg.connect(owner, autocommit=True) as conn:
        conn.execute("select pg_advisory_lock(%s)", (LOCK,))
        try:
            loaded = conn.execute("select to_regclass('core.company') is not null").fetchone()[0]
            stored = None
            if loaded and conn.execute("select to_regclass('public.sorlean_install') is not null").fetchone()[0]:
                stored = conn.execute("select sql_hash from public.sorlean_install").fetchone()[0]
            if loaded and stored != current:
                if demo:
                    say("the SQL files changed since this demo database was loaded: reloading it from scratch")
                    drop_schema(conn)
                    loaded = False
                else:
                    say("WARNING: the SQL files differ from the ones this database was loaded with. SORlean has no automatic "
                        "migrations yet: apply the changes yourself, or start from a fresh database.")
            if not loaded:
                load_schema(conn)
                if demo:
                    seed_demo(conn)
                conn.execute("create table if not exists public.sorlean_install (sql_hash text not null, mode text not null, "
                             "loaded_at timestamptz not null default now())")
                conn.execute("delete from public.sorlean_install")
                conn.execute("insert into public.sorlean_install (sql_hash, mode) values (%s, %s)", (current, "demo" if demo else "empty"))
            conn.execute(S.SQL("alter role erp_gateway password {}").format(S.Literal(gw_pass)))
            for path in sorted(glob.glob(os.path.join(ROOT, "addons", "*", "prepare.sql"))):   # private add-ons' own tables
                conn.execute(open(path, encoding="utf-8").read())
            if demo:
                attach_demo_media(conn)
            if not demo and not conn.execute("select exists (select 1 from core.company)").fetchone()[0]:
                if len(admin_key) < 32:
                    fail("SORLEAN_ADMIN_KEY must be set (32 characters or more) to create the first administrator")
                first_company(conn, admin_key)
            keys_path = None
            if demo and public_demo:
                keys_path = os.path.join(os.environ.get("TMPDIR", "/tmp"), "sorlean-demo-keys.json")
                demo_keys(conn, keys_path)
            site_key = None
            host = os.environ.get("SORLEAN_STOREFRONT_HOST", "").strip().lower()
            if host:
                site_key = storefront_key(conn, host, int(os.environ.get("SORLEAN_SITE_ID", "1")))
        finally:
            conn.execute("select pg_advisory_unlock(%s)", (LOCK,))
    gw = psycopg.conninfo.conninfo_to_dict(owner)
    gw.update(user="erp_gateway", password=gw_pass)
    return psycopg.conninfo.make_conninfo(**gw), owner, keys_path, site_key


try:
    from gunicorn.glogging import Logger as _GunicornLogger
except ImportError:   # fetch-typst and prepare run without gunicorn
    _GunicornLogger = None

if _GunicornLogger:
    class AccessLogger(_GunicornLogger):
        """gunicorn's logger, minus the platform's /health probe (every 30 seconds) so the access log shows real traffic."""
        def access(self, resp, req, environ, request_time):
            if req.path == "/health" and environ.get("HTTP_USER_AGENT", "").startswith("RailwayHealthCheck/"):
                return
            super().access(resp, req, environ, request_time)


def serve():
    ensure_typst()
    fetch_addons()
    install_addon_requirements()
    gateway_dsn, owner, keys_path, site_key = prepare()
    env = dict(os.environ, SORLEAN_DSN=gateway_dsn, SORLEAN_TRUST_PROXY=os.environ.get("SORLEAN_TRUST_PROXY", "1"),
               SORLEAN_JOBS_DSN=owner)   # the job ticker (scheduled work) runs on the owner connection, nothing else does
    workers = os.environ.get("WEB_CONCURRENCY", "2")
    if site_key:
        env["SORLEAN_SITE_KEY"] = site_key
    if keys_path:
        env.update(SORLEAN_DEMO_KEYS=keys_path, SORLEAN_PROVISION_DSN=owner)
        env.setdefault("SORLEAN_RATE_AI_DAILY", "1000/86400")   # a cost ceiling for strangers' AI use
        workers = "1"   # the setup wizard keeps its provisioning jobs in the process
    port = os.environ.get("PORT", "8080")
    say(f"starting gunicorn on port {port} with {workers} worker(s)")
    os.chdir(ROOT)
    os.execvpe(sys.executable, [sys.executable, "-m", "gunicorn", "-w", workers, "--threads", os.environ.get("SORLEAN_THREADS", "8"),
                                "-b", f"[::]:{port}", "--timeout", "120", "--access-logfile", "-", "--logger-class", "server.bootstrap.AccessLogger", "--forwarded-allow-ips", "*",
                                "server.sorlean_api:create_app()"], env)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "serve"
    if cmd == "fetch-typst":
        fetch_typst()
    elif cmd == "prepare":
        prepare()
    elif cmd == "demo-media":   # local demos (demo.sh): DATABASE_URL is the owner connection
        import psycopg
        with psycopg.connect(os.environ["DATABASE_URL"], autocommit=True) as c:
            attach_demo_media(c)
    elif cmd == "serve":
        serve()
    else:
        sys.exit(__doc__)
