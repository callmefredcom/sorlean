"""It Is Alive: a living company. A virtual team runs one demo company, one business step every 30 to 90 seconds, and
the company is reborn every day.

Each step runs as one team member, on the gateway's own pool, exactly as an API request does: core.begin_request(the
member's key), SET LOCAL ROLE erp_api, then the same INSERTs and @action functions the HTTP API maps to. Row security,
permission checks, business rules, events, hooks, workflows, webhooks and the audit trail all apply; a step the
database refuses is recorded as refused and nothing else happens. Nothing here bypasses a rule to keep the show going.

Visitors watch through the team's own seats, which are read-only showroom seats: the gateway refuses their writes.

The state lives in demo.alive_company and demo.alive_step (owner only), so every worker process knows the current
company and its seats; one process, the holder of an advisory lock, runs the team and the daily rebirth: a new company
is seeded first, visitors are moved to it, then the old one is purged whole (demo.purge_company) with its history.

    SORLEAN_ALIVE=1                   run it (needs the owner connection: SORLEAN_PROVISION_DSN or SORLEAN_JOBS_DSN)
    SORLEAN_ALIVE_EVERY=30-90         seconds between two steps (a range, or one number)
    SORLEAN_ALIVE_REBORN_AT=05:00     the time of day the company is reborn (in SORLEAN_ALIVE_TZ, default Europe/Brussels)
    SORLEAN_ALIVE_HOURS=24            instead: a fixed life in hours (tests, demos that want another rhythm)
    SORLEAN_ALIVE_VISITORS=180-360    seconds between two steps in each company a visitor created with the setup wizard
                                      (their colleagues keep working in it; 0 switches it off)

Visitors can also lend a hand (POST /demo/alive/hand: a writable seat for half an hour, the team works around them),
and register a webhook on the living company to watch its deliveries arrive (the webhook inspector, /demo/hooks/<token>).
"""
import hashlib, json, os, random, secrets, sys, threading, time, traceback
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

import psycopg
import psycopg.sql

try:
    from .worker import public_endpoint
except ImportError:
    from worker import public_endpoint

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BLUEPRINT = os.path.join(ROOT, "demo", "alive.json")
WORLD = os.path.join(ROOT, "demo", "alive-world.json")   # the office, in Bitworldkit's map format (client/public/vendor/bitworldkit)
TEAM = ["admin", "maria", "sam", "sue", "alex", "hana", "will"]   # the seeded staff who work; robo (agent) and the portal customer watch
# the team's own names: the seed's default staff are Northwind's, and the two companies sit side by side in the demo
TEAM_NAMES = {"admin": "Lena Verhoeven", "maria": "Inès Lambert", "sam": "Tom Claessens", "sue": "Noor El Idrissi", "alex": "Pieter Desmet",
              "hana": "Chloé Renard", "will": "Jonas Vandamme"}
SEAT_NOTES = {"admin": "Runs the company and buys from suppliers.", "maria": "Heads sales: confirms the orders the team quotes.",
              "sam": "Account executive: finds leads, quotes, wins customers.", "sue": "Account executive: finds leads, quotes, wins customers.",
              "alex": "Accountant: invoices, collects and pays the bills.", "hana": "HR officer: recruits and approves expenses.",
              "will": "Warehouse lead: ships, receives and runs the workshop."}
PROSPECT_NAMES = ["Vermeulen", "Dubois", "Claes", "Lambert", "Wouters", "Janssens", "Mertens", "Lefèvre", "De Smet", "Goossens", "Renard", "Maes",
                  "Hermans", "Michiels", "Desmet", "Willems", "Leroy", "Jacobs", "Martin", "Peeters"]
PROSPECT_KINDS = ["Koeriers", "Bike Rental", "Hotel", "Architecten", "Bakkerij", "Logistics", "Delivery", "Physio", "Catering", "Co-working",
                  "Bouwgroep", "Tandartsen", "Bloemen", "Studio", "Immo"]
FIRST = ["Noor", "Lucas", "Emma", "Arthur", "Louise", "Jules", "Olivia", "Victor", "Lina", "Finn", "Mila", "Elias", "Zoë", "Hugo", "Anouk", "Milan"]
LAST = ["Verstraete", "Dupont", "Van Damme", "Leclercq", "Smets", "Cools", "Bauwens", "Moreau", "Aerts", "Lemaire", "Coppens", "Segers"]
CHATTER = ["Customer asked for delivery before Friday, can we make it?", "Called them: they want the invoice to their Ghent office.",
           "Nice one! Second order from them this month.", "Stock is tight on batteries, ordering more today.",
           "Added the frame numbers to the delivery note.", "They paid early, thanks for the follow-up.",
           "Can someone double-check the discount on this one?", "Demo ride booked for next Tuesday."]


def euros(v):
    return "€" + f"{float(v or 0):,.0f}"


class Refused(Exception):
    pass


