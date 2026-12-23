"""Order approval, an example add-on (see migrations/0001_approval.sql for the rule, which lives in SQL).

Install: copy or link this folder to addons/order_approval/ (or name its repository in SORLEAN_ADDONS). On start,
server/bootstrap.py applies migrations/ after SORlean's own, and the gateway calls setup() to add one route:

    POST /approval/orders/{id}/approve      a sales manager approves an order over the threshold (204)

The route is an API call like any other: gateway.api_call authenticates the caller's key or session token, counts its
rate limits and failed keys, takes on the caller's database role (read-only for the demo's showroom seats) and runs
the add-on's function in the request's transaction. No rule here.
"""
import hashlib


def setup(gateway, api):
    return Approval(gateway, api)


class Approval:
    def __init__(self, gateway, api):
        self.gateway, self.api = gateway, api

    def route(self, req, parts):
        if not (req.method == "POST" and len(parts) == 4 and parts[:2] == ["approval", "orders"] and parts[3] == "approve"):
            return None
        if not parts[2].isdigit():
            raise self.api.Problem(404, "not_found", "no such order")
        order_id = int(parts[2])

        def approve(cur, ident):
            cur.execute("select approval.order_approve(%s)", (order_id,))
            return 204, None
        if hasattr(self.gateway, "api_call"):
            return self.gateway.api_call(req, parts, approve)
        return self.as_caller(req, approve)

    def as_caller(self, req, fn):
        """A gateway without api_call (a release before it): the same steps through what every release has."""
        g, api = self.gateway, self.api
        key = req.headers.get("authorization", "")[7:].strip()
        session = None
        if key.startswith(g.kv.TOKEN_PREFIX):   # a browser session: the key it stands for is kept server-side
            found = g.kv.session_resolve(key)
            if not found:
                g.auth_failed(req, "your session has ended (signed out, expired or revoked)")
            key, session = found
        g.limit(req, "api", session.get("user_id") if session else "k:" + hashlib.sha256(key.encode()).hexdigest()[:24])
        with g.pool.connection() as conn:
            try:
                with conn.transaction():
                    cur = conn.cursor()
                    ident = cur.execute("select core.begin_request(%s, null)", (key,)).fetchone()[0]
                    if not ident:
                        g.auth_failed(req, "unknown, expired or disabled API key")
                    cur.execute(api.S.SQL("set local role {}").format(api.S.Identifier(ident.get("db_role", "erp_api"))))
                    alive = getattr(g, "alive", None)
                    if ident.get("login") in g.showroom or (alive is not None and alive.is_seat(ident.get("login"))):
                        cur.execute("set transaction read only")
                    status, body = fn(cur, ident)
            except api.psycopg.Error as e:
                raise api.problem_from_db(e) or e
        return status, body, None, [("Cache-Control", "no-store")]
