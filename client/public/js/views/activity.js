// Activity Stream (/app/activity): what is happening in the company, live. Business events (core.event: an order
// confirmed, an invoice posted) and the audit trail (core.audit_log: every change to a record flagged audited, written
// by the database itself) in one timeline, newest first, polled every few seconds. Row security decides what each
// person sees: only events and changes of records they may read, of their own companies. Full screen turns it into a
// wall display (F, or the button; Escape leaves).
// Also here: the notifier, which turns the events of the user's notification rules into top-right notifications on
// every page (core.notifications_since), and personFeed(), one person's latest rows (the office view's side panel).
import { get, action, session } from "../api.js";
import { spec, recordHref, humanize, singularTitle, labelOf } from "../spec.js";
import { state, canRead, hiddenFields, isShowroom } from "../state.js";
import { h, icon, fill, notify, toast, emptyState, fmtRelative, fmtDateTime } from "../ui.js";
import { setQuery } from "../router.js";
import { labelRows } from "./record.js";

const POLL_MS = 5000;
const KEEP = 400;   // rows kept on screen

// ------------------------------------------------------------------ shared: people, wording, rows
const people = new Map();   // user id -> {name, login}
/** Names of users (their contact's name, else their login), fetched once per id. */
export async function loadPeople(ids) {
  const missing = [...new Set(ids)].filter((id) => id && !people.has(id));
  if (!missing.length) return people;
  try {
    const page = await get("/core/app_users", { filter: { id: { in: missing } }, fields: "id,login,party_id", expand: "party_id", limit: missing.length });
    for (const u of page.data) people.set(u.id, { name: u.party?.name || u.login, login: u.login });
  } catch { /* the directory is not readable with these roles: logins stay unknown */ }
  for (const id of missing) if (!people.has(id)) people.set(id, { name: `User #${id}`, login: "" });
  return people;
}
export const personName = (id) => (id ? people.get(id)?.name || `User #${id}` : "The system");

export function topicIcon(topic) {
  if (/message/.test(topic)) return "message";
  if (/paid|payment/.test(topic)) return "cash";
  if (/hired|employee|applicant/.test(topic)) return "userCheck";
  if (/transfer|movement/.test(topic)) return "warehouse";
  if (/production|work_order/.test(topic)) return "gauge";
  if (/confirm|post|won|done|validat/.test(topic)) return "check";
  if (/cancel|lost|delete|refused/.test(topic)) return "x";
  if (/invoice|journal_entry/.test(topic)) return "receipt";
  if (/order/.test(topic)) return "cart";
  if (/lead/.test(topic)) return "target";
  return "bolt";
}

/** "confirmed", "posted", "message posted on" ... from a topic, and what it is about. */
export function describeEvent(ev) {
  const parts = String(ev.topic || "event").split(".");
  const onOther = parts.length > 2 && `${parts[0]}.${parts[1]}` !== ev.entity;
  const last = { done: "completed", output: "produced" }[parts[parts.length - 1]] || parts[parts.length - 1].replace(/_/g, " ");
  const verb = (onOther ? humanize(parts[parts.length - 2]).toLowerCase() + " " : "") + last;
  const target = spec.byEntity.get(ev.entity);
  const what = target ? singularTitle(target).toLowerCase() : humanize(String(ev.entity || "").split(".").pop() || "record").toLowerCase();
  const name = ev.payload?.name || ev.payload?.number || (ev.entity_id ? `#${ev.entity_id}` : "");
  return { verb, what, name, on: onOther, href: ev.entity_id ? recordHref(ev.entity, ev.entity_id) : null };
}

/** "Inès Lambert confirmed sales order S00028"; an event about another record: "Inès Lambert: task assigned on sales order #174". */
export function eventSentence(ev, who) {
  const d = describeEvent(ev);
  return (d.on ? `${who}: ${d.verb} on ${d.what} ${d.name}` : `${who} ${d.verb} ${d.what} ${d.name}`).replace(/\s+/g, " ").trim();
}

const AUDIT_VERB = { insert: "created", update: "changed", delete: "deleted" };
const SKIP_FIELDS = new Set(["updated_at", "updated_by", "search_vector", "created_at", "created_by"]);