class Alive:
    def __init__(self, app, owner_dsn, wizard_cls):
        self.app, self.dsn, self.wizard_cls = app, owner_dsn, wizard_cls
        every = os.environ.get("SORLEAN_ALIVE_EVERY", "30-90").split("-")
        self.pace = (float(every[0]), float(every[-1]))
        self.hours = float(os.environ["SORLEAN_ALIVE_HOURS"]) if os.environ.get("SORLEAN_ALIVE_HOURS") else None
        self.reborn_at = os.environ.get("SORLEAN_ALIVE_REBORN_AT", "05:00")
        self.tz = ZoneInfo(os.environ.get("SORLEAN_ALIVE_TZ", "Europe/Brussels"))
        visitors = os.environ.get("SORLEAN_ALIVE_VISITORS", "180-360").split("-")
        self.visitor_pace = (float(visitors[0]), float(visitors[-1])) if float(visitors[0]) > 0 else None
        self.visitors, self.visitors_read = {}, 0.0   # company id -> {"seats": {base: seat}, "next": monotonic}
        self.housekeeping_at = 0.0
        self.state, self.seat_logins, self.guest_logins, self.read_at = None, frozenset(), frozenset(), 0.0
        self.leader_conn, self.next_at, self.birth_retry_at = None, 0.0, 0.0
        self.lock = threading.Lock()
        self.steps = self.catalogue()
        with open(BLUEPRINT, "rb") as f:
            self.blueprint = hashlib.sha256(f.read()).hexdigest()[:16]   # the alive.json this process would give birth from

    # ------------------------------------------------------------------ lifecycle
    def start(self):
        threading.Thread(target=self.loop, name="sorlean-alive", daemon=True).start()

    def loop(self):
        time.sleep(3)   # let the server finish starting
        while True:
            try:
                self.tick()
            except Exception:
                print(f"[alive] tick failed\n{traceback.format_exc()}", file=sys.stderr, flush=True)
                self.drop_leadership()
            time.sleep(2)

    def tick(self):
        now = time.monotonic()
        if now - self.read_at > 10:
            self.refresh()
        if not self.lead():
            return
        st = self.state
        # a company born from another alive.json (a deploy changed it, or the previous release, still running while the new
        # one reloaded the demo, gave birth from its own) is reborn from this one; one born minutes ago is left to settle
        stale = (st is not None and st["blueprint"] != self.blueprint and st["born_at"] < datetime.now(timezone.utc) - timedelta(minutes=3))
        if (st is None or stale or st["reborn_at"] <= datetime.now(timezone.utc)) and now >= self.birth_retry_at:
            self.rebirth()
            self.next_at = now + 5
            return
        if st is not None and now >= self.next_at:
            self.step()
            self.next_at = time.monotonic() + random.uniform(*self.pace)
        if self.visitor_pace:
            self.visitor_steps()
        if now >= self.housekeeping_at:
            self.housekeeping()
            self.housekeeping_at = now + 300

    def rebirth_time(self, born):
        """When a company born now is reborn: at the fixed time of day (the next one at least two hours away), or after
        SORLEAN_ALIVE_HOURS when that is set."""
        if self.hours:
            return born + timedelta(hours=self.hours)
        hh, mm = (int(x) for x in self.reborn_at.split(":"))
        local = born.astimezone(self.tz)
        at = local.replace(hour=hh, minute=mm, second=0, microsecond=0)
        while at <= local + timedelta(hours=2):
            at += timedelta(days=1)
        return at.astimezone(timezone.utc)

    def lead(self):
        """True when this process runs the team: it holds the advisory lock on a session of its own."""
        if self.leader_conn is not None and not self.leader_conn.closed:
            return True
        conn = psycopg.connect(self.dsn, autocommit=True)
        if conn.execute("select pg_try_advisory_lock(hashtext('sorlean.alive'))").fetchone()[0]:
            self.leader_conn = conn
            print("[alive] this process runs the living company", file=sys.stderr, flush=True)
            return True
        conn.close()
        return False

    def drop_leadership(self):
        try:
            if self.leader_conn is not None:
                self.leader_conn.close()
        except Exception:
            pass
        self.leader_conn = None

    def owner(self):
        return psycopg.connect(self.dsn)

    def refresh(self):
        """Every process: the current living company, its seats, the team's latest steps."""
        with self.owner() as conn:
            row = conn.execute("""
                select a.company_id, c.name, a.born_at, a.reborn_at, a.seats, c.settings #>> '{alive,blueprint}'
                  from demo.alive_company a join core.company c on c.id = a.company_id
                 where a.active order by a.born_at desc limit 1""").fetchone()
            guests = [r[0] for r in conn.execute("select login from demo.alive_guest where expires_at > now() and company_id = %s", (row[0] if row else 0,))]
        with self.lock:
            if row is None:
                self.state, self.seat_logins = None, frozenset()
            else:
                cid, name, born, reborn, seats, blueprint = row
                self.state = {"company_id": cid, "name": name, "born_at": born, "reborn_at": reborn, "seats": seats, "blueprint": blueprint}
                self.seat_logins = frozenset(s["login"] for s in seats)
            self.guest_logins = frozenset(guests)
            self.read_at = time.monotonic()

    def is_seat(self, login):
        """One of the team's seats: read-only (the gateway refuses its writes)."""
        return login in self.seat_logins

    def is_guest(self, login):
        """A visitor lending a hand: a writable seat in the living company, for half an hour."""
        return login in self.guest_logins

    # ------------------------------------------------------------------ birth and rebirth
    def rebirth(self):
        old = self.state["company_id"] if self.state else None
        with open(BLUEPRINT, encoding="utf-8") as f:
            raw = json.load(f)
        wiz = self.wizard_cls(self.app.dsn)
        wiz.on_event = lambda *a, **k: None
        bp, _ = wiz.validate(raw, naming=True)
        if isinstance(raw.get("story"), dict):
            bp["story"] = raw["story"]   # the company's own words (its till, projects, notes): written in this repo, not by a model
        job ={"id": "alive", "blueprint": bp, "steps": []}
        t0 = time.monotonic()
        wiz.run(job)
        if job.get("status") != "done":
            print(f"[alive] birth failed: {job.get('error')}; retrying in 10 minutes", file=sys.stderr, flush=True)
            self.birth_retry_at = time.monotonic() + 600
            return
        cid = job["result"]["company_id"]
        born = datetime.now(timezone.utc)
        reborn = self.rebirth_time(born)
        with self.owner() as conn:
            conn.execute("select set_config('app.user_id', '', false), set_config('app.company_ids', '', false)")
            for base, name in TEAM_NAMES.items():
                conn.execute("""update core.party p set name = %s from demo.users(%s) u where u.base = %s and p.id = u.party_id""", (name, cid, base))
                conn.execute("""update hr.employee e set name = %s from demo.users(%s) u where u.base = %s and e.user_id = u.user_id""", (name, cid, base))
            seats = []
            for login, base, uid, name, job_title in conn.execute("""
                    select u.login, u.base, u.user_id, p.name, j.name
                      from demo.users(%s) u join core.party p on p.id = u.party_id
                      left join hr.employee e on e.user_id = u.user_id left join hr.job j on j.id = e.job_id
                     where u.base = any(%s) order by array_position(%s, u.base::text)""", (cid, TEAM, TEAM)).fetchall():
                key = conn.execute("select core.api_key_create(%s, 'alive', %s)", (uid, reborn + timedelta(hours=2))).fetchone()[0]
                roles = [r for (r,) in conn.execute("select r.code from core.user_role ur join core.role r on r.id = ur.role_id where ur.user_id = %s order by r.code", (uid,))]
                seats.append({"login": login, "base": base, "user_id": uid, "name": name, "job": job_title, "roles": roles, "key": key, "note": SEAT_NOTES.get(base, "")})
            # the wizard's purge stays the safety net should this server stop: past the rebirth, the company is purged anyway
            conn.execute("""update core.company set settings = jsonb_set(settings, '{demo,expires_at}', to_jsonb(%s::text)) || jsonb_build_object('alive', jsonb_build_object('born_at', %s::text, 'reborn_at', %s::text, 'blueprint', %s::text))
                             where id = %s""", ((reborn + timedelta(hours=3)).isoformat(), born.isoformat(), reborn.isoformat(), self.blueprint, cid))
            conn.execute("update demo.alive_company set active = false where active")
            conn.execute("insert into demo.alive_company (company_id, born_at, reborn_at, seats) values (%s, %s, %s, %s::jsonb)", (cid, born, reborn, json.dumps(seats)))
            conn.commit()
        print(f"[alive] {job['result']['name']} born in {time.monotonic() - t0:.1f} s (company {cid}, {len(seats)} seats)", file=sys.stderr, flush=True)
        self.refresh()
        if old:
            with self.owner() as conn:
                res = conn.execute("select demo.purge_company(%s)", (old,)).fetchone()[0]
                conn.execute("delete from demo.alive_company where company_id = %s", (old,))
                conn.execute("delete from demo.alive_step where company_id = %s", (old,))
                # the newborn took a "(2)" while its predecessor lived: it gets the name back
                conn.execute("select set_config('app.user_id', '', false)")
                base = raw["company"]["name"]
                if not conn.execute("select 1 from core.company where name = %s", (base,)).fetchone():
                    conn.execute("update core.company set name = %s where id = %s", (base, cid))
                    conn.execute("update core.party set name = %s where id = (select party_id from core.company where id = %s)", (base, cid))
                conn.commit()
            print(f"[alive] previous company {old}: {res.get('status')}", file=sys.stderr, flush=True)
            self.refresh()

    # ------------------------------------------------------------------ one step
    def step(self, kind=None, target=None):
        """Runs one step of the team: a weighted pick among the steps that have something to work on. Returns the
        recorded step, or None when nothing could be done. target: another company ({company_id, seats}), else the
        living company."""
        st = target or self.state
        seats = st["seats"] if isinstance(st["seats"], dict) else {s["base"]: s for s in st["seats"]}
        pool = [s for s in self.steps if kind is None or s["kind"] == kind]
        order = []
        while pool:   # weighted order without replacement
            pick = random.choices(pool, weights=[s["weight"] for s in pool])[0]
            pool.remove(pick)
            order.append(pick)
        for s in order:
            actor = seats.get(random.choice(s["actors"]))
            if actor is None:
                continue
            try:
                out = self.act(st["company_id"], actor, s["run"], s["kind"])
            except Refused as e:
                out = {"ok": False, "text": f"{s['label']}: refused, {e}", "zone": s["zone"]}
            if out is None:
                continue   # nothing to work on: try another kind of step
            out.setdefault("ok", True)
            out.setdefault("zone", s["zone"])
            return self.record(st["company_id"], actor, s["kind"], out)
        return None

    def act(self, company_id, actor, fn, kind="step"):
        """fn(cur, ctx) inside one transaction as the actor, the way the gateway runs a request."""
        with self.app.pool.connection() as conn:
            try:
                with conn.transaction():
                    cur = conn.cursor()
                    ident = cur.execute("select core.begin_request(%s, %s::bigint[])", (actor["key"], [company_id])).fetchone()[0]
                    if not ident:
                        raise Refused("the seat's key is no longer valid")
                    cur.execute("set local role erp_api")
                    cur.execute(psycopg.sql.SQL("set local app.cause = {}").format(psycopg.sql.Literal(f"team:{kind}")))
                    if ident.get("db_role", "erp_api") != "erp_api":   # a profile role with the restricted columns this person may use, as the gateway does
                        cur.execute(psycopg.sql.SQL("set local role {}").format(psycopg.sql.Identifier(ident["db_role"])))
                    return fn(cur, {"uid": actor["user_id"], "company_id": company_id, "actor": actor})
            except psycopg.Error as e:
                if getattr(e, "sqlstate", None) in ("ERP01", "42501", "23514", "23503", "23502", "23505", "P0001"):
                    d = e.diag
                    raise Refused((d.message_primary or "the database said no").strip())
                raise

    def record(self, company_id, actor, kind, out):
        with self.owner() as conn:
            row = conn.execute("""insert into demo.alive_step (company_id, user_id, kind, ok, text, entity, entity_id, zone)
                                  values (%s, %s, %s, %s, %s, %s, %s, %s) returning id, at""",
                               (company_id, actor["user_id"], kind, out["ok"], out["text"][:300], out.get("entity"), out.get("entity_id"), out.get("zone"))).fetchone()
            conn.commit()
        return {"id": row[0], "at": row[1].isoformat(), "user_id": actor["user_id"], "kind": kind, **out}

    # ------------------------------------------------------------------ what visitors read
    def status(self, limit=30):
        """The company, its team with their latest step, today's counts and the latest steps; cached two seconds, since
        every open page and office polls it."""
        cached = getattr(self, "_status", None)
        if cached and time.monotonic() - cached[0] < 2:
            return cached[1]
        out = self._status_now(limit)
        self._status = (time.monotonic(), out)
        return out

    def _status_now(self, limit):
        st = self.state
        if st is None:
            return {"running": False, "pace": list(self.pace)}
        with self.owner() as conn:
            rows = conn.execute("""select id, at, user_id, kind, ok, text, entity, entity_id, zone from demo.alive_step
                                    where company_id = %s order by id desc limit %s""", (st["company_id"], limit)).fetchall()
            counts = conn.execute("""select kind, count(*) from demo.alive_step where company_id = %s and ok and at >= date_trunc('day', now()) group by kind""",
                                  (st["company_id"],)).fetchall()
        steps = [{"id": r[0], "at": r[1].isoformat(), "user_id": r[2], "kind": r[3], "ok": r[4], "text": r[5], "entity": r[6], "entity_id": r[7], "zone": r[8]} for r in rows]
        last = {}
        for s in steps:
            last.setdefault(s["user_id"], s)
        team = [{"login": s["login"], "base": s["base"], "user_id": s["user_id"], "name": s["name"], "job": s["job"], "roles": s["roles"], "note": s["note"],
                 "last": last.get(s["user_id"])} for s in st["seats"]]
        return {"running": True, "company": {"id": st["company_id"], "name": st["name"]}, "born_at": st["born_at"].isoformat(),
                "reborn_at": st["reborn_at"].isoformat(), "pace": list(self.pace), "team": team, "steps": steps, "today": dict(counts)}

    # ------------------------------------------------------------------ visitors' own companies
    def visitor_steps(self):
        """The colleagues of a visitor's company (setup wizard) keep working in it, slowly: everyone but the
        administrator, whose seat is the visitor's."""
        now = time.monotonic()
        if now - self.visitors_read > 60:
            self.visitors_read = now
            with self.owner() as conn:
                ids = {r[0] for r in conn.execute("""
                    select c.id from core.company c where c.active and c.settings ? 'demo' and not c.settings ? 'alive'
                       and (c.settings #>> '{demo,expires_at}')::timestamptz > now() and coalesce(c.settings #>> '{demo,alive}', 'true') <> 'false'""")}
            for cid in list(self.visitors):
                if cid not in ids:
                    del self.visitors[cid]
            for cid in ids - set(self.visitors):
                self.visitors[cid] = {"seats": None, "next": now + random.uniform(20, 60)}
        for cid, v in list(self.visitors.items()):
            if now < v["next"]:
                continue
            v["next"] = now + random.uniform(*self.visitor_pace)
            try:
                if v["seats"] is None:
                    v["seats"] = self.visitor_seats(cid)
                self.step(target={"company_id": cid, "seats": v["seats"]})
            except Exception:
                print(f"[alive] step in visitor company {cid} failed\n{traceback.format_exc()}", file=sys.stderr, flush=True)

    def visitor_seats(self, cid):
        """Keys for a visitor company's colleagues, minted once and expiring with the company."""
        with self.owner() as conn:
            conn.execute("select set_config('app.user_id', '', false), set_config('app.company_ids', '', false)")
            expires = conn.execute("select (settings #>> '{demo,expires_at}')::timestamptz from core.company where id = %s", (cid,)).fetchone()[0]
            seats = {}
            for base, uid in conn.execute("select u.base, u.user_id from demo.users(%s) u where u.base = any(%s) and u.base <> 'admin'", (cid, TEAM)).fetchall():
                key = conn.execute("select core.api_key_create(%s, 'colleague', %s)", (uid, expires)).fetchone()[0]
                seats[base] = {"base": base, "user_id": uid, "key": key}
            conn.commit()
        return seats

    # ------------------------------------------------------------------ lending a hand
    def lend_hand(self):
        """A writable seat in the living company for half an hour: sales, billing and warehouse rights, so the visitor
        can confirm a quotation, ship it or record a payment, and watch the team carry on from there."""
        st = self.state
        if st is None:
            return None
        with self.owner() as conn:
            conn.execute("select set_config('app.user_id', '', false), set_config('app.company_ids', '', false)")
            cid = st["company_id"]
            n = conn.execute("select count(*) from demo.alive_guest where company_id = %s", (cid,)).fetchone()[0]
            if n >= 500:
                return None
            prefix = conn.execute("select settings #>> '{demo,logins_prefix}' from core.company where id = %s", (cid,)).fetchone()[0] or "alive_"
            login = f"{prefix}guest{n + 1}_{secrets.token_hex(2)}"
            name = f"Guest helper {n + 1}"
            party = conn.execute("insert into core.party (name, kind, company_id) values (%s, 'person', %s) returning id", (name, cid)).fetchone()[0]
            uid = conn.execute("""insert into core.app_user (login, party_id, kind, company_id, notification_channel) values (%s, %s, 'internal', %s, 'inbox') returning id""",
                               (login, party, cid)).fetchone()[0]
            conn.execute("insert into core.user_company (user_id, company_id) values (%s, %s)", (uid, cid))
            conn.execute("insert into core.user_role (user_id, role_id) select %s, id from core.role where code in ('employee', 'sales_manager', 'billing', 'inventory_user')", (uid,))
            expires = datetime.now(timezone.utc) + timedelta(minutes=30)
            key = conn.execute("select core.api_key_create(%s, 'guest', %s)", (uid, expires)).fetchone()[0]
            conn.execute("insert into demo.alive_guest (user_id, company_id, login, expires_at) values (%s, %s, %s, %s)", (uid, cid, login, expires))
            conn.commit()
        with self.lock:
            self.guest_logins = self.guest_logins | {login}
        return {"login": login, "name": name, "key": key, "expires_at": expires.isoformat(), "user_id": uid}

    # ------------------------------------------------------------------ the webhook inspector
    INSPECT_TOPICS = {"sales.%": "Sales", "accounting.%": "Accounting", "inventory.%": "Warehouse", "mfg.%": "Workshop", "hr.%": "HR", "%": "Everything"}

    def inspector_create(self, topic, base_url, own_url=None):
        """A webhook on the living company for half an hour, delivering to this server's inspector, or to the visitor's
        own address (own_url: an http(s) address on the public internet, as the worker requires of every webhook)."""
        st = self.state
        if st is None or topic not in self.INSPECT_TOPICS:
            return None
        token, secret = secrets.token_urlsafe(18), secrets.token_hex(16)
        url = own_url or f"{base_url.rstrip('/')}/demo/hooks/{token}"
        expires = datetime.now(timezone.utc) + timedelta(minutes=30)
        with self.owner() as conn:
            conn.execute("select set_config('app.user_id', '', false), set_config('app.company_ids', %s, false)", (str(st["company_id"]),))
            if conn.execute("select count(*) from demo.webhook_inspector where expires_at > now()").fetchone()[0] >= 50:
                return None
            wid = conn.execute("""insert into core.webhook (name, topic_pattern, url, secret, company_id) values (%s, %s, %s, %s, %s) returning id""",
                               (f"Inspector {token[:6]}", topic, url, secret, st["company_id"])).fetchone()[0]
            conn.execute("insert into demo.webhook_inspector (token, company_id, webhook_id, topic_pattern, expires_at) values (%s, %s, %s, %s, %s)",
                         (token, st["company_id"], wid, topic, expires))
            conn.commit()
        return {"token": token, "url": url, "secret": secret, "topic": topic, "expires_at": expires.isoformat(), "own": bool(own_url)}

    def inspector_receive(self, token, headers, body):
        with self.owner() as conn:
            if not conn.execute("select 1 from demo.webhook_inspector where token = %s and expires_at > now()", (token,)).fetchone():
                return False
            if conn.execute("select count(*) from demo.webhook_catch where token = %s", (token,)).fetchone()[0] < 200:
                conn.execute("insert into demo.webhook_catch (token, headers, body) values (%s, %s::jsonb, %s)", (token, json.dumps(headers), body[:20000]))
                conn.commit()
        return True

    def inspector_list(self, token, after=0):
        """What the inspector received; for a visitor's own address, what the worker sent there and how it went."""
        with self.owner() as conn:
            ins = conn.execute("""select i.topic_pattern, i.expires_at, w.url, w.id from demo.webhook_inspector i left join core.webhook w on w.id = i.webhook_id
                                   where i.token = %s""", (token,)).fetchone()
            if not ins:
                return None
            own = ins[2] is not None and f"/demo/hooks/{token}" not in ins[2]
            rows = conn.execute("select id, received_at, headers, body from demo.webhook_catch where token = %s and id > %s order by id limit 50", (token, after)).fetchall()
            sent = conn.execute("""select d.id, e.topic, e.payload, d.status, d.attempts, d.last_status_code, d.last_error, coalesce(d.delivered_at, d.updated_at, d.created_at)
                                     from core.webhook_delivery d join core.event e on e.id = d.event_id where d.webhook_id = %s order by d.id desc limit 30""",
                                (ins[3],)).fetchall() if own else []
        return {"topic": ins[0], "expires_at": ins[1].isoformat(), "expired": ins[1] < datetime.now(timezone.utc), "own": own, "url": ins[2],
                "deliveries": [{"id": r[0], "received_at": r[1].isoformat(), "headers": r[2], "body": r[3]} for r in rows],
                "sent": [{"id": r[0], "topic": r[1], "name": (r[2] or {}).get("name"), "status": r[3], "attempts": r[4], "code": r[5],
                          "error": (r[6] or "")[:200] or None, "at": r[7].isoformat() if r[7] else None} for r in sent]}

    def housekeeping(self):
        """Expired inspectors go, with their webhook and deliveries; so do the guests whose half hour is over (their
        rows stay, as anything a person did does, until the company is reborn)."""
        with self.owner() as conn:
            conn.execute("select set_config('app.user_id', '', false)")
            gone = conn.execute("delete from demo.webhook_inspector where expires_at < now() returning token, webhook_id").fetchall()
            for token, wid in gone:
                conn.execute("delete from demo.webhook_catch where token = %s", (token,))
                if wid:
                    conn.execute("delete from core.webhook where id = %s", (wid,))
            conn.execute("update core.app_user set active = false where id in (select user_id from demo.alive_guest where expires_at < now()) and active")
            conn.execute("delete from demo.webhook_catch c where not exists (select 1 from demo.webhook_inspector i where i.token = c.token)")
            conn.commit()

    def world(self):
        """The office as a Bitworldkit snapshot: the map, with the team as its people, each at their home desk.
        The client walks them to the zone of each step it reads from status()."""
        if not hasattr(self, "_world"):
            with open(WORLD, encoding="utf-8") as f:
                self._world = json.load(f)
        st, m = self.state, json.loads(json.dumps(self._world))
        homes = m.get("sorlean", {}).get("homes", {})
        m["scenery_actors"] = [] if st is None else [
            {"id": f"user:{s['user_id']}", "label": s["name"].split()[0], "name": s["name"], "user_id": s["user_id"], "base": s["base"], "job": s["job"],
             "style": homes.get(s["base"], {}).get("style", "consultant"), "x": homes.get(s["base"], {}).get("x", 8), "y": homes.get(s["base"], {}).get("y", 6),
             "facing": homes.get(s["base"], {}).get("facing", "down"), "seated": homes.get(s["base"], {}).get("seated", False)}
            for s in st["seats"]]
        return {"map": m, "map_revision": f"alive-{st['company_id'] if st else 0}", "entities": [], "metrics": []}

    def seats(self):
        st = self.state
        return [] if st is None else [{"login": s["login"], "name": s["name"], "kind": "internal", "roles": s["roles"], "key": s["key"],
                                       "description": s["note"], "job": s["job"], "alive": True} for s in st["seats"]]

    # ------------------------------------------------------------------ the steps
    def catalogue(self):
        S = lambda kind, label, weight, actors, zone, run: {"kind": kind, "label": label, "weight": weight, "actors": actors, "zone": zone, "run": run}
        return [
            S("lead", "Capture a lead", 8, ["sam", "sue"], "sales", step_lead),
            S("quote", "Quote a lead", 9, ["sam", "sue"], "sales", step_quote_lead),
            S("requote", "Quote a customer", 5, ["sam", "sue", "maria"], "sales", step_quote_customer),
            S("lost", "Close a lost lead", 2, ["sam", "sue"], "sales", step_lost),
            S("confirm", "Confirm an order", 10, ["maria"], "sales", step_confirm),
            S("ship", "Ship an order", 9, ["will"], "warehouse", step_ship),
            S("invoice", "Draft an invoice", 9, ["maria"], "sales", step_invoice),
            S("post", "Post an invoice or a bill", 12, ["alex"], "accounts", step_post),
            S("collect", "Record a customer payment", 8, ["alex"], "accounts", step_collect),
            S("buy", "Order from a supplier", 5, ["admin"], "office", step_buy),
            S("receive", "Receive goods", 6, ["will"], "dock", step_receive),
            S("bill", "Enter a supplier bill", 5, ["admin"], "office", step_bill),
            S("pay", "Pay a supplier", 4, ["alex"], "accounts", step_pay),
            S("produce", "Assemble bikes", 3, ["will"], "workshop", step_produce),
            # the plant floor (/app/floor): stops end and start, work orders run and report output, as the floor's own buttons do
            S("fix_stop", "Get a station running again", 7, ["will"], "workshop", step_fix_stop),
            S("report_stop", "Report a stoppage", 2, ["will"], "workshop", step_report_stop),
            S("run_wo", "Start a work order", 5, ["will"], "workshop", step_run_wo),
            S("output", "Record output", 7, ["will"], "workshop", step_output),
            S("hire", "Hire someone", 2, ["hana"], "hr", step_hire),
            S("recruit", "Add a candidate", 3, ["hana"], "hr", step_recruit),
            S("expense", "File an expense", 3, ["sam", "sue", "will", "maria"], "hr", step_expense),
            S("approve", "Approve an expense", 3, ["hana"], "hr", step_approve),
            S("customer", "Add a customer", 3, ["sam", "sue"], "reception", step_customer),
            S("chatter", "Post a message", 6, ["maria", "sam", "sue", "alex", "will", "admin"], "meeting", step_chatter),
        ]


