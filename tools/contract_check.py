#!/usr/bin/env python3
"""Compare two versions of the generated API contract and list the changes that would break an existing client.

    python3 tools/contract_check.py                      openapi/sorlean.yaml against the last commit's (git HEAD)
    python3 tools/contract_check.py --base v1.2          ... against a tag, branch or commit
    python3 tools/contract_check.py old.yaml new.yaml    two files

Exit status: 0 when nothing breaks, 1 when something does (pass --allow-breaking to report without failing, for a
release that announces the break; see /docs/api-compatibility).

Breaking, for a client written against the old contract:
  * an operation removed, or its operationId renamed (generated clients call it by name);
  * a parameter removed, or a parameter or request field that becomes required;
  * a request field removed, a type or enum value it accepted no longer accepted;
  * a success status removed; a response field removed, no longer always present, or with a new type (null included);
  * a resource schema losing a field.
Reported but not breaking: additions (operations, optional parameters, response fields), and new enum values in
responses, which a client that switches over every value should handle.

A security fix may break the contract without a deprecation (see /docs/api-compatibility): each such break is listed
in SECURITY_FIXES with its reason, and reported as SECURITY instead of failing.
"""
import argparse, os, subprocess, sys
import yaml

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SPEC = os.path.join("openapi", "sorlean.yaml")
METHODS = ("get", "post", "put", "patch", "delete")
Loader = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
# breaks shipped as security fixes, announced in /docs/whats-new: the message as reported -> why it could not wait
SECURITY_FIXES = {
    "PATCH /core/party_bank_accounts/{id} body.trusted: removed":
        "only core.party_bank_account_trust confirms a payee account, by someone other than who entered it (migration 0015)",
    "PATCH /accounting/bank_statement_lines/{id} body.journal_entry_id: removed":
        "set by statement_line_reconcile and the matching rules (migration 0017)",
    "PATCH /accounting/journal_entries/{id} body.integrity_hash: removed":
        "computed when the entry is posted (migration 0017)",
    "PATCH /accounting/journal_entries/{id} body.name: removed":
        "assigned from the journal sequence when posted (migration 0017)",
    "PATCH /hr/expenses/{id} body.approved_by: removed":
        "recorded by hr.expense_approve (migration 0017)",
    "PATCH /hr/expenses/{id} body.journal_entry_id: removed":
        "set by hr.expense_post (migration 0017)",
    "PATCH /hr/leave_allocations/{id} body.state: removed":
        "moved by hr.leave_allocation_approve (migration 0017)",
    "PATCH /hr/leaves/{id} body.approved_by: removed":
        "recorded by hr.leave_approve (migration 0017)",
    "PATCH /hr/leaves/{id} body.second_approved_by: removed":
        "recorded by hr.leave_approve (migration 0017)",
    "PATCH /pos/sessions/{id} body.cash_closing_counted: removed":
        "recorded by the session close action (migration 0017)",
    "PATCH /pos/sessions/{id} body.cash_closing_expected: removed":
        "computed by the session close action (migration 0017)",
    "PATCH /pos/sessions/{id} body.cash_opening: removed":
        "recorded by the session open action (migration 0017)",
    "PATCH /pos/sessions/{id} body.journal_entry_id: removed":
        "set when the session is posted (migration 0017)",
    "PATCH /purchasing/purchase_orders/{id} body.approved_at: removed":
        "recorded by purchasing.order_confirm (migration 0017)",
    "PATCH /purchasing/purchase_orders/{id} body.approved_by: removed":
        "recorded by purchasing.order_confirm (migration 0017)",
    "PATCH /purchasing/purchase_orders/{id} body.is_locked: removed":
        "set by purchasing.order_confirm and purchasing.order_set_locked (migration 0017)",
    "PATCH /sales/sales_orders/{id} body.is_locked: removed":
        "set by sales.order_confirm and sales.order_set_locked (migration 0017)",
}


def load(text):
    return yaml.load(text, Loader=Loader)


