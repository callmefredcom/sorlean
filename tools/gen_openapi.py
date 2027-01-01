#!/usr/bin/env python3
"""Generate the SORlean OpenAPI 3.1 specification from the live PostgreSQL catalog.

The database is the single source of truth: tables, columns, types, CHECK
enumerations, foreign keys, COMMENTs and '@action' functions become resources,
schemas and operations. Nothing in the spec is written by hand except the
shared components below.

Usage:  PGHOST=/tmp PGUSER=postgres python3 tools/gen_openapi.py sorlean openapi/
        SORLEAN_SPEC_EXTENSIONS=1 adds the installation's own extensions (the schemas core.apply_extension_conventions
        secured) as domains: the contract a deployment serves (server/bootstrap.py), never the one committed in openapi/.
Output: openapi/sorlean.yaml          every domain
        openapi/domains/<domain>.yaml one self-contained spec per domain
        openapi/ACTIONS.md            one-line index of every action
"""
import json, os, re, subprocess, sys
import yaml

DB = sys.argv[1] if len(sys.argv) > 1 else "sorlean"
OUT = sys.argv[2] if len(sys.argv) > 2 else "openapi"
SCHEMAS = ["core", "comms", "catalog", "crm", "sales", "accounting", "inventory", "purchasing",
           "mfg", "hr", "project", "pos", "web", "marketing"]
DOMAIN_DOC = {
    "core": "Kernel: parties, companies, users and roles, reference data, attachments, events, settings.",
    "comms": "Messages, followers, activities, templates, channels, calendar, ratings — for any record.",
    "catalog": "Products, variants, attributes, price lists, vendor prices.",
    "crm": "Sales teams, leads and opportunities.",
    "sales": "Quotations, sales orders, invoicing from orders, loyalty and coupons.",
    "accounting": "Journal entries, invoices and bills, taxes, payments, bank reconciliation, analytics, reports.",
    "inventory": "Warehouses, locations, transfers, stock movements, stock levels, lots, supply routes, carriers.",
    "purchasing": "Requests for quotation, purchase orders, vendor bills, agreements.",
    "mfg": "Bills of materials, production orders, work orders, repair, maintenance.",
    "hr": "Employees, contracts, skills, attendance, time off, expenses, recruitment, fleet, lunch.",
    "project": "Projects, tasks, milestones, timesheets.",
    "pos": "Point of sale: registers, sessions, tickets, payments, restaurant floors.",
    "web": "Websites, pages, e-commerce, blog, forum, e-learning, surveys, gamification.",
    "marketing": "Campaigns, mailing lists and mailings, tracked links, events and registrations.",
}
# never exposed / exposed read-only
HIDDEN = {"core._base", "core.idempotency_key", "core.hook"}   # plus tables flagged internal
READ_ONLY = {"core.audit_log", "core.event", "core.llm_call", "core.rls_rule", "core.setting_definition", "web.karma_log",
             "web.page_view", "marketing.link_click", "inventory.stock_level", "accounting.reconciliation",
             "core.workflow_run", "core.workflow_step_run", "core.webhook_delivery"}
PLURAL_OVERRIDES = {"person_skill": "person_skills", "status_update": "status_updates", "equipment": "equipment",
                    "lunch_topup": "lunch_topups", "content_progress": "content_progress", "mailing_delivery": "mailing_deliveries",
                    "floor_status": "floor_status", "oee_daily": "oee_daily", "sale_analysis": "sale_analysis", "stock_status": "stock_status"}
# entities with a printable document: GET /{domain}/{resources}/{id}/pdf (reports/*.typ via server/pdf.py)
PDF_DOCS = {
    "accounting.journal_entry": "the customer invoice, credit note or vendor bill (types customer_invoice, customer_credit_note, vendor_bill, vendor_credit_note; other types return 404)",
    "sales.sales_order": "the quotation (state draft/sent) or order confirmation",
    "purchasing.purchase_order": "the request for quotation (state draft/sent) or purchase order",
    "inventory.transfer": "the delivery slip — descriptions and quantities only, never prices",
    "accounting.dunning": "the payment reminder letter for the account holder's overdue invoices at its current dunning level",
}


def sql(query):
    out = subprocess.run(["psql", "-d", DB, "-AtX", "-v", "ON_ERROR_STOP=1", "-c", query],
                         capture_output=True, text=True)
    if out.returncode:
        sys.exit(out.stderr)
    return json.loads(out.stdout or "null") or []


def plural(name):
    if name in PLURAL_OVERRIDES:
        return PLURAL_OVERRIDES[name]
    if re.search(r"(s|x|ch|sh)$", name):
        return name + "es"
    if re.search(r"[^aeiou]y$", name):
        return name[:-1] + "ies"
    return name + "s"


def pascal(s):
    return "".join(p.capitalize() for p in re.split(r"[._]", s))


if os.environ.get("SORLEAN_SPEC_EXTENSIONS") == "1":
    for e in sql("select json_agg(json_build_object('name', n.nspname, 'comment', obj_description(n.oid, 'pg_namespace')) order by n.nspname) "
                 "from pg_namespace n where n.nspname = any(core.extension_schemas())"):
        SCHEMAS.append(e["name"])
        DOMAIN_DOC[e["name"]] = e["comment"] or "An extension of this installation."
IN = "(" + ",".join(f"'{s}'" for s in SCHEMAS) + ")"

RELS = sql(f"""
select json_agg(t order by t.name) from (
  select n.nspname || '.' || c.relname as name, n.nspname as schema, c.relname as rel, c.relkind as kind,
         obj_description(c.oid) as comment,
         (select json_agg(json_build_object(
             'name', a.attname, 'type', format_type(a.atttypid, a.atttypmod), 'notnull', a.attnotnull,
             'default', pg_get_expr(d.adbin, d.adrelid), 'generated', a.attgenerated <> '' or a.attidentity = 'a',
             'comment', col_description(c.oid, a.attnum)) order by a.attnum)
            from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
           where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped) as columns,
         (select json_agg(pg_get_constraintdef(k.oid)) from pg_constraint k where k.conrelid = c.oid and k.contype = 'c') as checks,
         (select json_object_agg(a.attname, fn.nspname || '.' || fc.relname)
            from pg_constraint k join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
            join pg_class fc on fc.oid = k.confrelid join pg_namespace fn on fn.oid = fc.relnamespace
           where k.conrelid = c.oid and k.contype = 'f' and array_length(k.conkey, 1) = 1) as fks,
         (select json_agg(a.attname order by x.ord) from pg_index i, unnest(i.indkey) with ordinality x(attnum, ord)
            join pg_attribute a on a.attrelid = c.oid and a.attnum = x.attnum where i.indrelid = c.oid and i.indisprimary) as pk
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where c.relkind in ('r', 'v') and n.nspname in {IN}
     and coalesce(obj_description(c.oid), '') !~ '\\| flags:.*\\minternal\\M') t""")

FUNCS = sql(f"""
select json_agg(f order by f.name) from (
  select n.nspname || '.' || p.proname as name, n.nspname as schema, p.proname as fn,
         pg_get_function_arguments(p.oid) as args, pg_get_function_result(p.oid) as result,
         p.provolatile as volatility, obj_description(p.oid) as comment,
         coalesce(p.prosrc, '') as src
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in {IN} and obj_description(p.oid) like '@action%') f""")

REL_BY_NAME = {r["name"]: r for r in RELS}

# who may read and write each table, as core.apply_conventions() compiled it from the grants (core.rls_rule): published as
# x-access so a caller knows the level a domain grant needs before trying
RLS = {r["entity"]: r for r in (sql("select json_agg(json_build_object('entity', entity, 'domain', domain, 'read', read_level, 'write', write_level)) from core.rls_rule") or [])}
FLAGS_RE = re.compile(r"\|\s*flags:\s*([a-z, -]+)")
EMIT_RE = re.compile(r"core\.emit\('([a-z_]+(?:\.[a-z_]+)+)'")   # the literal topics an action emits, as core.event_topics() finds them

# domains with a fixed value list ("create domain x as text check (value in (...))") become enums wherever they type
# an action parameter, so clients offer a picker instead of a free text box
DOMAINS = {d["name"]: d for d in (sql(f"""
select json_agg(d) from (
  select n.nspname || '.' || t.typname as name, obj_description(t.oid, 'pg_type') as comment,
         array(select pg_get_constraintdef(c.oid) from pg_constraint c where c.contypid = t.oid and c.contype = 'c') as checks
    from pg_type t join pg_namespace n on n.oid = t.typnamespace
   where t.typtype = 'd' and n.nspname in {IN}) d""") or [])}


def domain_enum(name):
    d = DOMAINS.get(name)
    if not d:
        return None
    for chk in d["checks"] or []:
        m = re.fullmatch(r"CHECK \(\(?\(?VALUE\)?(?:::\w+)? = ANY \(\(?ARRAY\[(.*)\]\)?(?:::\w+\[\])?\)\)\)?", chk)
        if m:
            return [re.sub(r"^'(.*)'(?:::\w+)?$", r"\1", x.strip()).replace("''", "'") for x in split_args(m.group(1))]
    return None

# ------------------------------------------------- action argument references
# The table an action argument like journal_id / journal_entry_ids refers to, inferred from the catalog:
# FK columns of the same name in the action's schema that agree on one target, or a table name
# matching the argument (exact, or schema-prefixed: order -> sales.sales_order), preferring the
# action's schema, then core, then a unique match anywhere. Ambiguity means no annotation.
TABLES = [r for r in RELS if r["kind"] == "r"]
FK_TARGETS = {}   # (schema, column name) -> set of referenced tables
for _r in TABLES:
    for _col, _target in (_r.get("fks") or {}).items():
        FK_TARGETS.setdefault((_r["schema"], _col), set()).add(_target)