# ---------------------------------------------------------------------- step bodies: (cursor as the actor, context) -> result or None
def one(cur, sql, args=()):
    return cur.execute(sql, args).fetchone()


def doc(entity, eid, text, **kw):
    return {"entity": entity, "entity_id": eid, "text": text, **kw}


def step_lead(cur, ctx):
    org = f"{random.choice(PROSPECT_NAMES)} {random.choice(PROSPECT_KINDS)}"
    contact = f"{random.choice(FIRST)} {random.choice(LAST)}"
    bikes = random.choice([2, 3, 4, 5, 6, 8, 10, 12])
    slug = "".join(ch for ch in org.lower() if ch.isalnum())[:20]
    lid = one(cur, """insert into crm.lead (name, type, owner_id, company_name, contact_name, email, expected_revenue, source, company_id)
                      values (%s, 'opportunity', %s, %s, %s, %s, %s, 'website', %s) returning id""",
              (f"{bikes} e-bikes for {org}", ctx["uid"], org, contact, f"{contact.split()[0].lower()}@{slug}.example", bikes * 2490, ctx["company_id"]))[0]
    return doc("crm.lead", lid, f"New lead: {org} wants {bikes} e-bikes ({contact})")


def goods(cur, n):
    return cur.execute("""select v.id, p.name, p.sales_price from catalog.variant v join catalog.product p on p.id = v.product_id
                           where p.active and v.active and p.can_sell and p.is_stocked order by random() limit %s""", (n,)).fetchall()


