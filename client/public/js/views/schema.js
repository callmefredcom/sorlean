// Live schema explorer: domains, tables, columns, relations and row policies, built entirely from
// what the server already serves — /openapi.json plus the readable core.rls_rules / custom_fields /
// search_fields resources. No schema knowledge lives in this file.
import { get, session } from "../api.js";
import { spec, humanize, isBaseField, listHref } from "../spec.js";
import { canRead } from "../state.js";
import { h, icon, clear, badge, toast, emptyState, debounce } from "../ui.js";
import { navigate } from "../router.js";
import { mountSchemaMap } from "../schema_map.js";

const tableHref = (entity, col) => `/app/schema?t=${encodeURIComponent(entity)}${col ? "&c=" + encodeURIComponent(col) : ""}`;

// ------------------------------------------------------------------ readable metadata (fetched once per session)
let meta = null, metaKey = null;

async function fetchAll(path, params) {
  const out = [];
  let cursor;
  for (let i = 0; i < 8; i++) {
    const page = await get(path, { ...params, limit: 200, cursor });
    out.push(...(page.data || []));
    cursor = page.next_cursor;
    if (!cursor) break;
  }
  return out;
}

/** rls_rules / custom_fields / search_fields, grouped by entity. A 403 (or absent resource) leaves
 *  that part marked unavailable; the cards degrade to a one-line note. */
async function ensureMeta() {
  if (meta && metaKey === session.key) return meta;
  const m = { rls: new Map(), custom: new Map(), search: new Map(), rlsOk: true, customOk: true, searchOk: true };
  const group = (map) => (rows, key = "entity") => { for (const r of rows) { if (!map.has(r[key])) map.set(r[key], []); map.get(r[key]).push(r); } };
  await Promise.all([
    fetchAll("/core/rls_rules").then((rows) => { for (const r of rows) m.rls.set(r.entity, r); }).catch(() => (m.rlsOk = false)),
    fetchAll("/core/custom_fields").then(group(m.custom)).catch(() => (m.customOk = false)),
    fetchAll("/core/search_fields").then(group(m.search)).catch(() => (m.searchOk = false)),
  ]);
  for (const list of m.search.values()) list.sort((a, b) => (a.position ?? 0) - (b.position ?? 0));
  meta = m; metaKey = session.key;
  return m;
}

// ------------------------------------------------------------------ derived from the spec
const rawSchema = (res) => spec.doc?.components?.schemas?.[res.schemaName] || {};
const rawProps = (res) => rawSchema(res).properties || {};
const rawInputProps = (res) => spec.doc?.components?.schemas?.[res.schemaName + "Input"]?.properties || {};
const isSecret = (res, name) => !!(rawProps(res)[name]?.writeOnly || rawInputProps(res)[name]?.writeOnly);
const isReadOnlyRes = (res) => !res.canCreate && !res.canPatch && !res.canDelete;

function typeText(p) {
  if (p.type === "array") {
    const it = p.items || {};
    return `array<${it.type || (it.$ref ? "object" : "json")}>`;
  }
  const fmt = p.format && !/^int(32|64)$/.test(p.format) ? ` (${p.format})` : "";
  return (p.type || "json") + fmt;
}

/** Columns of a resource: its response properties plus write-only input properties (secrets). */
function columnsOf(res) {
  const cols = Object.values(res.props);
  for (const [name, p] of Object.entries(res.input)) {
    if (!(name in res.props) && rawInputProps(res)[name]?.writeOnly) cols.push({ ...p, writeOnlyOnly: true });
  }
  return cols;
}

/** Every property of another resource whose x-references points at this entity (base audit columns skipped). */
function incomingRefs(res) {
  const out = [];
  for (const r of spec.resources.values()) {
    if (r === res) { /* self references (parent_id) still count */ }
    for (const p of Object.values(r.props)) {
      if (p.ref === res.entity && !isBaseField(p.name)) out.push({ res: r, prop: p });
    }
  }
  return out.sort((a, b) => a.res.entity.localeCompare(b.res.entity));
}