def _base_target(schema, base):
    for sch in (schema, "core"):
        if REL_BY_NAME.get(f"{sch}.{base}", {}).get("kind") == "r":
            return f"{sch}.{base}"
        pre = [r["name"] for r in TABLES if r["schema"] == sch and r["rel"].endswith("_" + base)]
        if pre:
            return pre[0] if len(pre) == 1 else None
    exact = [r["name"] for r in TABLES if r["rel"] == base]
    if exact:
        return exact[0] if len(exact) == 1 else None
    suffixed = [r["name"] for r in TABLES if r["rel"].endswith("_" + base)]
    return suffixed[0] if len(suffixed) == 1 else None


def action_ref(fn, key):
    m = re.fullmatch(r"([a-z0-9_]+)_ids?", key)
    if not m:
        return None
    base = m.group(1)
    # the action's own name can qualify a generic argument: statement_line_reconcile(line_id) -> statement_line
    for r in TABLES:
        if r["schema"] == fn["schema"] and r["rel"].endswith("_" + base) and r["rel"] in fn["fn"]:
            return r["name"]
    targets = FK_TARGETS.get((fn["schema"], base + "_id"))
    if targets and len(targets) == 1:
        return next(iter(targets))
    if REL_BY_NAME.get(f"{fn['schema']}.{base}", {}).get("kind") == "r":
        return f"{fn['schema']}.{base}"
    # name matches outside the action's schema are kept only when the function body names the table
    for i in range(len(words := base.split("_"))):   # shipping_party -> party, writeoff_account -> account
        t = _base_target(fn["schema"], "_".join(words[i:]))
        if t and re.search(r"(?<![\w.])" + re.escape(t) + r"(?!\w)", fn["src"]):
            return t
    return None

# ---------------------------------------------------------------- type mapping
RANGE = {"tstzrange": "date-time", "daterange": "date", "numrange": None}


def json_type(pg):
    """PostgreSQL type name -> JSON Schema."""
    pg = pg.strip()
    if pg.endswith("[]"):
        return {"type": "array", "items": json_type(pg[:-2])}
    base = re.sub(r"\(.*\)", "", pg)
    if base in DOMAINS:
        vals = domain_enum(base)
        out = {"type": "string"}
        if vals:
            out["enum"] = vals
        if DOMAINS[base].get("comment"):
            out["description"] = DOMAINS[base]["comment"]
        return out
    if base in ("bigint", "integer", "smallint"):
        return {"type": "integer"} if base != "bigint" else {"type": "integer", "format": "int64"}
    if base in ("numeric", "double precision", "real"):
        return {"type": "number"}
    if base == "boolean":
        return {"type": "boolean"}
    if base == "date":
        return {"type": "string", "format": "date"}
    if base == "timestamp with time zone":
        return {"type": "string", "format": "date-time"}
    if base == "time without time zone":
        return {"type": "string", "format": "time"}
    if base == "interval":
        return {"type": "string", "format": "duration", "description": "ISO 8601 duration, e.g. P2D or PT30M."}
    if base == "uuid":
        return {"type": "string", "format": "uuid"}
    if base in ("jsonb", "json"):
        return {}
    if base == "bytea":
        return {"type": "string", "format": "byte"}
    if base in RANGE:
        item = {"type": "number"} if RANGE[base] is None else {"type": "string", "format": RANGE[base]}
        return {"type": "object", "description": "Half-open interval [from, to). Omit or null a bound for unbounded.",
                "properties": {"from": {**item, "type": [item["type"], "null"]}, "to": {**item, "type": [item["type"], "null"]}}}
    return {"type": "string"}


def enum_values(rel, col):
    for chk in rel.get("checks") or []:
        # only a constraint that is exactly "col IN (...)" defines the column's value set
        m = re.fullmatch(r"CHECK \(\(\(?" + re.escape(col) + r"\)?(?:::\w+)? = ANY \(\(?ARRAY\[(.*)\]\)?(?:::\w+\[\])?\)\)\)", chk)
        if m and " OR " not in chk and " AND " not in chk:
            vals = []
            for item in split_args(m.group(1)):
                item = re.sub(r"::[\w ]+$", "", item.strip()).strip("()")
                item = re.sub(r"::[\w ]+$", "", item)
                vals.append(item[1:-1].replace("''", "'") if item.startswith("'") else item)
            return vals
    return None


def clean_comment(c):
    return re.sub(r"\s*\|\s*flags:.*$", "", c or "", flags=re.S).strip()


# descriptions for self-explanatory columns that carry no COMMENT in the database
DEFAULT_DOC = {
    "id": "Primary key.", "name": "Display name / title.", "active": "False = archived: hidden from default lists but kept for history.",
    "sequence": "Display order (lower first).", "code": "Short unique code.", "description": "Free-text description.", "note": "Internal note.",
    "company_id": "Company the row belongs to (defaults to the active company).", "party_id": "The customer, vendor or contact concerned.",
    "owner_id": "User responsible for the row.", "user_id": "User concerned.", "color": "Colour index (0-11) for kanban cards and tags.",
    "entity": "Kind of row this is attached to, as schema.table (e.g. sales.sales_order).", "entity_id": "Id of the row this is attached to.",
    "state": "Life-cycle state.", "status": "Status.", "kind": "Variant of the record; see the allowed values.", "type": "Type; see the allowed values.",
    "date": "Date of the record.", "quantity": "Quantity.", "amount": "Amount.", "priority": "Priority (higher = more urgent).",
    "source": "Attribution source (core.lookup code, scope marketing.source).", "medium": "Attribution medium (core.lookup code, scope marketing.medium).",
    "campaign_id": "Marketing campaign credited.", "origin": "Reference of the document that caused this one.", "is_published": "Visible on the website.",
    "email": "E-mail address.", "phone": "Phone number.", "lang": "Language code.", "tz": "IANA time zone.", "barcode": "Barcode.", "url": "URL.",
    "title": "Title.", "body": "Content.", "discount": "Discount in percent (0-100).", "unit_price": "Unit price before discount and tax.",
    "variant_id": "Product variant.", "product_id": "Product.", "category_id": "Category.", "unit_id": "Unit of the quantity.",
    "currency_id": "Currency of the amounts.", "access_token": "Secret token giving link-based access to this row.", "rrule": "Recurrence as an RFC 5545 RRULE.",
    "scheduled_at": "When it is planned to happen.", "sent_at": "When it was sent.", "done_at": "When it was completed.", "closed_at": "When it was closed.",
    "opened_at": "When it was opened.", "started_at": "When it started.", "ordered_at": "Order date.", "deadline_at": "Deadline.", "reason": "Reason.",
    "ref": "External or internal reference.", "label": "Label.", "level": "Level.", "price": "Price.", "value": "Value.", "address": "Address.",
    "job_title": "Job title.", "parent_id": "Parent row in the hierarchy.", "stage_id": "Pipeline stage (core.stage).", "tax_ids": "Ids of accounting.tax rows applied.",
    "valid": "Period during which the row applies.", "period": "Time period covered.", "lines": "Line items (JSON array).", "settings": "Options (JSON object).",
}

SERVER_SET = re.compile(r"server[ -](computed|maintained|set)|\(server |^Server (computed|set)", re.I)
BASE_COLS = {"id", "created_at", "updated_at", "created_by", "updated_by", "deleted_at"}
INTERNAL_COLS = {"search_vector"}   # maintained by the database, never returned


# Comment markers a column can carry for clients: [label: Available in POS] names the field on screens (instead of the
# column name humanised), [references pos.category] says which table an id array (bigint[]) points to when its name
# does not (tax_ids -> accounting.tax is inferred).
LABEL_MARK = re.compile(r"\s*\[label:\s*([^\]]+)\]")
# "[deprecated: use X instead; removed after 2027-06-30]" in a column or action comment: still served, flagged in the
# contract so clients move before it goes (see client/public/docs/api-compatibility.md)
DEPRECATED = re.compile(r"\s*\[deprecated(?::\s*([^\]]*))?\]")
REFS_MARK = re.compile(r"\s*\[references\s+([a-z_]+\.[a-z_]+)\]")


def array_ref(rel, col):
    """The table a bigint[] column of ids points to: its [references] marker, else inferred from its name."""
    m = REFS_MARK.search(col["comment"] or "")
    if m:
        return m.group(1)
    if col["type"] != "bigint[]" or not col["name"].endswith("_ids"):
        return None
    return _base_target(rel["schema"], col["name"][:-4])