def add_lines(cur, so, bikes=None):
    lines = goods(cur, random.randint(1, 3))
    for i, (vid, _name, price) in enumerate(lines):
        qty = bikes if (bikes and i == 0) else (random.randint(1, 4) if (price or 0) > 1000 else random.randint(2, 10))
        cur.execute("insert into sales.sales_order_line (order_id, variant_id, quantity, sequence) values (%s, %s, %s, %s)", (so, vid, qty, (i + 1) * 10))
    return lines


def step_quote_lead(cur, ctx):
    lead = one(cur, """select id, name, company_name from crm.lead where status = 'open' and type = 'opportunity' and owner_id = %s
                        and not exists (select 1 from sales.sales_order o where o.lead_id = crm.lead.id) order by id limit 1""", (ctx["uid"],))
    if not lead:
        return None
    party = one(cur, "select crm.lead_convert(%s)", (lead[0],))
    party_id = one(cur, "select party_id from crm.lead where id = %s", (lead[0],))[0] if party else None
    if not party_id:
        return None
    so = one(cur, "insert into sales.sales_order (party_id, owner_id, lead_id, valid_until) values (%s, %s, %s, current_date + 30) returning id", (party_id, ctx["uid"], lead[0]))[0]
    add_lines(cur, so)
    cur.execute("select sales.order_send(%s)", (so,))
    name, total = one(cur, "select name, gross_total from sales.sales_order where id = %s", (so,))
    return doc("sales.sales_order", so, f"Sent quotation {name} to {lead[2] or lead[1]} ({euros(total)})")