/** One timeline row: {kind: "event"|"audit", ...row}. labels: entity -> Map(id -> label row). */
export function streamRow(item, labels, { compact = false, fresh = false, showWho = true, why = true } = {}) {
  const who = personName(item.user_id);
  const whoEl = showWho ? [h("span", { class: "font-medium text-ink" }, who), " "] : [];
  const time = item.kind === "event" ? item.occurred_at : item.at;
  const stamp = h("time", { class: "text-2xs text-ink-3 whitespace-nowrap tabular-nums", datetime: time, title: fmtDateTime(time), "data-rel": time }, fmtRelative(time));
  let iconEl, line, detail = null, href;
  if (item.kind === "event") {
    const d = describeEvent(item);
    href = d.href;
    iconEl = h("span", { class: "w-7 h-7 rounded-full bg-accent-soft text-accent grid place-items-center shrink-0" }, icon(topicIcon(item.topic), "w-3.5 h-3.5"));
    line = [...(showWho ? [h("span", { class: "font-medium text-ink" }, who), d.on ? ": " : " "] : []), h("span", { class: "text-ink-2" }, d.verb + (d.on ? " on" : "")), " ", h("span", { class: "text-ink-2" }, d.what), " ",
      h("span", { class: "font-medium text-ink" }, d.name)];
    const extra = [item.payload?.party_name, item.payload?.gross_total != null ? `total ${Number(item.payload.gross_total).toLocaleString()}` : null].filter(Boolean).join(" · ");
    detail = h("p", { class: "text-2xs text-ink-3 font-mono truncate" }, item.topic + (extra ? ` · ${extra}` : ""));
  } else {
    const target = spec.byEntity.get(item.entity);
    const row = labels.get(item.entity)?.get(item.entity_id);
    const name = row ? labelOf(target, row) : item.operation === "delete" ? labelOf(target, item.changes) || `#${item.entity_id}` : `#${item.entity_id}`;
    href = item.operation !== "delete" ? recordHref(item.entity, item.entity_id) : null;
    const tone = item.operation === "insert" ? "bg-emerald-500" : item.operation === "delete" ? "bg-rose-500" : "bg-sky-500";
    iconEl = h("span", { class: "w-7 h-7 grid place-items-center shrink-0" }, h("span", { class: `w-2.5 h-2.5 rounded-full ${tone}` }));
    line = [...whoEl, h("span", { class: "text-ink-2" }, AUDIT_VERB[item.operation] || item.operation), " ",
      h("span", { class: "text-ink-2" }, target ? singularTitle(target).toLowerCase() : item.entity), " ", h("span", { class: "font-medium text-ink" }, name)];
    if (item.operation === "update" && !compact) {
      const hidden = hiddenFields(item.entity);
      const changes = Object.entries(item.changes || {}).filter(([k]) => !SKIP_FIELDS.has(k) && !hidden.has(k)).slice(0, 4);
      if (changes.length) detail = h("ul", { class: "mt-1 flex flex-wrap gap-x-3 gap-y-1" }, changes.map(([k, v]) => {
        const [o, n] = Array.isArray(v) ? v : [null, v];
        const show = (x) => (x === null || x === undefined || x === "" ? "—" : typeof x === "object" ? "…" : String(x));
        return h("li", { class: "text-2xs flex items-center gap-1 min-w-0" }, h("span", { class: "text-ink-3" }, humanize(k)),
          h("span", { class: "px-1 rounded bg-rose-50 dark:bg-rose-500/10 text-rose-700 dark:text-rose-300 line-through max-w-[120px] truncate" }, show(o)),
          icon("chevronRight", "w-3 h-3 text-ink-3"),
          h("span", { class: "px-1 rounded bg-emerald-50 dark:bg-emerald-500/10 text-emerald-700 dark:text-emerald-300 max-w-[120px] truncate" }, show(n)));
      }));
    }
  }
  const body = [iconEl, h("div", { class: "min-w-0 flex-1" }, h("p", { class: "text-sm leading-6 " + (compact ? "line-clamp-2" : "") }, line), detail), stamp];
  const cls = "flex-1 min-w-0 flex items-start gap-3 pl-4 py-2.5 " + (why ? "pr-1 " : "pr-4 ") + (href ? "hover:bg-subtle" : "");
  const whyBtn = why ? h("button", { type: "button", class: "btn btn-ghost btn-sm text-2xs text-ink-3 mt-2 mr-2 shrink-0", title: "Why did this happen, and what else happened with it?",
    "aria-label": "Why did this happen?", onclick: () => import("./explain.js").then((m) => m.explain(item)) }, "Why?") : null;
  return h("li", { "data-key": `${item.kind}:${item.id}`, class: "flex items-start " + (fresh ? "animate-highlight" : "") },
    href ? h("a", { href, class: cls }, body) : h("div", { class: cls }, body), whyBtn);
}