def column_schema(rel, col):
    s = json_type(col["type"])
    raw = col["comment"] or ""
    label = LABEL_MARK.search(raw)
    desc = REFS_MARK.sub("", LABEL_MARK.sub("", raw)).replace("[action-only] ", "").replace("[action-only]", "").replace(" [action-name]", "").replace("[action-name]", "").strip()
    if label:
        s["x-label"] = label.group(1).strip()
    dep = DEPRECATED.search(desc)
    if dep:
        s["deprecated"] = True
        s["x-deprecation"] = (dep.group(1) or "").strip()
        desc = DEPRECATED.sub("", desc).strip()
    fk = (rel.get("fks") or {}).get(col["name"])
    aref = None if fk else array_ref(rel, col)
    if aref:
        s["x-references"] = aref
    if fk:
        desc = (desc + " " if desc else "") + f"Id of {'an' if fk[0] in 'aeiou' else 'a'} {fk} row."
        s["x-references"] = fk
    elif col["name"] in ("created_by", "updated_by") or (col["name"].endswith("_by") and col["type"] == "bigint"):
        s["x-references"] = "core.app_user"
    ev = enum_values(rel, col["name"])
    if ev:
        base = s.get("type")
        s["enum"] = [int(v) if base == "integer" else float(v) if base == "number" else v for v in ev]
    if not desc and col["name"] in DEFAULT_DOC:
        desc = DEFAULT_DOC[col["name"]]
    if not desc:
        n = col["name"]
        desc = (("True when " + n[3:].replace("_", " ") + ".") if n.startswith("is_") else
                (n[:-3].replace("_", " ").capitalize() + " timestamp.") if n.endswith("_at") else
                (n[:-3].replace("_", " ").capitalize() + " date.") if n.endswith("_on") else n.replace("_", " ").capitalize() + ".")
    if desc:
        s["description"] = desc
    comment = col["comment"] or ""
    if "never returned by the API" in comment:
        s["writeOnly"] = True
    elif (col["name"] in BASE_COLS or col["generated"] or "[action-only]" in comment or SERVER_SET.search(comment)
          or rel["kind"] == "v"):
        s["readOnly"] = True
    if "[action-only]" in comment:
        s["x-changed-by"] = "action"
    if "[action-name]" in comment:
        s["x-action-name"] = True   # the value names an @action function (schema.function): clients render an action picker
    d = col["default"]
    if d and not s.get("readOnly"):
        m = re.fullmatch(r"'(.*)'::[a-z_ \[\]]+", d)
        if m and s.get("type") == "string":
            s["default"] = m.group(1)
        elif d in ("true", "false"):
            s["default"] = d == "true"
        elif re.fullmatch(r"-?\d+(\.\d+)?", d):
            s["default"] = float(d) if "." in d else int(d)
    if not col["notnull"] and "type" in s and not isinstance(s["type"], list):
        s["type"] = [s["type"], "null"]
        if s.get("enum"):
            s["enum"] = s["enum"] + [None]   # OpenAPI 3.1: a nullable enumeration lists null among its values
    return s


# ------------------------------------------------------------ shared components
def shared_components():
    problem = {
        "type": "object", "required": ["type", "title", "status", "code"],
        "description": "RFC 9457 problem details. `code` is stable and machine-readable; `hint` says how to recover.",
        "properties": {
            "type": {"type": "string", "format": "uri-reference"},
            "title": {"type": "string"},
            "status": {"type": "integer"},
            "code": {"type": "string", "description": "Stable error code, e.g. entry_unbalanced, credit_limit, not_found, action_only, permission_denied, validation_failed, conflict.", "examples": ["order_not_quotation"]},
            "detail": {"type": "string", "description": "Human-readable explanation."},
            "hint": {"type": "string", "description": "What to do next, when the server knows."},
            "field": {"type": "string", "description": "Offending field for validation errors."},
        }}

    def resp(desc):
        return {"description": desc, "content": {"application/problem+json": {"schema": {"$ref": "#/components/schemas/Problem"}}}}

    return {
        "securitySchemes": {"apiKey": {"type": "http", "scheme": "bearer",
                                       "description": "API key of a user (core.credential kind api_key). Agents should use a dedicated user of kind `agent` with the narrowest roles that do the job."}},
        "schemas": {
            "Problem": problem,
            "Filter": {
                "type": "object",
                "description": "Conditions combined with AND. Key = column name. Value = a literal (equals) or an object with one operator: eq, ne, gt, gte, lt, lte, in (array), like, ilike (SQL patterns with %), is_null (boolean), contains (array or JSON containment, e.g. on `extra`), overlaps (ranges and arrays). Combine with the keys `or` and `and` (arrays of Filter objects) and `not` (a Filter object); they nest.",
                "additionalProperties": True,
                "examples": [{"state": "confirmed", "gross_total": {"gte": 1000}, "party_id": {"in": [10, 12]}},
                             {"or": [{"email": {"ilike": "%@acme.com"}}, {"name": {"ilike": "acme%"}}]},
                             {"not": {"state": {"in": ["cancelled", "done"]}}, "extra": {"contains": {"customer_tier": "gold"}}}],
            },
        },
        "parameters": {
            "Id": {"name": "id", "in": "path", "required": True, "schema": {"type": "integer", "format": "int64"}, "description": "Primary key of the row."},
            "Filter": {"name": "filter", "in": "query", "required": False, "description": "Structured filter as URL-encoded JSON, for anything the simple equality parameters cannot express.",
                       "content": {"application/json": {"schema": {"$ref": "#/components/schemas/Filter"}}}},
            "Search": {"name": "q", "in": "query", "required": False, "schema": {"type": "string"}, "description": "Full-text search: every word must match the start of a word in the row's search fields (name, references, e-mails, phones ...; see core.search_fields), ignoring case and accents. `acme bru` finds Acme Brussels."},
            "TextSearch": {"name": "q", "in": "query", "required": False, "schema": {"type": "string"}, "description": "Case-insensitive substring search on the row's name / code / reference columns."},
            "Expand": {"name": "expand", "in": "query", "required": False, "schema": {"type": "string"},
                       "description": "Comma-separated reference columns (up to 10) to embed: `expand=party_id` adds `party` with the referenced row as you may see it (null when hidden)."},
            "Count": {"name": "count", "in": "query", "required": False, "schema": {"type": "boolean", "default": False}, "description": "Also return `total`, the number of matching rows."},
            "Trash": {"name": "trash", "in": "query", "required": False, "schema": {"type": "string", "enum": ["exclude", "only", "include"], "default": "exclude"},
                      "description": "Rows in the trash (deleted_at set) are left out by default; `only` lists the trash."},
            "Permanent": {"name": "permanent", "in": "query", "required": False, "schema": {"type": "boolean", "default": False},
                          "description": "Delete a row that is already in the trash for good."},
            "Order": {"name": "order", "in": "query", "required": False, "schema": {"type": "string", "default": "id"},
                      "description": "Comma-separated columns; prefix with - for descending. Example: -created_at,id"},
            "Limit": {"name": "limit", "in": "query", "required": False, "schema": {"type": "integer", "minimum": 1, "maximum": 500, "default": 50}, "description": "Page size."},
            "Cursor": {"name": "cursor", "in": "query", "required": False, "schema": {"type": "string"}, "description": "Opaque cursor from `next_cursor` of the previous page, used with the same `order`. Pages are keyed on the last row (rows inserted meanwhile are not skipped or repeated)."},
            "Fields": {"name": "fields", "in": "query", "required": False, "schema": {"type": "string"},
                       "description": "Comma-separated columns to return (default: all). Use it to keep responses small."},
            "IdempotencyKey": {"name": "Idempotency-Key", "in": "header", "required": False, "schema": {"type": "string", "maxLength": 200},
                               "description": "Any unique string. Retrying a request with the same key returns the first response instead of repeating the change, even when the retries run concurrently; reusing a key for a different request returns 422 `idempotency_key_reused`. Send it on every create, delete and action call."},
            "Companies": {"name": "X-Company-Ids", "in": "header", "required": False, "schema": {"type": "string", "examples": ["1", "1,3"]},
                          "description": "Comma-separated company ids to work in (must be among the user's companies); the first is the active company used for new records. Default: the user's own company."},
        },
        "responses": {
            "BadRequest": resp("Malformed request (bad JSON, unknown column, bad filter)."),
            "Unauthorized": resp("Missing or invalid API key."),
            "Forbidden": resp("The user's roles do not allow this (code permission_denied)."),
            "NotFound": resp("No such row, or it is not visible to this user (code not_found)."),
            "Conflict": resp("Conflicts with the current state: duplicate key, row still referenced, concurrent change (code conflict)."),
            "Unprocessable": resp("A business rule or validation refused the request. `code` names the rule and `hint` the remedy."),
            "TooManyRequests": {**resp("Rate limit exceeded (code rate_limited). Wait the number of seconds in `Retry-After`, then retry."),
                                "headers": {"Retry-After": {"schema": {"type": "integer"}, "description": "Seconds until the limit resets."}}},
        },
    }


ERRORS_READ = {"400": {"$ref": "#/components/responses/BadRequest"}, "401": {"$ref": "#/components/responses/Unauthorized"},
               "403": {"$ref": "#/components/responses/Forbidden"}, "429": {"$ref": "#/components/responses/TooManyRequests"}}
ERRORS_ONE = {**ERRORS_READ, "404": {"$ref": "#/components/responses/NotFound"}}
ERRORS_WRITE = {**ERRORS_ONE, "409": {"$ref": "#/components/responses/Conflict"}, "422": {"$ref": "#/components/responses/Unprocessable"}}


def P(name):
    return {"$ref": f"#/components/parameters/{name}"}


