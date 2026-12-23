"""Webhook endpoints (server/worker.py): only public addresses are called, and the request goes to the address that was
checked, never to a second answer from the resolver. No network. Run: .venv/bin/python tests/webhook_unit.py"""
import http.server, os, socket, ssl, sys, threading

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "server"))
import worker

passed = 0


def ok(cond, msg):
    global passed
    if not cond:
        print(f"FAIL {msg}"); sys.exit(1)
    passed += 1
    print(f"ok  {msg}")


def resolver(*answers):
    """A getaddrinfo that answers each call with the next address (the last one repeats), counting the calls."""
    calls = []

    def getaddrinfo(host, port, *a, **kw):
        ip = answers[min(len(calls), len(answers) - 1)]
        calls.append(host)
        if ":" in ip:
            return [(socket.AF_INET6, socket.SOCK_STREAM, socket.IPPROTO_TCP, "", (ip, port, 0, 0))]
        return [(socket.AF_INET, socket.SOCK_STREAM, socket.IPPROTO_TCP, "", (ip, port))]
    return getaddrinfo, calls


class Rx(http.server.BaseHTTPRequestHandler):
    got = {}

    def do_POST(self):
        Rx.got = {"host": self.headers.get("Host"), "body": self.rfile.read(int(self.headers.get("Content-Length") or 0))}
        self.send_response(204); self.end_headers()

    def log_message(self, *a):
        pass


class Moved(Rx):
    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        self.send_response(302); self.send_header("Location", "http://127.0.0.1/admin"); self.send_header("Content-Length", "0"); self.end_headers()


def receiver(handler):
    srv = http.server.HTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv


def local(port, timeout=None, *a, **kw):
    """A socket to the local receiver, opened without the (patched) resolver."""
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.settimeout(timeout if isinstance(timeout, (int, float)) else None)
    s.connect(("127.0.0.1", port))
    return s


real_getaddrinfo, real_connect = socket.getaddrinfo, socket.create_connection
try:
    for ip, what in (("100.64.0.7", "shared address space 100.64.0.0/10"), ("fd12:3456::1", "an IPv6 unique local address (fd12::/16)"),
                     ("127.0.0.1", "loopback"), ("169.254.169.254", "the cloud metadata service"), ("10.1.2.3", "a private address"),
                     ("::ffff:127.0.0.1", "loopback written as IPv4-mapped IPv6"), ("224.0.0.1", "multicast")):
        socket.getaddrinfo = resolver(ip)[0]
        ok(worker.public_endpoint("https://hooks.example.com/x", env={}) is not None, f"{what} is refused ({ip})")
        ok(worker.deliver("https://hooks.example.com/x", b"{}", {}, env={})[0] is None, f"and nothing is sent to it ({ip})")
    socket.getaddrinfo = resolver("93.184.216.34")[0]
    ok(worker.public_endpoint("https://hooks.example.com/x", env={}) is None, "a public address is accepted")
    ok(worker.public_endpoint("ftp://hooks.example.com/x", env={}) is not None, "only http and https")
    socket.getaddrinfo = resolver("100.64.0.7")[0]
    ok(worker.public_endpoint("https://hooks.example.com/x", env={"SORLEAN_WEBHOOK_ALLOW_PRIVATE": "1"}) is None,
       "SORLEAN_WEBHOOK_ALLOW_PRIVATE=1 lets a private address through")

    # a resolver that answers a public address, then 127.0.0.1: the request still goes to the public one
    rx, connected = receiver(Rx), []

    def create_connection(address, *a, **kw):   # stands in for the network: the checked address leads to the local receiver
        connected.append(address)
        if address[0] != "93.184.216.34":
            raise OSError("not the checked address")
        return local(rx.server_port, *a)

    socket.getaddrinfo, calls = resolver("93.184.216.34", "127.0.0.1")
    socket.create_connection = create_connection
    code, error = worker.deliver("http://hooks.example.com:8080/in?x=1", b'{"a":1}', {"Content-Type": "application/json"}, env={})
    ok(code == 204 and error is None, f"the delivery succeeds ({code} {error})")
    ok(len(calls) == 1, "the name is resolved once")
    ok(connected == [("93.184.216.34", 8080)], f"the connection goes to the checked address, not the resolver's second answer ({connected})")
    ok(Rx.got.get("host") == "hooks.example.com:8080" and Rx.got.get("body") == b'{"a":1}', "the Host header still names the endpoint")
    rx.shutdown()

    # https: the TLS handshake checks the certificate against the host name, on the pinned socket
    class Context(ssl.SSLContext):   # verifies as the default context does; the handshake itself is stopped
        server_hostname = None

        def wrap_socket(self, sock, server_hostname=None, **kw):
            self.server_hostname = server_hostname
            raise OSError("handshake stopped by the test")

    ctx, tls = Context(ssl.PROTOCOL_TLS_CLIENT), socket.create_server(("127.0.0.1", 0))
    socket.getaddrinfo, _ = resolver("93.184.216.34", "127.0.0.1")
    connected.clear()
    socket.create_connection = lambda address, *a, **kw: connected.append(address) or local(tls.getsockname()[1], *a)
    code, error = worker.deliver("https://hooks.example.com/in", b"{}", {}, env={}, context=ctx)
    ok(code is None and "handshake stopped" in error, f"a failed handshake is a failed attempt with no status ({error})")
    ok(connected == [("93.184.216.34", 443)] and ctx.server_hostname == "hooks.example.com" and ctx.check_hostname,
       "https connects to the checked address and verifies the certificate for the host name (SNI)")
    tls.close()

    # a redirect is an answer, not a delivery
    rx = receiver(Moved)
    socket.getaddrinfo, _ = resolver("93.184.216.34")
    socket.create_connection = lambda address, *a, **kw: local(rx.server_port, *a)
    code, error = worker.deliver("http://hooks.example.com/in", b"{}", {}, env={})
    ok(code == 302 and error, f"a redirect is reported, not followed ({code} {error})")
    rx.shutdown()
finally:
    socket.getaddrinfo, socket.create_connection = real_getaddrinfo, real_connect
print(f"\nall {passed} webhook endpoint checks passed")
