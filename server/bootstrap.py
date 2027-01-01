"""Start-up for hosted deployments (Railway, or any platform that gives a container a PostgreSQL URL).

    python server/bootstrap.py fetch-typst   build step: the pinned PDF engine (same binary and checksums as tools/get-typst.sh)
    python server/bootstrap.py prepare       load the schema when the database is empty, set the gateway's password,
                                             create the first company and administrator (or load the demo and its images)
    python server/bootstrap.py demo-media    attach the demo's images (demo/media) to a demo database (DATABASE_URL)
    python server/bootstrap.py migrate       apply pending migrations (migrations/) to DATABASE_URL; --check only reports
    python server/bootstrap.py manifest      write migrations/schema.json from a freshly loaded DATABASE_URL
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
    SORLEAN_DOMAINS            the business domains to keep switched on, by code and separated by commas (sales,crm), set
                               once with the first company (core.domain_keep adds what they need); without it every domain
                               is on. Later changes are made on the Domains screen or with the core.domain_* actions.
    SORLEAN_SEED_DEMO=1        load the Northwind demo (demo/seed.sql) instead of an empty company. A demo database
                               is reloaded from scratch when the SQL files change; any other database is migrated.
    SORLEAN_AUTO_MIGRATE=0     refuse to start while migrations are pending, instead of applying them (default 1)
    SORLEAN_ADOPT_BASELINE=1   adopt a database loaded before the migration ledger even though its schema differs from
                               the baseline's (only after checking the differences the refusal lists)
    SORLEAN_PUBLIC_DEMO=1      with the demo: the sign-in page offers the demo users and the setup wizard provisions
                               visitor companies. Anyone who reaches the site can sign in, so use it for showcases only.
    SORLEAN_PUBLIC_SITE=1      serve sorlean.com's own pages (landing, pages for companies, prompt library, contact form, sitemap);
                               default 1 with a demo (SORLEAN_PUBLIC_DEMO=1 or demo keys), else 0: a company's installation sends / to /app/
    SORLEAN_STOREFRONT_HOST    host name of the public storefront (e.g. shop.example.com), served by this same service: requests
                               for that host get the storefront, all others the API and client. Needs a web.site with a public user.
    SORLEAN_SITE_ID            the web.site the storefront shows (default 1)
    SORLEAN_JOBS_EVERY         seconds between runs of core.run_due_jobs() on the owner connection (default 600; 0 = off)
    SORLEAN_RATE_AI_DAILY      AI requests per day for the whole server, e.g. 1000/86400 (default for a public demo: 1000/86400)
    WEB_CONCURRENCY            gunicorn workers (default 2; always 1 for a public demo, whose wizard jobs live in memory)
    PORT                       port to listen on (Railway sets it)
    SORLEAN_TRUST_PROXY        1 to take the client address from X-Forwarded-For (rate limits); default 1 on Railway
                               (RAILWAY_ENVIRONMENT_ID is set), 0 elsewhere. An explicit value always wins.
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
    it (server/sorlean_api.py, load_addons). A repository whose add-ons sit in its own addons/ folder installs each of them. SORLEAN_ADDONS_TOKEN reads private repositories (a fine-grained token with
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
            inner = os.path.join(dest, "addons")
            if os.path.isdir(inner) and not os.path.isdir(os.path.join(dest, "migrations")) and not os.path.isfile(os.path.join(dest, "addon.py")):
                # a repository that holds several add-ons (the layout of a client's own repository): each becomes addons/<its name>/
                found = sorted(n for n in os.listdir(inner) if os.path.isdir(os.path.join(inner, n)) and re.fullmatch(r"[a-z][a-z0-9_]*", n))
                for n in found:
                    shutil.rmtree(os.path.join(ROOT, "addons", n), ignore_errors=True)
                    shutil.move(os.path.join(inner, n), os.path.join(ROOT, "addons", n))
                shutil.rmtree(dest, ignore_errors=True)
                say(f"add-ons {', '.join(found) or 'none'} installed from {repo}" + (f"@{ref}" if ref else ""))
                continue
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


# ------------------------------------------------------------------ migrations
# sql/ always describes the current schema, and a fresh database is loaded from it. An existing database moves forward
# through migrations/NNNN_<what>.sql, each the change from the previous version to the next. public.sorlean_migration is
# the ledger: one row per migration applied, with the file's checksum. A database loaded before the ledger existed is
# adopted at version 0 when its schema is the baseline's (migrations/baseline.json). All pending migrations run in ONE
# transaction, followed by core.apply_conventions(); before committing, the resulting schema is compared with the one a
# fresh load gives (migrations/schema.json). Any error or difference rolls everything back: the database is either
# upgraded to exactly the current schema or left as it was.
MIGRATIONS = os.path.join(ROOT, "migrations")
MIN_SERVER = 150000          # security_invoker views
LEDGER_DDL = """create table if not exists public.sorlean_migration (
  version     int primary key,
  name        text not null,
  checksum    text not null,
  applied_at  timestamptz not null default now(),
  applied_by  text not null default current_user,
  mode        text not null check (mode in ('fresh','baseline','upgrade'))
)"""


class UpgradeError(Exception):
    pass


def migration_files(folder=MIGRATIONS):
    """[(version, name, path, checksum)] in order. Names are NNNN_<words>.sql; versions start at 1 with no gaps."""
    out = []
    for path in sorted(glob.glob(os.path.join(folder, "*.sql"))):
        m = re.fullmatch(r"(\d{4})_([a-z0-9_]+)\.sql", os.path.basename(path))
        if not m:
            raise UpgradeError(f"{os.path.relpath(path, ROOT)}: migration files are named NNNN_<words>.sql")
        out.append((int(m.group(1)), m.group(2), path, hashlib.sha256(open(path, "rb").read()).hexdigest()))
    for i, (v, *_rest) in enumerate(out, 1):
        if v != i:
            raise UpgradeError(f"migration versions must run 1, 2, 3 ... without gaps: expected {i:04d}, found {v:04d}")
    return out


MANIFEST_SQL = r"""
with s as (select oid, nspname from pg_namespace where nspname = any(%(schemas)s)),
ext as (select objid from pg_depend where deptype = 'e'),
rel as (select c.oid, s.nspname || '.' || c.relname as name, c.relkind from pg_class c join s on s.oid = c.relnamespace
         where c.relkind in ('r', 'v', 'm', 'p') and c.oid not in (select objid from ext)),
