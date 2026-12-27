"""Insights: saved questions run again, boards, digests, alerts and shared boards (sql/35_insights.sql holds the rules).

A saved question stores SQL, never rows: every run here happens on a connection already set to the person who looks or
receives (the gateway's request, or core.begin_as on the owner connection for the worker and embeds), through the
assistant's guard and confined runner (server/assistant.py check_sql/run_sql: one SELECT, read-only, 5 s, 500 rows).
Parameters are :name in the SQL, declared with a kind; their values are resolved by core.insight_param_value and bound,
never spliced into the text.

    GET  /insights/boards/{id}/data?<filter>=<value>   every card of a board, run as the caller (one failing card does not sink the board)
    POST /insights/questions/{id}/run {"params": {}}   one saved question, run as the caller
    POST /insights/shares/{id}/snapshot                store the board as the caller sees it, as a public share's snapshot
    GET  /s/{token}                                    a public share: its stored snapshot, no query at all
    GET  /embed/{token}                                an embed: the board run live as the share's read-only agent, locked filters forced

The worker (server/worker.py) sends what is due: deliver() claims subscriptions and alert checks (core.insight_claim),
runs each as its recipient, asks the database whether an alert should speak (core.insight_alert_evaluate), sends by
e-mail (server/mailer.py) or to Slack or Discord (an incoming webhook, through the worker's SSRF-safe POST), and records the outcome
(core.insight_result, which also files in-app to-dos). Rendering is HTML that e-mail clients accept: tables and bars of
inline-styled cells, every value escaped.
"""
import html, json, os, re, time

import psycopg
from psycopg import sql as S

try:
    from . import assistant as assistant_mod
except ImportError:
    import assistant as assistant_mod

CAST = {"date": "::date", "number": "::numeric", "id": "::bigint", "text": "::text"}
QUOTED = re.compile(r"('(?:[^']|'')*')")
PARAM = re.compile(r"(?<![:\w]):([a-z][a-z0-9_]*)")
MAX_CARD_ROWS = 200   # rows a card hands to the page; the runner itself stops at the assistant's 500
SHOWN_ROWS = 12       # rows drawn in a digest, a snapshot or an embed


class InsightError(Exception):
    """A refusal outside the gateway (the worker), shaped like the gateway's Problem."""
    def __init__(self, status, code, detail, hint=None, field=None, headers=None):
        super().__init__(detail)
        self.status, self.code, self.detail, self.hint = status, code, detail, hint


def problem(*a, **k):
    return (assistant_mod.Problem or InsightError)(*a, **k)


# ------------------------------------------------------------------ running questions
def prepare(sql_text, params):
    """The SQL with each :name turned into a typed %(name)s placeholder (outside quoted literals) and every literal %
    doubled, ready for psycopg; params is the question's declared list."""
    kinds = {p["name"]: p["kind"] for p in params}
    out = []
    for i, part in enumerate(QUOTED.split(sql_text)):
        part = part.replace("%", "%%")
        if i % 2 == 0:   # outside a quoted literal
            part = PARAM.sub(lambda m: f"%(p_{m.group(1)})s{CAST[kinds[m.group(1)]]}" if m.group(1) in kinds else m.group(0), part)
        out.append(part)
    return "".join(out)


def resolve(cur, params, values, locked=None):
    """{name: value} for each declared parameter: a locked value, else the one given, else its default, each checked and
    normalised by the database (core.insight_param_value: relative dates, numbers, ids)."""
    out = {}
    for p in params:
        raw = (locked or {}).get(p["name"])
        if raw is None:
            raw = values.get(p["name"]) if values.get(p["name"]) not in (None, "") else p.get("default")
        out[p["name"]] = cur.execute("select core.insight_param_value(%s, %s)", (p["kind"], None if raw is None else str(raw))).fetchone()[0]
    return out