function outgoingRefs(res) {
  const seen = new Set();
  const out = [];
  for (const p of Object.values(res.props)) {
    if (!p.ref || isBaseField(p.name) || p.ref === res.entity || seen.has(p.ref)) continue;
    seen.add(p.ref);
    out.push({ entity: p.ref, via: p.name });
  }
  return out;
}

// ------------------------------------------------------------------ small pieces
async function copyText(text) {
  try { await navigator.clipboard.writeText(text); toast("Copied"); }
  catch { toast("The clipboard isn't available here", { kind: "error" }); }
}

/** Arrow-key navigation between the [data-item] links of a list. */
function listNav(e) {
  if (e.key !== "ArrowDown" && e.key !== "ArrowUp") return;
  const items = [...e.currentTarget.querySelectorAll("[data-item]")];
  const i = items.indexOf(document.activeElement);
  if (!items.length) return;
  e.preventDefault();
  items[(i + (e.key === "ArrowDown" ? 1 : -1) + items.length) % items.length].focus();
}

function sectionCard(title, body, note) {
  return h("section", { class: "card p-4 sm:p-5" },
    h("h2", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 mb-3 flex items-center gap-2" }, title,
      note ? h("span", { class: "font-normal normal-case tracking-normal" }, note) : null),
    body);
}

// ------------------------------------------------------------------ focus mini-diagram (generic SVG)
const SVG_NS = "http://www.w3.org/2000/svg";
function s(tag, attrs, ...children) {
  const el = document.createElementNS(SVG_NS, tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === undefined || v === null || v === false) continue;
    if (k.startsWith("on") && typeof v === "function") el.addEventListener(k.slice(2), v);
    else el.setAttribute(k, v === true ? "" : v);
  }
  for (const c of children) if (c != null) el.append(c instanceof Node ? c : document.createTextNode(String(c)));
  return el;
}

const shorten = (t, n = 26) => (t.length > n ? t.slice(0, n - 1) + "…" : t);

function diagramNode(x, y, w, nh, label, { center = false, href, title } = {}) {
  const g = s("g", href ? {
    tabindex: "0", role: "link", "aria-label": `Open ${title || label}`, class: "cursor-pointer",
    onclick: () => navigate(href),
    onkeydown: (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); navigate(href); } },
  } : {});
  g.append(
    s("rect", { x, y, width: w, height: nh, rx: 6, class: center ? "fill-accent-soft stroke-accent/50" : href ? "fill-surface stroke-line-strong" : "fill-none stroke-none" }),
    s("text", { x: x + w / 2, y: y + nh / 2 + 3.5, "text-anchor": "middle", "font-size": "10.5",
      class: (center ? "fill-ink font-semibold" : href ? "fill-ink" : "fill-ink-3") + " font-mono pointer-events-none" }, shorten(label)));
  if (title) g.append(s("title", {}, title));
  return g;
}