items as (
  select 'rel:' || name as k, relkind::text || ' ' || left(md5(coalesce(obj_description(oid, 'pg_class'), '')), 12) as v, false as strict from rel
  union all
  select 'col:' || r.name, string_agg(a.attname || ' ' || format_type(a.atttypid, a.atttypmod) || case when a.attnotnull then ' !' else '' end
                                      || ' ' || left(md5(coalesce(col_description(r.oid, a.attnum), '')), 8), ', ' order by a.attnum), false
    from rel r join pg_attribute a on a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped group by r.name
  union all
  select 'view:' || name, left(md5(pg_get_viewdef(oid)), 12), true from rel where relkind in ('v', 'm')
  union all
  select 'fn:' || s.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')',
         p.prokind::text || p.provolatile::text || case when p.prosecdef then ' definer ' else ' invoker ' end || left(md5(p.prosrc), 12)
         || ' ' || left(md5(coalesce(obj_description(p.oid, 'pg_proc'), '')), 12), false
    from pg_proc p join s on s.oid = p.pronamespace where p.oid not in (select objid from ext)
  union all
  select 'con:' || r.name || '.' || k.conname, k.contype::text, false from pg_constraint k join rel r on r.oid = k.conrelid
  union all
  select 'con:' || r.name || '.' || k.conname, left(md5(pg_get_constraintdef(k.oid)), 12), true from pg_constraint k join rel r on r.oid = k.conrelid
  union all
  select 'idx:' || s.nspname || '.' || i.relname, 'i', false
    from pg_index x join pg_class i on i.oid = x.indexrelid join s on s.oid = i.relnamespace where i.oid not in (select objid from ext)
  union all
  select 'idx:' || s.nspname || '.' || i.relname, left(md5(pg_get_indexdef(i.oid)), 12), true
    from pg_index x join pg_class i on i.oid = x.indexrelid join s on s.oid = i.relnamespace where i.oid not in (select objid from ext)
  union all   -- a custom field being promoted carries a trigger ab_promote_<key> until its values have moved
  select 'trg:' || r.name || '.' || t.tgname, 't', false from pg_trigger t join rel r on r.oid = t.tgrelid
   where not t.tgisinternal and t.tgname not like 'ab\_promote\_%%'
  union all
  select 'trg:' || r.name || '.' || t.tgname, left(md5(pg_get_triggerdef(t.oid)), 12), true from pg_trigger t join rel r on r.oid = t.tgrelid
   where not t.tgisinternal and t.tgname not like 'ab\_promote\_%%'
  union all
  select 'pol:' || r.name || '.' || p.polname, 'p', false from pg_policy p join rel r on r.oid = p.polrelid
  union all
  select 'pol:' || r.name || '.' || p.polname, left(md5(coalesce(pg_get_expr(p.polqual, p.polrelid), '') || '|' || coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '')), 12), true
    from pg_policy p join rel r on r.oid = p.polrelid
  union all
  select 'type:' || s.nspname || '.' || t.typname, t.typtype::text, false
    from pg_type t join s on s.oid = t.typnamespace where t.typtype in ('d', 'e') and t.oid not in (select objid from ext)
)
select k, v, strict from items
"""


def manifest(conn):
    """What the schema is made of, as {"pg_major", "objects", "strict"}: relations, columns in order with their types and
    comments, functions with their bodies and comments, constraints, indexes, triggers, policies and types of the SORlean
    schemas. "objects" holds what every PostgreSQL version prints alike; "strict" holds definitions PostgreSQL deparses
    (constraints, indexes, views, policies), compared only between servers of the same major version."""
    path = conn.execute("select current_setting('search_path')").fetchone()[0]
    with conn.transaction():
        conn.execute("select set_config('search_path', 'pg_catalog', true)")   # every type and function name comes out schema-qualified
        rows = conn.execute(MANIFEST_SQL, {"schemas": SCHEMAS}).fetchall()
        conn.execute("select set_config('search_path', %s, true)", (path,))   # inside an upgrade, the migrations that follow keep theirs
    major = conn.execute("select current_setting('server_version_num')::int / 10000").fetchone()[0]
    return {"pg_major": major,
            "objects": dict(sorted((k, v) for k, v, strict in rows if not strict)),
            "strict": dict(sorted((k, v) for k, v, strict in rows if strict))}


def write_manifest(data, path):
    """One object per line, so a schema change reads as a short diff."""
    with open(path, "w", encoding="utf-8") as f:
        f.write('{"pg_major": %d,\n' % data["pg_major"])
        for part in ("objects", "strict"):
            f.write(f' "{part}": {{\n' + ",\n".join(f"  {json.dumps(k)}: {json.dumps(v)}" for k, v in data[part].items())
                    + ("\n },\n" if part == "objects" else "\n }\n"))
        f.write("}\n")


def manifest_diff(expected, actual):
    """(errors, notes) between the expected and the actual schema. Missing or different objects are errors. Columns may
    only be appended (a custom field promoted to a column by core.custom_field_promote); other extra objects are notes."""
    errors, notes = [], []
    parts = [("objects", True)] + ([("strict", True)] if expected["pg_major"] == actual["pg_major"] else [])
    for part, _ in parts:
        exp, act = expected[part], actual[part]
        for k, v in exp.items():
            if k not in act:
                errors.append(f"missing {k}")
            elif act[k] != v:
                if k.startswith("col:") and act[k].startswith(v + ", "):
                    notes.append(f"extra columns on {k[4:]} (promoted custom fields?): {act[k][len(v) + 2:].split(' ')[0]} ...")
                else:
                    errors.append(f"different {k}" + (f": expected [{v}], found [{act[k]}]" if k.startswith("col:") else ""))
        for k in act.keys() - exp.keys():
            notes.append(f"extra {k}")
    if expected["pg_major"] != actual["pg_major"]:
        notes.append(f"server is PostgreSQL {actual['pg_major']}, the manifest was made on {expected['pg_major']}: "
                     "constraint, index, view and policy definitions were compared by name only")
    return errors, sorted(notes)


def upgrade_plan(conn, folder=MIGRATIONS):
    """Preflight: what an upgrade would do, without changing anything. Returns {state, version, target, pending,
    problems}. state is current | pending | adopt | blocked | empty. Problems block the upgrade."""
    files = migration_files(folder)
    target = files[-1][0] if files else 0
    problems = []
    server = conn.execute("select current_setting('server_version_num')::int").fetchone()[0]
    if server < MIN_SERVER:
        problems.append(f"PostgreSQL {server // 10000} is too old: SORlean needs {MIN_SERVER // 10000} or later")
    if not conn.execute("select to_regclass('core.company') is not null").fetchone()[0]:
        return {"state": "empty", "version": None, "target": target, "pending": [], "problems": problems}
    if not conn.execute("select to_regclass('public.sorlean_migration') is not null").fetchone()[0]:
        state, version, pending = "adopt", 0, [f[:2] for f in files]
    else:
        applied = {v: (n, c) for v, n, c in conn.execute("select version, name, checksum from public.sorlean_migration where version > 0")}
        version = max(applied, default=0)
        known = {v: (n, c) for v, n, _, c in files}
        for v, (n, c) in sorted(applied.items()):
            if v not in known:
                problems.append(f"migration {v:04d}_{n} was applied by a newer SORlean than this one: deploy that version again, "
                                "or restore the backup taken before it (see /docs/upgrades)")
            elif known[v][1] != c:
                problems.append(f"migrations/{v:04d}_{known[v][0]}.sql changed after it was applied here: a migration is never edited once "
                                "released; restore the file and add a new migration for the change")
        pending = [(v, n) for v, n, _, _ in files if v not in applied]
        if any(v < version for v, _ in pending):
            problems.append("migrations are missing below the database's version: " + ", ".join(f"{v:04d}" for v, _ in pending if v < version))
        state = "pending" if pending else "current"
    for ext in ("citext", "pg_trgm", "btree_gist", "pgcrypto", "unaccent"):
        if not conn.execute("select exists (select 1 from pg_available_extensions where name = %s)", (ext,)).fetchone()[0]:
            problems.append(f"extension {ext} is not available on this server")
    return {"state": "blocked" if problems else state, "version": version, "target": target, "pending": pending, "problems": problems}


def stamp_fresh(conn, folder=MIGRATIONS):
    """A database just loaded from sql/ already has every migration's effect: record them all."""
    conn.execute(LEDGER_DDL)
    for v, n, _, c in migration_files(folder):
        conn.execute("insert into public.sorlean_migration (version, name, checksum, mode) values (%s, %s, %s, 'fresh') "
                     "on conflict (version) do nothing", (v, n, c))