/** Label rows for the audit entries' records, one query per entity (only those not cached yet). */
export async function labelsFor(items, labels) {
  const want = new Map();
  for (const it of items) {
    if (it.kind !== "audit" || it.operation === "delete") continue;
    if (labels.get(it.entity)?.has(it.entity_id)) continue;
    (want.get(it.entity) || want.set(it.entity, new Set()).get(it.entity)).add(it.entity_id);
  }
  await Promise.all([...want].map(async ([entity, ids]) => {
    const got = await labelRows(spec.byEntity.get(entity), [...ids]);
    const m = labels.get(entity) || labels.set(entity, new Map()).get(entity);
    for (const [id, row] of got) m.set(id, row);
  }));
}

/** The newest events and audit entries after the cursors (or the latest ones when a cursor is 0), merged newest first. */
async function fetchRows(cur, { userId, limit = 60 } = {}) {
  const base = userId ? { user_id: userId } : {};
  const ask = (path, cursor) => get(path, cursor ? { filter: { id: { gt: cursor } }, order: "id", limit: 200, ...base } : { order: "-id", limit, ...base })
    .then((p) => p.data).catch((e) => { if (e.status === 403) return null; throw e; });
  const [events, audits] = await Promise.all([ask("/core/events", cur.event), ask("/core/audit_logs", cur.audit)]);
  const items = [...(events || []).map((x) => ({ ...x, kind: "event" })), ...(audits || []).map((x) => ({ ...x, kind: "audit" }))];
  for (const x of events || []) cur.event = Math.max(cur.event, x.id);
  for (const x of audits || []) cur.audit = Math.max(cur.audit, x.id);
  items.sort((a, b) => String(b.kind === "event" ? b.occurred_at : b.at).localeCompare(String(a.kind === "event" ? a.occurred_at : a.at)));
  return { items, readable: events !== null || audits !== null };
}

/** One person's latest activity, as a list element (the office view's side panel). */
export function personFeed(userId, { limit = 15 } = {}) {
  const list = h("ol", { class: "divide-y divide-line" }, [1, 2, 3].map(() => h("li", { class: "px-4 py-3" }, h("div", { class: "skeleton h-4 w-3/4" }))));
  (async () => {
    try {
      const { items, readable } = await fetchRows({ event: 0, audit: 0 }, { userId, limit });
      if (!readable) { fill(list, h("li", { class: "px-4 py-6 text-sm text-ink-3" }, "Your roles don't include the activity of the company.")); return; }
      await loadPeople([userId]);
      const labels = new Map();
      await labelsFor(items, labels);
      fill(list, items.length ? items.slice(0, limit).map((it) => streamRow(it, labels, { compact: true, showWho: false })) : h("li", { class: "px-4 py-6 text-sm text-ink-3" }, "Nothing yet today."));
    } catch {
      fill(list, h("li", { class: "px-4 py-6 text-sm text-ink-3" }, "Their activity could not be loaded."));
    }
  })();
  return list;
}

