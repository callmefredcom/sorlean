// API playground: browse every operation in /openapi.json, build a request, send it as the signed-in user.
import { session, authHeaders, uuid, WRITE_METHODS } from "../api.js";
import { spec, resolveRef, humanize } from "../spec.js";
import { state } from "../state.js";
import { h, icon, clear, fill, toast, modal, emptyState, debounce, fmtBytes, fmtRelative } from "../ui.js";
import { setQuery } from "../router.js";

const METHODS = ["get", "post", "patch", "put", "delete"];
const METHOD_BADGE = { GET: "badge-blue", POST: "badge-green", PATCH: "badge-amber", PUT: "badge-violet", DELETE: "badge-red" };
const HISTORY = "leanerp.playground.history";
const MAX_HISTORY = 20;
const MAX_MATCHES = 150;
// Shared parameters shown first; per-column equality parameters go in a collapsed group.
const COMMON = ["Filter", "Search", "TextSearch", "Order", "Limit", "Cursor", "Count", "Fields", "Expand", "Trash", "Permanent"];

const EXAMPLES = [
  { label: "Who am I", method: "GET", path: "/me" },
  { label: "My orders, newest first", method: "GET", path: "/sales/sales_orders", query: { order: "-id", limit: "5", expand: "party_id", count: "true" },
    note: "Newest five orders you may see, with the customer embedded and the total count." },
  { label: "Full-text search", method: "GET", path: "/core/parties", query: { q: "chloe" } },
  { label: "Structured filter", method: "GET", path: "/accounting/journal_entries", query: { filter: JSON.stringify({ type: "customer_invoice", payment_status: { in: ["not_paid", "partial"] } }, null, 2) },
    note: "Unpaid and partly paid customer invoices: the filter parameter is JSON." },
  { label: "Search everything", method: "POST", path: "/core/actions/search", body: { query: "globex" } },
  { label: "A business action", method: "POST", path: "/sales/actions/order_confirm", body: { order_id: null },
    note: "Use one of your draft quotations: replace null with its id.", find: { label: "List my draft quotations", method: "GET", path: "/sales/sales_orders", query: { state: "draft", fields: "id,name,party_id,gross_total", order: "-id" } } },
  { label: "Something you may not see", method: "GET", path: "/hr/contracts",
    note: "A salesperson gets only their own contract; a portal user gets 403." },
];

// ------------------------------------------------------------------ operations from the spec
let OPS = null;

function param(doc, p) {
  return p.$ref ? { ...resolveRef(doc, p.$ref), refName: p.$ref.split("/").pop() } : p;
}

function operations() {
  if (OPS) return OPS;
  const doc = spec.doc;
  OPS = [];
  for (const [path, item] of Object.entries(doc?.paths || {})) {
    const shared = (item.parameters || []).map((p) => param(doc, p));
    for (const m of METHODS) {
      const op = item[m];
      if (!op) continue;
      const params = [...shared, ...(op.parameters || []).map((p) => param(doc, p))];
      const names = (path.match(/\{(\w+)\}/g) || []).map((s) => s.slice(1, -1));
      OPS.push({
        key: `${m.toUpperCase()} ${path}`,
        method: m.toUpperCase(), path, op,
        tag: op.tags?.[0] || "other",
        summary: (op.summary || "").replace(/…$/, ""),
        operationId: op.operationId || "",
        pathParams: names.map((n) => params.find((p) => p.in === "path" && p.name === n) || { name: n, in: "path", required: true, schema: { type: "string" } }),
        queryParams: params.filter((p) => p.in === "query"),
        re: new RegExp("^" + path.replace(/[.*+?^$()|[\]\\]/g, "\\$&").replace(/\\?\{\w+\\?\}/g, "([^/]+)") + "$"),
        readOnly: op["x-read-only"] === true,
      });
    }
  }
  return OPS;
}

/** The operation a concrete path belongs to (/crm/leads/5 -> GET /crm/leads/{id}), literal paths first. */
function matchOp(method, concrete) {
  const cands = operations().filter((o) => o.method === method && o.re.test(concrete)).sort((a, b) => a.pathParams.length - b.pathParams.length);
  const o = cands[0];
  if (!o) return null;
  const m = o.re.exec(concrete);
  const values = {};
  o.pathParams.forEach((p, i) => { try { values[p.name] = decodeURIComponent(m[i + 1]); } catch { values[p.name] = m[i + 1]; } });
  return { op: o, values };
}

function schemaOf(p) {
  return p.schema || p.content?.["application/json"]?.schema || {};
}
const isJsonParam = (p) => !!p.content?.["application/json"];
function typeOf(s) {
  let t = s.type;
  if (Array.isArray(t)) t = t.find((x) => x !== "null") || t[0];
  return t || (s.enum ? "string" : s.$ref || s.properties ? "object" : "any");
}

function bodySchema(o) {
  const doc = spec.doc;
  let s = o.op.requestBody?.content?.["application/json"]?.schema;
  if (!s) return null;
  if (s.$ref) s = resolveRef(doc, s.$ref);
  const out = { properties: {}, required: [] };
  for (const part of s.allOf || [s]) {
    const p = part.$ref ? resolveRef(doc, part.$ref) : part;
    Object.assign(out.properties, p?.properties || {});
    out.required.push(...(p?.required || []));
  }
  return out;
}

function placeholder(s) {
  if (s.default !== undefined) return s.default;
  if (s.enum?.length) return s.enum[0];
  return { string: "", integer: 0, number: 0, boolean: false, array: [], object: {} }[typeOf(s)] ?? null;
}