def migrate(conn, folder=MIGRATIONS, expected=None, lock_timeout="10s", adopt_any=False):
    """Apply every pending migration in one transaction, then core.apply_conventions(), then check the schema against
    `expected` (default migrations/schema.json) before committing. Raises UpgradeError, having changed nothing, when a
    preflight check fails, a migration fails or the result differs from a fresh install. Returns the plan carried out."""
    import psycopg
    plan = upgrade_plan(conn, folder)
    if plan["state"] == "blocked":
        raise UpgradeError("upgrade blocked:\n  " + "\n  ".join(plan["problems"]))
    if plan["state"] in ("current", "empty"):
        return plan
    if expected is None:
        expected = json.load(open(os.path.join(folder, "schema.json"), encoding="utf-8"))
    files = {v: (n, p, c) for v, n, p, c in migration_files(folder)}
    try:
        with conn.transaction():
            conn.execute("select set_config('app.user_id', '', true), set_config('app.company_ids', '', true)")   # maintenance mode
            conn.execute("select set_config('app.action', 'on', true)")   # a migration's own data fills pass the action-only guards, whoever owns the database
            conn.execute("select set_config('lock_timeout', %s, true)", (lock_timeout,))
            conn.execute("""select set_config('search_path', '"$user", public', true)""")   # as psql loads sql/ on a fresh install
            if plan["state"] == "adopt":
                baseline = json.load(open(os.path.join(folder, "baseline.json"), encoding="utf-8"))
                errors, _ = manifest_diff(baseline, manifest(conn))
                if errors and not adopt_any:
                    raise UpgradeError("this database has no migration ledger and its schema is not the baseline's, so it cannot be "
                                       f"upgraded safely ({len(errors)} differences, first: {errors[0]}). Load a fresh database and move the "
                                       "data, or set SORLEAN_ADOPT_BASELINE=1 if you have checked the differences yourself.")
                conn.execute(LEDGER_DDL)
                conn.execute("insert into public.sorlean_migration (version, name, checksum, mode) values (0, 'baseline', '', 'baseline')")
            for v, _ in plan["pending"]:
                n, path, c = files[v]
                try:
                    conn.execute(open(path, encoding="utf-8").read())
                except psycopg.errors.LockNotAvailable:
                    raise
                except Exception as e:
                    raise UpgradeError(f"migration {v:04d}_{n} failed: {type(e).__name__}: {str(e).strip().splitlines()[0] if str(e) else ''}") from e
                conn.execute("insert into public.sorlean_migration (version, name, checksum, mode) values (%s, %s, %s, 'upgrade')", (v, n, c))
            try:
                conn.execute("select core.apply_conventions()")
            except psycopg.errors.LockNotAvailable:
                raise
            except psycopg.Error as e:
                raise UpgradeError(f"core.apply_conventions() refused the migrated schema: {str(e).strip().splitlines()[0]}") from e
            errors, notes = manifest_diff(expected, manifest(conn))
            if errors:
                raise UpgradeError(f"after the migrations the schema differs from a fresh install ({len(errors)} differences), so nothing "
                                   "was changed:\n  " + "\n  ".join(errors[:20]) + ("\n  ..." if len(errors) > 20 else ""))
            plan["notes"] = notes
    except psycopg.errors.LockNotAvailable as e:
        raise UpgradeError(f"a table stayed locked by other sessions for over {lock_timeout}, so nothing was changed: retry when traffic is lower "
                           "or stop the other services first") from e
    return plan