def step_quote_customer(cur, ctx):
    party = one(cur, """select id, name from core.party where is_customer and kind = 'company' and active and company_id = %s
                         and id not in (select party_id from core.company) order by random() limit 1""", (ctx["company_id"],))
    if not party:
        return None
    so = one(cur, "insert into sales.sales_order (party_id, owner_id, valid_until) values (%s, %s, current_date + 30) returning id", (party[0], ctx["uid"]))[0]
    add_lines(cur, so)
    cur.execute("select sales.order_send(%s)", (so,))
    name, total = one(cur, "select name, gross_total from sales.sales_order where id = %s", (so,))
    return doc("sales.sales_order", so, f"Sent quotation {name} to {party[1]} ({euros(total)})")


def step_lost(cur, ctx):
    if random.random() < 0.6:
        return None   # most leads are worth a quote
    lead = one(cur, "select id, company_name, name from crm.lead where status = 'open' and owner_id = %s order by random() limit 1", (ctx["uid"],))
    if not lead:
        return None
    reason = random.choice(["Went with a cheaper offer", "Budget frozen until next year", "No reply after three follow-ups"])
    cur.execute("select crm.lead_lost(%s, %s)", (lead[0], reason))
    return doc("crm.lead", lead[0], f"Lost {lead[1] or lead[2]}: {reason.lower()}")