/** A starting body: required properties first; for actions every argument, otherwise only the required ones. */
function bodyTemplate(o) {
  const b = bodySchema(o);
  if (!b) return "";
  const isAction = /\/actions\//.test(o.path);
  const names = Object.keys(b.properties).filter((n) => !b.properties[n].readOnly);
  const req = names.filter((n) => b.required.includes(n));
  const chosen = isAction ? [...req, ...names.filter((n) => !req.includes(n))] : req.length ? req : names.slice(0, 1);
  const obj = {};
  for (const n of chosen) obj[n] = placeholder(b.properties[n]);
  return JSON.stringify(obj, null, 2);
}

// ------------------------------------------------------------------ history (this tab)
function loadHistory() {
  try { return JSON.parse(sessionStorage.getItem(HISTORY) || "[]"); } catch { return []; }
}
function saveHistory(list) {
  try { sessionStorage.setItem(HISTORY, JSON.stringify(list.slice(0, MAX_HISTORY))); } catch { /* storage blocked */ }
}

// ------------------------------------------------------------------ small pieces
function methodBadge(method, extra = "") {
  return h("span", { class: `badge ${METHOD_BADGE[method] || "badge-gray"} w-14 justify-center font-mono ${extra}` }, method);
}

function statusBadge(status) {
  const cls = status >= 500 || status === 0 ? "badge-red" : status >= 400 ? "badge-amber" : status >= 200 && status < 300 ? "badge-green" : "badge-gray";
  return h("span", { class: `badge ${cls} font-mono tabular-nums` }, status ? String(status) : "ERR");
}