def run_question(cur, q, values=None, locked=None):
    """One saved question (a row of core.insight_question as a dict), run on cur as whoever cur is. Returns its card: the
    question's title, chart and verification, then columns, rows and kinds, or an error with its code and detail."""
    t0 = time.monotonic()
    card = {"question_id": q["id"], "title": q["title"], "chart": q.get("chart") or {"type": "table"},
            "verified": q.get("verified_at") is not None}
    cur.execute("savepoint insight_card")
    try:
        params = q.get("params") or []
        bound = resolve(cur, params, values or {}, locked)
        sql_text = assistant_mod.check_sql(q["sql_text"])
        columns, rows_json, kinds = assistant_mod.run_sql(cur, prepare(sql_text, params), {f"p_{k}": v for k, v in bound.items()})
        rows = json.loads(rows_json)
        card.update(columns=columns, kinds=kinds, rows=rows[:MAX_CARD_ROWS], total=len(rows),
                    truncated=len(rows) >= assistant_mod.MAX_ROWS, params=bound)
        cur.execute("release savepoint insight_card")
    except psycopg.Error as e:
        cur.execute("rollback to savepoint insight_card")
        d = e.diag
        code = d.message_detail if (d.sqlstate or "").startswith("ERP") and d.message_detail else "query_failed"
        card["error"] = {"code": code, "detail": (d.message_primary or str(e)).split(": ", 1)[-1] if code != "query_failed" else (d.message_primary or str(e)),
                         "hint": d.message_hint}
    except Exception as e:
        if not hasattr(e, "code"):
            raise
        cur.execute("rollback to savepoint insight_card")
        card["error"] = {"code": e.code, "detail": getattr(e, "detail", str(e)), "hint": getattr(e, "hint", None)}
    card["ms"] = int((time.monotonic() - t0) * 1000)
    return card


QUESTION_COLS = "q.id, q.title, q.sql_text, q.chart, q.params, q.verified_at, q.is_shared, q.owner_id"


def question(cur, question_id):
    row = cur.execute(f"select to_jsonb(x) from (select {QUESTION_COLS} from core.insight_question q where q.id = %s and q.deleted_at is null) x",
                      (question_id,)).fetchone()
    if not row:
        raise problem(404, "not_found", f"question {question_id} not found or not accessible", "Check the id and that it is yours or shared.")
    return row[0]


def board_data(cur, board_id, values=None, locked=None):
    """Every card of a board, run on cur as whoever cur is: the board, its filters with the values used, and one card per
    question in position order. Filters take a locked value, else the one given, else their default."""
    values, locked = values or {}, locked or {}
    b = cur.execute("select to_jsonb(x) from (select id, title, description, is_shared, owner_id, updated_at from core.insight_board where id = %s and deleted_at is null) x",
                    (board_id,)).fetchone()
    if not b:
        raise problem(404, "not_found", f"board {board_id} not found or not accessible", "Check the id and that it is yours or shared.")
    filters = []
    for name, label, kind, default in cur.execute("select name, label, kind, default_value from core.insight_board_filter where board_id = %s order by position, id",
                                                  (board_id,)).fetchall():
        raw = locked.get(name) if name in locked else values.get(name) if values.get(name) not in (None, "") else default
        cur.execute("savepoint insight_filter")
        try:
            value = cur.execute("select core.insight_param_value(%s, %s)", (kind, raw)).fetchone()[0]
            cur.execute("release savepoint insight_filter")
            error = None
        except psycopg.Error as e:
            cur.execute("rollback to savepoint insight_filter")
            value, error = None, (e.diag.message_primary or str(e)).split(": ", 1)[-1]
        filters.append({"name": name, "label": label or name.replace("_", " "), "kind": kind, "value": value, "raw": raw,
                        "locked": name in locked, **({"error": error} if error else {})})
    by_filter = {f["name"]: f["value"] for f in filters}
    cards = []
    for card_id, width, param_map, q in cur.execute(
            f"select c.id, c.width, c.param_map, to_jsonb(x) from core.insight_board_card c "
            f"left join lateral (select {QUESTION_COLS} from core.insight_question q where q.id = c.question_id and q.deleted_at is null) x on true "
            "where c.board_id = %s order by c.position, c.id", (board_id,)).fetchall():
        if q is None:   # a question its viewer may not read (or in the trash): the card says so, the board goes on
            cards.append({"card_id": card_id, "width": width, "title": "Hidden question",
                          "error": {"code": "not_found", "detail": "this card's question is not shared with you", "hint": None}})
            continue
        given = {}
        for name, source in (param_map or {}).items():
            given[name] = by_filter.get(source[7:]) if isinstance(source, str) and source.startswith("filter:") else source
        card = run_question(cur, q, given)
        cards.append({"card_id": card_id, "width": width, **card})
    return {"board": b[0], "filters": filters, "cards": cards}