// ------------------------------------------------------------------ the page
export function renderActivity(main, q = {}) {
  document.title = "Activity — SORlean";
  if (!canRead("core")) { fill(main, emptyState({ icon: "shield", title: "Your roles don't include the activity stream", message: "It shows the company's business events and changes; ask an administrator for read access to core." })); return; }
  const cur = { event: 0, audit: 0 };
  const labels = new Map();
  let all = [], paused = false, timer = null, ticker = null, loadedAt = 0, failing = false, wall = false;
  const filters = { kind: q.kind || "", user: q.user ? Number(q.user) : null, domain: q.domain || "" };

  const list = h("ol", { class: "divide-y divide-line", "aria-live": "polite", "aria-relevant": "additions" });
  const liveEl = h("span", { class: "inline-flex items-center gap-1.5 text-xs text-ink-3" });
  const pauseBtn = h("button", { type: "button", class: "btn", "aria-pressed": "false", onclick: () => setPaused(!paused) });
  const wallBtn = h("button", { type: "button", class: "btn", "aria-pressed": "false", title: "Full screen (F)", onclick: () => setWall(!wall) });
  const kindSel = h("select", { class: "input w-auto", "aria-label": "Show" },
    [["", "Everything"], ["event", "Business events"], ["audit", "Changes to records"]].map(([v, l]) => h("option", { value: v, selected: filters.kind === v }, l)));
  const userSel = h("select", { class: "input w-auto max-w-[200px]", "aria-label": "Person" }, h("option", { value: "" }, "Everyone"));
  const domainSel = h("select", { class: "input w-auto", "aria-label": "Domain" }, h("option", { value: "" }, "All domains"),
    spec.domains.filter((d) => canRead(d.name)).map((d) => h("option", { value: d.name, selected: filters.domain === d.name }, humanize(d.name))));
  const counts = h("p", { class: "text-xs text-ink-3" });

  const shell = h("div", { class: "stream-shell max-w-5xl mx-auto px-4 sm:px-6 py-6" },
    h("div", { class: "flex flex-wrap items-start gap-3 justify-between" },
      h("div", { class: "min-w-0" },
        h("h1", { class: "stream-title text-xl font-semibold tracking-tight flex items-center gap-2" }, icon("history", "w-5 h-5 text-accent"), "Activity"),
        h("p", { class: "text-sm text-ink-3 mt-1 max-w-2xl" }, "Everything happening in the company as it happens: business events, and every change to a record, written by the database itself. You see what your roles let you read.")),
      h("div", { class: "flex items-center gap-2" }, liveEl, pauseBtn, wallBtn)),
    h("div", { class: "mt-4 flex flex-wrap items-center gap-2" }, kindSel, userSel, domainSel, counts),
    h("div", { class: "card mt-3 overflow-hidden" }, list));
  fill(main, shell);

  const visible = (it) => (!filters.kind || it.kind === filters.kind) && (!filters.user || it.user_id === filters.user)
    && (!filters.domain || String(it.entity || "").split(".")[0] === filters.domain);
  function draw() {   // the whole list: on the first load and when a filter changes
    const rows = all.filter(visible);
    counts.textContent = `${rows.length} shown${all.length >= KEEP ? ` · the latest ${KEEP}` : ""}`;
    fill(list, rows.length ? rows.map((it) => streamRow(it, labels))
      : h("li", { class: "px-4 py-10 text-center text-sm text-ink-3" }, all.length ? "Nothing matches these filters." : "No activity yet."));
  }
  function add(items) {   // new activity: rows added on top, the rest of the list untouched (no redraw, no blink)
    const rows = items.filter(visible);
    if (!rows.length) return;
    if (!list.querySelector("[data-key]")) return draw();
    list.prepend(...rows.map((it) => streamRow(it, labels, { fresh: true })));
    while (list.children.length > KEEP) list.lastChild.remove();
    counts.textContent = `${Math.min(all.filter(visible).length, KEEP)} shown${all.length >= KEEP ? ` · the latest ${KEEP}` : ""}`;
  }
  function drawPeople() {
    const ids = [...new Set(all.map((it) => it.user_id).filter(Boolean))].sort((a, b) => personName(a).localeCompare(personName(b)));
    if (filters.user && !ids.includes(filters.user)) ids.unshift(filters.user);
    fill(userSel, h("option", { value: "" }, "Everyone"), ids.map((id) => h("option", { value: id, selected: filters.user === id }, personName(id))));
  }
  function syncUrl() { setQuery({ kind: filters.kind, user: filters.user, domain: filters.domain }); }
  kindSel.addEventListener("change", () => { filters.kind = kindSel.value; syncUrl(); draw(); });
  userSel.addEventListener("change", () => { filters.user = userSel.value ? Number(userSel.value) : null; syncUrl(); draw(); });
  domainSel.addEventListener("change", () => { filters.domain = domainSel.value; syncUrl(); draw(); });

  async function load() {
    clearTimeout(timer);
    try {
      const first = !cur.event && !cur.audit;
      const { items, readable } = await fetchRows(cur);
      if (!readable) { fill(list, h("li", { class: "px-4 py-10 text-center text-sm text-ink-3" }, "Your roles don't include the event stream or the audit trail.")); return; }
      await loadPeople(items.map((it) => it.user_id));
      await labelsFor(items, labels);
      failing = false; loadedAt = Date.now();
      if (items.length || first) {
        all = [...items, ...all].slice(0, KEEP);
        if (first) draw(); else add(items);
        if (items.some((it) => it.user_id && ![...userSel.options].some((o) => Number(o.value) === it.user_id))) drawPeople();
        if (first) drawPeople();
      }
    } catch (e) {
      if (e.status === 401 || e.name === "AbortError") return;
      failing = true;
    }
    tick();
    schedule();
  }
  function schedule() { clearTimeout(timer); if (!paused && !document.hidden) timer = setTimeout(load, POLL_MS); }
  function tick() {
    const age = loadedAt ? Math.round((Date.now() - loadedAt) / 1000) : null;
    fill(liveEl, h("span", { class: "relative flex w-2 h-2" },
      paused || failing ? null : h("span", { class: "absolute inline-flex h-full w-full rounded-full bg-emerald-400 opacity-60 animate-ping" }),
      h("span", { class: `relative inline-flex w-2 h-2 rounded-full ${paused ? "bg-ink-3" : failing ? "bg-amber-500" : "bg-emerald-500"}` })),
    paused ? "Paused" : failing ? "Reconnecting…" : age === null ? "Connecting…" : age < 6 ? "Live" : `Live · ${age} s ago`);
    for (const t of list.querySelectorAll("time[data-rel]")) t.textContent = fmtRelative(t.dataset.rel);
  }
  function setPaused(on) {
    paused = on;
    pauseBtn.setAttribute("aria-pressed", String(on));
    fill(pauseBtn, icon(on ? "play" : "pause", "w-4 h-4"), h("span", { class: "hidden sm:inline" }, on ? "Resume" : "Pause"));
    if (on) clearTimeout(timer); else load();
    tick();
  }
  function setWall(on) {
    wall = on;
    shell.classList.toggle("stream-wall", on);
    wallBtn.setAttribute("aria-pressed", String(on));
    fill(wallBtn, icon(on ? "x" : "columns", "w-4 h-4"), h("span", { class: "hidden sm:inline" }, on ? "Exit full screen" : "Full screen"));
    if (on && document.fullscreenElement !== shell) shell.requestFullscreen?.().catch(() => { /* the overlay is enough without it */ });
    if (!on && document.fullscreenElement) document.exitFullscreen?.().catch(() => {});
  }
  setPaused(false);
  setWall(false);
  const onFs = () => { if (wall && !document.fullscreenElement) setWall(false); };
  const onKey = (e) => {
    if (e.target.closest?.("input,textarea,select,[contenteditable]") || document.querySelector("#modals > *")) return;
    if (e.key === "f" || e.key === "F") { e.preventDefault(); setWall(!wall); }
    else if (e.key === "Escape" && wall) setWall(false);
  };
  const onVisible = () => { if (document.hidden) clearTimeout(timer); else if (!paused) load(); };
  document.addEventListener("fullscreenchange", onFs);
  document.addEventListener("keydown", onKey);
  document.addEventListener("visibilitychange", onVisible);
  ticker = setInterval(tick, 1000);
  main.addEventListener("view:leave", () => {
    clearTimeout(timer); clearInterval(ticker);
    document.removeEventListener("fullscreenchange", onFs);
    document.removeEventListener("keydown", onKey);
    document.removeEventListener("visibilitychange", onVisible);
    if (document.fullscreenElement) document.exitFullscreen?.().catch(() => {});
  }, { once: true });
}