# ------------------------------------------------------------------- resources
def build_resource(rel, paths, schemas):
    schema, name = rel["schema"], rel["rel"]
    full = rel["name"]
    is_view = rel["kind"] == "v"
    cols = [c for c in rel["columns"] if c["name"] not in INTERNAL_COLS]
    colnames = [c["name"] for c in cols]
    searchable = any(c["name"] == "search_vector" for c in rel["columns"])
    soft = "deleted_at" in colnames and not is_view
    has_id = "id" in colnames and (is_view or rel.get("pk") == ["id"])
    read_only = is_view or full in READ_ONLY
    title = pascal(full)
    desc = clean_comment(rel["comment"])
    props = {c["name"]: column_schema(rel, c) for c in cols}
    read_schema = {"type": "object", "description": desc, "properties": props, "x-table": full, **({"x-view": True} if is_view else {})}
    flags = FLAGS_RE.search(rel["comment"] or "")
    if flags:   # audited: changes go to core.audit_log; private: read with the write scope; append-only: rows never change
        read_schema["x-flags"] = [f.strip() for f in flags.group(1).split(",") if f.strip()]
    if full in RLS:   # the grant level (read, write, admin) a caller's role needs in this domain to see and to change rows
        read_schema["x-access"] = {"domain": RLS[full]["domain"], "read": RLS[full]["read"], "write": RLS[full]["write"]}
    schemas[title] = read_schema
    writable = {k: v for k, v in props.items() if not v.get("readOnly")}
    required = [c["name"] for c in cols if c["notnull"] and c["default"] is None and c["name"] in writable and not c["generated"]]
    if not read_only:
        schemas[title + "Input"] = {"type": "object", "description": f"Writable fields of {full}.",
                                    "properties": {k: {kk: vv for kk, vv in v.items()} for k, v in writable.items()}}

    base = f"/{schema}/{plural(name)}"
    op = f"{schema}_{name}"
    tag = schema
    label = name.replace("_", " ")
    # equality filters for foreign keys, enumerations, booleans and a few key columns
    params = []
    for c in cols:
        p = props[c["name"]]
        t = p.get("type")
        simple = t[0] if isinstance(t, list) else t
        if c["name"] in ("created_by", "updated_by", "extra") or p.get("writeOnly"):
            continue
        if (c["name"] in (rel.get("fks") or {}) or p.get("enum") or simple == "boolean"
                or c["name"] in ("id", "name", "code", "ref", "email", "entity", "entity_id", "barcode", "sku", "login", "date", "scope")):
            ps = {k: v for k, v in p.items() if k in ("type", "format", "enum")}
            if isinstance(ps.get("type"), list):
                ps["type"] = ps["type"][0]
            if ps.get("enum"):
                ps["enum"] = [v for v in ps["enum"] if v is not None]
            params.append({"name": c["name"], "in": "query", "required": False, "schema": ps, "description": f"Only rows where {c['name']} equals this value."})
    fks = [c for c in colnames if c in (rel.get("fks") or {}) and not props[c].get("writeOnly")]
    list_params = params + [P("Filter")] + ([P("Search")] if searchable else [P("TextSearch")] if {"name", "code", "ref", "title"} & set(colnames) else []) \
        + [P("Order"), P("Limit"), P("Cursor"), P("Count"), P("Fields")] + ([P("Expand")] if fks else []) + ([P("Trash")] if soft else []) + [P("Companies")]
    page = {"type": "object", "required": ["data"], "properties": {
        "data": {"type": "array", "items": {"$ref": f"#/components/schemas/{title}"}},
        "next_cursor": {"type": ["string", "null"], "description": "Pass as `cursor` to get the next page; null on the last page."},
        "total": {"type": "integer", "description": "Number of matching rows (only with count=true)."}}}
    kind = "view (read-only, derived)" if is_view else "table"
    paths[base] = {"get": {
        "operationId": f"{op}_list", "tags": [tag],
        "summary": f"List {label if PLURAL_OVERRIDES.get(name) == name else plural(label)}",   # 'equipment', 'floor status': no plural
        "description": f"{desc}\n\nReturns a page of {full} rows ({kind}), filtered by the query parameters, restricted to what the user may see.",
        "parameters": list_params,
        "responses": {"200": {"description": "A page of rows.", "content": {"application/json": {"schema": page}}}, **ERRORS_READ}}}
    if is_view:
        return
    if not read_only:
        create_schema = {"allOf": [{"$ref": f"#/components/schemas/{title}Input"}]}
        if required:
            create_schema["allOf"].append({"type": "object", "required": required})
        action_cols = [c["name"] for c in cols if "[action-only]" in (c["comment"] or "")]
        note = ""
        if action_cols:
            note = "\n\n" + " ".join(f"`{c}` cannot be set here: " + (next(x["comment"] for x in cols if x["name"] == c).replace("[action-only] ", "")) for c in action_cols)
        paths[base]["post"] = {
            "operationId": f"{op}_create", "tags": [tag],
            "summary": f"Create a {label}",
            "description": f"Creates a {full} row. Omitted fields take their defaults; read-only fields are computed by the server.{note}",
            "parameters": [P("IdempotencyKey"), P("Companies")],
            "requestBody": {"required": True, "content": {"application/json": {"schema": create_schema}}},
            "responses": {"201": {"description": "The created row.", "content": {"application/json": {"schema": {"$ref": f"#/components/schemas/{title}"}}}}, **ERRORS_WRITE}}
    if has_id:
        item = {"parameters": [P("Id")], "get": {
            "operationId": f"{op}_get", "tags": [tag], "summary": f"Get a {label}",
            "description": f"Returns one {full} row by id.",
            "parameters": [P("Fields")] + ([P("Expand")] if fks else []) + [P("Companies")],
            "responses": {"200": {"description": "The row.", "content": {"application/json": {"schema": {"$ref": f"#/components/schemas/{title}"}}}}, **ERRORS_ONE}}}
        if not read_only:
            item["patch"] = {
                "operationId": f"{op}_update", "tags": [tag], "summary": f"Update a {label}",
                "description": f"Changes the given fields of a {full} row; fields not sent are left untouched.",
                "parameters": [P("IdempotencyKey"), P("Companies")],
                "requestBody": {"required": True, "content": {"application/json": {"schema": {"$ref": f"#/components/schemas/{title}Input"}}}},
                "responses": {"200": {"description": "The updated row.", "content": {"application/json": {"schema": {"$ref": f"#/components/schemas/{title}"}}}}, **ERRORS_WRITE}}
            item["delete"] = {
                "operationId": f"{op}_delete", "tags": [tag], "summary": f"Delete a {label}",
                "description": (f"Moves a {full} row to the trash (it keeps its messages and attachments and can be restored). "
                                "With permanent=true, deletes a row that is already in the trash for good; trashed rows are purged automatically after the retention period."
                                if soft else
                                f"Deletes a {full} row. Refused with 409 while other rows reference it; documents with history (posted entries, done stock movements) can only be cancelled or reversed through their actions."),
                "parameters": ([P("Permanent")] if soft else []) + [P("IdempotencyKey"), P("Companies")],
                "responses": {"204": {"description": "Deleted."}, **ERRORS_WRITE}}
            if soft:
                paths[base + "/{id}/restore"] = {"parameters": [P("Id")], "post": {
                    "operationId": f"{op}_restore", "tags": [tag], "summary": f"Restore a {label} from the trash",
                    "description": f"Takes a {full} row out of the trash.", "parameters": [P("IdempotencyKey"), P("Companies")],
                    "responses": {"200": {"description": "The restored row.", "content": {"application/json": {"schema": {"$ref": f"#/components/schemas/{title}"}}}}, **ERRORS_WRITE}}}
        paths[base + "/{id}"] = item
        if full in PDF_DOCS:
            paths[base + "/{id}/pdf"] = {"parameters": [P("Id")], "get": {
                "operationId": f"{op}_pdf", "tags": [tag], "summary": f"Download a {label} as PDF",
                "description": f"Renders {PDF_DOCS[full]} as an A4 PDF, served as a download named after the document number. "
                               "404 when the row does not exist or is not visible to you; 503 `pdf_unavailable` when the PDF engine is missing on the server (run tools/get-typst.sh).",
                "parameters": [P("Companies")],
                "responses": {"200": {"description": "The PDF.", "content": {"application/pdf": {"schema": {"type": "string", "format": "binary"}}}},
                              **ERRORS_ONE,
                              "503": {"description": "The PDF engine is not installed (code pdf_unavailable).",
                                      "content": {"application/problem+json": {"schema": {"$ref": "#/components/schemas/Problem"}}}}}}}
    elif not read_only:
        # link table: rows are identified by their key columns
        keys = rel.get("pk") or []
        paths[base]["delete"] = {
            "operationId": f"{op}_delete", "tags": [tag], "summary": f"Remove a {label}",
            "description": f"Deletes the {full} row identified by its key columns.",
            "parameters": [{"name": k, "in": "query", "required": True, "schema": {kk: vv for kk, vv in props[k].items() if kk in ("type", "format")}} for k in keys] + [P("Companies")],
            "responses": {"204": {"description": "Deleted."}, **ERRORS_WRITE}}


# --------------------------------------------------------------------- actions
def split_args(s):
    parts, depth, cur, quote = [], 0, "", False
    for ch in s:
        if ch == "'":
            quote = not quote
        if not quote:
            if ch in "([":
                depth += 1
            elif ch in ")]":
                depth -= 1
            elif ch == "," and depth == 0:
                parts.append(cur.strip()); cur = ""
                continue
        cur += ch
    if cur.strip():
        parts.append(cur.strip())
    return parts


def result_schema(res):
    res = res.strip()
    if res == "void":
        return None
    m = re.fullmatch(r"TABLE\((.*)\)", res)
    if m:
        props = {}
        for part in split_args(m.group(1)):
            n, t = part.split(" ", 1)
            props[n] = json_type(t)
        return {"type": "array", "items": {"type": "object", "properties": props}}
    m = re.fullmatch(r"SETOF (.*)", res)
    if m:
        return {"type": "array", "items": result_schema(m.group(1))}
    if res in REL_BY_NAME:
        return {"$ref": f"#/components/schemas/{pascal(res)}"}
    return json_type(res)