/** This table in the centre, incoming referrers on the left, FK targets on the right (cap 8 per side). */
function miniDiagram(res, incoming) {
  const CAP = 8;
  const inc = []; const seenIn = new Set();
  for (const r of incoming) if (!seenIn.has(r.res.entity)) { seenIn.add(r.res.entity); inc.push(r); }
  const out = outgoingRefs(res);
  const left = inc.slice(0, CAP), right = out.slice(0, CAP);
  const moreL = inc.length - left.length, moreR = out.length - right.length;
  const rowsL = left.length + (moreL > 0 ? 1 : 0), rowsR = right.length + (moreR > 0 ? 1 : 0);
  const W = 640, NW = 185, NH = 26, ROW = 36;
  const rows = Math.max(rowsL, rowsR, 1);
  const H = rows * ROW + 12;
  const yOf = (i, n) => (H - n * ROW + ROW - NH) / 2 + i * ROW;
  const cy = H / 2;
  const leftX = 4, centerX = (W - NW) / 2, rightX = W - NW - 4;

  const svg = s("svg", { viewBox: `0 0 ${W} ${H}`, class: "w-full h-auto min-w-[560px]", role: "img" },
    s("title", {}, `${res.entity}: tables referencing it on the left, tables it references on the right.`),
    s("defs", {}, s("marker", { id: "schema-arrow", viewBox: "0 0 10 10", refX: "9", refY: "5", markerWidth: "6", markerHeight: "6", orient: "auto-start-reverse" },
      s("path", { d: "M0 0 L10 5 L0 10 z", class: "fill-ink-3" }))));

  const edge = (x1, y1, x2, y2) => s("path", { d: `M${x1} ${y1} C ${x1 + 26} ${y1}, ${x2 - 26} ${y2}, ${x2} ${y2}`,
    class: "fill-none stroke-line-strong", "marker-end": "url(#schema-arrow)" });

  left.forEach((r, i) => {
    const y = yOf(i, rowsL);
    svg.append(edge(leftX + NW, y + NH / 2, centerX - 3, cy), diagramNode(leftX, y, NW, NH, r.res.entity, { href: tableHref(r.res.entity), title: `${r.res.entity}.${r.prop.name}` }));
  });
  if (moreL > 0) svg.append(diagramNode(leftX, yOf(rowsL - 1, rowsL), NW, NH, `+${moreL} more`, {}));
  right.forEach((r, i) => {
    const y = yOf(i, rowsR);
    svg.append(edge(centerX + NW, cy, rightX - 3, y + NH / 2), diagramNode(rightX, y, NW, NH, r.entity, { href: tableHref(r.entity), title: `${res.table}.${r.via} → ${r.entity}` }));
  });
  if (moreR > 0) svg.append(diagramNode(rightX, yOf(rowsR - 1, rowsR), NW, NH, `+${moreR} more`, {}));
  svg.append(diagramNode(centerX, cy - NH / 2, NW, NH, res.entity, { center: true, title: res.entity }));
  return h("div", { class: "overflow-x-auto scroll-thin" }, svg);
}

// ------------------------------------------------------------------ the view
// Explorer | Map switch shown in the page header of both views
function viewTabs(current) {
  const tab = (key, label, href, ic) => h("a", { href, class: "btn btn-sm " + (key === current ? "border-accent/50 bg-accent-soft text-ink" : "text-ink-2"), "aria-current": key === current ? "page" : undefined }, icon(ic, "w-3.5 h-3.5"), label);
  return h("nav", { class: "flex items-center gap-1.5", "aria-label": "Schema views" }, tab("explorer", "Explorer", "/app/schema", "columns"), tab("map", "Map", "/app/schema?view=map", "grid"));
}

/** The whole schema on one canvas: domains as clusters, relations on hover, full screen on demand. */
async function renderSchemaMap(main) {
  document.title = "Schema map — LeanERP";
  const host = h("div", {}, h("div", { class: "skeleton h-[600px] rounded-xl" }));
  clear(main).append(h("div", { class: "px-4 sm:px-6 py-5 space-y-4 animate-fade-in max-w-[1800px]" },
    h("div", { class: "flex flex-wrap items-center gap-2" },
      h("div", { class: "flex-1 min-w-0" },
        h("h1", { class: "text-lg font-semibold tracking-tight flex items-center gap-2" }, icon("database", "w-5 h-5 text-accent"), "Schema map"),
        h("p", { class: "text-sm text-ink-3 mt-0.5" }, "Every table and view of the default schema, grouped by domain. Hover for a summary, click for its columns and relations.")),
      viewTabs("map")),
    host));
  try {
    await mountSchemaMap(host, { height: Math.max(480, Math.min(760, window.innerHeight - 220)), openHref: (entity) => tableHref(entity) });
  } catch (e) {
    clear(host).append(h("div", { class: "card" }, emptyState({ icon: "alert", title: "The map could not be drawn", message: e.message || "Reload the page to try again." })));
  }
}

