"""VIES check of a party's VAT number: POST /accounting/vat_check {"party_id": 42}.

The European Commission's VIES REST API answers whether an EU (or Northern Ireland, XI) VAT number is
registered, with the registered name and address when the member state discloses them:

    POST https://ec.europa.eu/taxation_customs/vies/rest-api/check-vat-number
    {"countryCode": "BE", "vatNumber": "0477472701"}

The SQL action core.party_vat_lookup runs first on the caller's cursor: it checks that the caller may change
the party and splits its VAT number, so nothing is sent to VIES for a party the caller cannot write. The
outcome is then stored with core.party_vat_verify (valid flag, registered name and address, check time).
VIES failures never crash the request: an unreachable or garbled service is 502 vies_unreachable, a
member-state or service outage is 503 vies_unavailable (retry later), a malformed number is 422.
"""
import json, os, urllib.error, urllib.request
from datetime import datetime, timezone

Problem = None   # injected by sorlean_api, like assistant.Problem

VIES_URL = "https://ec.europa.eu/taxation_customs/vies/rest-api/check-vat-number"
TIMEOUT = 8   # seconds; VIES answers in well under a second when the member state is up
# VIES error codes (errorWrappers[].error) meaning "try again later"
RETRY_LATER = {"SERVICE_UNAVAILABLE", "MS_UNAVAILABLE", "TIMEOUT", "GLOBAL_MAX_CONCURRENT_REQ", "GLOBAL_MAX_CONCURRENT_REQ_TIME",
               "MS_MAX_CONCURRENT_REQ", "MS_MAX_CONCURRENT_REQ_TIME"}


def query(country_code, number, opener=None, url=None, timeout=TIMEOUT):
    """One VIES request. Returns the decoded answer (a dict with at least `valid`), or raises Problem."""
    opener = opener or urllib.request.urlopen
    req = urllib.request.Request(url or os.environ.get("SORLEAN_VIES_URL", VIES_URL),
                                 data=json.dumps({"countryCode": country_code, "vatNumber": number}).encode(),
                                 headers={"Content-Type": "application/json", "Accept": "application/json"}, method="POST")
    try:
        with opener(req, timeout=timeout) as resp:
            raw = resp.read()
    except urllib.error.HTTPError as e:   # VIES reports its own errors with a JSON body, often on a 4xx/5xx status
        raw = e.read() or b""
        if not raw:
            raise Problem(502, "vies_unreachable", f"VIES answered HTTP {e.code} without a body", "Try again in a few minutes.")
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise Problem(502, "vies_unreachable", f"VIES could not be reached ({getattr(e, 'reason', e)})",
                      "The European Commission's service may be down or blocked from this server; try again later.")
    try:
        data = json.loads(raw)
    except (ValueError, UnicodeDecodeError):
        raise Problem(502, "vies_unreachable", "VIES returned an answer that is not JSON", "Try again in a few minutes.")
    if not isinstance(data, dict):
        raise Problem(502, "vies_unreachable", "VIES returned an unexpected answer", "Try again in a few minutes.")
    errors = [w.get("error") for w in data.get("errorWrappers") or [] if isinstance(w, dict)]
    if data.get("actionSucceed") is False or errors:
        code = errors[0] if errors else "UNKNOWN"
        if code in RETRY_LATER:
            raise Problem(503, "vies_unavailable", f"VIES cannot check {country_code} numbers right now ({code})",
                          "The member state's register is temporarily unavailable; retry in a few minutes.")
        if code == "INVALID_INPUT":
            raise Problem(422, "vat_invalid", f"VIES rejected {country_code}{number} as malformed", "Correct the party's VAT number.", "vat")
        raise Problem(502, "vies_error", f"VIES refused the request ({code})", "Try again later; if it persists, check the number on the VIES website.")
    if not isinstance(data.get("valid"), bool):
        raise Problem(502, "vies_unreachable", "VIES did not say whether the number is valid", "Try again in a few minutes.")
    return data


def disclosed(value):
    """VIES writes '---' (or nothing) when a member state does not disclose the name or address."""
    value = (value or "").strip()
    return None if value in ("", "---") else value


CACHE_TTL = 900   # seconds a VIES answer for one VAT number is reused when the gateway has a shared cache (server/kv.py)


def check(cur, body, opener=None, kv=None):
    """POST /accounting/vat_check: query VIES for the party and record the outcome. Returns (status, body).
    With `kv`, repeated checks of the same number within CACHE_TTL reuse the last answer instead of calling VIES again."""
    if not isinstance(body, dict) or set(body) - {"party_id"}:
        raise Problem(400, "bad_request", "the body is {\"party_id\": <id>}", field="party_id")
    pid = body.get("party_id")
    if isinstance(pid, bool) or not isinstance(pid, int):
        raise Problem(400, "missing_argument", "party_id (an integer) is required", field="party_id")
    target = cur.execute("select core.party_vat_lookup(%s)::text", (pid,)).fetchone()[0]   # rights + VAT number, as the caller
    t = json.loads(target)
    if kv is not None:
        data = kv.cached(f"vies:{t['country_code']}{t['number']}", CACHE_TTL, lambda: query(t["country_code"], t["number"], opener=opener))
    else:
        data = query(t["country_code"], t["number"], opener=opener)
    checked_at = datetime.now(timezone.utc)
    name, address = disclosed(data.get("name") or data.get("traderName")), disclosed(data.get("address") or data.get("traderAddress"))
    cur.execute("select core.party_vat_verify(%s, %s, %s, %s, %s)", (pid, data["valid"], name, address, checked_at))
    return 200, {"party_id": pid, "vat": t["vat"], "valid": data["valid"], "name": name, "address": address,
                 "checked_at": checked_at.isoformat(), "request_identifier": data.get("requestIdentifier") or None}