def build_action(fn, paths):
    comment = fn["comment"][len("@action"):].strip()
    # "[when state in (draft, sent); payment_status in (not_paid)]": the record states the action applies to.
    # Published as x-when so clients only offer the action where it can succeed; the database still checks.
    when = {}
    m_when = re.search(r"\s*\[when ([^\]]+)\]", comment)
    if m_when:
        for clause in m_when.group(1).split(";"):
            mc = re.fullmatch(r"\s*(\w+) in \(([^)]*)\)\s*", clause)
            if mc:
                when[mc.group(1)] = [v.strip() for v in mc.group(2).split(",") if v.strip()]
        comment = (comment[:m_when.start()] + comment[m_when.end():]).strip()
    dep = DEPRECATED.search(comment)
    comment = DEPRECATED.sub("", comment).strip()
    # [labels]: the action returns label data for the records of its *_ids argument; clients offer "Print labels"
    labels = "[labels]" in comment
    comment = comment.replace(" [labels]", "").replace("[labels]", "").strip()
    # [label: …]: the name screens show when the action's name would read badly (as for columns); x-label
    label = LABEL_MARK.search(comment)
    comment = LABEL_MARK.sub("", comment).strip()
    read_only = "Read-only." in comment or fn["volatility"] != "v"
    emits = sorted(set(EMIT_RE.findall(fn["src"])))   # the event topics this action's body emits, for subscribers and workflow triggers
    props, required = {}, []
    for part in split_args(fn["args"]):
        if not part or part.startswith("OUT "):
            continue
        m = re.match(r"(\w+) (.*?)(?: DEFAULT (.*))?$", part)
        pname, ptype, pdefault = m.group(1), m.group(2), m.group(3)
        key = re.sub(r"^p_", "", pname)
        if key == "depth":
            continue
        s = json_type(ptype)
        if pdefault is None:
            required.append(key)
        else:
            lit = re.fullmatch(r"'(.*)'::[a-z_. \[\]]+", pdefault)
            if pdefault in ("true", "false"):
                s["default"] = pdefault == "true"
            elif re.fullmatch(r"-?\d+(\.\d+)?", pdefault):
                s["default"] = float(pdefault) if "." in pdefault else int(pdefault)
            elif lit and s.get("type") == "string":
                s["default"] = lit.group(1)
            elif pdefault.startswith("NULL"):
                s["description"] = "Optional."
            elif "CURRENT_DATE" in pdefault or "now()" in pdefault:
                s["description"] = "Default: today / now."
            elif "core.uid()" in pdefault:
                s["description"] = "Default: the current user."
            elif "core.company_id()" in pdefault:
                s["description"] = "Default: the active company."
        if not s.get("description"):
            s["description"] = (f"Id of the {key[:-3].replace('_', ' ')}." if key.endswith("_id") else
                                f"Ids of the {key[:-4].replace('_', ' ')}s." if key.endswith("_ids") else key.replace("_", " ").capitalize() + ".")
        target = action_ref(fn, key)
        if target and (s.get("type") == "integer" or (s.get("type") == "array" and (s.get("items") or {}).get("type") == "integer")):
            s["x-references"] = target
        props[key] = s
    body = {"type": "object", "properties": props}
    if required:
        body["required"] = required
    rs = result_schema(fn["result"])
    if rs and isinstance(rs.get("type"), str) and rs["type"] != "array":
        rs = {**rs, "type": [rs["type"], "null"]}   # a SQL function may return NULL
    ok = {"description": "Done." if rs is None else "The result.",
          "content": {"application/json": {"schema": {"type": "object", "properties": {"result": rs if rs is not None else {"type": "null"}}}}}}
    summary = re.split(r"(?<=[.:])\s", comment, maxsplit=1)[0].rstrip(".:")
    if len(summary) > 110:
        summary = summary[:107].rsplit(" ", 1)[0] + "…"
    op = {"operationId": f"{fn['schema']}_{fn['fn']}", "tags": [fn["schema"]],
          "summary": summary,
          "description": comment + ("\n\nSafe to call repeatedly: it changes nothing." if read_only
                                    else "\n\nChanges data atomically: either everything happens or nothing does. Send an Idempotency-Key so a retry cannot repeat it."),
          "x-read-only": read_only, "x-sql-function": fn["name"], **({"x-when": when} if when else {}), **({"x-labels": True} if labels else {}),
          **({"x-label": label.group(1).strip()} if label else {}),
          **({"x-emits": emits} if emits else {}),
          **({"deprecated": True, "x-deprecation": (dep.group(1) or "").strip()} if dep else {}),
          "parameters": [P("Companies")] + ([] if read_only else [P("IdempotencyKey")]),
          "requestBody": {"required": bool(required), "content": {"application/json": {"schema": body}}},
          "responses": {"200": ok, **ERRORS_WRITE}}
    paths[f"/{fn['schema']}/actions/{fn['fn']}"] = {"post": op}
    return summary, read_only


INTRO = """\
REST API over the SORlean PostgreSQL schema, generated from the database catalog.

## How to use it (read this first)

1. **Everything is a resource or an action.** Resources (`/{domain}/{resources}`) are plain rows: list, get, create,
   update, delete. Actions (`POST /{domain}/actions/{name}`) are the business operations — confirm an order, post an
   invoice, validate a transfer. They map one-to-one to SQL functions and run in one transaction.
2. **You enter facts, the server derives the rest.** Fields marked read-only (totals, taxes, document numbers, stock
   quantities, statuses) are computed. Create a sales order with a party, add lines with a variant and a quantity,
   and prices, taxes and totals fill in.
3. **State is changed only by actions.** A field such as `state` is read-only; its description names the action that
   moves it (`sales_order_confirm`, `accounting_journal_entry_post`, ...). Writing it directly returns 422 `action_only`.
4. **Errors tell you what to do.** Every error is `application/problem+json` with a stable `code` and, where possible,
   a `hint`. 422 = a business rule said no (fix the data or call the hinted action); 409 = conflict; 404 = missing or
   not visible to you; 403 = your roles do not allow it.
5. **Retry safely.** Send an `Idempotency-Key` header on creates and actions; a retry returns the original result.
6. **Ids link everything.** `*_id` fields reference the resource named in `x-references`, and so do arrays of ids
   (`tax_ids`: each item is an `accounting.tax` id). Generic links use the pair `entity` (`"schema.table"`, e.g.
   `"sales.sales_order"`) + `entity_id` — used by messages, activities, attachments, tags and ratings so they can attach
   to any row. `x-label` is the name a screen shows for a field or an action when its own name would read badly.
7. **Custom and country-specific fields** live in each row's `extra` object; `GET /core/custom_fields` lists the keys
   defined per entity, and only those keys are accepted, with values of the declared type. PATCH merges `extra` key by
   key (send a key with null to remove it).
8. **Find things** with `core_search` (every searchable entity at once) or `q` on a list (full-text, prefix, accent-blind).
   `expand=party_id` embeds referenced rows. Deleting parties, products, leads, projects and tasks moves them to the
   trash (`trash=only` lists it, `POST .../{id}/restore` brings one back).
9. **Some fields may be hidden from you** by your roles (core.field_permission): they are left out of responses and
   cannot be filtered, sorted or written. `GET /me` lists them under `field_restrictions`.
10. **React to change** by polling `GET /core/events?filter={"id":{"gt":<last id>}}` (topics like
   `sales.sales_order.confirmed`) or by registering a webhook (`/core/webhooks`).
11. **Workflows are data.** `core_workflow_create` + `core_workflow_step_create` define the steps a record goes through
   (manual, action, automated, wait, approval); a run starts from an event (`trigger_topic`) or by hand with
   `core_workflow_start`. Tasks are ordinary activities: `core_workflow_task_list` (filter `owner_id`, `state=planned`)
   is "my work", and `core_workflow_step_complete` / `core_workflow_run_action` advance the run. Runs and step runs are
   read-only resources (writing them returns 403 `read_only_resource`); fields marked `x-action-name` name an action.
12. **Mind the rate limits.** Every response to an authenticated call carries `RateLimit-Limit`, `RateLimit-Remaining`
   and `RateLimit-Reset`; past the limit you get 429 `rate_limited` with `Retry-After` (seconds). Wait, then retry.
13. **Browsers use sessions, not keys.** `POST /auth/sessions {"key": ...}` returns a `sorsess_...` token that works as a
   Bearer credential, slides with use and can be listed and revoked (`/auth/sessions`). Agents and scripts send the API
   key itself.

## Typical flows

* Quote to cash: `sales_sales_order_create` → `sales_sales_order_line_create` (per line) → `sales_order_confirm` →
  `inventory_transfer_list?group_key=sales.sales_order:<id>` → `inventory_transfer_validate` →
  `sales_order_create_invoice` → `accounting_journal_entry_post` → `accounting_register_payment`.
* Purchase to pay: `purchasing_purchase_order_create` → lines → `purchasing_order_confirm` →
  `inventory_transfer_validate` (the receipt) → `purchasing_order_create_bill` → `accounting_journal_entry_post` →
  `accounting_register_payment`.
* Open a company in another country (administrator): `core_company_open` → `accounting_load_pack` with the
  content of a pack file (gb, be, fr, lu, nl) → send `X-Company-Ids: <id>` on later calls. Taxes, tax regimes
  and document currencies then follow the company and the party automatically.
* Foreign currency: `core_set_rates` daily; invoice in any `currency_id`; `accounting_register_payment` books
  exchange differences; `accounting_revalue_open_items` at period end.
* Make to stock: `mfg_production_order_create` → `mfg_production_confirm` → `mfg_production_done`.

## Conventions

* Money and quantities are JSON numbers with exact decimal digits; amounts are in the document's `currency_id`.
* Timestamps are RFC 3339 in UTC; periods are objects `{from, to}` (half-open).
* Lists are paginated with `limit` and `cursor` (keyset: stable while rows are added); filter with the per-column
  equality parameters or the JSON `filter` (and / or / not); `count=true` adds the total.
* Multi-company: send `X-Company-Ids`; rows of other companies are invisible.
"""