class Diff:
    def __init__(self, old, new):
        self.old, self.new = old, new
        self.breaking, self.notable, self.added = [], [], []

    def resolve(self, spec, s):
        seen = 0
        while isinstance(s, dict) and "$ref" in s and seen < 20:
            parts = s["$ref"].lstrip("#/").split("/")
            s = spec
            for p in parts:
                s = s.get(p, {})
            seen += 1
        return s or {}

    @staticmethod
    def types(s):
        t = s.get("type")
        out = set(t if isinstance(t, list) else [t] if t else [])
        if s.get("nullable"):
            out.add("null")
        for alt in s.get("anyOf") or s.get("oneOf") or []:
            out |= Diff.types(alt)
        return out

    def schema(self, o, n, where, req, depth=0, seen=None):
        """Compare one schema in a request (req=True: the client sends it) or a response (the client reads it)."""
        seen = seen if seen is not None else set()
        key = (id(o), id(n))
        if depth > 12 or key in seen:
            return
        seen.add(key)
        o, n = self.resolve(self.old, o), self.resolve(self.new, n)
        to, tn = self.types(o), self.types(n)
        if to and tn and to != tn:
            if req and to - tn:
                self.breaking.append(f"{where}: no longer accepts {', '.join(sorted(to - tn))}")
            if not req and tn - to:
                self.breaking.append(f"{where}: may now be {', '.join(sorted(tn - to))}")
        eo, en = set(map(str, o.get("enum") or [])), set(map(str, n.get("enum") or []))
        if eo and en:
            if req and eo - en:
                self.breaking.append(f"{where}: no longer accepts {', '.join(sorted(eo - en))}")
            if not req and en - eo:
                self.notable.append(f"{where}: new values {', '.join(sorted(en - eo))}")
        elif req and en and not eo:
            self.breaking.append(f"{where}: now limited to {', '.join(sorted(en))}")
        po, pn = o.get("properties") or {}, n.get("properties") or {}
        ro, rn = set(o.get("required") or []), set(n.get("required") or [])
        for name in po.keys() - pn.keys():
            self.breaking.append(f"{where}.{name}: removed")
        for name in pn.keys() - po.keys():
            if req and name in rn:
                self.breaking.append(f"{where}.{name}: new required field")
            else:
                self.added.append(f"{where}.{name}")
        if req:
            for name in (rn - ro) & po.keys():
                self.breaking.append(f"{where}.{name}: now required")
        else:
            for name in (ro - rn) & pn.keys():
                self.breaking.append(f"{where}.{name}: no longer always present")
        for name in po.keys() & pn.keys():
            self.schema(po[name], pn[name], f"{where}.{name}", req, depth + 1, seen)
        if "items" in o and "items" in n:
            self.schema(o["items"], n["items"], f"{where}[]", req, depth + 1, seen)

    def params(self, spec, op):
        out = {}
        for p in op.get("parameters") or []:
            p = self.resolve(spec, p)
            out[(p.get("in"), p.get("name"))] = p
        return out

    def body(self, spec, op):
        rb = self.resolve(spec, op.get("requestBody") or {})
        return rb.get("required", False), ((rb.get("content") or {}).get("application/json") or {}).get("schema")

    def responses(self, spec, op):
        out = {}
        for code, r in (op.get("responses") or {}).items():
            if str(code).startswith("2"):
                r = self.resolve(spec, r)
                out[str(code)] = ((r.get("content") or {}).get("application/json") or {}).get("schema")
        return out

    def run(self):
        po, pn = self.old.get("paths") or {}, self.new.get("paths") or {}
        for path in sorted(po.keys() | pn.keys()):
            for m in METHODS:
                o, n = (po.get(path) or {}).get(m), (pn.get(path) or {}).get(m)
                where = f"{m.upper()} {path}"
                if o and not n:
                    self.breaking.append(f"{where}: operation removed")
                    continue
                if n and not o:
                    self.added.append(where)
                    continue
                if not o:
                    continue
                if o.get("operationId") != n.get("operationId"):
                    self.breaking.append(f"{where}: operationId {o.get('operationId')} renamed {n.get('operationId')}")
                if n.get("deprecated") and not o.get("deprecated"):
                    self.notable.append(f"{where}: deprecated")
                ao, an = self.params(self.old, o), self.params(self.new, n)
                for k in ao.keys() - an.keys():
                    self.breaking.append(f"{where}: {k[0]} parameter {k[1]} removed")
                for k in an.keys() - ao.keys():
                    (self.breaking if an[k].get("required") else self.added).append(
                        f"{where}: {k[0]} parameter {k[1]}" + (" added as required" if an[k].get("required") else ""))
                for k in ao.keys() & an.keys():
                    if an[k].get("required") and not ao[k].get("required"):
                        self.breaking.append(f"{where}: {k[0]} parameter {k[1]} now required")
                    self.schema(ao[k].get("schema") or {}, an[k].get("schema") or {}, f"{where} ?{k[1]}", True)
                (ro, so), (rn, sn) = self.body(self.old, o), self.body(self.new, n)
                if rn and not ro:
                    self.breaking.append(f"{where}: request body now required")
                if so and sn:
                    self.schema(so, sn, f"{where} body", True)
                xo, xn = self.responses(self.old, o), self.responses(self.new, n)
                for code in xo.keys() - xn.keys():
                    self.breaking.append(f"{where}: success status {code} removed")
                for code in xo.keys() & xn.keys():
                    if xo[code] and xn[code]:
                        self.schema(xo[code], xn[code], f"{where} -> {code}", False)
        co, cn = (self.old.get("components") or {}).get("schemas") or {}, (self.new.get("components") or {}).get("schemas") or {}
        for name in sorted(co.keys() - cn.keys()):
            self.breaking.append(f"schema {name}: removed")
        # the same component may be reached from many operations: keep each message once
        self.breaking, self.notable, self.added = (sorted(set(x)) for x in (self.breaking, self.notable, self.added))
        return self


