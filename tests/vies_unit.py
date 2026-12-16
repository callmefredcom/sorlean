#!/usr/bin/env python3
"""Unit check of server/vies.py with fake VIES answers (no network): python3 tests/vies_unit.py"""
import io, json, os, sys, urllib.error

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "server"))
import vies  # noqa: E402


class Problem(Exception):
    def __init__(self, status, code, detail, hint=None, field=None):
        super().__init__(detail)
        self.status, self.code = status, code


vies.Problem = Problem


class Resp(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


def answer(payload, status=200):
    def opener(req, timeout):
        sent = json.loads(req.data)
        assert sent == {"countryCode": "BE", "vatNumber": "0477472701"}, sent
        assert req.get_method() == "POST" and timeout <= 10
        body = json.dumps(payload).encode()
        if status != 200:
            raise urllib.error.HTTPError(req.full_url, status, "error", {}, io.BytesIO(body))
        return Resp(body)
    return opener


def down(req, timeout):
    raise urllib.error.URLError("timed out")


class Cursor:
    """Stands in for the request cursor: answers the two SQL actions the endpoint calls."""
    def __init__(self):
        self.calls = []

    def execute(self, sql, params):
        self.calls.append((sql, params))
        self.row = ('{"party_id": 7, "vat": "BE0477472701", "country_code": "BE", "number": "0477472701"}',) if "lookup" in sql else ("BE0477472701",)
        return self

    def fetchone(self):
        return self.row


def expect_problem(fn, status, code):
    try:
        fn()
    except Problem as p:
        assert (p.status, p.code) == (status, code), (p.status, p.code)
        print(f"ok  {code} -> {status}")
        return
    raise AssertionError(f"expected {code}")


ok = {"countryCode": "BE", "vatNumber": "0477472701", "requestDate": "2026-12-15T10:00:00.000Z", "valid": True,
      "requestIdentifier": "", "name": "SA ANHEUSER-BUSCH INBEV", "address": "Grote Markt 1\n1000 Brussel"}
cur = Cursor()
status, body = vies.check(cur, {"party_id": 7}, opener=answer(ok))
assert status == 200 and body["valid"] is True and body["name"] == "SA ANHEUSER-BUSCH INBEV" and body["request_identifier"] is None, body
assert "party_vat_verify" in cur.calls[1][0] and cur.calls[1][1][:4] == (7, True, "SA ANHEUSER-BUSCH INBEV", "Grote Markt 1\n1000 Brussel")
print("ok  valid number recorded with name and address")

status, body = vies.check(Cursor(), {"party_id": 7}, opener=answer({**ok, "valid": False, "name": "---", "address": "---"}))
assert body["valid"] is False and body["name"] is None and body["address"] is None, body
print("ok  invalid number recorded; undisclosed name and address stored as null")

expect_problem(lambda: vies.check(Cursor(), {"party_id": 7}, opener=answer({"actionSucceed": False, "errorWrappers": [{"error": "MS_UNAVAILABLE"}]})), 503, "vies_unavailable")
expect_problem(lambda: vies.check(Cursor(), {"party_id": 7}, opener=answer({"actionSucceed": False, "errorWrappers": [{"error": "SERVICE_UNAVAILABLE"}]}, 500)), 503, "vies_unavailable")
expect_problem(lambda: vies.check(Cursor(), {"party_id": 7}, opener=answer({"actionSucceed": False, "errorWrappers": [{"error": "INVALID_INPUT"}]}, 400)), 422, "vat_invalid")
expect_problem(lambda: vies.check(Cursor(), {"party_id": 7}, opener=down), 502, "vies_unreachable")
expect_problem(lambda: vies.check(Cursor(), {"party_id": 7}, opener=lambda req, timeout: Resp(b"<html>maintenance</html>")), 502, "vies_unreachable")
expect_problem(lambda: vies.check(Cursor(), {"party_id": "7"}), 400, "missing_argument")
expect_problem(lambda: vies.check(Cursor(), {"party_id": 7, "x": 1}), 400, "bad_request")
c = Cursor()
try:
    vies.check(c, {"party_id": 7}, opener=down)
except Problem:
    pass
assert len(c.calls) == 1, "nothing is recorded when VIES fails"
print("ok  nothing recorded when VIES fails")
print("all VIES checks passed")