def build(domains, title_suffix=""):
    paths, schemas = {}, {}
    comps = shared_components()
    action_index = []
    for rel in RELS:
        if rel["name"] in HIDDEN:
            continue
        if rel["schema"] in domains:
            build_resource(rel, paths, schemas)
    for fn in FUNCS:
        if fn["schema"] in domains:
            summary, ro = build_action(fn, paths)
            action_index.append((fn["schema"], fn["fn"], summary, ro))
    # schemas referenced by actions of other domains (composite results) must exist
    text = json.dumps(paths)
    for rel in RELS:
        t = pascal(rel["name"])
        if t not in schemas and f"#/components/schemas/{t}\"" in text:
            tmp_paths = {}
            build_resource(rel, tmp_paths, schemas)
    extra_paths = {}
    if "core" in domains:
        extra_paths["/me"] = {"get": {
            "operationId": "core_whoami", "tags": ["core"], "summary": "Who am I",
            "description": "Returns the authenticated user, their roles, permissions per domain (narrowed to the API key's scope) and companies. Call it first to learn what you may do.",
            "responses": {"200": {"description": "The current user.", "content": {"application/json": {"schema": {"type": "object", "properties": {
                "user": {"$ref": "#/components/schemas/CoreAppUser"},
                "roles": {"type": "array", "items": {"type": "string"}},
                "permissions": {"type": "array", "items": {"type": "object", "properties": {
                    "domain": {"type": "string"}, "level": {"type": "string", "enum": ["read", "write", "admin"]},
                    "scope": {"type": "string", "enum": ["all", "own", "party"]}}}},
                "company_ids": {"type": "array", "items": {"type": "integer"}},
                "key_scope": {"type": ["string", "null"], "description": "The scope of the API key in use (e.g. \"sales:write inventory:read\"), or null when the key may do all its user's roles allow."},
                "showroom": {"type": "boolean", "description": "Public demos only: true for the shared demo seats, whose changes the server refuses with 403 `demo_showroom` (visitors edit the company the setup wizard made for them)."},
                "field_restrictions": {"type": "object", "description": "Per entity, the fields hidden from you and the fields you may not change.",
                                       "additionalProperties": {"type": "object", "properties": {"hidden": {"type": "array", "items": {"type": "string"}},
                                                                                                "readonly": {"type": "array", "items": {"type": "string"}}}}}}}}}},
                "401": {"$ref": "#/components/responses/Unauthorized"}, "429": {"$ref": "#/components/responses/TooManyRequests"}}}}
        extra_paths["/core/attachments/{id}/content"] = {
            "parameters": [P("Id")],
            "get": {"operationId": "core_attachment_download", "tags": ["core"], "summary": "Download a file",
                    "description": "Returns the bytes of an attachment with its stored media type. 409 `not_uploaded` while the content has not been uploaded yet; 409 `stored_externally` with the storage URL in `hint` when the file lives in object storage.",
                    "responses": {"200": {"description": "The file.", "content": {"application/octet-stream": {"schema": {"type": "string", "format": "binary"}}}}, **ERRORS_ONE,
                                  "409": {"$ref": "#/components/responses/Conflict"}}},
            "put": {"operationId": "core_attachment_upload", "tags": ["core"], "summary": "Upload a file's content",
                    "description": "Stores the bytes of an attachment created with core_attachment_create (which holds the name, media type and the row it is attached to).",
                    "requestBody": {"required": True, "content": {"application/octet-stream": {"schema": {"type": "string", "format": "binary"}}}},
                    "responses": {"204": {"description": "Stored."}, **ERRORS_WRITE}}}
    # --- VIES check of a party's VAT number (server/vies.py) ---
    if "accounting" in domains:
        extra_paths["/accounting/vat_check"] = {"post": {
            "operationId": "accounting_vat_check", "tags": ["accounting"], "summary": "Check a party's VAT number in VIES",
            "description": "Queries the European Commission's VIES service for the party's VAT number (EU member states and Northern Ireland) and "
                           "records the outcome on the party (vat_valid, vat_checked_at, vat_registered_name, vat_registered_address) through "
                           "core_party_vat_verify. You need write access to the party. 422 `vat_missing`, `vies_not_applicable` or `vat_invalid`; "
                           "502 `vies_unreachable` or `vies_error` when VIES cannot be reached or answers oddly; 503 `vies_unavailable` when the "
                           "member state's register is down (retry later).",
            "requestBody": {"required": True, "content": {"application/json": {"schema": {
                "type": "object", "required": ["party_id"], "additionalProperties": False,
                "properties": {"party_id": {"type": "integer", "description": "The party whose VAT number is checked.", "x-references": "core.party"}}}}}},
            "responses": {"200": {"description": "The VIES answer, as recorded on the party.", "content": {"application/json": {"schema": {
                "type": "object", "properties": {
                    "party_id": {"type": "integer"}, "vat": {"type": "string"},
                    "valid": {"type": "boolean", "description": "True when the number is registered for intra-Community transactions."},
                    "name": {"type": ["string", "null"], "description": "Registered name, when the member state discloses it."},
                    "address": {"type": ["string", "null"], "description": "Registered address, when the member state discloses it."},
                    "checked_at": {"type": "string", "format": "date-time"},
                    "request_identifier": {"type": ["string", "null"], "description": "VIES consultation number (only when a requester VAT number is sent)."}}}}}},
                **ERRORS_WRITE,
                "502": {"description": "VIES could not be reached or gave an unexpected answer (codes vies_unreachable, vies_error).",
                        "content": {"application/problem+json": {"schema": {"$ref": "#/components/schemas/Problem"}}}},
                "503": {"description": "The member state's register is temporarily unavailable (code vies_unavailable); retry later.",
                        "content": {"application/problem+json": {"schema": {"$ref": "#/components/schemas/Problem"}}}}}}}
    # --- end VIES check ---
    # --- Bank feeds over PSD2 (server/bank_feeds.py, rules in sql/27_bank_feeds.sql) ---
    if "accounting" in domains:
        # feeds are created by the action accounting_bank_feed_create (their columns are action-only), which also owns that operation id
        if "/accounting/bank_feeds" in paths:
            paths["/accounting/bank_feeds"].pop("post", None)
        feed_problem = {"content": {"application/problem+json": {"schema": {"$ref": "#/components/schemas/Problem"}}}}
        feed_failed = {"content": {"application/json": {"schema": {"allOf": [{"$ref": "#/components/schemas/Problem"}, {
            "type": "object", "properties": {"feed": {"type": "object", "description": "The feed after the failure was recorded (state, last_error)."}}}]}}}}
        extra_paths["/accounting/bank_feeds/{id}/connect"] = {"parameters": [P("Id")], "post": {
            "operationId": "accounting_bank_feed_connect", "tags": ["accounting"], "summary": "Connect a bank feed to the bank",
            "description": "Two calls around the bank's consent page (Enable Banking). With an empty body (or `valid_days`, 1-180, default 90) it starts "
                           "the consent through accounting_bank_feed_consent_request and returns `consent_url`: send the person there. The bank sends "
                           "them back to the server's ENABLEBANKING_REDIRECT_URL with `code` and `state`; post those to finish: the consent and the "
                           "accounts it covers are recorded by accounting_bank_feed_activate (the feed becomes active; `needs_account` true means "
                           "choose one with accounting_bank_feed_select_account). Also renews an expired consent. 503 `bank_feed_not_configured` "
                           "when the server has no provider credentials; 422 `consent_state_mismatch`, `consent_code_invalid`, `institution_invalid`.",
            "requestBody": {"required": False, "content": {"application/json": {"schema": {
                "type": "object", "additionalProperties": False, "properties": {
                    "valid_days": {"type": "integer", "minimum": 1, "maximum": 180, "default": 90, "description": "Start: how long the consent should last."},
                    "code": {"type": "string", "description": "Finish: the `code` query parameter the bank sent back."},
                    "state": {"type": "string", "description": "Finish: the `state` query parameter the bank sent back."},
                    "account_external_id": {"type": "string", "description": "Finish, optional: the account (provider uid) to fetch when the consent covers several."}}}}}},
            "responses": {"200": {"description": "Start: the consent link. Finish: the connected feed.", "content": {"application/json": {"schema": {
                "type": "object", "properties": {
                    "feed_id": {"type": "integer"},
                    "consent_url": {"type": "string", "format": "uri", "description": "Start: the bank's consent page."},
                    "authorization_id": {"type": ["string", "null"]}, "valid_until": {"type": "string", "format": "date-time"},
                    "redirect_url": {"type": "string", "format": "uri"},
                    "state": {"type": "string", "enum": ["pending", "active", "expired", "revoked", "error"], "description": "Finish: the feed's state."},
                    "account_external_id": {"type": ["string", "null"]}, "consent_reference": {"type": ["string", "null"]},
                    "consent_expires_at": {"type": ["string", "null"], "format": "date-time"},
                    "accounts": {"type": "array", "items": {"type": "object", "properties": {
                        "uid": {"type": "string"}, "iban": {"type": "string"}, "currency": {"type": "string"}, "name": {"type": "string"}}}},
                    "needs_account": {"type": "boolean"}, "warning": {"type": "string"}}}}}},
                **ERRORS_WRITE,
                "502": {"description": "The provider could not be reached or refused the request (bank_feed_unreachable, bank_feed_provider_error, bank_feed_provider_refused).", **feed_problem},
                "503": {"description": "Bank feeds are not configured on this server (bank_feed_not_configured), or the bank cannot answer now (bank_feed_unavailable).", **feed_problem}}}}
        extra_paths["/accounting/bank_feeds/{id}/sync"] = {"parameters": [P("Id")], "post": {
            "operationId": "accounting_bank_feed_sync", "tags": ["accounting"], "summary": "Fetch a bank feed's transactions",
            "description": "Fetches the booked transactions of the feed's bank account since the last sync (the first time: the last 90 days) and imports "
                           "them into the feed's journal through accounting_bank_feed_record_sync (accounting_bank_statement_import, format json; "
                           "transactions already imported are skipped). The bank's booked balance (closing booked CLBD, else interim booked ITBD) "
                           "becomes the statement's closing balance, so the statement can be confirmed in the chain; a CLBD of an earlier day "
                           "bounds the lines to that day. Without a booked balance the statement has none. Run it on demand or from an external scheduler: banks allow 4 unattended "
                           "fetches a day. A provider failure is recorded on the feed (state error, or expired when the consent is gone) and answered "
                           "409 `bank_feed_consent_expired`, 502 or 503 with the feed; data refused by the import is answered 422 with the import's code. "
                           "503 `bank_feed_not_configured` when the server has no provider credentials.",
            "requestBody": {"required": False, "content": {"application/json": {"schema": {"type": "object", "additionalProperties": False, "maxProperties": 0}}}},
            "responses": {"200": {"description": "The import result and the feed.", "content": {"application/json": {"schema": {
                "type": "object", "properties": {
                    "feed_id": {"type": "integer"}, "state": {"type": "string", "enum": ["pending", "active", "expired", "revoked", "error"]},
                    "last_sync_at": {"type": ["string", "null"], "format": "date-time"},
                    "fetched": {"type": "integer", "description": "Transactions the bank returned (booked or not)."},
                    "imported": {"type": "integer"}, "duplicates": {"type": "integer"},
                    "statements": {"type": "array", "items": {"type": "object"}}, "warnings": {"type": "array", "items": {}}}}}}},
                **ERRORS_WRITE,
                "409": {"description": "The bank's consent has ended or was withdrawn (bank_feed_consent_expired); connect again. Also conflicts.", **feed_failed},
                "422": {"description": "Refused: the feed is not active, its consent or account is missing (bank_feed_not_active, bank_feed_consent_expired, "
                                       "bank_feed_account_missing), or the import refused the bank's data (with the feed).", **feed_failed},
                "502": {"description": "The provider could not be reached or refused the request; recorded on the feed.", **feed_failed},
                "503": {"description": "Not configured (bank_feed_not_configured), or the bank cannot answer now (bank_feed_unavailable, recorded on the feed).", **feed_failed}}}}
        extra_paths["/accounting/bank_feeds/{id}/revoke"] = {"parameters": [P("Id")], "post": {
            "operationId": "accounting_bank_feed_revoke_at_bank", "tags": ["accounting"], "summary": "Revoke a bank feed and close its consent at the bank",
            "description": "Runs accounting_bank_feed_revoke (the feed is revoked for good), then closes the consent at the provider (Enable Banking "
                           "DELETE /sessions). Closing is best effort: a provider failure is recorded in the feed's last_error and reported in "
                           "`provider_error`, and the feed stays revoked. accounting_bank_feed_revoke alone revokes without contacting the provider. "
                           "503 `bank_feed_not_configured` when the server has no provider credentials.",
            "requestBody": {"required": False, "content": {"application/json": {"schema": {"type": "object", "additionalProperties": False, "maxProperties": 0}}}},
            "responses": {"200": {"description": "The revoked feed and what happened at the provider.", "content": {"application/json": {"schema": {
                "type": "object", "properties": {
                    "feed_id": {"type": "integer"}, "state": {"type": "string", "enum": ["revoked"]},
                    "consent_reference": {"type": ["string", "null"]}, "last_error": {"type": ["string", "null"]},
                    "provider_session_closed": {"type": ["boolean", "null"], "description": "True when the consent is closed at the provider (or was already gone), "
                                                "false when closing failed, null when the feed was never connected."},
                    "provider_error": {"type": "object", "properties": {"code": {"type": "string"}, "detail": {"type": "string"}}}}}}}},
                **ERRORS_WRITE,
                "503": {"description": "Bank feeds are not configured on this server (bank_feed_not_configured).", **feed_problem}}}}
        extra_paths["/accounting/bank_feeds/institutions"] = {"get": {
            "operationId": "accounting_bank_feed_institutions", "tags": ["accounting"], "summary": "List the banks a feed can connect to",
            "description": "The banks Enable Banking connects in a country (account information service), for the `institution_id` of "
                           "accounting_bank_feed_create. Needs read access to accounting. Cached for an hour per country. 503 "
                           "`bank_feed_not_configured` when the server has no provider credentials.",
            "parameters": [{"name": "country", "in": "query", "required": True, "schema": {"type": "string", "pattern": "^[A-Za-z]{2}$"},
                            "description": "ISO 3166 two-letter country code, e.g. BE."}],
            "responses": {"200": {"description": "The banks, sorted by name.", "content": {"application/json": {"schema": {"type": "array", "items": {
                "type": "object", "properties": {
                    "id": {"type": "string", "description": "The institution_id to give accounting_bank_feed_create, <country>:<name>, e.g. BE:KBC."},
                    "name": {"type": "string"}, "country": {"type": "string"}, "logo": {"type": ["string", "null"], "format": "uri"},
                    "psu_types": {"type": "array", "items": {"type": "string", "enum": ["personal", "business"]}},
                    "bic": {"type": ["string", "null"]}, "beta": {"type": "boolean", "description": "The provider's connection to this bank is in beta."},
                    "maximum_consent_days": {"type": ["integer", "null"], "description": "Longest consent the bank accepts, in days."}}}}}}},
                **ERRORS_READ,
                "502": {"description": "The provider could not be reached or refused the request.", **feed_problem},
                "503": {"description": "Bank feeds are not configured on this server (bank_feed_not_configured), or the provider cannot answer now.", **feed_problem}}}}
    # --- end bank feeds ---
    # --- Extensions: what an installation's add-ons keep in schemas of their own (server/sorlean_api.py, extension) ---
    if "core" in domains:
        ext = [{"name": "extension", "in": "path", "required": True, "schema": {"type": "string"}, "description": "The extension's schema, as GET /extensions names it, e.g. custom."}]
        extra_paths["/extensions"] = {"get": {
            "operationId": "core_extensions", "tags": ["core"], "summary": "List the installation's extensions",
            "description": "An extension is a schema an add-on keeps beside SORlean's own (see the Help Docs, Extending). Each one is listed with "
                           "the actions the caller may run and the tables and views the caller may read. This contract describes SORlean itself; "
                           "an installation's extensions describe themselves here.",
            "responses": {"200": {"description": "The extensions; an empty list on an installation without add-ons.", "content": {"application/json": {"schema": {
                "type": "object", "properties": {"data": {"type": "array", "items": {"type": "object", "properties": {
                    "name": {"type": "string", "description": "The schema, used in the two routes below."},
                    "actions": {"type": "array", "items": {"type": "object", "properties": {
                        "name": {"type": "string"}, "summary": {"type": "string"},
                        "read_only": {"type": "boolean", "description": "The action changes nothing."},
                        "returns": {"type": "string", "description": "The PostgreSQL type of the result."},
                        "arguments": {"type": "array", "items": {"type": "object", "properties": {
                            "name": {"type": "string"}, "type": {"type": "string"}, "required": {"type": "boolean"}}}}}}},
                    "tables": {"type": "array", "items": {"type": "object", "properties": {
                        "name": {"type": "string"}, "is_view": {"type": "boolean"}, "summary": {"type": "string"},
                        "columns": {"type": "array", "items": {"type": "object", "properties": {
                            "name": {"type": "string"}, "type": {"type": "string"}, "description": {"type": "string"}}}}}}}}}}}}}}},
                **ERRORS_READ}}}
        extra_paths["/extensions/{extension}/actions/{name}"] = {
            "parameters": ext + [{"name": "name", "in": "path", "required": True, "schema": {"type": "string"}, "description": "The action, as GET /extensions names it."}],
            "post": {"operationId": "core_extension_action", "tags": ["core"], "summary": "Run an extension's action",
                     "description": "Runs the action in one transaction as the caller, like SORlean's own actions: the action checks its caller's rights, "
                                    "a refusal is a problem with a stable code, and `Prefer: dry-run` answers and rolls back. 404 `no_such_action` when the "
                                    "extension has no such action or the caller may not run it.",
                     "parameters": [P("IdempotencyKey"), P("Companies")],
                     "requestBody": {"required": True, "content": {"application/json": {"schema": {"type": "object", "description": "The arguments by name, as GET /extensions lists them."}}}},
                     "responses": {"200": {"description": "The action's result.", "content": {"application/json": {"schema": {
                         "type": "object", "properties": {"result": {}}, "required": ["result"]}}}}, **ERRORS_WRITE}}}
        extra_paths["/extensions/{extension}/tables/{table}"] = {
            "parameters": ext + [{"name": "table", "in": "path", "required": True, "schema": {"type": "string"}, "description": "The table or view, as GET /extensions names it."}],
            "get": {"operationId": "core_extension_rows", "tags": ["core"], "summary": "Read the rows of an extension's table",
                    "description": "The rows the caller may see, newest id first, read as the caller: a table is served once row-level security is on, "
                                   "a view once it is `security_invoker`. Rows are written through the extension's actions.",
                    "parameters": [{"name": "limit", "in": "query", "schema": {"type": "integer", "minimum": 1, "maximum": 200, "default": 50}},
                                   {"name": "offset", "in": "query", "schema": {"type": "integer", "minimum": 0, "default": 0}}, P("Companies")],
                    "responses": {"200": {"description": "A page of rows.", "content": {"application/json": {"schema": {"type": "object", "properties": {
                        "data": {"type": "array", "items": {"type": "object"}},
                        "next_offset": {"type": ["integer", "null"], "description": "The offset of the next page, or null on the last one."}}}}}},
                        **ERRORS_ONE}}}
    # --- Browser sessions (server/kv.py: stored in Redis, or in the gateway process without REDIS_URL) ---
    if "core" in domains:
        session = {"type": "object", "properties": {
            "id": {"type": "string", "description": "Session id, for DELETE /auth/sessions/{id}."},
            "user_id": {"type": "integer"}, "login": {"type": "string"},
            "created_at": {"type": "integer", "description": "Unix time."}, "last_seen_at": {"type": "integer", "description": "Unix time of the last use (to the minute)."},
            "expires_at": {"type": "integer", "description": "Unix time of the absolute end (SORLEAN_SESSION_MAX after creation)."},
            "idle_seconds": {"type": "integer", "description": "The session ends after this long without use (SORLEAN_SESSION_IDLE)."},
            "ip": {"type": "string"}, "user_agent": {"type": "string"},
            "current": {"type": "boolean", "description": "Listing only: the session this request was made with."}}}
        problem = {"content": {"application/problem+json": {"schema": {"$ref": "#/components/schemas/Problem"}}}}
        extra_paths["/auth/invitations"] = {"post": {
            "operationId": "auth_invite", "tags": ["core"], "summary": "Invite someone: create their user and mail the first sign-in link",
            "description": "Administrators only, into their own companies. Runs `core.user_invite` (a person in the contacts, a user of kind "
                           "`internal` or `portal`, their roles, the companies they work in, the first being their home), then mails the "
                           "invitee a single-use sign-in link. The link never appears in the answer: `link_sent` says whether a mail went "
                           "out and `note` says why not (no mail provider, no public address, rate cap). Refused with 409-style business "
                           "codes such as `already_a_user`, `unknown_role`, `company_not_yours`.",
            "requestBody": {"required": True, "content": {"application/json": {"schema": {
                "type": "object", "required": ["name", "email"], "additionalProperties": False,
                "properties": {"name": {"type": "string"}, "email": {"type": "string", "format": "email"},
                               "kind": {"type": "string", "enum": ["internal", "portal"], "default": "internal"},
                               "roles": {"type": "array", "items": {"type": "string"}, "description": "Role codes, e.g. [\"employee\", \"sales_user\"]. Default: [\"employee\"]."},
                               "company_ids": {"type": "array", "items": {"type": "integer"}, "description": "Default: your current company."},
                               "login": {"type": "string", "description": "Default: derived from the e-mail address."}}}}}},
            "responses": {"201": {"description": "Invited.", "content": {"application/json": {"schema": {
                "type": "object", "properties": {
                    "user": {"type": "object", "properties": {"user_id": {"type": "integer"}, "login": {"type": "string"}, "party_id": {"type": "integer"},
                             "email": {"type": "string"}, "name": {"type": "string"}, "kind": {"type": "string"},
                             "roles": {"type": "array", "items": {"type": "string"}}, "company_ids": {"type": "array", "items": {"type": "integer"}}}},
                    "link_sent": {"type": "boolean"}, "note": {"type": "string"}}}}}},
                "400": {"$ref": "#/components/responses/BadRequest"}, "401": {"$ref": "#/components/responses/Unauthorized"},
                "403": {"description": "Not an administrator, or a read-only demo seat.", **problem},
                "404": {"description": "Not found.", **problem},
                "422": {"description": "Refused by a rule (already_a_user, unknown_role, roles_required, company_not_yours, email_invalid, kind_invalid).", **problem},
                "429": {"$ref": "#/components/responses/TooManyRequests"}}}}
        extra_paths["/auth/signin"] = {"post": {
            "operationId": "auth_signin_request", "tags": ["core"], "summary": "Request a magic sign-in link by e-mail",
            "description": "Mails a single-use sign-in link (valid 15 minutes) when the address belongs to exactly one active internal or "
                           "portal user. The answer is the same `{\"sent\": true}` whatever happens — unknown address, rate cap, mail "
                           "provider down — so addresses cannot be probed. The link lands on the sign-in page, where one click exchanges "
                           "its token for a session (`POST /auth/sessions {token}`). Rate-limited per address and per e-mail; within 60 "
                           "seconds of a request, the live link stays valid and nothing new is sent. No authorization header.",
            "security": [],
            "requestBody": {"required": True, "content": {"application/json": {"schema": {
                "type": "object", "required": ["email"], "additionalProperties": False,
                "properties": {"email": {"type": "string", "format": "email", "description": "The address to mail the link to."}}}}}},
            "responses": {"200": {"description": "Acknowledged (identical whether or not a mail went out).", "content": {"application/json": {"schema": {
                "type": "object", "properties": {"sent": {"type": "boolean", "const": True}}}}}},
                "400": {"$ref": "#/components/responses/BadRequest"}, "429": {"$ref": "#/components/responses/TooManyRequests"},
                "503": {"description": "Magic-link sign-in is not configured on this server (signin_not_configured).", **problem}}}}
        extra_paths["/auth/sessions"] = {
            "post": {"operationId": "auth_session_create", "tags": ["core"], "summary": "Sign in: exchange an API key or a magic-link token for a session",
                     "description": "Validates the credential and returns an opaque `sorsess_...` token to send as `Authorization: Bearer <token>`. "
                                    "Send `key` (an API key) or `token` (from a magic sign-in link; single use). The key behind the session is kept "
                                    "on the server, encrypted, so a browser never stores it. A session ends after SORLEAN_SESSION_IDLE seconds "
                                    "without use (default 12 h) and at the latest SORLEAN_SESSION_MAX after creation (default 7 days); revoking the "
                                    "API key ends its sessions. Rate-limited per address. No authorization header.",
                     "security": [],
                     "requestBody": {"required": True, "content": {"application/json": {"schema": {
                         "type": "object", "additionalProperties": False, "minProperties": 1, "maxProperties": 1,
                         "properties": {"key": {"type": "string", "description": "An API key."},
                                        "token": {"type": "string", "description": "The single-use token from a magic sign-in link."}}}}}},
                     "responses": {"201": {"description": "The session.", "content": {"application/json": {"schema": {"type": "object", "properties": {
                         "token": {"type": "string", "description": "The bearer token (shown once; only its hash is stored)."},
                         "session": session, "user": {"type": "object", "properties": {"id": {"type": "integer"}, "login": {"type": "string"}}}}}}}},
                         "400": {"$ref": "#/components/responses/BadRequest"}, "401": {"$ref": "#/components/responses/Unauthorized"},
                         "429": {"$ref": "#/components/responses/TooManyRequests"},
                         "503": {"description": "The session store is unreachable (session_store_unavailable).", **problem}}},
            "get": {"operationId": "auth_session_list", "tags": ["core"], "summary": "List your sessions",
                    "description": "Your live browser sessions, most recently used first.",
                    "responses": {"200": {"description": "Sessions.", "content": {"application/json": {"schema": {"type": "array", "items": session}}}}, **ERRORS_READ}}}
        extra_paths["/auth/sessions/{session_id}"] = {
            "parameters": [{"name": "session_id", "in": "path", "required": True, "schema": {"type": "string"},
                            "description": "A session id from the listing, or `current` for the session making the request (sign out)."}],
            "delete": {"operationId": "auth_session_delete", "tags": ["core"], "summary": "End a session (sign out)",
                       "responses": {"204": {"description": "Ended."}, **ERRORS_ONE}}}
    # --- end browser sessions ---
    comps["schemas"].update(dict(sorted(schemas.items())))
    spec = {
        "openapi": "3.1.0",
        "info": {"title": "SORlean API" + title_suffix, "version": "0.8.0", "description": INTRO,
                 "license": {"name": "MIT", "identifier": "MIT"}},
        "servers": [{"url": "https://erp.example.com/api/v1", "description": "Replace with your deployment."}],
        "security": [{"apiKey": []}],
        "tags": [{"name": d, "description": DOMAIN_DOC[d]} for d in SCHEMAS if d in domains],
        "paths": {**extra_paths, **dict(sorted(paths.items()))},
        "components": comps,
    }
    return spec, action_index