// ------------------------------------------------------------------ the notifier
let notifier = null;
const NOTIFY_MS = 10000;

/** Polls core.notifications_since for the signed-in user and shows each event as a notification, top right.
 *  One per session: starting again (another sign-in) stops the previous one. */
export function startNotifier() {
  stopNotifier();
  const key = session.key;
  const me = { cursor: null, timer: null, stopped: false };
  notifier = me;
  async function poll() {
    if (me.stopped || session.key !== key) return stopNotifier();
    if (!document.hidden) {
      try {
        const r = await action("core", "notifications_since", me.cursor === null ? {} : { after_id: me.cursor, limit: 10 });
        if (me.stopped) return;
        const first = me.cursor === null;
        me.cursor = r?.cursor ?? me.cursor;
        const events = first ? [] : r?.events || [];
        if (events.length) await loadPeople(events.map((e) => e.user_id));
        for (const ev of events.slice(-3)) show(ev);
        if (events.length > 3) toast(`${events.length - 3} more notifications`, { kind: "info", hint: "They are all in the Activity stream." });
      } catch (e) {
        if (e.status === 401 || e.status === 404) return stopNotifier();   // signed out, or a server without notifications
      }
    }
    me.timer = setTimeout(poll, NOTIFY_MS);
  }
  poll();
}

export function stopNotifier() {
  if (!notifier) return;
  notifier.stopped = true;
  clearTimeout(notifier.timer);
  notifier = null;
}

function show(ev) {
  const d = describeEvent(ev);
  notify({
    icon: topicIcon(ev.topic),
    title: eventSentence(ev, personName(ev.user_id)),
    meta: `${humanize(String(ev.topic).split(".")[0])} · ${fmtRelative(ev.occurred_at)}`,
    href: d.href,
    actions: isShowroom() ? [] : [{ label: "Mute this kind", run: async () => {
      try { await action("core", "notification_mute", { topic: ev.topic, muted: true }); toast(`Muted: ${ev.topic}`, { kind: "info", hint: "Turn it back on from your account menu, My notifications." }); }
      catch (e) { toast(e.detail || e.message, { kind: "error" }); }
    } }],
  });
}