def main():
    ap = argparse.ArgumentParser(description="List breaking changes between two versions of the API contract.")
    ap.add_argument("old", nargs="?", help="old contract file (default: openapi/sorlean.yaml at --base)")
    ap.add_argument("new", nargs="?", default=os.path.join(ROOT, SPEC), help="new contract file (default: the working copy)")
    ap.add_argument("--base", default="HEAD", help="git revision whose contract is the old one (default HEAD)")
    ap.add_argument("--allow-breaking", action="store_true", help="report breaking changes without failing")
    ap.add_argument("--verbose", action="store_true", help="also list every addition")
    a = ap.parse_args()
    if a.old:
        old = load(open(a.old, encoding="utf-8"))
    else:
        r = subprocess.run(["git", "-C", ROOT, "show", f"{a.base}:{SPEC}"], capture_output=True, text=True)
        if r.returncode:
            sys.exit(f"cannot read {SPEC} at {a.base}: {r.stderr.strip()}")
        old = load(r.stdout)
    d = Diff(old, load(open(a.new, encoding="utf-8"))).run()
    security = [x for x in d.breaking if x in SECURITY_FIXES]
    d.breaking = [x for x in d.breaking if x not in SECURITY_FIXES]
    print(f"contract {old.get('info', {}).get('version')} -> {d.new.get('info', {}).get('version')}: "
          f"{len(d.breaking)} breaking, {len(security)} security fixes, {len(d.notable)} to note, {len(d.added)} additions")
    for x in d.breaking:
        print("  BREAKING  " + x)
    for x in security:
        print("  SECURITY  " + x + ": " + SECURITY_FIXES[x])
    for x in d.notable:
        print("  note      " + x)
    for x in d.added if a.verbose else []:
        print("  added     " + x)
    sys.exit(1 if d.breaking and not a.allow_breaking else 0)


if __name__ == "__main__":
    main()