class Dumper(yaml.SafeDumper):
    def ignore_aliases(self, data):
        return True


def write(spec, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        yaml.dump(spec, f, Dumper=Dumper, sort_keys=False, allow_unicode=True, width=120)


def count_ops(spec):
    return sum(1 for p in spec["paths"].values() for m in p if m in ("get", "post", "patch", "put", "delete"))


if __name__ == "__main__":
    spec, actions = build(set(SCHEMAS))
    write(spec, os.path.join(OUT, "sorlean.yaml"))
    ids = {o["operationId"] for p in spec["paths"].values() for m, o in p.items() if isinstance(o, dict) and "operationId" in o}
    all_ids = [o["operationId"] for p in spec["paths"].values() for m, o in p.items() if isinstance(o, dict) and "operationId" in o]
    dup = sorted({i for i in all_ids if all_ids.count(i) > 1})
    assert not dup, f"duplicate operation ids (rename the action function): {dup}"
    missing = [w for w in re.findall(r"`([a-z]+_[a-z_]+)`", INTRO) if w.split("_")[0] in SCHEMAS and w not in ids]
    assert not missing, f"intro mentions unknown operations: {missing}"
    print(f"sorlean.yaml: {len(spec['paths'])} paths, {count_ops(spec)} operations, {len(spec['components']['schemas'])} schemas, {len(actions)} actions")
    for d in SCHEMAS:
        s, _ = build({d}, f" — {d}")
        write(s, os.path.join(OUT, "domains", f"{d}.yaml"))
    with open(os.path.join(OUT, "ACTIONS.md"), "w") as f:
        f.write("# SORlean actions\n\nEvery business operation of the API: `POST /{domain}/actions/{name}`. "
                "Generated from the `@action` SQL functions. *(read)* = changes nothing.\n")
        cur = None
        for schema, fn, summary, ro in sorted(actions, key=lambda a: (SCHEMAS.index(a[0]), a[1])):
            if schema != cur:
                f.write(f"\n## {schema}\n\n{DOMAIN_DOC[schema]}\n\n")
                cur = schema
            f.write(f"- `{schema}/actions/{fn}`{' *(read)*' if ro else ''} — {summary}\n")
