"""Order approval, an example add-on (see migrations/0001_approval.sql for the rule, which lives in SQL).

Install: copy or link this folder to addons/order_approval/ (or name its repository in SORLEAN_ADDONS). On start,
server/bootstrap.py applies migrations/ after SORlean's own, and the gateway calls setup() to add one route:

    POST /approval/orders/{id}/approve      a sales manager approves an order over the threshold (204)

The route authenticates like any API call (core.begin_request with the caller's key) and only calls the add-on's
function: no rule here.
"""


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
        key = req.headers.get("authorization", "")[7:].strip()
        with self.gateway.pool.connection() as conn:
            try:
                with conn.transaction():
                    if not conn.execute("select core.begin_request(%s, null)", (key,)).fetchone()[0]:
                        raise self.api.Problem(401, "unauthorized", "unknown, expired or disabled API key")
                    conn.execute("set local role erp_api")
                    conn.execute("select approval.order_approve(%s)", (int(parts[2]),))
            except self.api.psycopg.Error as e:
                raise self.api.problem_from_db(e) or e
        return 204, None, None, [("Cache-Control", "no-store")]