ADDON_LEDGER_DDL = """create table if not exists public.sorlean_addon_migration (
  addon       text not null,
  version     int not null,
  name        text not null,
  checksum    text not null,
  applied_at  timestamptz not null default now(),
  primary key (addon, version)
)"""


def migrate_addon(conn, addon, folder):
    """An add-on's own migrations (addons/<name>/migrations/NNNN_<words>.sql), after SORlean's: the same rules (in order,
    never edited once applied, all pending ones in one transaction), recorded per add-on. An add-on keeps to its own
    schema and uses SORlean only through its public surface (tables, actions, events, core.hook rows), so a SORlean
    upgrade leaves it working. An add-on that altered one of SORlean's objects would make the next SORlean upgrade
    refuse (its schema check finds the object changed). Returns the versions applied."""
    files = migration_files(folder)
    conn.execute(ADDON_LEDGER_DDL)
    applied = dict(conn.execute("select version, checksum from public.sorlean_addon_migration where addon = %s", (addon,)).fetchall())
    known = {v: c for v, _, _, c in files}
    for v, c in applied.items():
        if v not in known:
            raise UpgradeError(f"add-on {addon}: migration {v:04d} was applied by a newer version of the add-on")
        if known[v] != c:
            raise UpgradeError(f"add-on {addon}: migration {v:04d} changed after it was applied")
    pending = [f for f in files if f[0] not in applied]
    if pending:
        with conn.transaction():
            conn.execute("select set_config('app.user_id', '', true), set_config('app.company_ids', '', true)")   # maintenance mode
            conn.execute("select set_config('app.action', 'on', true)")   # a migration's own data fills pass the action-only guards, whoever owns the database
            for v, n, path, c in pending:
                try:
                    conn.execute(open(path, encoding="utf-8").read())
                except Exception as e:
                    raise UpgradeError(f"add-on {addon}: migration {v:04d}_{n} failed: {type(e).__name__}: {str(e).strip().splitlines()[0] if str(e) else ''}") from e
                conn.execute("insert into public.sorlean_addon_migration (addon, version, name, checksum) values (%s, %s, %s, %s)", (addon, v, n, c))
    return [v for v, *_ in pending]