const sq = (s) => "'" + String(s).replace(/'/g, "'\\''") + "'";

/** Syntax-highlighted, collapsible JSON built from DOM nodes (never innerHTML). Children render on first expand. */
function jsonView(value, collapseAt) {
  const root = h("div", { class: "font-mono text-xs leading-5 pl-5 break-words whitespace-pre-wrap" });
  root.append(jsonNode(null, value, 0, true, collapseAt));
  return root;
}

function prim(v) {
  if (v === null) return h("span", { class: "text-ink-3" }, "null");
  if (typeof v === "string") return h("span", { class: "text-emerald-700 dark:text-emerald-300" }, JSON.stringify(v));
  if (typeof v === "number") return h("span", { class: "text-amber-700 dark:text-amber-300" }, String(v));
  if (typeof v === "boolean") return h("span", { class: "text-violet-700 dark:text-violet-300" }, String(v));
  return h("span", {}, JSON.stringify(v));
}

function jsonNode(key, value, depth, last, collapseAt) {
  const line = h("div", { class: depth ? "pl-4" : "" });
  const keyPart = key === null ? [] : [h("span", { class: "text-sky-700 dark:text-sky-300" }, JSON.stringify(key)), ": "];
  const comma = last ? "" : ",";
  if (value === null || typeof value !== "object") {
    line.append(...keyPart, prim(value), comma);
    return line;
  }
  const isArr = Array.isArray(value);
  const entries = isArr ? value.map((v) => [null, v]) : Object.entries(value);
  const [open, close] = isArr ? ["[", "]"] : ["{", "}"];
  if (!entries.length) { line.append(...keyPart, open + close, comma); return line; }

  let expanded = depth < collapseAt;
  let rendered = false;
  const children = h("div", {});
  const count = `${entries.length} ${isArr ? (entries.length === 1 ? "item" : "items") : entries.length === 1 ? "key" : "keys"}`;
  const label = key === null ? (isArr ? "array" : "object") : key;
  const chev = icon("chevronRight", "w-3 h-3 transition-transform");
  const toggle = h("button", { type: "button", class: "inline-grid place-items-center w-4 h-4 -ml-4 align-[-3px] rounded text-ink-3 hover:text-ink hover:bg-muted" }, chev);
  const summary = h("button", { type: "button", class: "px-1 mx-0.5 rounded bg-muted text-ink-3 hover:text-ink text-2xs", tabindex: "-1" }, `… ${count}`);
  const collapsedClose = h("span", {}, close + comma);   // closing bracket on the same line while collapsed
  const closeLine = h("div", {}, close + comma);
  function set(open) {
    expanded = open;
    if (open && !rendered) {
      rendered = true;
      entries.forEach(([k, v], i) => children.append(jsonNode(isArr ? null : k, v, depth + 1, i === entries.length - 1, collapseAt)));
    }
    children.hidden = !open; closeLine.hidden = !open; summary.hidden = open; collapsedClose.hidden = open;
    chev.style.transform = open ? "rotate(90deg)" : "";
    toggle.setAttribute("aria-expanded", String(open));
    toggle.setAttribute("aria-label", `${open ? "Collapse" : "Expand"} ${label} (${count})`);
  }
  toggle.addEventListener("click", () => set(!expanded));
  summary.addEventListener("click", () => set(true));
  line.append(toggle, ...keyPart, open, summary, collapsedClose, children, closeLine);
  set(expanded);
  return line;
}

// ------------------------------------------------------------------ the view
export function renderPlayground(main, query) {
  document.title = "API playground — LeanERP";
  const ops = operations();
  if (!ops.length) {
    clear(main).append(emptyState({ icon: "code", title: "No API description loaded", message: "The playground is built from /openapi.json, which could not be read." }));
    return;
  }

  const st = {
    o: null,            // the selected operation
    pathValues: {},
    query: {},          // name -> string ("" = not sent)
    body: "",
    note: null,         // {text, find} from a curated example
    idemKey: uuid(),
    idemFor: null,      // fingerprint of the request the key was last sent with
    sending: false,
    ctrl: null,
    blobUrl: null,
  };
  let hist = loadHistory();

  // ---- layout
  const browserAside = h("aside", { class: "hidden lg:flex flex-col card overflow-hidden lg:sticky lg:top-[4.5rem] lg:max-h-[calc(100vh-5.5rem)]", "aria-label": "Operations" });
  const builder = h("section", { class: "card min-w-0", "aria-label": "Request" });
  const response = h("section", { class: "card min-w-0", "aria-label": "Response", "aria-live": "polite" });
  const historyCard = h("section", { class: "card min-w-0", "aria-label": "History" });
  const opsBtn = h("button", { class: "btn lg:hidden w-full justify-start", type: "button", "aria-haspopup": "dialog",
    onclick: () => {
      const m = modal({ title: "Operations", size: "lg", body: h("div", { class: "-mx-5 -mb-4 flex flex-col h-[70vh]" }, browser((o, ex) => { m.close(); pick(o, ex); })) });
    } }, icon("menu", "w-4 h-4 text-ink-3"), h("span", { class: "flex-1 text-left" }, "Browse operations"), h("span", { class: "text-2xs text-ink-3 tabular-nums" }, String(ops.length)));

  clear(main).append(h("div", { class: "px-4 sm:px-6 py-5 space-y-4 animate-fade-in max-w-[1800px]" },
    h("div", {},
      h("h1", { class: "text-lg font-semibold tracking-tight flex items-center gap-2" }, icon("code", "w-5 h-5 text-accent"), "API playground"),
      h("p", { class: "text-sm text-ink-3 mt-0.5" }, `Requests run as ${state.displayName}, with your roles. Switch user to see row-level security at work.`)),
    h("div", { class: "grid gap-4 grid-cols-1 lg:grid-cols-[minmax(240px,300px)_minmax(0,1fr)] 2xl:grid-cols-[300px_minmax(0,1fr)_minmax(0,1fr)] items-start" },
      browserAside,
      h("div", { class: "space-y-4 min-w-0" }, opsBtn, builder),
      h("div", { class: "space-y-4 min-w-0 lg:col-start-2 2xl:col-start-3 2xl:row-start-1" }, response, historyCard))));
  browserAside.append(browser(pick));

  const onKey = (e) => {
    if (e.key === "Enter" && (e.metaKey || e.ctrlKey) && main.contains(e.target) && !document.querySelector("#modals > *")) { e.preventDefault(); send(); }
  };
  document.addEventListener("keydown", onKey);
  const onCompanies = () => drawBuilder();
  window.addEventListener("companies:changed", onCompanies);
  main.addEventListener("view:leave", () => {
    document.removeEventListener("keydown", onKey);
    window.removeEventListener("companies:changed", onCompanies);
    st.ctrl?.abort();
    if (st.blobUrl) URL.revokeObjectURL(st.blobUrl);
  }, { once: true });

  // ---- operation browser (used in the sidebar and in the phone modal)
  function browser(onPick) {
    const filter = h("input", { type: "search", class: "input pl-8", placeholder: "Filter path, summary, operationId…", "aria-label": "Filter operations" });
    const list = h("div", { class: "flex-1 min-h-0 overflow-y-auto scroll-thin px-2 pb-3 space-y-0.5" });
    const byTag = new Map();
    for (const o of ops) { if (!byTag.has(o.tag)) byTag.set(o.tag, []); byTag.get(o.tag).push(o); }
    const tags = [...spec.domains.map((d) => d.name).filter((t) => byTag.has(t)), ...[...byTag.keys()].filter((t) => !spec.domains.some((d) => d.name === t))];

    const opItem = (o) => h("button", { type: "button", class: "nav-item h-auto py-1 w-full text-left items-start", "data-op": o.key, title: o.summary, onclick: () => onPick(o) },
      methodBadge(o.method, "mt-0.5 !w-12 shrink-0"),
      h("span", { class: "min-w-0 flex-1" },
        h("span", { class: "block font-mono text-2xs text-ink truncate" }, o.path),
        o.summary ? h("span", { class: "block text-2xs text-ink-3 truncate" }, o.summary) : null));
    const exampleItem = (ex) => h("button", { type: "button", class: "nav-item h-auto py-1 w-full text-left items-start", onclick: () => { const m = matchOp(ex.method, ex.path); if (m) onPick(m.op, ex); } },
      methodBadge(ex.method, "mt-0.5 !w-12 shrink-0"),
      h("span", { class: "min-w-0 flex-1" },
        h("span", { class: "block text-xs text-ink truncate" }, ex.label),
        h("span", { class: "block font-mono text-2xs text-ink-3 truncate" }, ex.path)));

    function group(name, title, count, items, open) {
      const body = h("div", { class: "pl-1 py-0.5 space-y-px" });
      let drawn = false;
      const det = h("details", { class: "group/d", open },
        h("summary", { class: "list-none cursor-pointer select-none nav-item", title: spec.domains.find((d) => d.name === name)?.description || "" },
          icon("chevronRight", "w-3 h-3 text-ink-3 transition-transform group-open/d:rotate-90"),
          h("span", { class: "flex-1 truncate" }, title),
          h("span", { class: "text-2xs text-ink-3 tabular-nums" }, String(count))),
        body);
      const draw = () => { if (drawn || !det.open) return; drawn = true; body.append(...items()); markCurrent(det); };
      det.addEventListener("toggle", draw);
      draw();
      return det;
    }

    function draw(q) {
      clear(list);
      q = q.toLowerCase();
      if (!q) {
        list.append(group("start", "Start here", EXAMPLES.length, () => EXAMPLES.map(exampleItem), true));
        for (const t of tags) list.append(group(t, humanize(t), byTag.get(t).length, () => byTag.get(t).map(opItem), false));
        return;
      }
      const words = q.split(/\s+/).filter(Boolean);
      const hit = (o) => words.every((w) => o.path.toLowerCase().includes(w) || o.summary.toLowerCase().includes(w) || o.operationId.toLowerCase().includes(w) || o.method.toLowerCase() === w);
      let shown = 0, total = 0;
      for (const t of tags) {
        const matches = byTag.get(t).filter(hit);
        total += matches.length;
        const room = Math.max(0, MAX_MATCHES - shown);
        if (!matches.length || !room) continue;
        const slice = matches.slice(0, room);
        shown += slice.length;
        list.append(group(t, humanize(t), matches.length, () => slice.map(opItem), true));
      }
      if (!total) list.append(h("p", { class: "px-2 py-2 text-xs text-ink-3" }, "No operation matches."));
      else if (total > shown) list.append(h("p", { class: "px-2 py-2 text-xs text-ink-3" }, `Showing ${shown} of ${total} matches. Refine the filter to see the rest.`));
    }
    filter.addEventListener("input", debounce(() => draw(filter.value.trim()), 120));
    draw("");
    return h("div", { class: "flex flex-col min-h-0 h-full" },
      h("div", { class: "p-2" }, h("div", { class: "relative" }, h("span", { class: "absolute left-2.5 top-2 text-ink-3 pointer-events-none" }, icon("search", "w-4 h-4")), filter)),
      list);
  }

  function markCurrent(root = document) {
    root.querySelectorAll("[data-op]").forEach((b) => (b.dataset.op === st.o?.key ? b.setAttribute("aria-current", "page") : b.removeAttribute("aria-current")));
  }

  // ---- selecting an operation / example / history entry
  function pick(o, ex) {
    st.o = o;
    st.pathValues = {};
    st.query = { ...(ex?.query || {}) };
    st.body = ex?.body !== undefined ? JSON.stringify(ex.body, null, 2) : bodyTemplate(o);
    st.note = ex?.note ? { text: ex.note, find: ex.find } : null;
    st.idemKey = uuid(); st.idemFor = null;
    drawBuilder(); syncUrl(); markCurrent();
    if (window.matchMedia("(max-width: 1023px)").matches) builder.scrollIntoView({ block: "start" });
  }

  function restore(method, concrete, queryString, body) {
    const m = matchOp(method, concrete);
    if (!m) return false;
    st.o = m.op;
    st.pathValues = m.values;
    st.query = Object.fromEntries(new URLSearchParams(queryString || ""));
    if (st.query.filter) { try { st.query.filter = JSON.stringify(JSON.parse(st.query.filter), null, 2); } catch { /* leave as typed */ } }
    st.body = body != null ? prettyOr(body) : bodyTemplate(m.op);
    st.note = null;
    st.idemKey = uuid(); st.idemFor = null;
    drawBuilder(); markCurrent();
    return true;
  }
  const prettyOr = (s) => { try { return JSON.stringify(JSON.parse(s), null, 2); } catch { return s; } };

  // ---- request model
  function concretePath() {
    return st.o.path.replace(/\{(\w+)\}/g, (_, n) => encodeURIComponent(st.pathValues[n] ?? "").replace(/%2C/g, ","));
  }
  function queryString() {
    const sp = new URLSearchParams();
    for (const [k, v] of Object.entries(st.query)) {
      if (v === undefined || v === null || v === "") continue;
      if (k === "filter") { try { sp.set(k, JSON.stringify(JSON.parse(v))); } catch { sp.set(k, v); } }
      else sp.set(k, v);
    }
    const s = sp.toString();
    return s ? "?" + s : "";
  }
  const hasBody = () => !!st.o?.op.requestBody;
  function bodyText() {
    if (!hasBody() || !st.body.trim()) return null;
    try { return JSON.stringify(JSON.parse(st.body)); } catch { return st.body; }
  }
  function problems() {
    const out = [];
    if (!st.o) return ["Choose an operation"];
    for (const p of st.o.pathParams) if (!String(st.pathValues[p.name] ?? "").trim()) out.push(`Path parameter ${p.name} is required`);
    if (st.query.filter) { try { const f = JSON.parse(st.query.filter); if (!f || typeof f !== "object" || Array.isArray(f)) out.push("filter must be a JSON object"); } catch { out.push("filter is not valid JSON"); } }
    if (hasBody() && st.body.trim()) { try { JSON.parse(st.body); } catch { out.push("The body is not valid JSON"); } }
    if (hasBody() && !st.body.trim() && st.o.op.requestBody.required) out.push("This operation needs a JSON body");
    return out;
  }
  const fingerprint = () => `${st.o.method} ${concretePath()}${queryString()}\n${bodyText() ?? ""}`;
  /** A new key whenever the request changes; resending the same request reuses it (the server replays). */
  function idemKeyForSend() {
    const fp = fingerprint();
    if (st.idemFor && st.idemFor !== fp) st.idemKey = uuid();
    st.idemFor = fp;
    return st.idemKey;
  }
  const needsConfirm = () => st.o.method === "DELETE" || (st.o.method === "POST" && /\/actions\//.test(st.o.path) && !st.o.readOnly);

  const syncUrl = debounce(() => {
    if (!st.o) return;
    const b = bodyText();
    setQuery({ method: st.o.method, path: concretePath(), query: queryString().slice(1) || undefined, body: b && b.length <= 2000 ? b : undefined });
  }, 250);

  // ---- builder
  let sendBtn, problemsEl, idemEl;
  function refreshValidity() {
    const list = problems();
    if (!sendBtn) return;
    sendBtn.disabled = st.sending || list.length > 0;
    problemsEl.textContent = list.length ? list.join(" · ") : "";
    problemsEl.hidden = !list.length;
  }
  function changed() { refreshValidity(); syncUrl(); drawIdem(); }

  function jsonArea(value, { label, rows = 6, onInput, validate }) {
    const id = "f" + Math.random().toString(36).slice(2);
    const err = h("p", { class: "field-error", hidden: true, id: id + "-err" });
    const ta = h("textarea", { id, class: "input font-mono text-xs", rows, spellcheck: "false", autocapitalize: "off", "aria-describedby": id + "-err", value });
    const check = () => {
      const msg = validate(ta.value);
      err.hidden = !msg;
      fill(err, msg ? [icon("alert", "w-3.5 h-3.5 mt-px"), h("span", {}, msg)] : null);
      ta.classList.toggle("input-error", !!msg);
      ta.setAttribute("aria-invalid", msg ? "true" : "false");
    };
    ta.addEventListener("input", () => { onInput(ta.value); check(); changed(); });
    ta.addEventListener("keydown", (e) => {   // Tab indents inside JSON; Escape then Tab leaves
      if (e.key === "Tab" && !e.shiftKey && !e.ctrlKey && !e.metaKey && !ta.dataset.escaped) { e.preventDefault(); ta.setRangeText("  ", ta.selectionStart, ta.selectionEnd, "end"); ta.dispatchEvent(new Event("input")); }
      if (e.key === "Escape") ta.dataset.escaped = "1";
    });
    ta.addEventListener("blur", () => delete ta.dataset.escaped);
    check();
    return h("div", {}, label ? h("label", { class: "label", for: id }, label) : null, ta, err);
  }
  const jsonError = (s, { object = true, allowEmpty = true } = {}) => {
    if (!s.trim()) return allowEmpty ? null : "Required";
    try {
      const v = JSON.parse(s);
      if (object && (!v || typeof v !== "object" || Array.isArray(v))) return "Must be a JSON object, e.g. {\"state\": \"draft\"}";
      return null;
    } catch (e) { return "Invalid JSON: " + e.message.replace(/^JSON\.parse: /, ""); }
  };

  function paramInput(p) {
    const s = schemaOf(p);
    const id = "p-" + p.in + "-" + p.name;
    const t = typeOf(s);
    const val = p.in === "path" ? st.pathValues[p.name] ?? "" : st.query[p.name] ?? "";
    const set = (v) => { if (p.in === "path") st.pathValues[p.name] = v; else st.query[p.name] = v; changed(); };
    const desc = p.description ? h("p", { class: "text-2xs text-ink-3 mt-0.5 line-clamp-2", title: p.description }, p.description) : null;
    const lab = h("label", { class: "label font-mono flex items-center gap-1", for: id }, p.name, p.required ? h("span", { class: "text-rose-500", "aria-hidden": "true" }, "*") : null,
      h("span", { class: "font-sans font-normal text-ink-3" }, t === "any" ? "" : t));
    if (isJsonParam(p)) {
      return h("div", { class: "sm:col-span-2" }, jsonArea(val, { label: `${p.name} (JSON)`, rows: 4, onInput: (v) => (st.query[p.name] = v), validate: (v) => jsonError(v) }), desc);
    }
    let input;
    if (s.enum) {
      input = h("select", { id, class: "input", onchange: (e) => set(e.target.value) },
        h("option", { value: "" }, s.default !== undefined ? `(default: ${s.default})` : "(not sent)"),
        s.enum.map((v) => h("option", { value: String(v), selected: String(v) === val }, String(v))));
    } else if (t === "boolean" && s.default === false) {
      input = h("label", { class: "flex items-center gap-2 h-8 text-sm text-ink-2 cursor-pointer" },
        h("input", { id, type: "checkbox", class: "w-4 h-4 accent-[rgb(var(--accent))]", checked: val === "true", onchange: (e) => set(e.target.checked ? "true" : "") }), "true");
    } else if (t === "boolean") {
      input = h("select", { id, class: "input", onchange: (e) => set(e.target.value) },
        ["", "true", "false"].map((v) => h("option", { value: v, selected: v === val }, v || "(not sent)")));
    } else {
      input = h("input", { id, class: "input font-mono text-xs", type: t === "integer" || t === "number" ? "number" : "text", value: val, inputmode: t === "integer" ? "numeric" : undefined,
        min: s.minimum, max: s.maximum, step: t === "integer" ? "1" : undefined, placeholder: s.default !== undefined ? `default ${s.default}` : "", autocomplete: "off", spellcheck: "false",
        oninput: (e) => set(e.target.value) });
    }
    return h("div", { class: "min-w-0" }, lab, input, desc);
  }

  function headerRow(name, value, extra) {
    return h("div", { class: "flex flex-wrap sm:flex-nowrap items-center gap-x-2 gap-y-1 py-1.5 border-b border-line last:border-0" },
      h("span", { class: "font-mono text-xs text-ink-2 sm:w-36 shrink-0" }, name),
      h("span", { class: "font-mono text-xs text-ink min-w-0 flex-1 break-all" }, value),
      extra || null);
  }

  function drawIdem() {
    if (!idemEl || !st.o) return;
    const fp = fingerprint();
    const reuse = st.idemFor === fp;
    fill(idemEl, headerRow("Idempotency-Key", st.idemKey,
      h("button", { type: "button", class: "btn btn-ghost btn-sm", onclick: () => { st.idemKey = uuid(); st.idemFor = null; drawIdem(); toast("New idempotency key", { kind: "info" }); } }, icon("restore", "w-3.5 h-3.5"), "New key")),
    h("p", { class: "text-2xs text-ink-3 pb-1" }, reuse
      ? "Sending this same request again reuses the key, so the server replays the first response instead of repeating the change."
      : "Generated for this request. Send it twice to see the server replay the first response."));
  }

  function drawBuilder() {
    if (!st.o) { fill(builder, emptyState({ icon: "code", title: "Choose an operation", message: "Pick one on the left, or start with an example." })); return; }
    const o = st.o;
    const common = [], columns = [];
    for (const p of o.queryParams) (COMMON.includes(p.refName) || p.refName === "Filter" ? common : columns).push(p);
    const colSet = columns.filter((p) => st.query[p.name]);
    const comps = session.companies;
    const key = session.key || "";
    const masked = key.startsWith("lerp_") ? "Bearer lerp_…" : key ? "Bearer …" : "(none)";
    const bs = bodySchema(o);

    sendBtn = h("button", { type: "button", class: "btn btn-primary", onclick: () => send(), title: "Send (Ctrl/⌘+Enter)" }, icon("send", "w-3.5 h-3.5"), "Send",
      h("kbd", { class: "kbd hidden sm:inline-flex bg-transparent border-accent-ink/30 text-accent-ink/80" }, /Mac|iPhone|iPad/.test(navigator.platform) ? "⌘↵" : "Ctrl↵"));
    problemsEl = h("p", { class: "text-xs text-rose-600 dark:text-rose-400", role: "status", hidden: true });
    idemEl = h("div", {});

    fill(builder,
      h("div", { class: "px-4 pt-3 pb-3 border-b border-line space-y-2" },
        h("div", { class: "flex items-start gap-2" },
          methodBadge(o.method, "mt-1.5"),
          h("div", { class: "min-w-0 flex-1" },
            h("p", { class: "font-mono text-sm text-ink break-all leading-8" }, o.path),
            h("p", { class: "text-xs text-ink-3" }, o.summary, o.operationId ? h("span", { class: "font-mono ml-1.5 text-2xs" }, o.operationId) : null))),
        st.note ? h("div", { class: "flex flex-wrap items-center gap-x-2 gap-y-1 p-2 rounded-md bg-accent-soft text-xs text-ink" },
          icon("info", "w-3.5 h-3.5 text-accent"), h("span", { class: "flex-1 min-w-0" }, st.note.text),
          st.note.find ? h("button", { type: "button", class: "btn btn-sm", onclick: () => { const ex = st.note.find; const m = matchOp(ex.method, ex.path); if (m) { pick(m.op, ex); send(); } } }, st.note.find.label) : null) : null,
        o.op.description ? h("details", { class: "text-xs text-ink-3" }, h("summary", { class: "cursor-pointer select-none hover:text-ink w-fit" }, "Description"), h("p", { class: "mt-1 whitespace-pre-line" }, o.op.description)) : null),

      o.pathParams.length ? section("Path parameters", h("div", { class: "grid sm:grid-cols-2 gap-3" }, o.pathParams.map(paramInput))) : null,
      common.length ? section("Query parameters", h("div", { class: "grid sm:grid-cols-2 gap-3" }, common.map(paramInput))) : null,
      columns.length ? h("details", { class: "group/c px-4 py-3 border-b border-line", open: colSet.length > 0 },
        h("summary", { class: "list-none cursor-pointer select-none flex items-center gap-1 text-2xs uppercase tracking-wide font-semibold text-ink-3 hover:text-ink w-fit" },
          icon("chevronRight", "w-3 h-3 transition-transform group-open/c:rotate-90"), `Column filters (${columns.length})`),
        h("div", { class: "grid sm:grid-cols-2 gap-3 mt-2" }, columns.map(paramInput))) : null,

      section("Headers", h("div", {},
        headerRow("Authorization", masked, h("span", { class: "text-2xs text-ink-3" }, "your key, never shown")),
        headerRow("X-Company-Ids", comps.length ? comps.join(",") : h("span", { class: "text-ink-3 font-sans" }, "not sent: your default companies")),
        WRITE_METHODS.includes(o.method) ? idemEl : null,
        hasBody() ? headerRow("Content-Type", "application/json") : null)),

      hasBody() ? section("Body", h("div", { class: "space-y-2" },
        jsonArea(st.body, { rows: Math.min(14, Math.max(4, st.body.split("\n").length + 1)), onInput: (v) => (st.body = v), validate: (v) => jsonError(v, { object: false, allowEmpty: !o.op.requestBody.required }) }),
        bs && Object.keys(bs.properties).length ? schemaPanel(bs) : null)) : null,

      h("div", { class: "flex flex-wrap items-center gap-2 px-4 py-3" },
        sendBtn,
        h("button", { type: "button", class: "btn", onclick: copyCurl }, icon("copy", "w-3.5 h-3.5"), "Copy as curl"),
        h("span", { class: "flex-1" }),
        problemsEl));
    drawIdem();
    refreshValidity();
  }

  function section(title, body) {
    return h("div", { class: "px-4 py-3 border-b border-line" },
      h("h3", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 mb-2" }, title), body);
  }

  function schemaPanel(bs) {
    const names = Object.keys(bs.properties).sort((a, b) => (bs.required.includes(b) - bs.required.includes(a)));
    return h("details", { class: "group/s rounded-md border border-line" },
      h("summary", { class: "list-none cursor-pointer select-none flex items-center gap-1 px-2.5 h-8 text-xs text-ink-2 hover:text-ink" },
        icon("chevronRight", "w-3 h-3 transition-transform group-open/s:rotate-90"), `Schema (${names.length} ${names.length === 1 ? "field" : "fields"})`),
      h("ul", { class: "divide-y divide-line border-t border-line max-h-80 overflow-y-auto scroll-thin" }, names.map((n) => {
        const p = bs.properties[n];
        const t = Array.isArray(p.type) ? p.type.join(" | ") : typeOf(p);
        return h("li", { class: "px-2.5 py-1.5 text-xs" },
          h("div", { class: "flex flex-wrap items-center gap-1.5" },
            h("span", { class: "font-mono text-ink" }, n),
            h("span", { class: "font-mono text-2xs text-ink-3" }, t + (p.format ? ` (${p.format})` : "")),
            bs.required.includes(n) ? h("span", { class: "badge badge-red" }, "required") : null,
            p.readOnly ? h("span", { class: "badge badge-gray" }, "read-only") : null,
            p["x-references"] ? h("span", { class: "badge badge-blue font-mono" }, "→ " + p["x-references"]) : null),
          p.enum ? h("p", { class: "mt-0.5 font-mono text-2xs text-ink-2 break-words" }, "one of: " + p.enum.join(", ")) : null,
          p.description ? h("p", { class: "mt-0.5 text-ink-3" }, p.description) : null);
      })));
  }

  // ---- copy as curl
  async function copyCurl() {
    if (!st.o) return;
    const parts = [`curl${st.o.method === "GET" ? "" : " -X " + st.o.method} ${sq(location.origin + concretePath() + queryString())}`,
      `-H "Authorization: Bearer $LEANERP_KEY"`];
    if (session.companies.length) parts.push(`-H ${sq("X-Company-Ids: " + session.companies.join(","))}`);
    if (WRITE_METHODS.includes(st.o.method)) parts.push(`-H ${sq("Idempotency-Key: " + st.idemKey)}`);
    const b = bodyText();
    if (b !== null) parts.push(`-H 'Content-Type: application/json'`, `-d ${sq(b)}`);
    const text = parts.join(" \\\n  ");
    try {
      await navigator.clipboard.writeText(text);
      toast("Copied curl command", { hint: "Set LEANERP_KEY to your API key before running it." });
    } catch {
      const ta = h("textarea", { class: "input font-mono text-xs", rows: 8, readOnly: true, value: text, "aria-label": "curl command" });
      modal({ title: "Copy as curl", description: "The clipboard isn't available here. Select the command and copy it.", size: "lg", body: ta,
        actions: [{ label: "Done", kind: "primary", onClick: () => true }] });
      requestAnimationFrame(() => ta.select());
    }
  }

  // ---- send
  async function send() {
    if (!st.o || st.sending) return;
    const list = problems();
    if (list.length) {
      refreshValidity();
      builder.querySelector("[aria-invalid='true']")?.focus();
      return;
    }
    if (needsConfirm()) {
      const isDelete = st.o.method === "DELETE";
      const m = modal({ title: `${st.o.method} ${concretePath()}`, size: "sm",
        body: h("p", { class: "text-sm text-ink-2" }, `This changes data as ${state.displayName}.`),
        actions: [{ label: "Cancel", value: false }, { label: "Send", kind: isDelete ? "danger" : "primary", onClick: () => true }] });
      if ((await m.result) !== true) return;
    }
    const method = st.o.method, path = concretePath(), qstr = queryString(), body = bodyText();
    const headers = authHeaders();
    if (WRITE_METHODS.includes(method)) headers["Idempotency-Key"] = idemKeyForSend();
    if (body !== null) headers["Content-Type"] = "application/json";
    st.ctrl?.abort();
    const ctrl = st.ctrl = new AbortController();
    st.sending = true; refreshValidity();
    sendBtn.classList.add("opacity-70");
    fill(response, h("div", { class: "p-4 space-y-2", "aria-busy": "true" }, h("div", { class: "skeleton h-5 w-40" }), h("div", { class: "skeleton h-32 w-full" })));
    const t0 = performance.now();
    let res, text = null, blob = null, error = null;
    try {
      res = await fetch(path + qstr, { method, headers, body: body ?? undefined, signal: ctrl.signal });
      const ct = res.headers.get("content-type") || "";
      if (/json|text\//.test(ct) || !ct) text = await res.text();
      else blob = await res.blob();
    } catch (e) {
      if (e.name === "AbortError") return;
      error = e;
    } finally {
      if (st.ctrl === ctrl) { st.sending = false; st.ctrl = null; }
      if (document.body.contains(sendBtn)) { sendBtn.classList.remove("opacity-70"); refreshValidity(); }
      drawIdem();
    }
    const ms = Math.round(performance.now() - t0);
    if (res?.status === 401) window.dispatchEvent(new CustomEvent("auth:lost"));
    hist.unshift({ method, path, query: qstr.slice(1), body, status: res ? res.status : 0, ms, at: new Date().toISOString() });
    hist = hist.slice(0, MAX_HISTORY);
    saveHistory(hist);
    drawHistory();
    drawResponse({ method, path, qstr, res, text, blob, ms, error });
  }

  // ---- response
  function drawResponse({ method, path, qstr, res, text, blob, ms, error }) {
    if (st.blobUrl) { URL.revokeObjectURL(st.blobUrl); st.blobUrl = null; }
    if (error || !res) {
      fill(response, h("div", { class: "p-4 space-y-2" },
        h("div", { class: "flex items-center gap-2" }, statusBadge(0), h("span", { class: "text-sm text-ink" }, "Could not reach the server")),
        h("p", { class: "text-xs text-ink-3" }, "Check that the LeanERP API is running.")));
      return;
    }
    const ct = res.headers.get("content-type") || "";
    const etag = res.headers.get("etag");
    const size = blob ? blob.size : new Blob([text || ""]).size;
    let data, parsed = false;
    if (text) { try { data = JSON.parse(text); parsed = true; } catch { /* not JSON */ } }
    const isProblem = /problem\+json/.test(ct) || (res.status >= 400 && parsed && data && typeof data === "object" && "detail" in data);
    const tone = res.status >= 500 ? "bg-rose-50 dark:bg-rose-500/10 text-rose-800 dark:text-rose-200 border-rose-200 dark:border-rose-400/20"
      : "bg-amber-50 dark:bg-amber-500/10 text-amber-900 dark:text-amber-100 border-amber-200 dark:border-amber-400/20";

    let bodyEl;
    if (blob) {
      st.blobUrl = URL.createObjectURL(blob);
      const name = (path.split("/").filter(Boolean).slice(-2).join("-") || "download") + (/pdf/.test(ct) ? ".pdf" : "");
      bodyEl = h("div", { class: "p-4 flex flex-wrap items-center gap-3 text-sm" },
        icon("paperclip", "w-4 h-4 text-ink-3"), h("span", { class: "font-mono text-xs" }, ct || "binary"), h("span", { class: "text-ink-3" }, fmtBytes(blob.size)),
        h("a", { class: "btn btn-sm", href: st.blobUrl, download: name }, icon("download", "w-3.5 h-3.5"), "Download"));
    } else if (!text) {
      bodyEl = h("p", { class: "p-4 text-sm text-ink-3" }, res.status === 204 ? "No content." : "Empty body.");
    } else if (parsed) {
      const big = text.length > 8000;
      bodyEl = h("div", { class: "p-3 overflow-x-auto scroll-thin max-h-[70vh] overflow-y-auto" }, jsonView(data, big ? 2 : 6));
    } else {
      bodyEl = h("pre", { class: "p-4 font-mono text-xs whitespace-pre-wrap break-words max-h-[70vh] overflow-auto scroll-thin" }, text);
    }

    const nextCursor = method === "GET" && parsed && data && typeof data === "object" ? data.next_cursor : null;
    fill(response,
      h("div", { class: "px-4 py-3 border-b border-line space-y-2" },
        h("div", { class: "flex flex-wrap items-center gap-x-3 gap-y-1" },
          h("h2", { class: "text-sm font-semibold" }, "Response"),
          statusBadge(res.status), h("span", { class: "text-xs text-ink-2" }, res.statusText || ""),
          h("span", { class: "text-xs text-ink-3 tabular-nums" }, `${ms} ms`),
          h("span", { class: "text-xs text-ink-3 tabular-nums" }, fmtBytes(size)),
          parsed && Array.isArray(data?.data) ? h("span", { class: "text-xs text-ink-3 tabular-nums" }, `${data.data.length} rows` + (data.total != null ? ` of ${data.total}` : "")) : null),
        h("p", { class: "font-mono text-2xs text-ink-3 break-all" }, `${method} ${path}${qstr}`),
        h("div", { class: "text-2xs font-mono text-ink-3 space-y-0.5" },
          h("p", { class: "break-all" }, "Content-Type: ", h("span", { class: "text-ink-2" }, ct || "(none)")),
          etag ? h("p", { class: "break-all" }, "ETag: ", h("span", { class: "text-ink-2" }, etag)) : null)),
      isProblem && parsed ? h("div", { class: `mx-3 mt-3 p-3 rounded-lg border text-sm space-y-1 ${tone}`, role: "alert" },
        h("p", { class: "flex items-center gap-2 font-mono text-xs font-semibold" }, icon("alert", "w-4 h-4"), `${data.status ?? res.status} ${data.code || ""}`),
        h("p", {}, data.detail || data.title || ""),
        data.hint ? h("p", { class: "text-xs opacity-90 flex gap-1.5" }, icon("info", "w-3.5 h-3.5 mt-0.5"), data.hint) : null,
        data.field ? h("p", { class: "text-xs font-mono opacity-80" }, `field: ${data.field}`) : null) : null,
      bodyEl,
      nextCursor ? h("div", { class: "px-4 py-3 border-t border-line flex justify-end" },
        h("button", { type: "button", class: "btn", onclick: () => { st.query.cursor = nextCursor; drawBuilder(); syncUrl(); send(); } }, "Next page", icon("chevronRight", "w-3.5 h-3.5"))) : null);
  }

  function drawHistory() {
    fill(historyCard,
      h("div", { class: "flex items-center justify-between px-4 h-11 border-b border-line" },
        h("h2", { class: "text-sm font-semibold flex items-center gap-1.5" }, icon("history", "w-4 h-4 text-ink-3"), "History"),
        hist.length ? h("button", { type: "button", class: "btn btn-ghost btn-sm", onclick: () => { hist = []; saveHistory(hist); drawHistory(); toast("History cleared", { kind: "info" }); } }, "Clear") : null),
      hist.length
        ? h("ol", { class: "divide-y divide-line" }, hist.map((e) => h("li", {},
          h("button", { type: "button", class: "w-full flex items-center gap-2 px-4 py-2 text-left hover:bg-subtle focus-visible:bg-subtle",
            title: "Restore into the builder",
            onclick: () => { if (restore(e.method, e.path, e.query, e.body)) { syncUrl(); toast("Restored into the builder", { kind: "info" }); builder.scrollIntoView({ block: "nearest" }); } else toast("That operation no longer exists", { kind: "error" }); } },
            methodBadge(e.method, "!w-12 shrink-0"),
            h("span", { class: "flex-1 min-w-0 font-mono text-2xs text-ink truncate" }, e.path + (e.query ? "?" + e.query : "")),
            statusBadge(e.status),
            h("span", { class: "hidden sm:inline text-2xs text-ink-3 tabular-nums w-14 text-right" }, `${e.ms} ms`),
            h("span", { class: "hidden md:inline text-2xs text-ink-3 w-20 text-right truncate" }, fmtRelative(e.at))))))
        : h("p", { class: "px-4 py-4 text-sm text-ink-3" }, "Requests you send in this tab appear here."));
  }

  // ---- initial state: deep link, else the first example
  const fromLink = query.method && query.path && restore(String(query.method).toUpperCase(), query.path, query.query, query.body ?? null);
  if (query.method && query.path && !fromLink) toast("That link names an operation this API doesn't have", { kind: "error", hint: `${query.method} ${query.path}` });
  if (!fromLink) { const ex = EXAMPLES[0]; pick(matchOp(ex.method, ex.path).op, ex); }
  fill(response, emptyState({ icon: "send", title: "No response yet", message: "Build a request and press Send." }));
  drawHistory();
}