def step_confirm(cur, ctx):
    so = one(cur, """select o.id, o.name, p.name, o.gross_total from sales.sales_order o join core.party p on p.id = o.party_id
                      where o.state = 'sent' order by o.id limit 1""")
    if not so:
        return None
    cur.execute("select sales.order_confirm(%s)", (so[0],))
    return doc("sales.sales_order", so[0], f"Confirmed {so[1]} for {so[2]} ({euros(so[3])})", effect="celebrate")


def step_ship(cur, ctx):
    t = one(cur, """select t.id, t.name, p.name from inventory.transfer t left join core.party p on p.id = t.party_id
                     where t.state = 'ready' and t.group_key like 'sales.sales_order:%%' order by t.id limit 1""")
    if not t:
        return None
    cur.execute("select inventory.transfer_validate(%s)", (t[0],))
    return doc("inventory.transfer", t[0], f"Shipped {t[1]}" + (f" to {t[2]}" if t[2] else ""), effect="carry")


def step_invoice(cur, ctx):
    so = one(cur, """select o.id, o.name, p.name from sales.sales_order o join core.party p on p.id = o.party_id
                      where o.state = 'confirmed' and o.invoicing_status = 'to_invoice' order by o.id limit 1""")
    if not so:
        return None
    inv = one(cur, "select sales.order_create_invoice(%s, null, false)", (so[0],))[0]
    total = one(cur, "select gross_total from accounting.journal_entry where id = %s", (inv,))[0]
    return doc("accounting.journal_entry", inv, f"Drafted the invoice of {so[1]} for {so[2]} ({euros(total)})", effect="document")


def step_post(cur, ctx):
    inv = one(cur, """select m.id, p.name from accounting.journal_entry m join core.party p on p.id = m.party_id
                       where m.type in ('customer_invoice', 'vendor_bill') and m.state = 'draft' order by m.id limit 1""")
    if not inv:
        return None
    name = one(cur, "select accounting.journal_entry_post(%s)", (inv[0],))[0]
    kind, total = one(cur, "select type, gross_total from accounting.journal_entry where id = %s", (inv[0],))
    what = f"invoice {name} to" if kind == "customer_invoice" else f"bill {name} from"
    return doc("accounting.journal_entry", inv[0], f"Posted {what} {inv[1]} ({euros(total)})", effect="document")


def bank_journal(cur, ctx):
    return one(cur, "select id from accounting.journal where type = 'bank' and company_id = %s order by id limit 1", (ctx["company_id"],))


def step_collect(cur, ctx):
    inv = one(cur, """select m.id, m.name, p.name, m.balance_due from accounting.journal_entry m join core.party p on p.id = m.party_id
                       where m.type = 'customer_invoice' and m.state = 'posted' and m.payment_status in ('not_paid', 'partial')
                       order by m.id limit 1""")
    bnk = bank_journal(cur, ctx)
    if not inv or not bnk:
        return None
    cur.execute("select accounting.register_payment(array[%s]::bigint[], %s)", (inv[0], bnk[0]))
    return doc("accounting.journal_entry", inv[0], f"{inv[2]} paid {inv[1]} ({euros(inv[3])})", effect="coins")


def step_buy(cur, ctx):
    sup = one(cur, """select p.id, p.name from core.party p where p.is_supplier and p.active and p.company_id = %s
                       and exists (select 1 from catalog.supplier_price sp where sp.party_id = p.id) order by random() limit 1""", (ctx["company_id"],))
    if not sup:
        return None
    po = one(cur, "insert into purchasing.purchase_order (party_id, owner_id, planned_at) values (%s, %s, current_date + 7) returning id", (sup[0], ctx["uid"]))[0]
    rows = cur.execute("""select va.id from catalog.supplier_price sp join catalog.variant va on va.product_id = sp.product_id and va.active
                           where sp.party_id = %s order by random() limit 3""", (sup[0],)).fetchall()
    for (vid,) in rows:
        cur.execute("insert into purchasing.purchase_order_line (order_id, variant_id, quantity) values (%s, %s, %s)", (po, vid, random.randint(2, 6)))
    cur.execute("select purchasing.order_confirm(%s)", (po,))
    name, total = one(cur, "select name, gross_total from purchasing.purchase_order where id = %s", (po,))
    return doc("purchasing.purchase_order", po, f"Ordered from {sup[1]}: {name} ({euros(total)})", effect="document")