def upgrade(conn):
    """prepare, on a database that holds a schema already: apply the pending migrations (SORLEAN_AUTO_MIGRATE=0 refuses to
    start instead, for operators who upgrade by hand with `bootstrap.py migrate` after a backup)."""
    plan = upgrade_plan(conn)
    if plan["state"] == "current":
        return
    if plan["state"] == "blocked":
        fail("the database cannot be upgraded:\n  " + "\n  ".join(plan["problems"]))
    steps = ", ".join(f"{v:04d}_{n}" for v, n in plan["pending"])
    if os.environ.get("SORLEAN_AUTO_MIGRATE", "1").strip().lower() in ("0", "false", "no", "off"):
        fail(f"the database is at version {plan['version']} and this SORlean needs {plan['target']} ({steps}). SORLEAN_AUTO_MIGRATE=0: "
             "take a backup, then run `python server/bootstrap.py migrate` (see /docs/upgrades)")
    say(f"upgrading the database from version {plan['version']} to {plan['target']}" + (" (adopting the pre-ledger baseline)" if plan["state"] == "adopt" else "")
        + f": {steps}")
    try:
        done = migrate(conn, adopt_any=flag("SORLEAN_ADOPT_BASELINE"))
    except UpgradeError as e:
        fail(f"upgrade failed, nothing was changed: {e}")
    for n in done.get("notes", []):
        say(f"note: {n}")
    say(f"database upgraded to version {done['target']}")


