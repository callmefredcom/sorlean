"""The caller's address behind proxies (server/sorlean_api.py App.client_ip): Railway's X-Forwarded-For, and Cloudflare's
CF-Connecting-IP, trusted only from Cloudflare's own ranges. Run: .venv/bin/python tests/client_ip_unit.py"""
import os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "server"))
import sorlean_api as g

passed = 0


def ok(cond, msg):
    global passed
    if not cond:
        print(f"FAIL {msg}"); sys.exit(1)
    passed += 1
    print(f"ok  {msg}")


class Req:
    def __init__(self, xff=None, cf=None, remote="10.0.0.5"):
        self.environ, self.headers = {"REMOTE_ADDR": remote}, {}
        if xff:
            self.headers["x-forwarded-for"] = xff
        if cf:
            self.headers["cf-connecting-ip"] = cf


app = object.__new__(g.App)   # client_ip needs no database
app.trust_proxy, app.trust_cloudflare, app.proxy_hops = True, True, 1
ip = lambda req: g.App.client_ip(app, req)

ok(ip(Req("203.0.113.7, 172.70.1.2", "203.0.113.7")) == "203.0.113.7", "a visitor behind Cloudflare is known by CF-Connecting-IP")
ok(ip(Req("2001:db8::1, 2a06:98c1::5", "2001:db8::1")) == "2001:db8::1", "Cloudflare's IPv6 edges count too")
ok(ip(Req("198.51.100.9", "1.2.3.4")) == "198.51.100.9", "a forged CF-Connecting-IP from outside Cloudflare is ignored")
ok(ip(Req("172.70.1.2", "not-an-ip")) == "172.70.1.2", "a malformed header falls back to the proxy-seen address")
ok(ip(Req("9.9.9.9, 198.51.100.9")) == "198.51.100.9", "without Cloudflare, the last X-Forwarded-For entry (the proxy's) wins")
ok(ip(Req(remote="192.0.2.4")) == "192.0.2.4", "no proxy header: the socket address")
app.trust_cloudflare = False
ok(ip(Req("203.0.113.7, 172.70.1.2", "203.0.113.7")) == "172.70.1.2", "with SORLEAN_TRUST_CLOUDFLARE off, CF-Connecting-IP is not read")
app.trust_proxy = False
ok(ip(Req("203.0.113.7", remote="192.0.2.4")) == "192.0.2.4", "with SORLEAN_TRUST_PROXY off, X-Forwarded-For is not read")
print(f"\nall {passed} client address checks passed")