def step_receive(cur, ctx):
    t = one(cur, """select t.id, t.name, p.name from inventory.transfer t left join core.party p on p.id = t.party_id
                     where t.state in ('ready', 'waiting', 'confirmed') and t.group_key like 'purchasing.purchase_order:%%' order by t.id limit 1""")
    if not t:
        return None
    cur.execute("select inventory.transfer_validate(%s)", (t[0],))
    return doc("inventory.transfer", t[0], f"Received {t[1]}" + (f" from {t[2]}" if t[2] else ""), effect="carry")


def step_bill(cur, ctx):
    po = one(cur, """select o.id, o.name, p.name from purchasing.purchase_order o join core.party p on p.id = o.party_id
                      where o.state = 'confirmed' and o.bill_status = 'to_bill' order by o.id limit 1""")
    if not po:
        return None
    ref = f"{po[2][:3].upper()}/INV/{random.randint(1000, 9999)}"
    bill = one(cur, "select purchasing.order_create_bill(%s, %s, current_date, false)", (po[0], ref))[0]
    total = one(cur, "select gross_total from accounting.journal_entry where id = %s", (bill,))[0]
    return doc("accounting.journal_entry", bill, f"Entered {po[2]}'s bill {ref} for {po[1]} ({euros(total)})", effect="document")


def step_pay(cur, ctx):
    bill = one(cur, """select m.id, m.name, p.name, m.balance_due from accounting.journal_entry m join core.party p on p.id = m.party_id
                        where m.type = 'vendor_bill' and m.state = 'posted' and m.payment_status in ('not_paid', 'partial') order by m.id limit 1""")
    bnk = bank_journal(cur, ctx)
    if not bill or not bnk:
        return None
    cur.execute("select accounting.register_payment(array[%s]::bigint[], %s)", (bill[0], bnk[0]))
    return doc("accounting.journal_entry", bill[0], f"Paid {bill[2]} {euros(bill[3])} for {bill[1]}", effect="coins")


def step_produce(cur, ctx):
    """Production orders as a workshop runs them: an order whose operations are all done is closed (the bikes go to
    stock); otherwise a draft is confirmed (its work orders appear on the floor, run by the floor steps); and the
    workshop keeps two orders on the go."""
    mo = one(cur, """select o.id, o.name, p.name, o.quantity from mfg.production_order o join catalog.variant v on v.id = o.variant_id
                      join catalog.product p on p.id = v.product_id
                     where o.state in ('confirmed', 'in_progress') and o.company_id = %s
                       and not exists (select 1 from mfg.work_order w where w.production_id = o.id and w.state not in ('done', 'cancelled'))
                     order by o.id limit 1""", (ctx["company_id"],))
    if mo:
        cur.execute("select mfg.production_done(%s)", (mo[0],))
        return doc("mfg.production_order", mo[0], f"Finished {mo[1]}: {mo[3]:g} × {mo[2]} into stock", effect="celebrate")
    draft = one(cur, """select o.id, p.name, o.quantity from mfg.production_order o join catalog.variant v on v.id = o.variant_id
                         join catalog.product p on p.id = v.product_id where o.state = 'draft' and o.company_id = %s order by o.id limit 1""", (ctx["company_id"],))
    if not draft:
        if one(cur, "select count(*) from mfg.production_order where state in ('confirmed', 'in_progress') and company_id = %s", (ctx["company_id"],))[0] >= 2:
            return None
        bom = one(cur, """select b.id, coalesce(b.variant_id, (select id from catalog.variant where product_id = b.product_id order by id limit 1)), p.name
                           from mfg.bom b join catalog.product p on p.id = b.product_id
                          where b.type = 'manufacture' and b.active and exists (select 1 from mfg.bom_operation op where op.bom_id = b.id)
                          order by random() limit 1""")
        if not bom:
            return None
        qty = random.randint(2, 6)
        mid = one(cur, "insert into mfg.production_order (variant_id, bom_id, quantity, owner_id) values (%s, %s, %s, %s) returning id", (bom[1], bom[0], qty, ctx["uid"]))[0]
        draft = (mid, bom[2], qty)
    cur.execute("select mfg.production_confirm(%s)", (draft[0],))
    name = one(cur, "select name from mfg.production_order where id = %s", (draft[0],))[0]
    return doc("mfg.production_order", draft[0], f"Planned {name}: {draft[2]:g} × {draft[1]}, on the floor now")


def step_recruit(cur, ctx):
    job = one(cur, "select id, name from hr.job where company_id = %s order by random() limit 1", (ctx["company_id"],))
    if not job or (one(cur, "select count(*) from hr.applicant where employee_id is null and active")[0] or 0) > 6:
        return None
    name = f"{random.choice(FIRST)} {random.choice(LAST)}"
    aid = one(cur, "insert into hr.applicant (company_id, job_id, name, email, owner_id, source) values (%s, %s, %s, %s, %s, 'website') returning id",
              (ctx["company_id"], job[0], name, f"{name.split()[0].lower()}.{random.randint(10, 99)}@mail.example", ctx["uid"]))[0]
    return doc("hr.applicant", aid, f"New candidate for {job[1]}: {name}")


def step_hire(cur, ctx):
    a = one(cur, """select a.id, a.name, j.name from hr.applicant a left join hr.job j on j.id = a.job_id
                     where a.employee_id is null and a.active order by a.id limit 1""")
    if not a:
        return None
    if random.random() < 0.3:
        cur.execute("select hr.applicant_refuse(%s, 'Another candidate was a better fit')", (a[0],))
        return doc("hr.applicant", a[0], f"Thanked {a[1]}: another candidate was a better fit")
    emp = one(cur, "select hr.applicant_hire(%s)", (a[0],))[0]
    return doc("hr.employee", emp, f"Hired {a[1]}" + (f" as {a[2]}" if a[2] else ""), effect="celebrate")


def step_expense(cur, ctx):
    emp = one(cur, "select id from hr.employee where user_id = %s", (ctx["uid"],))
    if not emp:
        return None
    what, amount = random.choice([("Train to a customer demo", 34.6), ("Lunch with a prospect", 58.0), ("Parking at the trade fair", 18.0),
                                  ("Tyre levers and patches", 23.9), ("Courier for a spare part", 41.5)])
    eid = one(cur, """insert into hr.expense (employee_id, name, total, date, currency_id)
                      values (%s, %s, %s, current_date, (select currency_id from core.company where id = %s)) returning id""", (emp[0], what, amount, ctx["company_id"]))[0]
    cur.execute("select hr.expense_submit(%s)", (eid,))
    return doc("hr.expense", eid, f"Filed an expense: {what} ({euros(amount)})", effect="document")