def drop_schema(conn):
    """Demo databases only: remove every SORlean schema and the profile roles left without privileges. An add-on that
    ships sample data (addons/<name>/demo.sql) keeps its tables in the schema of its name: that schema goes too, and its
    migrations are applied again on the reloaded schema. Every other add-on's schema is left alone."""
    for path in sorted(glob.glob(os.path.join(ROOT, "addons", "*", "demo.sql"))):
        name = os.path.basename(os.path.dirname(path))
        if re.fullmatch(r"[a-z][a-z0-9_]*", name) and name not in SCHEMAS and name != "public":
            conn.execute(f'drop schema if exists "{name}" cascade')
            if conn.execute("select to_regclass('public.sorlean_addon_migration') is not null").fetchone()[0]:
                conn.execute("delete from public.sorlean_addon_migration where addon = %s", (name,))
    for s in SCHEMAS:
        conn.execute(f'drop schema if exists "{s}" cascade')
    roles = conn.execute("select rolname from pg_roles r where rolname like 'erp\\_api\\_%' "
                         "and not exists (select 1 from pg_shdepend d where d.refobjid = r.oid)").fetchall()
    for (r,) in roles:
        conn.execute(f'drop role if exists "{r}"')
    conn.execute("drop table if exists public.sorlean_install, public.sorlean_migration")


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


def seed_addons(conn):
    """Demo only: each add-on's own sample company (addons/<name>/demo.sql), after its migrations. The file is written to
    run on every start and add nothing the second time. Runs as the owner, in maintenance mode, one transaction each."""
    for path in sorted(glob.glob(os.path.join(ROOT, "addons", "*", "demo.sql"))):
        with conn.transaction():
            conn.execute("select set_config('app.user_id', '', true), set_config('app.company_ids', '', true)")
            conn.execute("select set_config('app.action', 'on', true)")
            conn.execute(open(path, encoding="utf-8").read())
        say(f"add-on {os.path.basename(os.path.dirname(path))}: demo data ready")


def showcase_entries():
    """What each add-on says about itself for the showcase (addons/<name>/showcase.json), in name order."""
    out = []
    for path in sorted(glob.glob(os.path.join(ROOT, "addons", "*", "showcase.json"))):
        entry = json.load(open(path, encoding="utf-8"))
        entry["slug"] = os.path.basename(os.path.dirname(path))
        out.append(entry)
    return out


def showcase_seats(conn):
    """Demo only: a fresh key for each seat an add-on's showcase.json names, for GET /demo/users?showcase=<name>."""
    out = []
    for entry in showcase_entries():
        for seat in entry.get("seats", []):
            row = conn.execute("select json_build_object('login', u.login, 'name', p.name, 'kind', u.kind, 'roles', "
                               "(select json_agg(r.code order by r.code) from core.user_role ur join core.role r on r.id = ur.role_id where ur.user_id = u.id), "
                               "'key', core.api_key_create(u.id, 'demo')) from core.app_user u join core.party p on p.id = u.party_id "
                               "where u.login = %s and u.active", (seat["login"],)).fetchone()
            if row:
                out.append(dict(row[0], description=seat.get("description", ""), showcase=entry["slug"]))
    return out


def first_company(conn, admin_key):
    """An empty install: the first company with its localisation pack, and an administrator holding SORLEAN_ADMIN_KEY."""
    import psycopg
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
    wanted = [c for c in re.split(r"[\s,]+", os.environ.get("SORLEAN_DOMAINS", "").strip().lower()) if c]
    if wanted:
        try:
            with conn.transaction():
                conn.execute("select set_config('app.user_id', '', true), set_config('app.company_ids', '', true)")   # maintenance mode
                kept = conn.execute("select core.domain_keep(%s)", (wanted,)).fetchone()[0]
            say(f"domains switched on: {', '.join(kept['active'])}; switched off: {', '.join(kept['deactivated']) or 'none'}")
        except psycopg.Error as e:   # an unknown code: the company stands with every domain on, and the log says which codes exist
            say(f"SORLEAN_DOMAINS was left aside, every domain is on: {str(e).strip().splitlines()[0]}"
                + (f" ({e.diag.message_hint})" if e.diag.message_hint else ""))