export async function renderSchema(main, query) {
  if (query.view === "map") return renderSchemaMap(main);
  document.title = "Schema — LeanERP";
  const m = await ensureMeta();
  if (!main.isConnected) return;

  const selected = query.t && spec.byEntity.get(query.t) ? spec.byEntity.get(query.t) : null;
  const byDomain = new Map();
  for (const r of spec.resources.values()) {
    if (!byDomain.has(r.schema)) byDomain.set(r.schema, []);
    byDomain.get(r.schema).push(r);
  }
  for (const list of byDomain.values()) list.sort((a, b) => a.table.localeCompare(b.table));
  const domains = spec.domains.filter((d) => byDomain.has(d.name));
  const domain = selected ? selected.schema : (query.d && byDomain.has(query.d) ? query.d : domains[0]?.name);

  // Phone: domains + tables stacked first, the detail pane replaces them once a table is chosen.
  const stage = selected ? "detail" : "list";

  // ---- pane 1: domain rail
  const rail = h("nav", { class: "card p-2 " + (stage === "detail" ? "hidden lg:block" : ""), "aria-label": "Domains", onkeydown: listNav },
    h("p", { class: "px-2 h-7 flex items-center text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "Domains"),
    domains.map((d) => h("a", {
      href: `/app/schema?d=${encodeURIComponent(d.name)}`, "data-item": "", title: d.description,
      class: "nav-item", "aria-current": d.name === domain ? "page" : undefined,
    },
    h("span", { class: "flex-1 truncate" }, humanize(d.name)),
    h("span", { class: "text-2xs text-ink-3 tabular-nums" }, String(byDomain.get(d.name).length)))));

  // ---- pane 2: table list + global search
  const listBody = h("div", { class: "px-2 pb-3 space-y-px max-h-none lg:max-h-[calc(100vh-12rem)] overflow-y-auto scroll-thin", onkeydown: listNav });
  const search = h("input", { type: "search", class: "input pl-8", placeholder: "Search tables and columns…", "aria-label": "Search tables and columns", value: query.q || "" });
  const tablesPane = h("div", { class: "card " + (stage === "detail" ? "hidden lg:block" : "") },
    h("div", { class: "p-2" }, h("div", { class: "relative" },
      h("span", { class: "absolute left-2.5 top-2 text-ink-3 pointer-events-none" }, icon("search", "w-4 h-4")), search)),
    listBody);

  const tableItem = (r) => h("a", {
    href: tableHref(r.entity), "data-item": "", title: r.description || r.entity,
    class: "nav-item h-auto py-1.5 items-start", "aria-current": r === selected ? "page" : undefined,
  },
  h("span", { class: "min-w-0 flex-1" },
    h("span", { class: "block font-mono text-xs text-ink truncate" }, r.table),
    h("span", { class: "block text-2xs text-ink-3 truncate" }, r.title)),
  isReadOnlyRes(r) ? h("span", { class: "badge badge-gray mt-0.5" }, "read-only") : null);

  function drawList() {
    const q = search.value.trim().toLowerCase();
    clear(listBody);
    if (!q) {
      listBody.append(h("p", { class: "px-2 h-7 flex items-center text-2xs uppercase tracking-wide font-semibold text-ink-3" },
        `${humanize(domain || "")} · ${(byDomain.get(domain) || []).length} tables`));
      for (const r of byDomain.get(domain) || []) listBody.append(tableItem(r));
      return;
    }
    // Global search over table and column names, grouped table -> matched columns.
    let shown = 0;
    for (const d of domains) {
      for (const r of byDomain.get(d.name)) {
        const tableHit = r.entity.includes(q) || r.title.toLowerCase().includes(q);
        const cols = Object.keys(r.props).filter((n) => n.toLowerCase().includes(q));
        if (!tableHit && !cols.length) continue;
        if (++shown > 40) { listBody.append(h("p", { class: "px-2 py-2 text-xs text-ink-3" }, "More matches — refine the search.")); return; }
        listBody.append(tableItem(r));
        for (const c of cols.slice(0, 6)) listBody.append(h("a", {
          href: tableHref(r.entity, c), "data-item": "", class: "nav-item h-6 pl-7 text-xs font-mono",
        }, h("span", { class: "truncate" }, h("span", { class: "text-ink-3" }, r.table + "."), c)));
      }
    }
    if (!shown) listBody.append(h("p", { class: "px-2 py-2 text-xs text-ink-3" }, "No table or column matches."));
  }
  search.addEventListener("input", debounce(drawList, 100));
  search.addEventListener("keydown", (e) => { if (e.key === "ArrowDown") { e.preventDefault(); listBody.querySelector("[data-item]")?.focus(); } });
  drawList();

  // ---- pane 3: detail
  const detail = h("div", { class: "min-w-0 space-y-4 " + (stage === "detail" ? "" : "hidden lg:block") });
  if (selected) drawDetail(detail, selected, m, query.c || null);
  else detail.append(h("div", { class: "card" }, emptyState({ icon: "database", title: "Pick a table",
    message: "Everything on this page is read from /openapi.json and the readable core tables — the client ships no schema knowledge of its own." })));

  clear(main).append(h("div", { class: "px-4 sm:px-6 py-5 space-y-4 animate-fade-in max-w-[1800px]" },
    h("div", { class: "flex flex-wrap items-center gap-2" },
      h("div", { class: "flex-1 min-w-0" },
        h("h1", { class: "text-lg font-semibold tracking-tight flex items-center gap-2" }, icon("database", "w-5 h-5 text-accent"), "Schema"),
        h("p", { class: "text-sm text-ink-3 mt-0.5" }, `${spec.resources.size} tables in ${domains.length} domains, read live from the API's own description.`)),
      selected ? h("a", { href: `/app/schema?d=${encodeURIComponent(selected.schema)}`, class: "btn lg:hidden" }, icon("chevronLeft", "w-3.5 h-3.5"), "All tables") : null,
      viewTabs("explorer")),
    h("div", { class: "grid gap-4 items-start grid-cols-1 lg:grid-cols-[200px_280px_minmax(0,1fr)]" }, rail, tablesPane, detail)));

  if (selected && query.c) {
    requestAnimationFrame(() => {
      const row = detail.querySelector(`[data-col="${CSS.escape(query.c)}"]`);
      if (row) { row.classList.add("bg-accent-soft/60"); row.scrollIntoView({ block: "center" }); }
    });
  }
}

// ------------------------------------------------------------------ detail pane
function drawDetail(detail, res, m, highlightCol) {
  document.title = `${res.entity} — Schema — LeanERP`;
  const searchable = !!res.search || m.search.has(res.entity);
  const incoming = incomingRefs(res);

  // header
  detail.append(h("section", { class: "card p-4 sm:p-5" },
    h("div", { class: "flex flex-wrap items-center gap-x-3 gap-y-2" },
      h("h2", { class: "font-mono text-lg font-semibold tracking-tight break-all min-w-0" }, res.entity),
      isReadOnlyRes(res) ? h("span", { class: "badge badge-gray", title: "No create, update or delete operation: a view or server-maintained table." }, "view / read-only") : null,
      "deleted_at" in res.props ? h("span", { class: "badge badge-amber", title: "DELETE moves rows to trash (deleted_at); restore brings them back." }, "soft-delete") : null,
      searchable ? h("span", { class: "badge badge-green", title: "Listed in core.search_fields: rows carry a search_vector for full-text search." }, "searchable") : null),
    res.description ? h("p", { class: "text-sm text-ink-2 mt-2 max-w-3xl" }, res.description) : null));

  // columns
  const cols = columnsOf(res);
  detail.append(sectionCard(`Columns (${cols.length})`, h("div", { class: "-mx-4 sm:-mx-5 -mb-4 sm:-mb-5 overflow-x-auto scroll-thin" },
    h("table", { class: "tbl tbl-tall" },
      h("thead", {}, h("tr", {}, h("th", { scope: "col" }, "Name"), h("th", { scope: "col" }, "Type"))),
      h("tbody", {}, cols.map((p) => columnRow(res, p)))))));

  // incoming references
  detail.append(sectionCard(`Incoming references (${incoming.length})`, incoming.length
    ? h("ul", { class: "space-y-1", onkeydown: listNav }, incoming.map(({ res: r, prop: p }) => h("li", {},
      h("a", { href: tableHref(r.entity, p.name), "data-item": "", class: "inline-flex items-center gap-1 font-mono text-xs text-ink-2 hover:text-accent hover:underline underline-offset-2 rounded" },
        `${r.entity}.${p.name}`, icon("chevronRight", "w-3 h-3")))))
    : h("p", { class: "text-sm text-ink-3" }, "No other table references this one.")));

  // row security
  detail.append(rlsCard(res, m));

  // custom fields + search fields
  const customs = m.custom.get(res.entity) || [];
  if (!m.customOk) detail.append(sectionCard("Custom fields", h("p", { class: "text-sm text-ink-3" }, "Custom field definitions aren't readable with your roles.")));
  else if ("extra" in res.props) detail.append(sectionCard(`Custom fields (${customs.length})`, customs.length
    ? h("ul", { class: "space-y-2" }, customs.map((d) => h("li", { class: "text-sm flex flex-wrap items-center gap-1.5" },
      h("span", { class: "font-mono text-xs text-ink" }, "extra." + d.key),
      h("span", { class: "text-ink-2" }, d.label || humanize(d.key)),
      h("span", { class: "badge badge-violet" }, d.data_type),
      d.required ? h("span", { class: "badge badge-red" }, "required") : null,
      d.help ? h("span", { class: "basis-full text-2xs text-ink-3" }, d.help) : null)))
    : h("p", { class: "text-sm text-ink-3" }, "None declared for this entity — rows still carry an extra JSON column."),
  h("span", { class: "text-2xs text-ink-3 font-normal normal-case tracking-normal" }, "from core.custom_fields")));

  const sf = m.search.get(res.entity) || [];
  if (searchable) detail.append(sectionCard("Search fields", m.searchOk
    ? (sf.length
      ? h("div", {},
        h("div", { class: "flex flex-wrap gap-1.5" }, sf.map((f) => h("span", { class: "badge badge-gray font-mono" }, f.field,
          h("span", { class: "badge " + ({ A: "badge-green", B: "badge-blue", C: "badge-amber" }[f.weight] || "badge-gray") + " -mr-1" }, f.weight)))),
        h("p", { class: "text-2xs text-ink-3 mt-2" }, "These columns feed the row's search_vector; A weighs heaviest in ranking."))
      : h("p", { class: "text-sm text-ink-3" }, "This table supports full-text search, but its field list isn't visible to you."))
    : h("p", { class: "text-sm text-ink-3" }, "Search field definitions aren't readable with your roles."),
  h("span", { class: "text-2xs text-ink-3 font-normal normal-case tracking-normal" }, "from core.search_fields")));

  // focus diagram
  detail.append(sectionCard("References at a glance", miniDiagram(res, incoming),
    h("span", { class: "text-2xs text-ink-3 font-normal normal-case tracking-normal" }, "referencing tables → this → referenced tables")));

  // footer links
  detail.append(h("div", { class: "flex flex-wrap gap-2" },
    canRead(res.schema) ? h("a", { href: listHref(res), class: "btn" }, icon("grid", "w-3.5 h-3.5"), "Browse rows") : null,
    h("a", { href: `/app/api?method=GET&path=${encodeURIComponent(res.path)}`, class: "btn" }, icon("code", "w-3.5 h-3.5"), "Query in playground")));
}

function columnRow(res, p) {
  const required = res.createRequired.includes(p.name);
  const secret = isSecret(res, p.name);
  const badges = [
    p.name === "id" ? h("span", { class: "badge badge-blue", title: "Primary key" }, "PK") : null,
    p.ref ? h("a", { href: tableHref(p.ref), class: "badge badge-blue font-mono hover:ring-1 hover:ring-accent/50", title: `Foreign key to ${p.ref}` }, "FK → " + p.ref) : null,
    required ? h("span", { class: "badge badge-red", title: "Required when creating a row" }, "required") : null,
    p.changedBy === "action" ? h("span", { class: "badge badge-amber", title: p.description || "Changed only by business actions, never by PATCH." }, "action-only") : null,
    !p.changedBy && (p.readOnly || p.writeOnlyOnly === undefined && !(p.name in res.input) && !isReadOnlyRes(res)) && !secret ? h("span", { class: "badge badge-gray", title: "Maintained by the server; not writable." }, "server-set") : null,
    secret ? h("span", { class: "badge badge-violet", title: "Write-only: accepted on writes, never returned by reads." }, icon("eyeOff", "w-3 h-3"), "secret") : null,
  ];
  let enumRow = null, enumBtn = null;
  if (p.enum) {
    enumRow = h("div", { class: "mt-1.5 flex flex-wrap gap-1", hidden: true }, p.enum.map((v) => h("span", { class: "badge badge-gray font-mono" }, String(v))));
    enumBtn = h("button", { type: "button", class: "badge badge-violet cursor-pointer", "aria-expanded": "false",
      onclick: () => { enumRow.hidden = !enumRow.hidden; enumBtn.setAttribute("aria-expanded", String(!enumRow.hidden)); } },
    `enum (${p.enum.length})`, icon("chevronDown", "w-3 h-3"));
  }
  return h("tr", { dataset: { col: p.name } },
    h("td", { class: "align-top" },
      h("div", { class: "flex flex-wrap items-center gap-1.5" },
        h("span", { class: "font-mono text-xs text-ink font-medium" }, p.name), enumBtn, badges),
      enumRow,
      p.description ? h("p", { class: "mt-0.5 text-2xs text-ink-3 max-w-xl" }, p.description) : null),
    h("td", { class: "align-top font-mono text-2xs text-ink-2 whitespace-nowrap" }, typeText(p) + (p.nullable ? " | null" : "")));
}

function rlsCard(res, m) {
  if (!m.rlsOk) return sectionCard("Row security", h("p", { class: "text-sm text-ink-3" }, "Row policies aren't readable with your roles — the rules still apply to every query you run."));
  const rule = m.rls.get(res.entity);
  if (!rule) return sectionCard("Row security", h("p", { class: "text-sm text-ink-3" }, "No row policy is declared for this table."));
  const block = (label, sql) => sql ? h("div", {},
    h("div", { class: "flex items-center gap-2 mb-1" },
      h("span", { class: "text-2xs font-semibold text-ink-2" }, label),
      h("span", { class: "flex-1" }),
      h("button", { type: "button", class: "btn btn-ghost btn-sm", onclick: () => copyText(sql) }, icon("copy", "w-3.5 h-3.5"), "Copy")),
    h("pre", { class: "font-mono text-2xs leading-5 whitespace-pre-wrap break-words p-2.5 rounded-md bg-subtle border border-line text-ink-2" }, sql)) : null;
  return sectionCard("Row security", h("div", { class: "space-y-3" },
    h("div", { class: "flex flex-wrap items-center gap-1.5 text-xs text-ink-2" },
      h("span", { class: "badge badge-blue" }, "domain: " + rule.domain),
      h("span", { class: "badge badge-green" }, "read level: " + rule.read_level),
      h("span", { class: "badge badge-amber" }, "write level: " + rule.write_level)),
    rule.parent ? h("p", { class: "text-xs text-ink-3" }, "Visibility follows its parent ", h("span", { class: "font-mono" }, rule.parent), " through ", h("span", { class: "font-mono" }, rule.parent_col || ""), ".") : null,
    block("READ predicate — a row is visible only when this is true for you", rule.read_expr),
    block("WRITE predicate — a row can be changed only when this is true for you", rule.write_expr)),
  h("span", { class: "text-2xs text-ink-3 font-normal normal-case tracking-normal" }, "from core.rls_rules"));
}