def step_approve(cur, ctx):
    e = one(cur, """select x.id, x.name, x.total, p.name from hr.expense x join hr.employee e on e.id = x.employee_id join core.party p on p.id = e.party_id
                     where x.state = 'submitted' order by x.id limit 1""")
    if not e:
        return None
    cur.execute("select hr.expense_approve(%s)", (e[0],))
    return doc("hr.expense", e[0], f"Approved {e[3]}'s expense: {e[1]} ({euros(e[2])})")


def step_customer(cur, ctx):
    org = f"{random.choice(PROSPECT_NAMES)} {random.choice(PROSPECT_KINDS)}"
    if one(cur, "select 1 from core.party where name = %s", (org,)):
        return None
    pid = one(cur, "insert into core.party (name, kind, is_customer, city, owner_id, company_id) values (%s, 'company', true, %s, %s, %s) returning id",
              (org, random.choice(["Gent", "Antwerpen", "Brussel", "Leuven", "Brugge", "Mechelen"]), ctx["uid"], ctx["company_id"]))[0]
    return doc("core.party", pid, f"Added a new customer: {org}")


def step_chatter(cur, ctx):
    so = one(cur, "select id, name from sales.sales_order where state in ('sent', 'confirmed') order by id desc limit 1")
    if not so:
        return None
    body = random.choice(CHATTER)
    cur.execute("select comms.post_message('sales.sales_order', %s, %s)", (so[0], body))
    return doc("sales.sales_order", so[0], f"On {so[1]}: “{body}”", effect="speak")


# ---------------------------------------------------------------------- the plant floor
STOPS = [("BRK", "the motor controller tripped"), ("CHG", "switching from city to cargo frames"), ("MAT", "waiting for battery cells"),
         ("NOP", "the operator is on a delivery"), ("PM", "quick calibration of the torque tools")]


def step_fix_stop(cur, ctx):
    """The oldest stop ends: stops last minutes, so the floor moves through the day."""
    t = one(cur, """select t.work_center_id, wc.name, coalesce(r.name, t.reason), extract(epoch from now() - t.started_at) / 60
                     from mfg.time_log t join mfg.work_center wc on wc.id = t.work_center_id left join mfg.downtime_reason r on r.id = t.reason_id
                    where t.ended_at is null and t.loss_type in ('availability', 'planned') and wc.company_id = %s
                      and t.started_at < now() - interval '4 minutes'   -- a stop lasts a few minutes at least
                    order by t.started_at limit 1""", (ctx["company_id"],))
    if not t:
        return None
    cur.execute("select mfg.downtime_end(%s, %s)", (t[0], "Back up and running"))
    mins = int(t[3])
    took = f"{mins} min" if mins < 120 else f"{mins // 60} h {mins % 60:02d} min"
    return doc("mfg.work_center", t[0], f"Got the {t[1]} running again after {took} ({t[2].lower()})", effect="celebrate")


def step_report_stop(cur, ctx):
    """Now and then a station stops; never more than two at once."""
    if one(cur, """select count(*) from mfg.time_log t join mfg.work_center wc on wc.id = t.work_center_id
                    where t.ended_at is null and t.loss_type in ('availability', 'planned') and wc.company_id = %s""", (ctx["company_id"],))[0] >= 2:
        return None
    wc = one(cur, """select wc.id, wc.name from mfg.work_center wc where wc.company_id = %s and wc.active
                      and not exists (select 1 from mfg.time_log t where t.work_center_id = wc.id and t.ended_at is null and t.loss_type in ('availability', 'planned'))
                      order by random() limit 1""", (ctx["company_id"],))
    if not wc:
        return None
    code, note = random.choice(STOPS)
    if not one(cur, "select 1 from mfg.downtime_reason where company_id = %s and code = %s and active", (ctx["company_id"], code)):
        return None
    cur.execute("select mfg.downtime_start(%s, %s, %s)", (wc[0], code, note))
    return doc("mfg.work_center", wc[0], f"Stopped the {wc[1]}: {note}", effect="warning" if code == "BRK" else None)


def step_run_wo(cur, ctx):
    """The next operation that is ready starts, on a station that is not down and not busy."""
    wo = one(cur, """select wo.id, wo.name, wc.name, p.name from mfg.work_order wo join mfg.work_center wc on wc.id = wo.work_center_id
                      join mfg.production_order p on p.id = wo.production_id
                     where wo.state = 'ready' and p.state in ('confirmed', 'in_progress') and wc.company_id = %s
                       and not exists (select 1 from mfg.time_log t where t.work_center_id = wc.id and t.ended_at is null)
                     order by wo.id limit 1""", (ctx["company_id"],))
    if not wo:
        return None
    cur.execute("select mfg.work_order_start(%s)", (wo[0],))
    return doc("mfg.work_order", wo[0], f"Started {wo[1].lower()} on the {wo[2]} ({wo[3]})")


def step_output(cur, ctx):
    """Units come off a running operation; the operation finishes when the order's quantity is made."""
    wo = one(cur, """select wo.id, wo.name, wc.name, p.name, p.quantity, wo.produced_qty from mfg.work_order wo join mfg.work_center wc on wc.id = wo.work_center_id
                      join mfg.production_order p on p.id = wo.production_id
                     where wo.state = 'in_progress' and wc.company_id = %s
                       and not exists (select 1 from mfg.time_log t where t.work_center_id = wc.id and t.ended_at is null and t.loss_type in ('availability', 'planned'))
                     order by random() limit 1""", (ctx["company_id"],))
    if not wo:
        return None
    left = max(float(wo[4]) - float(wo[5]), 1)
    good = min(left, random.randint(1, 3))
    scrap, reason = 0, None
    if random.random() < 0.15:
        reason = one(cur, "select id from core.lookup where scope = 'inventory.scrap_reason' and active order by random() limit 1")
        scrap = 1 if reason else 0
    cur.execute("select mfg.work_order_output(%s::bigint, %s::numeric, %s::numeric, %s::bigint)", (wo[0], good, scrap, reason[0] if reason else None))
    if float(wo[5]) + good >= float(wo[4]):
        cur.execute("select mfg.work_order_stop(%s, true)", (wo[0],))
        return doc("mfg.work_order", wo[0], f"Finished {wo[1].lower()} for {wo[3]}: {wo[4]:g} done", effect="celebrate")
    return doc("mfg.work_order", wo[0], f"{wo[2]}: {good:g} good" + (f", {scrap} scrapped" if scrap else "") + f" on {wo[3]}", effect="document")