def demo_keys(conn, path):
    """Public demo: fresh keys for the demo users, handed out by GET /demo/users (the previous start's keys are revoked)."""
    with conn.transaction():
        conn.execute("delete from core.credential where kind = 'api_key' and name = 'demo'")
        rows = conn.execute(open(os.path.join(ROOT, "demo.sh"), encoding="utf-8").read().split("<<'SQL' || exit 1\n", 1)[1].split("\nSQL\n", 1)[0]).fetchone()
        seats = rows[0] + showcase_seats(conn)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(seats, f)
    say(f"demo sign-in list ready ({len(seats)} users)")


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
            if loaded and stored != current and demo:
                say("the SQL files changed since this demo database was loaded: reloading it from scratch")
                drop_schema(conn)
                loaded = False
            if loaded:
                upgrade(conn)
                if stored is not None:
                    conn.execute("update public.sorlean_install set sql_hash = %s", (current,))
            if not loaded:
                load_schema(conn)
                stamp_fresh(conn)
                if demo:
                    seed_demo(conn)
                conn.execute("create table if not exists public.sorlean_install (sql_hash text not null, mode text not null, "
                             "loaded_at timestamptz not null default now())")
                conn.execute("delete from public.sorlean_install")
                conn.execute("insert into public.sorlean_install (sql_hash, mode) values (%s, %s)", (current, "demo" if demo else "empty"))
            conn.execute(S.SQL("alter role erp_gateway password {}").format(S.Literal(gw_pass)))
            for folder in sorted(glob.glob(os.path.join(ROOT, "addons", "*", "migrations"))):   # add-ons' versioned schema, after SORlean's
                addon = os.path.basename(os.path.dirname(folder))
                try:
                    done = migrate_addon(conn, addon, folder)
                except UpgradeError as e:
                    fail(f"{e}; nothing of it was changed")
                if done:
                    say(f"add-on {addon}: migrations {', '.join(f'{v:04d}' for v in done)} applied")
            for path in sorted(glob.glob(os.path.join(ROOT, "addons", "*", "prepare.sql"))):   # add-ons' own tables, run on every start
                conn.execute(open(path, encoding="utf-8").read())
            # the add-on schemas SORlean secures follow its conventions as they are in this version
            for schema in conn.execute("select unnest(core.extension_schemas())").fetchall():
                try:
                    conn.execute("select core.apply_extension_conventions(%s)", (schema[0],))
                except psycopg.Error as e:
                    say(f"add-on schema {schema[0]}: its conventions were not applied again ({str(e).splitlines()[0]}); "
                        f"end its next migration with select core.apply_extension_conventions('{schema[0]}')")
            if demo:
                attach_demo_media(conn)
                seed_addons(conn)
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


def instance_spec(owner):
    """The contract this installation serves: SORlean's own (openapi/), or, when add-ons keep schemas secured by
    core.apply_extension_conventions, one generated now with those schemas as domains, so /openapi.json, the web
    client's screens and the MCP tools cover them. Returns the path of the spec to serve, or None for SORlean's own."""
    import psycopg
    from psycopg.conninfo import conninfo_to_dict
    if os.environ.get("SORLEAN_SPEC"):
        return None
    with psycopg.connect(owner, autocommit=True) as conn:
        schemas = conn.execute("select core.extension_schemas()").fetchone()[0]
    if not schemas:
        return None
    out = os.environ.get("SORLEAN_SPEC_DIR") or os.path.join(os.environ.get("TMPDIR", "/tmp"), "sorlean-openapi")
    info = conninfo_to_dict(owner)
    env = dict(os.environ, SORLEAN_SPEC_EXTENSIONS="1")   # psql reads the connection from the environment
    env.update({k: str(info[v]) for k, v in (("PGHOST", "host"), ("PGPORT", "port"), ("PGUSER", "user"), ("PGPASSWORD", "password"),
                                             ("PGSSLMODE", "sslmode")) if info.get(v)})
    res = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "gen_openapi.py"), info.get("dbname") or info.get("user") or "postgres", out],
                         env=env, capture_output=True, text=True)
    if res.returncode:
        say(f"the contract with the extensions {', '.join(schemas)} could not be generated, serving SORlean's own: "
            + ((res.stderr or res.stdout).strip().splitlines() or ["no output"])[-1][:300])
        return None
    say(f"the contract covers the extensions {', '.join(schemas)}: {res.stdout.strip().splitlines()[0]}")
    return os.path.join(out, "sorlean.yaml")