# ------------------------------------------------------------------ rendering (e-mail, public snapshots, embeds)
def esc(v):
    return html.escape("" if v is None else str(v), quote=True)


def is_num(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def fmt(v, kind=None):
    if v is None:
        return "—"
    if is_num(v):
        return f"{v:,.2f}".rstrip("0").rstrip(".") if isinstance(v, float) and v != int(v) else f"{int(v):,}" if float(v).is_integer() else f"{v:,}"
    return str(assistant_mod.readable(v, None, kind))


def pick(card):
    """The category and value columns a chart uses: the saved suggestion when it exists, else the first number."""
    cols, rows, chart = card.get("columns") or [], card.get("rows") or [], card.get("chart") or {}
    nums = [c for c in cols if rows and all(r.get(c) is None or is_num(r.get(c)) for r in rows) and any(r.get(c) is not None for r in rows)]
    y = chart.get("y") if chart.get("y") in nums else next((c for c in nums if c != "id"), None)
    x = chart.get("x") if chart.get("x") in cols and chart.get("x") != y else next((c for c in cols if c != y), None)
    return x, y


INK, INK2, INK3, LINE, ACCENT, GOOD, BAD = "#181820", "#525260", "#6e6e7c", "#e5e5ea", "#4f46e5", "#047857", "#b91c1c"


def card_html(card):
    """One card as e-mail-safe HTML: a big number, bars, or a table."""
    title = esc(card.get("title"))
    badge = f' <span style="color:{GOOD};font-size:11px;font-weight:600">&#10003; Verified</span>' if card.get("verified") else ""
    head = f'<div style="font-size:14px;font-weight:600;color:{INK};margin:0 0 8px">{title}{badge}</div>'
    if card.get("error"):
        e = card["error"]
        return head + f'<div style="font-size:13px;color:{BAD}">{esc(e.get("detail"))}</div>'
    cols, rows, kinds = card.get("columns") or [], card.get("rows") or [], card.get("kinds") or {}
    if not rows:
        return head + f'<div style="font-size:13px;color:{INK3}">No rows.</div>'
    kind = (card.get("chart") or {}).get("type", "table")
    x, y = pick(card)
    if kind == "value" or (len(rows) == 1 and len(cols) == 1):
        col = y or cols[0]
        return head + (f'<div style="font-size:30px;font-weight:700;color:{INK};line-height:1.1">{esc(fmt(rows[0].get(col), kinds.get(col)))}</div>'
                       f'<div style="font-size:12px;color:{INK3}">{esc(col.replace("_", " "))}</div>')
    if kind in ("bar", "line", "donut") and x and y:
        shown = rows[:SHOWN_ROWS]
        top = max((abs(r.get(y) or 0) for r in shown), default=0) or 1
        lines = "".join(
            f'<tr><td style="padding:3px 8px 3px 0;font-size:12px;color:{INK2};white-space:nowrap">{esc(fmt(r.get(x), kinds.get(x)))}</td>'
            f'<td style="padding:3px 0;width:100%"><div style="background:{ACCENT};height:12px;border-radius:0 3px 3px 0;width:{max(1, round(abs(r.get(y) or 0) / top * 100))}%"></div></td>'
            f'<td style="padding:3px 0 3px 8px;font-size:12px;color:{INK};text-align:right;white-space:nowrap">{esc(fmt(r.get(y), kinds.get(y)))}</td></tr>'
            for r in shown)
        more = f'<div style="font-size:11px;color:{INK3};margin-top:4px">First {SHOWN_ROWS} of {card.get("total", len(rows))}</div>' if len(rows) > SHOWN_ROWS else ""
        return head + f'<table role="presentation" cellpadding="0" cellspacing="0" style="width:100%;border-collapse:collapse">{lines}</table>' + more
    shown_cols = cols[:6]
    th = "".join(f'<th style="text-align:left;font-size:11px;color:{INK3};font-weight:600;padding:4px 6px;border-bottom:1px solid {LINE}">{esc(c)}</th>' for c in shown_cols)
    trs = "".join("<tr>" + "".join(
        f'<td style="font-size:12px;color:{INK};padding:4px 6px;border-bottom:1px solid {LINE};{"text-align:right" if is_num(r.get(c)) else ""}">{esc(fmt(r.get(c), kinds.get(c)))}</td>'
        for c in shown_cols) + "</tr>" for r in rows[:SHOWN_ROWS])
    more = f'<div style="font-size:11px;color:{INK3};margin-top:4px">First {SHOWN_ROWS} of {card.get("total", len(rows))} rows</div>' if len(rows) > SHOWN_ROWS else ""
    return head + f'<table cellpadding="0" cellspacing="0" style="width:100%;border-collapse:collapse"><tr>{th}</tr>{trs}</table>' + more


def body_html(title, cards, note=None, link=None):
    """The digest or page body: a title, a note, every card in a box, and a link back to SORlean."""
    boxes = "".join(f'<div style="border:1px solid {LINE};border-radius:10px;padding:14px;margin:0 0 12px;background:#fff">{card_html(c)}</div>' for c in cards)
    return (f'<div style="font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;max-width:680px;margin:0 auto;color:{INK}">'
            f'<h1 style="font-size:20px;margin:0 0 4px">{esc(title)}</h1>'
            + (f'<p style="font-size:13px;color:{INK3};margin:0 0 16px">{esc(note)}</p>' if note else "")
            + boxes
            + (f'<p style="font-size:13px;margin:16px 0 0"><a href="{esc(link)}" style="color:{ACCENT}">Open in SORlean</a></p>' if link else "")
            + "</div>")


def page_html(title, cards, note=None, filters=None):
    """A whole page (public snapshot or embed): no script, no outside resource; an embed's open filters are a GET form."""
    form = ""
    if filters:
        fields = "".join(
            f'<label style="font-size:12px;color:{INK2};display:inline-flex;flex-direction:column;gap:2px;margin:0 8px 8px 0">{esc(f["label"])}'
            f'<input name="{esc(f["name"])}" value="{esc(f.get("raw") if f.get("raw") is not None else "")}" '
            f'style="font:inherit;font-size:13px;padding:4px 6px;border:1px solid {LINE};border-radius:6px"></label>'
            for f in filters if not f.get("locked"))
        if fields:
            form = (f'<form method="get" style="max-width:680px;margin:0 auto 12px">{fields}'
                    f'<button style="font:inherit;font-size:13px;padding:5px 12px;border-radius:6px;border:0;background:{ACCENT};color:#fff">Apply</button></form>')
    return ("<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
            f"<meta name=\"robots\" content=\"noindex, nofollow\"><title>{esc(title)}</title></head>"
            f'<body style="margin:0;padding:16px;background:#fafafb">{form}{body_html(title, cards, note)}'
            f'<p style="font-family:-apple-system,Segoe UI,Roboto,sans-serif;font-size:11px;color:{INK3};text-align:center;margin:16px 0 0">Made with SORlean Insights</p>'
            "</body></html>").encode()


def slack_payload(title, cards, note=None, link=None):
    """A Slack message: a header, then one section per card (a number, or its first rows as lines)."""
    def mrk(v):
        return str(v).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    blocks = [{"type": "header", "text": {"type": "plain_text", "text": title[:150]}}]
    if note:
        blocks.append({"type": "context", "elements": [{"type": "mrkdwn", "text": mrk(note)}]})
    for c in cards[:20]:
        head = f"*{mrk(c.get('title'))}*" + (" :white_check_mark:" if c.get("verified") else "")
        if c.get("error"):
            text = f"{head}\n_{mrk(c['error'].get('detail'))}_"
        elif not c.get("rows"):
            text = f"{head}\nNo rows."
        else:
            x, y = pick(c)
            cols, kinds = c.get("columns") or [], c.get("kinds") or {}
            if (c.get("chart") or {}).get("type") == "value" or (len(c["rows"]) == 1 and len(cols) == 1):
                col = y or cols[0]
                text = f"{head}\n*{mrk(fmt(c['rows'][0].get(col), kinds.get(col)))}* {mrk(col.replace('_', ' '))}"
            else:
                shown = cols[:4] if not (x and y) else [x, y]
                text = head + "".join("\n• " + " · ".join(mrk(fmt(r.get(k), kinds.get(k))) for k in shown) for r in c["rows"][:8])
        blocks.append({"type": "section", "text": {"type": "mrkdwn", "text": text[:2900]}})
    if link:
        blocks.append({"type": "actions", "elements": [{"type": "button", "text": {"type": "plain_text", "text": "Open in SORlean"}, "url": link}]})
    return {"text": title, "blocks": blocks}


def discord_payload(title, cards, note=None, link=None):
    """A Discord message: the title as text, then one embed per card (Discord shows ten at most), every value escaped and
    no mention allowed, so a value that reads @everyone pings nobody."""
    def md(v):
        return re.sub(r"([\\*_~`|>#\[\]()@<:-])", r"\\\1", str(v))
    embeds = []
    for c in cards[:10]:
        e = {"title": (str(c.get("title") or "")[:240] + (" \u2713" if c.get("verified") else "")), "color": 0x4F46E5}
        if c.get("error"):
            e["description"] = "_" + md(c["error"].get("detail")) + "_"
        elif not c.get("rows"):
            e["description"] = "No rows."
        else:
            x, y = pick(c)
            cols, kinds = c.get("columns") or [], c.get("kinds") or {}
            if (c.get("chart") or {}).get("type") == "value" or (len(c["rows"]) == 1 and len(cols) == 1):
                col = y or cols[0]
                e["description"] = f"**{md(fmt(c['rows'][0].get(col), kinds.get(col)))}** {md(col.replace('_', ' '))}"
            else:
                shown = cols[:4] if not (x and y) else [x, y]
                e["description"] = "\n".join("\u2022 " + " \u00b7 ".join(md(fmt(r.get(k), kinds.get(k))) for k in shown) for r in c["rows"][:8])[:3500]
        if link:
            e["url"] = link
        embeds.append(e)
    content = f"**{md(title)}**" + (f"\n{md(note)}" if note else "") + (f"\n<{link}>" if link else "")
    while embeds and len(content) + sum(len(e.get("title", "")) + len(e.get("description", "")) for e in embeds) > 5800:
        embeds.pop()   # Discord refuses a message over 6,000 characters in all
    return {"content": content[:1900], "embeds": embeds, "allowed_mentions": {"parse": []}}


def summary(title, cards):
    """A line per card, for an in-app to-do and the alert e-mail's first line."""
    out = []
    for c in cards:
        if c.get("error"):
            out.append(f"{c.get('title')}: {c['error'].get('detail')}")
        elif c.get("rows"):
            x, y = pick(c)
            col = y or (c.get("columns") or [None])[0]
            out.append(f"{c.get('title')}: {len(c['rows'])} row{'s' if len(c['rows']) != 1 else ''}"
                       + (f", first {fmt(c['rows'][0].get(col))}" if col else ""))
        else:
            out.append(f"{c.get('title')}: no rows")
    return title + "\n" + "\n".join(out)


# ------------------------------------------------------------------ the worker's round
def first_value(card, column):
    """The number an alert watches: the first row's value in its column (None when there is none or it is not a number)."""
    rows = card.get("rows") or []
    if card.get("error") or not rows:
        return None
    v = rows[0].get(column)
    try:
        return None if v is None or isinstance(v, bool) else float(v)
    except (TypeError, ValueError):
        return None


OPS = {">": "above", ">=": "at or above", "<": "below", "<=": "at or below", "=": "equal to", "!=": "not equal to", "changed": "changed"}


def deliver(conn, env=os.environ, post=None, send_mail=None, limit=10):
    """One round: claim what is due, run each as its recipient, send, record. Returns (sent, quiet, failed). conn is the
    owner connection in autocommit; each run is its own transaction, so its identity and role end with it."""
    base = (env.get("SORLEAN_BASE_URL") or "").strip().rstrip("/")
    claimed = conn.execute("select delivery_id, kind, recipient_id, recipient_name, email, channel, chat_url, board_id, question_id, title, "
                           "column_name, op, threshold from core.insight_claim(%s)", (limit,)).fetchall()
    sent = quiet = failed = 0
    for (delivery_id, kind, recipient_id, name, email, channel, chat_url, board_id, question_id, title,
         column_name, op, threshold) in claimed:
        try:
            with conn.transaction():
                ident = conn.execute("select core.begin_as(%s::bigint)", (recipient_id,)).fetchone()[0]
                if not ident:
                    raise InsightError(409, "recipient_inactive", "the recipient is no longer an active user")
                conn.execute(S.SQL("set local role {}").format(S.Identifier(ident.get("db_role") or "erp_api")))
                cur = conn.cursor()
                if board_id:
                    data = board_data(cur, board_id)
                    cards, link = data["cards"], f"{base}/app/insights/boards/{board_id}" if base else None
                else:
                    cards, link = [run_question(cur, question(cur, question_id))], f"{base}/app/insights/questions/{question_id}" if base else None
            rows = sum(len(c.get("rows") or []) for c in cards)
            if kind == "alert":
                value = first_value(cards[0], column_name)
                if value is None:
                    raise InsightError(422, "alert_no_value", cards[0].get("error", {}).get("detail")
                                       or f"the first row has no number in {column_name}")
                if not conn.execute("select core.insight_alert_evaluate(%s::bigint, %s::numeric)", (delivery_id, value)).fetchone()[0]:
                    conn.execute("select core.insight_result(%s::bigint, 'quiet', null, %s::int, null)", (delivery_id, rows))
                    quiet += 1
                    continue
                note = (f"{column_name.replace('_', ' ')} is {fmt(value)}"
                        + (f", {OPS[op]} {fmt(float(threshold))}" if op != "changed" else ", changed since the last check"))
                subject = f"Alert: {title}: {note}"
            else:
                note, subject = None, f"{title}: your SORlean Insights digest"
            if channel == "email":
                if not email:
                    raise InsightError(422, "no_address", "the recipient has no e-mail address")
                send_mail(email, subject, body_html(subject if kind == "alert" else title, cards, note, link), env=env)
            elif channel in ("slack", "discord"):
                if not chat_url:
                    raise InsightError(422, "chat_destination_missing", f"the {channel.capitalize()} channel is gone")
                shape = slack_payload if channel == "slack" else discord_payload
                code, error = post(chat_url, json.dumps(shape(subject if kind == "alert" else title, cards, note, link)).encode(),
                                   {"Content-Type": "application/json", "User-Agent": "SORlean-Insights/1"}, env)
                if error:
                    raise InsightError(502, f"{channel}_failed", f"{channel.capitalize()} answered {code or 'nothing'}: {error}"[:300])
            conn.execute("select core.insight_result(%s::bigint, 'sent', null, %s::int, %s)", (delivery_id, rows, summary(subject if kind == "alert" else title, cards)))
            sent += 1
        except Exception as e:   # one delivery's failure is recorded and never stops the round
            detail = getattr(e, "detail", None) or (str(e).splitlines()[0] if str(e) else type(e).__name__)
            try:
                conn.execute("select core.insight_result(%s::bigint, 'failed', %s, null, null)", (delivery_id, detail[:1000]))
            except psycopg.Error:
                pass
            failed += 1
    return sent, quiet, failed