def serve():
    ensure_typst()
    fetch_addons()
    install_addon_requirements()
    gateway_dsn, owner, keys_path, site_key = prepare()
    # X-Forwarded-For is believed by default only on Railway, whose edge always writes it; elsewhere a client could
    # write it itself, so it takes SORLEAN_TRUST_PROXY=1 (a proxy that sets it is in front)
    trust_proxy = os.environ.get("SORLEAN_TRUST_PROXY") or ("1" if os.environ.get("RAILWAY_ENVIRONMENT_ID") else "0")
    env = dict(os.environ, SORLEAN_DSN=gateway_dsn, SORLEAN_TRUST_PROXY=trust_proxy,
               SORLEAN_JOBS_DSN=owner)   # the job ticker (scheduled work) runs on the owner connection, nothing else does
    spec = instance_spec(owner)
    if spec:
        env["SORLEAN_SPEC"] = spec
    workers = os.environ.get("WEB_CONCURRENCY", "2")
    if site_key:
        env["SORLEAN_SITE_KEY"] = site_key
    if keys_path:
        env.update(SORLEAN_DEMO_KEYS=keys_path, SORLEAN_PROVISION_DSN=owner)
        env.setdefault("SORLEAN_RATE_AI_DAILY", "1000/86400")   # a cost ceiling for strangers' AI use
        env.setdefault("SORLEAN_ALIVE", "1")   # It Is Alive: the living company runs next to the showroom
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
    elif cmd == "migrate":   # by hand, after a backup: `migrate --check` only reports (exit 0 current, 3 pending, 1 blocked)
        import psycopg
        with psycopg.connect(os.environ.get("DATABASE_URL") or os.environ["SORLEAN_OWNER_DSN"], autocommit=True) as c:
            c.execute("select pg_advisory_lock(%s)", (LOCK,))
            p = upgrade_plan(c)
            say(f"database version {p['version']}, this SORlean {p['target']}: {p['state']}"
                + "".join(f"\n  pending {v:04d}_{n}" for v, n in p["pending"]) + "".join(f"\n  problem: {x}" for x in p["problems"]))
            if "--check" in sys.argv:
                sys.exit({"current": 0, "empty": 0, "pending": 3, "adopt": 3}.get(p["state"], 1))
            if p["state"] in ("pending", "adopt"):
                upgrade(c)
            elif p["state"] == "blocked":
                sys.exit(1)
    elif cmd == "addons":   # local demos (demo.sh): the installed add-ons' migrations on DATABASE_URL
        import psycopg
        with psycopg.connect(os.environ["DATABASE_URL"], autocommit=True) as c:
            for folder in sorted(glob.glob(os.path.join(ROOT, "addons", "*", "migrations"))):
                done = migrate_addon(c, os.path.basename(os.path.dirname(folder)), folder)
                if done:
                    say(f"add-on {os.path.basename(os.path.dirname(folder))}: migrations {', '.join(f'{v:04d}' for v in done)} applied")
            seed_addons(c)
    elif cmd == "showcase-seats":   # local demos (demo.sh): the examples' seats added to the key file it wrote
        import psycopg
        with psycopg.connect(os.environ["DATABASE_URL"], autocommit=True) as c:
            with c.transaction():
                seats = showcase_seats(c)
        keys = json.load(open(sys.argv[2], encoding="utf-8"))
        with open(sys.argv[2], "w", encoding="utf-8") as f:
            json.dump(keys + seats, f)
    elif cmd == "manifest":   # migrations/schema.json from a freshly loaded database (test.sh runs it)
        import psycopg
        with psycopg.connect(os.environ["DATABASE_URL"], autocommit=True) as c:
            write_manifest(manifest(c), sys.argv[2] if len(sys.argv) > 2 else os.path.join(MIGRATIONS, "schema.json"))
    elif cmd == "serve":
        serve()
    else:
        sys.exit(__doc__)
