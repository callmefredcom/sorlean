// AI assistant: plain-language questions -> SQL run with the caller's permissions -> answer cards
// with hand-rolled SVG charts, and receipt/invoice images -> draft records through the normal REST API.
// createChat() is the engine; the full page (/app/assistant) and the shell's slide-over panel both
// mount it on the same per-tab thread (sessionStorage), so a conversation continues across the two.
// Everything is rendered from data with h()/createElementNS: no innerHTML, SVG text via textContent.
import { get, post, del } from "../api.js";
import { state, canRead, canWrite, isDesigner } from "../state.js";
import { spec, recordHref, singularTitle } from "../spec.js";
import { h, icon, clear, fill, toast, badge, fmtNumber, fmtMoney, fmtDateTime, humanizeValue } from "../ui.js";
import { navigate } from "../router.js";
import { topicLabel } from "./workflow_panel.js";
import { saveQuestionDialog, pinDialog } from "./insights.js";

const THREAD = "sorlean.assistant.thread";
const WORKFLOW_DRAFT = "sorlean.workflow.draft";   // the draft handed to the designer (/app/workflows/new?draft=1)
const WORKFLOW_STARTER = "Draft a workflow…";
const MAX_ENTRIES = 40;
const MAX_IMAGE = 6 * 1024 * 1024;
const STARTERS = [
  "Which customers owe us the most?",
  "Revenue by month, this year",
  "Top 5 products by quantity sold",
  "Open leads per salesperson",
];
const KINDS = [["auto", "Auto-detect"], ["expense", "Expense"], ["vendor_bill", "Vendor bill"], ["purchase_order", "Purchase order"]];
const SAMPLES = [["receipt.png", "receipt"], ["vendor-bill.png", "vendor bill"], ["purchase-order.png", "purchase order"]];
const SERIES = [1, 2, 3, 4, 5, 6, 7, 8].map((n) => `var(--series-${n})`);
const SVG = "http://www.w3.org/2000/svg";

export const BANNER = "Answers come from SQL run with your permissions — same rows you'd see anywhere else.";

// An image handed over from another view (a record's Attachments tab): the next chat mount stages it
// exactly as a manual upload. stageImage() then openAssistant() (shell.js), which mounts a fresh chat.
let handoff = null;
export function stageImage(img) { handoff = { kind: "auto", ...img }; }
// The designer's "Draft with AI": the next chat mount opens in workflow mode, optionally on one entity.
let workflowHandoff = null;
export function stageWorkflowMode(entity) { workflowHandoff = { entity: entity || null }; }
// A question handed over from another view (the living company's "Ask the assistant"): the next chat mount asks it.
let questionHandoff = null;
export function stageQuestion(q) { questionHandoff = q; }
// In the living company: questions about what the team is doing
const ALIVE_STARTERS = ["What did Jonas Vandamme do today?", "Which customer invoices are still unpaid?", "Orders confirmed today, with their totals",
  "Which stations stopped today, and for how long?"];

/** Entities the signed-in person may define workflows on (admin level in the domain), for the mode's entity picker. */
function designerEntities() {
  return [...spec.byEntity.values()].filter((r) => r.canGet && isDesigner(r.schema) && !/^(core\.(workflow|audit_log|event|job|llm_call|api_key|attachment|custom_field|automation|hook|rls_rule)|comms\.)/.test(r.entity))
    .sort((a, b) => a.title.localeCompare(b.title));
}

/** "$N.id" in a proposal body → the id of the N-th row created so far (0 = the workflow). */
function resolveRefs(body, created) {
  const out = {};
  for (const [k, v] of Object.entries(body)) {
    const m = typeof v === "string" ? /^\$(\d+)\.id$/.exec(v) : null;
    if (m) { const row = created[Number(m[1])]; if (row?.id) out[k] = row.id; continue; }   // an unresolved reference is left out, not sent as text
    out[k] = v;
  }
  return out;
}

function loadThread() {
  let entries;
  try { entries = JSON.parse(sessionStorage.getItem(THREAD) || "[]"); } catch { return []; }
  // a summary still on its way when the page was left never arrives: the answer is the row count
  for (const e of entries) if (e?.data?.summarising) { delete e.data.summarising; e.data.answer ??= rowCount(e.data); }
  return entries;
}
const rowCount = (d) => `The query returned ${(d.rows || []).length}${d.truncated ? "+" : ""} row${(d.rows || []).length === 1 ? "" : "s"}.`;
function saveThread(entries) {
  try { sessionStorage.setItem(THREAD, JSON.stringify(entries.slice(-MAX_ENTRIES))); } catch { /* storage blocked or full */ }
}

/** SVG element builder (attributes are set verbatim; children become text nodes, never markup). */
function s(tag, attrs, ...children) {
  const el = document.createElementNS(SVG, tag);
  for (const [k, v] of Object.entries(attrs || {})) if (v !== null && v !== undefined) el.setAttribute(k, v);
  for (const c of children) if (c !== null && c !== undefined) el.append(c instanceof Node ? c : document.createTextNode(String(c)));
  return el;
}

const isNum = (v) => v !== null && v !== undefined && v !== "" && typeof v !== "boolean" && !isNaN(Number(v));
// dates and timestamps as the database returns them (2026-02-02, 2026-02-02T12:11:28.647439+00:00), shown in the viewer's locale and zone
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;
const ISO_TIME = /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}(:?\d{2})?)?$/;
const dateFmt = new Intl.DateTimeFormat(undefined, { dateStyle: "medium" });
const isoOf = (v) => v.replace(" ", "T").replace(/([+-]\d{2})$/, "$1:00");   // what Date parses everywhere
// an interval as PostgreSQL writes it (00:35:12.8, 1 day 02:05:00, 3 mons 2 days) as people say it: 35 min, 1 d 2 h, 3 mo 2 d
const ISO_SPAN = /^(-)?(?:(\d+) years? ?)?(?:(\d+) mons? ?)?(?:(-?\d+) days? ?)?(?:(-)?(\d+):(\d{2}):(\d{2})(?:\.\d+)?)?$/;
function fmtSpan(v) {
  const m = typeof v === "string" && v.trim() ? ISO_SPAN.exec(v) : null;
  if (!m || ![2, 3, 4, 6].some((i) => m[i])) return null;
  const [, neg, years, months, days, tneg, hh, mm, ss] = m;
  const secs = Number(hh || 0) * 3600 + Number(mm || 0) * 60 + Number(ss || 0);
  const d = Number(days || 0) + Math.floor(secs / 86400), rest = secs % 86400;
  const h = Math.floor(rest / 3600), min = Math.floor(rest % 3600 / 60), sec = rest % 60;
  const parts = [years ? `${years} y` : "", months ? `${months} mo` : "", d ? `${d} d` : ""];
  if (years || months || d) parts.push(h ? `${h} h` : "");
  else parts.push(h ? `${h} h ${String(min).padStart(2, "0")} min` : min ? `${min} min` : `${sec} s`);
  return (neg || tneg ? "-" : "") + parts.filter(Boolean).join(" ");
}
/** A result value that is a moment or a duration, formatted; null for anything else. kind comes from the column's type. */
function fmtMoment(v, kind) {
  if (typeof v !== "string") return null;
  if (kind === "interval") return fmtSpan(v);
  if (kind === "time") return /^\d{2}:\d{2}/.test(v) ? v.slice(0, 5) : null;
  if (ISO_DATE.test(v)) return dateFmt.format(new Date(v + "T00:00:00"));
  if (ISO_TIME.test(v)) return fmtDateTime(isoOf(v));
  return null;
}
const truncate = (text, n) => (text.length > n ? text.slice(0, Math.max(1, n - 1)) + "…" : text);

/** Server-declared links ({id_col: "schema.table"}) -> targets the user may actually open:
 *  {id_col: {res, labelCol}}, labelCol the companion label column (party_id -> company_name/party;
 *  id -> name/the first text column) or null when the id cell itself must carry the link. */
function linkTargets(links, columns, rows) {
  const targets = {};
  const idCols = new Set(Object.keys(links || {}));
  const texty = (c) => !idCols.has(c) && rows.some((r) => r[c] !== null && r[c] !== undefined && !isNum(r[c]));
  for (const [idCol, entity] of Object.entries(links || {})) {
    if (!columns.includes(idCol)) continue;
    const res = spec.byEntity.get(entity);
    if (!res || !res.canGet || !canRead(res.schema)) continue;   // no resource or no permission: plain text
    const base = idCol.replace(/_id$/, "");
    const names = base === idCol
      ? ["name", "number", "title", "label", "ref", "code"]
      : [base + "_name", base, base + "_number", base + "_title", base + "_ref", base + "_code", base + "_label"];
    const labelCol = names.find((c) => columns.includes(c) && texty(c)) || (base === idCol ? columns.find(texty) : null);
    targets[idCol] = { res, labelCol: labelCol || null };
  }
  return targets;
}

const recordLink = (href, label) =>
  h("a", { href, class: "text-ink hover:text-accent hover:underline underline-offset-2 decoration-accent/40", "data-link": "" }, label);

/** 1/2/5 x 10^n ticks from 0 (or below, with negatives) up to cover `hi`. */
function niceTicks(lo, hi) {
  lo = Math.min(0, lo); hi = Math.max(hi, lo + 1e-9);
  const span = hi - lo || 1;
  const mag = Math.pow(10, Math.floor(Math.log10(span / 4)));
  const norm = span / 4 / mag;
  const step = (norm <= 1 ? 1 : norm <= 2 ? 2 : norm <= 5 ? 5 : 10) * mag;
  const ticks = [];
  for (let t = Math.floor(lo / step) * step; t <= hi + step * 0.999; t += step) ticks.push(Math.round(t * 1e9) / 1e9);
  return ticks;
}

const fmtTick = (v) => Math.abs(v) >= 1e6 ? fmtNumber(v / 1e6) + "M" : Math.abs(v) >= 1e4 ? fmtNumber(v / 1e3) + "k" : fmtNumber(v);

/** Pick the chart's category and value columns, honouring the model's suggestion when it exists. */
function pickColumns(chartSpec, columns, rows) {
  const numeric = columns.filter((c) => rows.some((r) => r[c] !== null) && rows.every((r) => r[c] === null || isNum(r[c])));
  const y = chartSpec.y && numeric.includes(chartSpec.y) ? chartSpec.y : numeric.find((c) => c !== "id") || null;
  const x = chartSpec.x && columns.includes(chartSpec.x) && chartSpec.x !== y ? chartSpec.x : columns.find((c) => c !== y) || null;
  return { x, y };
}

const axisText = (x, y, anchor, text) =>
  s("text", { x, y, "text-anchor": anchor, "font-size": "11", fill: "rgb(var(--ink-3))", "font-family": "inherit" }, text);

/** Inline SVG chart (bar / line / donut / value tile), theme-aware via the --series-n custom properties. */
export function chartBlock(data) {
  const { chart, columns, rows } = data;
  if (!rows.length || chart.type === "table") return null;
  const { x, y } = pickColumns(chart, columns, rows);
  if (chart.type === "value" || (rows.length === 1 && columns.length === 1)) {
    const col = y || columns[0];
    const v = rows[0]?.[col];
    // a single row that identifies a record: the caption opens it
    let caption = col ? col.replace(/_/g, " ") : "";
    if (rows.length === 1) {
      const targets = linkTargets(data.links, columns, rows);
      const hit = Object.entries(targets).find(([c]) => isNum(rows[0][c]));
      if (hit) {
        const [idCol, t] = hit;
        const label = t.labelCol && rows[0][t.labelCol] != null ? String(rows[0][t.labelCol]) : caption || `#${rows[0][idCol]}`;
        caption = h("a", { href: recordHref(t.res, rows[0][idCol]), class: "hover:text-accent hover:underline underline-offset-2" }, `${label} →`);
      }
    }
    return h("div", { class: "rounded-lg border border-line bg-subtle/50 px-4 py-3" },
      h("p", { class: "text-3xl font-semibold tracking-tight tabular-nums" }, isNum(v) ? fmtNumber(v) : fmtMoment(v, data.kinds?.[col]) ?? String(v ?? "—")),
      h("p", { class: "text-xs text-ink-3 mt-0.5" }, caption));
  }
  if (!y || !x) return null;
  const data24 = rows.slice(0, 24);
  const cats = data24.map((r) => { const v = r[x]; return ISO_TIME.test(v ?? "") ? dateFmt.format(new Date(isoOf(v))) : fmtMoment(v, data.kinds?.[x]) ?? String(v ?? "—"); });
  const vals = data24.map((r) => Number(r[y]) || 0);
  const caption = `${y.replace(/_/g, " ")} by ${x.replace(/_/g, " ")}` + (rows.length > 24 ? ` — first 24 of ${rows.length}` : "");
  let svg;
  if (chart.type === "donut") svg = donut(cats, vals);
  else if (chart.type === "line") svg = lineChart(cats, vals);
  else if (cats.length > 8) svg = hBars(cats, vals);   // never rotate labels: go horizontal instead
  else svg = vBars(cats, vals);
  if (!svg) return null;
  return h("figure", { class: "space-y-1" }, svg, h("figcaption", { class: "text-xs text-ink-3" }, caption));
}

const frame = (W, H) => s("svg", { viewBox: `0 0 ${W} ${H}`, role: "img", class: "w-full h-auto" });

function vBars(cats, vals) {
  const W = 680, H = 260, L = 56, R = 24, T = 24, B = 44, pw = W - L - R, ph = H - T - B;
  const ticks = niceTicks(Math.min(0, ...vals), Math.max(0, ...vals));
  const lo = ticks[0], hi = ticks[ticks.length - 1];
  const yOf = (v) => T + ph - ((v - lo) / (hi - lo || 1)) * ph;
  const svg = frame(W, H);
  for (const t of ticks) {
    svg.append(s("line", { x1: L, x2: W - R, y1: yOf(t), y2: yOf(t), stroke: "rgb(var(--line))", "stroke-width": t === 0 ? 1.5 : 1 }));
    svg.append(axisText(L - 8, yOf(t) + 4, "end", fmtTick(t)));
  }
  const slot = pw / cats.length, bw = Math.min(48, slot * 0.62);
  cats.forEach((c, i) => {
    const cx = L + slot * i + slot / 2;
    const y0 = yOf(Math.max(0, vals[i])), y1 = yOf(Math.min(0, vals[i]));
    svg.append(s("rect", { x: cx - bw / 2, y: y0, width: bw, height: Math.max(1, y1 - y0), rx: 3, fill: SERIES[0] },
      s("title", {}, `${c}: ${fmtNumber(vals[i])}`)));
    svg.append(axisText(cx, H - B + 18, "middle", truncate(c, Math.max(4, Math.floor(slot / 7)))));
  });
  return svg;
}

function hBars(cats, vals) {
  const row = 26, L = 170, R = 60, T = 10, B = 34, W = 680, H = T + cats.length * row + B, pw = W - L - R;
  const ticks = niceTicks(Math.min(0, ...vals), Math.max(0, ...vals));
  const lo = ticks[0], hi = ticks[ticks.length - 1];
  const xOf = (v) => L + ((v - lo) / (hi - lo || 1)) * pw;
  const svg = frame(W, H);
  for (const t of ticks) {
    svg.append(s("line", { x1: xOf(t), x2: xOf(t), y1: T, y2: H - B, stroke: "rgb(var(--line))", "stroke-width": t === 0 ? 1.5 : 1 }));
    svg.append(axisText(xOf(t), H - B + 16, "middle", fmtTick(t)));
  }
  cats.forEach((c, i) => {
    const y = T + row * i + 5;
    const x0 = xOf(Math.min(0, vals[i])), x1 = xOf(Math.max(0, vals[i]));
    svg.append(axisText(L - 8, y + 12, "end", truncate(c, 24)));
    svg.append(s("rect", { x: x0, y, width: Math.max(1, x1 - x0), height: row - 10, rx: 3, fill: SERIES[0] },
      s("title", {}, `${c}: ${fmtNumber(vals[i])}`)));
    svg.append(axisText(x1 + 6, y + 12, "start", fmtTick(vals[i])));
  });
  return svg;
}

function lineChart(cats, vals) {
  const W = 680, H = 260, L = 56, R = 24, T = 24, B = 44, pw = W - L - R, ph = H - T - B;
  const ticks = niceTicks(Math.min(0, ...vals), Math.max(0, ...vals));
  const lo = ticks[0], hi = ticks[ticks.length - 1];
  const yOf = (v) => T + ph - ((v - lo) / (hi - lo || 1)) * ph;
  const xOf = (i) => L + (cats.length === 1 ? pw / 2 : (i / (cats.length - 1)) * pw);
  const svg = frame(W, H);
  for (const t of ticks) {
    svg.append(s("line", { x1: L, x2: W - R, y1: yOf(t), y2: yOf(t), stroke: "rgb(var(--line))", "stroke-width": t === 0 ? 1.5 : 1 }));
    svg.append(axisText(L - 8, yOf(t) + 4, "end", fmtTick(t)));
  }
  svg.append(s("polyline", { points: vals.map((v, i) => `${xOf(i)},${yOf(v)}`).join(" "), fill: "none",
    stroke: SERIES[0], "stroke-width": 2, "stroke-linejoin": "round", "stroke-linecap": "round" }));
  const step = Math.max(1, Math.ceil(cats.length / 8));
  cats.forEach((c, i) => {
    svg.append(s("circle", { cx: xOf(i), cy: yOf(vals[i]), r: 2.5, fill: SERIES[0] }, s("title", {}, `${c}: ${fmtNumber(vals[i])}`)));
    if (i % step === 0 || i === cats.length - 1) svg.append(axisText(xOf(i), H - B + 18, "middle", truncate(c, 10)));
  });
  return svg;
}

function donut(cats, vals) {
  const entries = cats.map((c, i) => ({ c, v: Math.max(0, vals[i]) })).filter((e) => e.v > 0);
  const total = entries.reduce((a, e) => a + e.v, 0);
  if (!total) return null;
  entries.sort((a, b) => b.v - a.v);
  const shown = entries.slice(0, 7);
  const rest = entries.slice(7).reduce((a, e) => a + e.v, 0);
  if (rest > 0) shown.push({ c: "Other", v: rest });
  const r = 74, cx = 110, cy = 110, C = 2 * Math.PI * r;
  const svg = s("svg", { viewBox: "0 0 220 220", role: "img", class: "w-36 h-36 shrink-0" });
  let off = 0;
  shown.forEach((e, i) => {
    const frac = e.v / total;
    svg.append(s("circle", { cx, cy, r, fill: "none", stroke: SERIES[i % SERIES.length], "stroke-width": 34,
      "stroke-dasharray": `${frac * C} ${C}`, "stroke-dashoffset": -off * C, transform: `rotate(-90 ${cx} ${cy})` },
    s("title", {}, `${e.c}: ${fmtNumber(e.v)} (${Math.round(frac * 100)}%)`)));
    off += frac;
  });
  const legend = h("ul", { class: "text-xs space-y-1 min-w-0" }, shown.map((e, i) => h("li", { class: "flex items-center gap-1.5" },
    s("svg", { viewBox: "0 0 10 10", class: "w-2.5 h-2.5 shrink-0", "aria-hidden": "true" }, s("rect", { width: 10, height: 10, rx: 2, fill: SERIES[i % SERIES.length] })),
    h("span", { class: "truncate text-ink-2" }, e.c),
    h("span", { class: "ml-auto tabular-nums text-ink-3" }, `${Math.round((e.v / total) * 100)}%`))));
  return h("div", { class: "flex items-center gap-4 flex-wrap" }, svg, legend);
}

/** The SQL behind an answer, open, with a copy button. */
export function sqlDetails(sql, { open = true } = {}) {
  const copy = h("button", { type: "button", class: "btn btn-ghost btn-sm absolute top-1.5 right-1.5", "aria-label": "Copy SQL",
    onclick: async () => { try { await navigator.clipboard.writeText(sql); toast("SQL copied"); } catch { toast("Clipboard unavailable — select the text instead.", { kind: "error" }); } } },
  icon("copy", "w-3.5 h-3.5"), "Copy");
  return h("details", { class: "group/sql rounded-md border border-line", open },
    h("summary", { class: "list-none cursor-pointer select-none flex items-center gap-1 px-2.5 h-8 text-xs text-ink-2 hover:text-ink" },
      icon("chevronRight", "w-3 h-3 transition-transform group-open/sql:rotate-90"), "SQL"),
    h("div", { class: "relative border-t border-line bg-subtle/60" },
      copy,
      h("pre", { class: "p-3 pr-20 font-mono text-xs whitespace-pre-wrap break-words max-h-64 overflow-y-auto scroll-thin" }, sql)));
}

/** The rows of an answer as a table: numbers right-aligned, moments formatted, ids linked to the records the viewer may open. */
export function dataTable(columns, rows, links, kinds = {}) {
  const numeric = new Set(columns.filter((c) => rows.every((r) => r[c] === null || isNum(r[c]))));
  const targets = linkTargets(links, columns, rows);
  const labelFor = {};   // label column -> its id column (the cell that gets the link)
  for (const [idCol, t] of Object.entries(targets)) if (t.labelCol) labelFor[t.labelCol] = idCol;
  const cell = (r, c) => {
    const v = r[c];
    let content = v === null || v === undefined ? h("span", { class: "text-ink-3" }, "—") : numeric.has(c) ? fmtNumber(v) : fmtMoment(v, kinds[c]) ?? String(v);
    const idCol = labelFor[c];
    if (idCol && v !== null && v !== undefined && isNum(r[idCol]))
      content = recordLink(recordHref(targets[idCol].res, r[idCol]), String(v));           // label cell -> its record
    else if (targets[c] && !targets[c].labelCol && isNum(v))
      content = recordLink(recordHref(targets[c].res, v), `#${v}`);                        // no label column: link the id itself
    return h("td", { class: "px-2.5 py-1.5 " + (numeric.has(c) ? "text-right tabular-nums" : "") }, content);
  };
  const wrap = h("div", { class: "rounded-md border border-line overflow-hidden" });
  const body = h("tbody", { class: "divide-y divide-line" });
  const draw = (n) => fill(body, rows.slice(0, n).map((r) => h("tr", { class: "hover:bg-subtle/60" }, columns.map((c) => cell(r, c)))));
  draw(10);
  const more = rows.length > 10 ? h("div", { class: "border-t border-line" },
    h("button", { type: "button", class: "w-full h-8 text-xs text-ink-2 hover:bg-subtle", onclick: (ev) => { draw(rows.length); ev.target.closest("div").remove(); } },
      `Show all ${rows.length} rows`)) : null;
  wrap.append(h("div", { class: "overflow-x-auto scroll-thin max-h-96 overflow-y-auto" },
    h("table", { class: "w-full text-xs" },
      h("thead", { class: "bg-subtle/80 sticky top-0" }, h("tr", {}, columns.map((c) =>
        h("th", { class: "px-2.5 py-1.5 text-left font-medium text-ink-2 whitespace-nowrap " + (numeric.has(c) ? "text-right" : "") }, c)))),
      body)));
  if (more) wrap.append(more);
  return wrap;
}

// ------------------------------------------------------------------ the chat engine
/**
 * createChat({compact, getContext}) -> {el, focus, clearThread}
 * compact: panel layout (own scroll area, composer pinned at the bottom).
 * getContext: () => {entity, id} | null — sent with each question (panel over a record page).
 */
export function createChat({ compact = false, getContext = null } = {}) {
  let entries = loadThread();
  let busy = false;
  let pendingImage = handoff;   // {dataUrl, name, size, kind} — a staged hand-over, else nothing yet
  handoff = null;
  let wfMode = workflowHandoff;   // {entity} while the composer drafts workflows instead of answering questions
  workflowHandoff = null;

  const thread = h("div", { class: "space-y-3", "aria-live": "polite", "data-assistant-thread": "" });
  const starters = h("div", { class: "flex flex-wrap gap-2" });
  const QUESTION_PLACEHOLDER = "Ask about your data — or drop a receipt or invoice image here…";
  const input = h("textarea", { class: "input flex-1 resize-none", rows: 2, placeholder: QUESTION_PLACEHOLDER, "aria-label": "Ask the assistant" });
  const wfBar = h("div", { class: "hidden", "data-workflow-mode": "" });
  const sendBtn = h("button", { type: "button", class: "btn btn-primary", "aria-label": "Send", onclick: () => submit() }, icon("send", "w-3.5 h-3.5"), "Send");
  const fileInput = h("input", { type: "file", accept: "image/png,image/jpeg,image/webp,image/gif", class: "sr-only",
    "aria-label": "Attach a receipt or invoice image", onchange: () => { if (fileInput.files[0]) takeFile(fileInput.files[0]); fileInput.value = ""; } });
  const attachBtn = h("button", { type: "button", class: "btn", "aria-label": "Attach an image", title: "Attach a receipt or invoice",
    onclick: () => fileInput.click() }, icon("paperclip", "w-3.5 h-3.5"), compact ? null : h("span", { class: "hidden sm:inline" }, "Attach"));
  const preview = h("div", { class: "hidden" });
  const samples = h("p", { class: "text-2xs text-ink-3" }, "No document handy? Download a sample: ",
    SAMPLES.flatMap(([f, label], i) => [i ? " · " : null,
      h("a", { href: `/app/assets/samples/${f}`, download: f, class: "text-accent/90 hover:text-accent hover:underline underline-offset-2" }, label)]),
    " — then attach it here.");
  const composer = h("div", { class: "card p-3 space-y-2" }, wfBar, preview,
    h("div", { class: "flex items-end gap-2" }, input, h("div", { class: "flex flex-col gap-2" }, attachBtn, sendBtn)), samples, fileInput);

  /** Workflow mode on/off: a bar above the composer names the mode and the entity; questions resume when it closes. */
  function setWorkflowMode(on, entity) {
    wfMode = on ? { entity: entity ?? wfMode?.entity ?? null } : null;
    if (!wfMode) { wfBar.className = "hidden"; clear(wfBar); input.placeholder = QUESTION_PLACEHOLDER; samples.hidden = false; attachBtn.hidden = false; return; }
    const ents = designerEntities();
    const sel = h("select", { class: "input !w-auto h-7 text-xs", "aria-label": "Record type", onchange: (e) => { wfMode.entity = e.target.value || null; } },
      h("option", { value: "" }, "Any record type"), ents.map((r) => h("option", { value: r.entity, selected: r.entity === wfMode.entity }, r.title)));
    wfBar.className = "flex flex-wrap items-center gap-2 p-2 rounded-md bg-accent-soft/60";
    fill(wfBar, icon("workflow", "w-4 h-4 text-accent"),
      h("span", { class: "text-xs font-medium flex-1 min-w-[8rem]" }, "Drafting a workflow", h("span", { class: "block text-2xs text-ink-3 font-normal" }, "Describe the steps in a sentence or two; nothing is created until you say so.")),
      sel, h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Leave workflow mode", onclick: () => setWorkflowMode(false) }, icon("x", "w-3.5 h-3.5")));
    input.placeholder = "When an expense over 500 is submitted, the manager approves it, then accounting posts it within two days…";
    samples.hidden = true; attachBtn.hidden = true;
    pendingImage = null; drawPreview();
  }

  const el = compact
    ? h("div", { class: "flex flex-col min-h-0 h-full" },
        h("div", { class: "flex-1 min-h-0 overflow-y-auto scroll-thin p-3 space-y-3" }, thread, starters),
        h("div", { class: "p-3 border-t border-line" }, composer))
    : h("div", { class: "space-y-4" }, thread, starters, composer);

  input.addEventListener("keydown", (e) => {
    if (e.key === "Enter" && !e.shiftKey) { e.preventDefault(); submit(); }
  });
  input.addEventListener("paste", (e) => {
    const f = [...(e.clipboardData?.files || [])].find((x) => x.type.startsWith("image/"));
    if (f) { e.preventDefault(); takeFile(f); }
  });
  for (const ev of ["dragover", "dragleave", "drop"]) composer.addEventListener(ev, (e) => {
    e.preventDefault();
    composer.classList.toggle("ring-2", ev === "dragover");
    composer.classList.toggle("ring-accent/60", ev === "dragover");
    if (ev === "drop") { const f = [...(e.dataTransfer?.files || [])].find((x) => x.type.startsWith("image/")); if (f) takeFile(f); }
  });

  function takeFile(file) {
    if (!/^image\/(png|jpe?g|webp|gif)$/.test(file.type)) return toast("Attach a PNG, JPEG, WebP or GIF image.", { kind: "error" });
    if (file.size > MAX_IMAGE) return toast("That image is larger than 6 MB.", { kind: "error", hint: "Resize or recompress it first." });
    const reader = new FileReader();
    reader.onload = () => { pendingImage = { dataUrl: reader.result, name: file.name, size: file.size, kind: "auto" }; drawPreview(); input.focus(); };
    reader.onerror = () => toast("Could not read that file.", { kind: "error" });
    reader.readAsDataURL(file);
  }

  function drawPreview() {
    if (!pendingImage) { preview.className = "hidden"; clear(preview); return; }
    preview.className = "flex flex-wrap items-center gap-3 p-2 rounded-md bg-subtle";
    const kindSel = h("select", { class: "input !w-auto h-7 text-xs", "aria-label": "Document kind",
      onchange: (e) => (pendingImage.kind = e.target.value) },
    KINDS.map(([v, l]) => h("option", { value: v, selected: v === pendingImage.kind }, l)));
    // h() strips data: URLs from src (XSS guard for API data); this data URL is ours, from FileReader/our
    // attachment bytes, so set it imperatively — and only ever a data:image/* one.
    const thumb = h("img", { alt: "Attached image preview", class: "w-12 h-12 rounded-md object-cover border border-line" });
    if (/^data:image\//.test(pendingImage.dataUrl || "")) thumb.src = pendingImage.dataUrl;
    fill(preview,
      thumb,
      h("div", { class: "min-w-0 flex-1" },
        h("p", { class: "text-xs font-medium truncate" }, pendingImage.name),
        h("p", { class: "text-2xs text-ink-3" }, "Will be scanned into a draft record")),
      kindSel,
      h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Remove image",
        onclick: () => { pendingImage = null; drawPreview(); } }, icon("x", "w-3.5 h-3.5")));
  }

  function setBusy(b) {
    busy = b;
    sendBtn.disabled = b; attachBtn.disabled = b; input.disabled = b;
    thread.querySelectorAll("[data-chip]").forEach((c) => (c.disabled = b));
    starters.querySelectorAll("button").forEach((c) => (c.disabled = b));
  }

  function pushEntry(e) {
    entries.push(e);
    entries = entries.slice(-MAX_ENTRIES);
    saveThread(entries);
    drawThread();
  }

  async function submit(text) {
    if (busy) return;
    const question = (text ?? input.value).trim();
    if (pendingImage) return scan(question);
    if (!question) { input.focus(); return; }
    if (wfMode) return draftWorkflow(question);
    input.value = "";
    pushEntry({ role: "user", text: question });
    setBusy(true);
    const wait = thinkingCard("Writing SQL and running it with your permissions…");
    thread.append(wait);
    wait.scrollIntoView({ block: "nearest" });
    const history = [];
    for (const e of entries.slice(0, -1).slice(-8)) {
      if (e.role === "user") history.push({ role: "user", content: e.text });
      else if (e.role === "assistant") history.push({ role: "assistant", content: e.data.answer || e.data.title || "" });
    }
    const context = getContext ? getContext() : null;
    try {
      // the rows first, the summary after: it is a second model call the answer need not wait for
      const data = await post("/assistant/query", { question, history: history.slice(-6), answer: false, ...(context ? { context } : {}) });
      const entry = { role: "assistant", data: { ...data, question, summarising: data.answer == null && !!data.sql } };
      pushEntry(entry);
      if (entry.data.summarising) summarise(entry, question);
    } catch (err) {
      pushEntry({ role: "error", problem: { status: err.status, code: err.code, detail: err.detail, hint: err.hint } });
    } finally {
      wait.remove();
      setBusy(false);
      input.focus();
    }
  }

  async function summarise(entry, question) {
    const d = entry.data;
    try {
      const r = await post("/assistant/answer", { question, columns: d.columns, kinds: d.kinds || {}, rows: (d.rows || []).slice(0, 30),
        total: (d.rows || []).length, truncated: !!d.truncated });
      d.answer = r.answer || rowCount(d);
      d.followups = r.followups || [];
    } catch {
      d.answer = rowCount(d);   // the rows still answer the question
    }
    delete d.summarising;
    saveThread(entries);
    drawThread();
  }

  async function scan(note) {
    const img = pendingImage;
    pendingImage = null; drawPreview(); input.value = "";
    pushEntry({ role: "user", text: (note ? note + " — " : "") + `Scan this image (${img.name})` });
    setBusy(true);
    const wait = thinkingCard("Reading the image…");
    thread.append(wait);
    wait.scrollIntoView({ block: "nearest" });
    try {
      const data = await post("/assistant/ingest", { image: img.dataUrl, kind: img.kind });
      pushEntry({ role: "extraction", extraction: data.extraction, proposal: data.proposal, created: null });
    } catch (err) {
      pushEntry({ role: "error", problem: { status: err.status, code: err.code, detail: err.detail, hint: err.hint } });
    } finally {
      wait.remove();
      setBusy(false);
    }
  }

  /** Workflow mode: the sentence goes to /assistant/workflow_draft; the card shows the validated draft (or a question). */
  async function draftWorkflow(text) {
    input.value = "";
    pushEntry({ role: "user", text });
    setBusy(true);
    const wait = thinkingCard("Drafting the workflow and checking every name against the catalog…");
    thread.append(wait);
    wait.scrollIntoView({ block: "nearest" });
    try {
      const data = await post("/assistant/workflow_draft", { text, ...(wfMode?.entity ? { entity: wfMode.entity } : {}) });
      pushEntry({ role: "workflow", draft: data.draft, proposal: data.proposal || { creates: [], missing: [] }, clarify: data.clarify || null, created: null });
    } catch (err) {
      pushEntry({ role: "error", problem: { status: err.status, code: err.code, detail: err.detail, hint: err.hint } });
    } finally {
      wait.remove();
      setBusy(false);
      input.focus();
    }
  }

  function thinkingCard(label) {
    return h("div", { class: "card px-4 py-3 flex items-center gap-2.5 text-sm text-ink-3", "aria-busy": "true" },
      h("span", { class: "skeleton w-4 h-4 rounded-full" }), label);
  }

  function drawThread() {
    fill(thread, entries.map(entryCard));
    fill(starters, entries.length ? null : [
      h("p", { class: "w-full text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "Try one of these"),
      (state.me?.alive ? ALIVE_STARTERS : STARTERS).map((q) => h("button", { type: "button", class: "btn btn-sm", onclick: () => submit(q) }, q)),
      designerEntities().length ? h("button", { type: "button", class: "btn btn-sm", onclick: () => { setWorkflowMode(true); input.focus(); } }, icon("workflow", "w-3.5 h-3.5 text-accent"), WORKFLOW_STARTER) : null,
    ]);
    thread.lastElementChild?.scrollIntoView({ block: "nearest" });
  }

  function entryCard(e) {
    if (e.role === "user") {
      return h("div", { class: "flex justify-end" },
        h("div", { class: "max-w-[85%] rounded-lg bg-accent text-accent-ink px-3 py-2 text-sm whitespace-pre-wrap break-words" }, e.text));
    }
    if (e.role === "error") return errorCard(e.problem);
    if (e.role === "extraction") return extractionCard(e);
    if (e.role === "workflow") return workflowCard(e);
    return answerCard(e.data);
  }

  // ---- workflow card (editable labels / due days; Create runs the proposal's REST calls client-side, "$N.id" resolved)
  let rolesPromise = null;
  const roleOptions = () => (rolesPromise ??= get("/core/roles", { limit: 100, order: "name" })
    .then((r) => (r.data || []).filter((x) => !["public", "portal", "agent_readonly"].includes(x.code)))
    .catch((e) => { rolesPromise = null; throw e; }));

  function workflowCard(entry) {
    const p = entry.proposal || { creates: [], missing: [] };
    const d = entry.draft;
    if (!d) {
      return h("div", { class: "card overflow-hidden" },
        h("div", { class: "px-4 pt-3 pb-1 flex items-center gap-2" }, icon("workflow", "w-4 h-4 text-accent"), h("h2", { class: "text-sm font-semibold flex-1" }, "One thing first")),
        h("div", { class: "px-4 pb-3 text-sm text-ink-2 whitespace-pre-wrap" }, entry.clarify || "Which record type and which steps should the workflow have?"),
        h("div", { class: "px-4 py-2 border-t border-line text-2xs text-ink-3" }, "Answer in the composer; workflow mode stays on."));
    }
    const save = () => saveThread(entries);
    const res = spec.byEntity.get(d.entity);
    const stepBody = (i) => p.creates[i + 1]?.body;
    const nameInput = h("input", { class: "input font-medium", "aria-label": "Workflow name", value: d.name || "", disabled: !!entry.created,
      oninput: (ev) => { d.name = ev.target.value; if (p.creates[0]) p.creates[0].body.name = ev.target.value; save(); } });
    const stepsBody = h("tbody", { class: "divide-y divide-line" });
    const drawSteps = () => fill(stepsBody, (d.steps || []).map((s, i) => {
      const who = s.assignee_kind === "role" ? rolePicker(s, i) : s.assignee_kind ? humanizeValue(s.assignee_kind) : "";
      return h("tr", {},
        h("td", { class: "p-1.5 text-ink-3 tabular-nums align-top" }, String(i + 1)),
        h("td", { class: "p-1 align-top min-w-[160px]" },
          h("input", { class: "input h-7 text-xs", "aria-label": `Step ${i + 1} label`, value: s.label || "", disabled: !!entry.created,
            oninput: (ev) => { s.label = ev.target.value; if (stepBody(i)) stepBody(i).label = ev.target.value; save(); } }),
          s.instructions ? h("p", { class: "text-2xs text-ink-3 mt-1 line-clamp-2", title: s.instructions }, s.instructions) : null),
        h("td", { class: "p-1.5 align-top" }, h("span", { class: "badge " + (s.mode === "automated" ? "badge-violet" : s.mode === "approval" ? "badge-amber" : s.mode === "wait" ? "badge-blue" : "badge-gray") }, humanizeValue(s.mode))),
        h("td", { class: "p-1.5 align-top text-ink-2" }, who || h("span", { class: "text-ink-3" }, "—")),
        h("td", { class: "p-1.5 align-top font-mono text-2xs text-ink-2 break-all" }, s.action || (s.mode === "wait" && s.condition_filter ? "until " + JSON.stringify(s.condition_filter) : ""), s.reject_action ? h("span", { class: "block text-ink-3" }, `reject: ${s.reject_action}`) : null),
        h("td", { class: "p-1 align-top w-20" }, ["manual", "action", "approval", "wait"].includes(s.mode) ? h("input", { class: "input h-7 text-xs text-right", type: "number", min: "0", "aria-label": `Step ${i + 1} due days`, value: s.due_days ?? "", disabled: !!entry.created,
          oninput: (ev) => { const v = ev.target.value === "" ? null : Number(ev.target.value); s.due_days = v; if (stepBody(i)) { if (v === null) delete stepBody(i).due_days; else stepBody(i).due_days = v; } save(); } }) : null));
    }));
    // a role step needs a real role before anything is created (the database refuses assignee_kind role without one)
    const unresolved = () => (d.steps || []).filter((s) => s.assignee_kind === "role" && !s.assignee_role_id).length;
    const blockNote = h("p", { class: "text-xs text-amber-700 dark:text-amber-300", role: "status" });
    const syncCreate = () => {
      const n = unresolved();
      createBtn.disabled = !!entry.created || !p.creates.length || n > 0;
      blockNote.textContent = !entry.created && n ? `Pick a role for ${n === 1 ? "the highlighted step" : `the ${n} highlighted steps`} to create the workflow.` : "";
    };
    function rolePicker(s, i) {
      const sel = h("select", { class: "input h-7 text-xs min-w-[130px]" + (s.assignee_role_id ? "" : " ring-2 ring-amber-400"), "aria-label": `Step ${i + 1} role`, disabled: !!entry.created,
        onchange: (ev) => {
          const opt = ev.target.selectedOptions[0];
          s.assignee_role_id = ev.target.value ? Number(ev.target.value) : null;
          s.assignee_role = ev.target.value ? opt.dataset.code : null;
          if (stepBody(i)) stepBody(i).assignee_role_id = s.assignee_role_id;
          sel.classList.toggle("ring-2", !s.assignee_role_id); sel.classList.toggle("ring-amber-400", !s.assignee_role_id);
          save(); syncCreate();
        } },
        h("option", { value: "" }, s.assignee_role_id ? "—" : `Pick a role${s.assignee_role ? ` (not ${s.assignee_role})` : ""}…`),
        s.assignee_role_id ? h("option", { value: String(s.assignee_role_id), "data-code": s.assignee_role || "", selected: true }, humanizeValue(s.assignee_role || "role")) : null);
      roleOptions().then((roles) => {
        fill(sel, [h("option", { value: "" }, s.assignee_role_id ? "—" : `Pick a role${s.assignee_role ? ` (not ${s.assignee_role})` : ""}…`),
          ...roles.map((r) => h("option", { value: String(r.id), "data-code": r.code, selected: r.id === s.assignee_role_id }, r.name || humanizeValue(r.code)))]);
      }).catch(() => {});
      return sel;
    }
    drawSteps();
    const createBtn = h("button", { type: "button", class: "btn btn-primary",
      onclick: () => createWorkflow(entry, createBtn) }, icon("plus", "w-3.5 h-3.5"), "Create workflow");
    syncCreate();
    const designerBtn = h("button", { type: "button", class: "btn", disabled: !!entry.created, onclick: () => {
      try { sessionStorage.setItem(WORKFLOW_DRAFT, JSON.stringify({ draft: d, proposal: p })); } catch { return toast("Could not hand the draft over (storage blocked).", { kind: "error" }); }
      navigate("/app/workflows/new?draft=1");
    } }, icon("edit", "w-3.5 h-3.5"), "Open in designer");
    return h("div", { class: "card overflow-hidden" },
      h("div", { class: "px-4 pt-3 pb-1 flex items-center gap-2" },
        icon("workflow", "w-4 h-4 text-accent"),
        h("h2", { class: "text-sm font-semibold flex-1 min-w-0 truncate" }, "Workflow draft"),
        res ? h("span", { class: "badge badge-blue" }, singularTitle(res)) : h("span", { class: "badge badge-gray" }, d.entity)),
      h("div", { class: "px-4 pb-3 space-y-3" },
        nameInput,
        d.description ? h("p", { class: "text-sm text-ink-2" }, d.description) : null,
        h("p", { class: "text-xs text-ink-3 flex flex-wrap items-center gap-x-2 gap-y-1" },
          icon("bolt", "w-3.5 h-3.5"),
          d.trigger_topic ? h("span", {}, "Starts when: ", h("span", { class: "text-ink-2", title: d.trigger_topic }, topicLabel(d.trigger_topic).replace(/^./, (c) => c.toLowerCase()))) : h("span", {}, "Started by hand"),
          d.trigger_filter ? h("span", {}, "when ", h("span", { class: "font-mono text-ink-2" }, JSON.stringify(d.trigger_filter))) : null,
          d.manual_start && d.trigger_topic ? h("span", {}, "· also by hand") : null),
        h("div", { class: "rounded-md border border-line overflow-x-auto scroll-thin" },
          h("table", { class: "w-full text-xs" },
            h("thead", { class: "bg-subtle/80" }, h("tr", {}, ["#", "Step", "Mode", "Who", "Action / condition", "Due (days)"].map((t) => h("th", { class: "px-1.5 py-1.5 text-left font-medium text-ink-2 whitespace-nowrap" }, t)))),
            stepsBody)),
        (p.missing || []).length ? h("div", { class: "p-2.5 rounded-md bg-amber-50 dark:bg-amber-400/10 text-amber-800 dark:text-amber-200 text-xs space-y-1", role: "note" },
          p.missing.map((m) => h("p", { class: "flex gap-1.5" }, icon("info", "w-3.5 h-3.5 mt-px shrink-0"), m))) : null,
        h("div", { class: "flex items-center gap-2 flex-wrap" }, createBtn, designerBtn,
          entry.created ? h("a", { href: entry.created.href, class: "text-sm text-accent hover:underline" }, `Open ${entry.created.label} →`) : null),
        blockNote),
      h("div", { class: "px-4 py-2 border-t border-line text-2xs text-ink-3" },
        "Nothing is saved until you create it — the definition and its steps go through the normal API with your permissions; the database validates every name."));
  }

  // all or nothing: when a step is refused, the just-created definition is deleted again (no half-made workflow left behind)
  async function createWorkflow(entry, btn) {
    const p = entry.proposal;
    if (!p?.creates?.length) return toast("Nothing to create for this draft.", { kind: "error" });
    const steps = entry.draft?.steps || [];
    const open = steps.findIndex((s) => s.assignee_kind === "role" && !s.assignee_role_id);
    if (open >= 0) return toast(`Pick a role for step ${open + 1} first.`, { kind: "error" });
    btn.disabled = true;
    const old = btn.textContent; btn.textContent = "Creating…";
    const created = [];
    try {
      for (const c of p.creates) created.push(await post(c.path, resolveRefs(c.body, created)));
      entry.created = { id: created[0].id, href: `/app/workflows/${created[0].id}`, label: `“${created[0].name}”` };
      saveThread(entries); drawThread();
      toast(`Workflow “${created[0].name}” created with ${created.length - 1} step${created.length === 2 ? "" : "s"}`, { action: { label: "Open", run: () => navigate(entry.created.href) } });
    } catch (err) {
      let undone = !created[0];
      if (created[0]) {
        const path = `/core/workflows/${created[0].id}`;   // to the trash, then out of it: a never-used definition leaves no trace
        try { await del(path); undone = true; await del(path, { permanent: "true" }); } catch { /* in the trash at worst; reported below */ }
      }
      const failed = created.length;   // index in creates of the refused call (0 = the workflow itself)
      const where = failed > 0 ? `Step ${failed} (${steps[failed - 1]?.label || "untitled"}) was refused` : "The workflow was refused";
      pushEntry({ role: "error", problem: { status: err.status, code: err.code, detail: err.detail || err.message,
        hint: undone ? `${where}; nothing was saved. Fix it in the draft above or open it in the designer, then create again.`
                     : `${where}, and the partly created workflow could not be removed; delete it from Workflows.` } });
    } finally {
      btn.textContent = old;
      btn.disabled = !!entry.created || steps.some((s) => s.assignee_kind === "role" && !s.assignee_role_id);
    }
  }

  function errorCard(p) {
    return h("div", { class: "card border-rose-200 dark:border-rose-400/20 overflow-hidden", role: "alert" },
      h("div", { class: "px-4 py-3 bg-rose-50 dark:bg-rose-500/10 text-rose-800 dark:text-rose-200 space-y-1 text-sm" },
        h("p", { class: "flex items-center gap-2 font-mono text-xs font-semibold" }, icon("alert", "w-4 h-4"), `${p.status || ""} ${p.code || "error"}`),
        h("p", {}, p.detail || "The assistant could not answer."),
        p.hint ? h("p", { class: "text-xs opacity-90 flex gap-1.5" }, icon("info", "w-3.5 h-3.5 mt-0.5 shrink-0"), p.hint) : null));
  }

  function answerCard(data) {
    const rows = data.rows || [], columns = data.columns || [];
    const sqlBlock = data.sql ? sqlDetails(data.sql) : null;
    const chips = (data.followups || []).map((q) =>
      h("button", { type: "button", class: "btn btn-sm", "data-chip": "", disabled: busy,
        onclick: () => { input.value = q; input.focus(); } }, q));
    return h("div", { class: "card overflow-hidden" },
      h("div", { class: "px-4 pt-3 pb-1 flex items-center gap-2" },
        icon("sparkles", "w-4 h-4 text-accent"),
        h("h2", { class: "text-sm font-semibold flex-1 min-w-0 truncate" }, data.title || "Result")),
      h("div", { class: "px-4 pb-3 space-y-3" },
        data.summarising ? h("p", { class: "text-sm text-ink-3 animate-pulse" }, "Summarising…")
          : data.answer ? h("p", { class: "text-sm text-ink-2 whitespace-pre-wrap" }, data.answer) : null,
        chartBlock(data),
        rows.length ? dataTable(columns, rows, data.links, data.kinds || {}) : null,
        sqlBlock,
        chips.length ? h("div", { class: "flex flex-wrap gap-2" }, chips) : null),
      data.sql && canWrite("core") ? h("div", { class: "px-4 pb-3 flex flex-wrap gap-2", "data-insight-actions": "" },
        h("button", { type: "button", class: "btn btn-sm", onclick: async () => { const q = await saveQuestionDialog(data); if (q) { data.saved_id = q.id; saveThread(entries); drawThread(); } } },
          icon(data.saved_id ? "check" : "plus", "w-3.5 h-3.5"), data.saved_id ? "Saved" : "Save"),
        h("button", { type: "button", class: "btn btn-sm", onclick: async () => { const id = await pinDialog(data); if (id) { data.saved_id = id; saveThread(entries); drawThread(); } } },
          icon("grid", "w-3.5 h-3.5"), "Pin to board"),
        data.saved_id ? h("a", { href: `/app/insights/questions/${data.saved_id}`, class: "btn btn-ghost btn-sm" }, "Open in Insights") : null) : null,
      h("div", { class: "px-4 py-2 border-t border-line text-2xs text-ink-3 flex flex-wrap gap-x-3" },
        h("span", {}, `ran as ${state.displayName}`),
        data.sql ? h("span", {}, `${rows.length}${data.truncated ? "+" : ""} row${rows.length === 1 ? "" : "s"}`) : null,
        h("span", {}, `${data.ms} ms`)));
  }

  // ---- extraction card (editable; Create runs the proposal's REST calls client-side)
  function extractionCard(entry) {
    const x = entry.extraction, p = entry.proposal || { creates: [], missing: [] };
    const kind = p.kind || x.kind;
    const isExpense = kind === "expense", isPO = kind === "purchase_order";
    const nouns = { expense: "receipt", purchase_order: "purchase order", vendor_bill: "vendor bill" };
    const noun = nouns[kind] || nouns.vendor_bill;
    const save = () => saveThread(entries);
    const field = (label, key, type = "text") => {
      const id = "x" + Math.random().toString(36).slice(2);
      return h("div", { class: "min-w-0" },
        h("label", { class: "label", for: id }, label),
        h("input", { id, class: "input", type, step: type === "number" ? "0.01" : undefined, value: x[key] ?? "",
          oninput: (ev) => { x[key] = type === "number" ? (ev.target.value === "" ? null : Number(ev.target.value)) : ev.target.value; save(); } }));
    };
    const linesBody = h("tbody", { class: "divide-y divide-line" });
    const drawLines = () => fill(linesBody, x.lines.map((ln, i) => h("tr", {},
      h("td", { class: "p-1" }, h("input", { class: "input h-7 text-xs min-w-[140px]", "aria-label": "Description", value: ln.description ?? "",
        oninput: (ev) => { ln.description = ev.target.value; save(); } })),
      ...[["quantity", "Qty"], ["unit_price", "Unit price"], ["amount", "Amount"]].map(([k, lab]) =>
        h("td", { class: "p-1 w-24" }, h("input", { class: "input h-7 text-xs text-right", type: "number", step: "0.01", "aria-label": lab,
          value: ln[k] ?? "", oninput: (ev) => { ln[k] = ev.target.value === "" ? null : Number(ev.target.value); save(); } }))),
      h("td", { class: "p-1 w-8" }, h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Remove line",
        onclick: () => { x.lines.splice(i, 1); save(); drawLines(); } }, icon("x", "w-3.5 h-3.5"))))));
    drawLines();

    const createBtn = h("button", { type: "button", class: "btn btn-primary", disabled: !!entry.created,
      onclick: () => createDraft(entry, createBtn) }, icon("plus", "w-3.5 h-3.5"), `Create draft ${noun === "receipt" ? "expense" : noun}`);
    const createdLine = entry.created
      ? h("p", { class: "text-sm" }, h("a", { href: entry.created.href, class: "text-accent hover:underline" }, `Open ${entry.created.label} →`))
      : null;

    return h("div", { class: "card overflow-hidden" },
      h("div", { class: "px-4 pt-3 pb-1 flex items-center gap-2" },
        icon("receipt", "w-4 h-4 text-accent"),
        h("h2", { class: "text-sm font-semibold flex-1" }, `Scanned ${noun}`),
        h("span", { class: "badge badge-blue" }, isExpense ? "expense" : noun)),
      h("div", { class: "px-4 pb-3 space-y-3" },
        h("div", { class: "grid grid-cols-2 sm:grid-cols-3 gap-3" },
          field(isPO ? "Supplier" : "Vendor", "vendor_name"), field("Date", "date", "date"), field("Currency", "currency_code"),
          field("Total (incl. tax)", "total", "number"), field("Tax amount", "tax_amount", "number"),
          isPO ? field("Their reference", "doc_ref") : field("VAT number", "vendor_vat")),
        h("div", { class: "rounded-md border border-line overflow-x-auto scroll-thin" },
          h("table", { class: "w-full text-xs" },
            h("thead", { class: "bg-subtle/80" }, h("tr", {}, ["Description", "Qty", "Unit price", "Amount", ""].map((t, i) =>
              h("th", { class: "px-2 py-1.5 text-left font-medium text-ink-2 " + (i > 0 && i < 4 ? "text-right" : "") }, t)))),
            linesBody)),
        h("button", { type: "button", class: "btn btn-sm", onclick: () => { x.lines.push({ description: "", quantity: 1, unit_price: null, amount: null }); save(); drawLines(); } },
          icon("plus", "w-3.5 h-3.5"), "Add line"),
        (p.missing || []).length ? h("div", { class: "p-2.5 rounded-md bg-amber-50 dark:bg-amber-400/10 text-amber-800 dark:text-amber-200 text-xs space-y-1" },
          p.missing.map((m) => h("p", { class: "flex gap-1.5" }, icon("info", "w-3.5 h-3.5 mt-px shrink-0"), m))) : null,
        h("div", { class: "flex items-center gap-3 flex-wrap" }, createBtn, createdLine)),
      h("div", { class: "px-4 py-2 border-t border-line text-2xs text-ink-3" },
        "Nothing is saved until you create the draft — it goes through the normal API with your permissions."));
  }

  async function createDraft(entry, btn) {
    const x = entry.extraction, p = entry.proposal;
    if (!p?.creates?.length) return toast("Nothing to create for this document.", { kind: "error" });
    btn.disabled = true;
    const old = btn.textContent; btn.textContent = "Creating…";
    try {
      // re-resolve the currency if the user edited the code
      let currencyId = null;
      if (x.currency_code && /^[A-Za-z]{3}$/.test(x.currency_code)) {
        try { currencyId = (await get("/core/currencies", { code: x.currency_code.toUpperCase(), fields: "id", limit: 1 })).data[0]?.id || null; } catch { /* keep proposal's */ }
      }
      const kind = p.kind || x.kind;
      let created;
      if (kind === "purchase_order") {
        const body = { ...p.creates[0].body };
        if (x.date) body.ordered_at = x.date;
        if (currencyId) body.currency_id = currencyId;
        if (x.doc_ref) body.supplier_ref = x.doc_ref;
        created = await post(p.creates[0].path, body);
        // the document can't name catalog variants and a 'product' line needs one: note lines carry the text
        for (const ln of x.lines) {
          const text = (ln.description || "Item") + (ln.quantity != null ? ` × ${ln.quantity}` : "")
            + (ln.unit_price != null ? ` @ ${ln.unit_price}` : "");
          await post("/purchasing/purchase_order_lines", { order_id: created.id, kind: "note", name: text });
        }
        entry.created = { href: `/app/r/purchasing/purchase_orders/${created.id}`, label: `draft purchase order #${created.id}` };
      } else if (kind === "expense") {
        const body = { ...p.creates[0].body };
        body.name = [x.vendor_name, x.notes].filter(Boolean).join(" — ") || body.name || "Scanned receipt";
        if (x.date) body.date = x.date;
        if (x.total !== null && x.total !== undefined) body.total = x.total;
        if (currencyId) body.currency_id = currencyId;
        if (x.lines.length) body.note = x.lines.map((l) => `${l.description || "Item"} × ${l.quantity ?? 1}${l.amount != null ? ` = ${l.amount}` : ""}`).join("\n");
        created = await post(p.creates[0].path, body);
        entry.created = { href: `/app/r/hr/expenses/${created.id}`, label: `expense #${created.id}` };
      } else {
        const entryBody = { ...p.creates[0].body };
        if (x.date) entryBody.invoiced_on = x.date;
        if (currencyId) entryBody.currency_id = currencyId;
        entryBody.ref = [x.vendor_name, x.notes].filter(Boolean).join(" — ") || entryBody.ref;
        created = await post(p.creates[0].path, entryBody);
        const lines = x.lines.length ? x.lines : [{ description: x.vendor_name || "Scanned bill", quantity: 1, unit_price: x.total, amount: x.total }];
        for (const ln of lines) {
          const qty = ln.quantity || 1;
          const price = ln.unit_price ?? (ln.amount != null ? Math.round((ln.amount / qty) * 10000) / 10000 : 0);
          await post("/accounting/journal_lines", { journal_entry_id: created.id, kind: "product", name: ln.description || "Item", quantity: qty, unit_price: price });
        }
        entry.created = { href: `/app/r/accounting/journal_entries/${created.id}`, label: `draft bill #${created.id}` };
      }
      saveThread(entries);
      drawThread();
      toast(`Draft ${entry.created.label} created`, {
        hint: x.total != null ? `Document total ${fmtMoney(x.total, x.currency_code)} — check the draft before posting.` : undefined,
      });
    } catch (err) {
      // a problem card in the thread (a portal user POSTing a purchase order gets a 403, for instance)
      pushEntry({ role: "error", problem: { status: err.status, code: err.code, detail: err.detail || err.message, hint: err.hint } });
    } finally {
      btn.disabled = !!entry.created;
      btn.textContent = old;
    }
  }

  function clearThread() {
    entries = [];
    saveThread(entries);
    drawThread();
    toast("Conversation cleared", { kind: "info" });
  }

  if (pendingImage) drawPreview();
  if (wfMode) setWorkflowMode(true, wfMode.entity);
  drawThread();
  if (questionHandoff) { const q = questionHandoff; questionHandoff = null; setTimeout(() => submit(q), 0); }
  return { el, focus: () => input.focus(), clearThread };
}

// ------------------------------------------------------------------ the full-page view
export function renderAssistant(main) {
  document.title = "Assistant — SORlean";
  const chat = createChat();
  const clearBtn = h("button", { type: "button", class: "btn btn-ghost btn-sm", onclick: () => chat.clearThread() },
    icon("trash", "w-3.5 h-3.5"), "Clear");
  clear(main).append(h("div", { class: "px-4 sm:px-6 py-5 space-y-4 animate-fade-in max-w-3xl mx-auto" },
    h("div", { class: "flex items-start gap-2" },
      h("div", { class: "flex-1 min-w-0" },
        h("h1", { class: "text-lg font-semibold tracking-tight flex items-center gap-2" }, icon("sparkles", "w-5 h-5 text-accent"), "Assistant"),
        h("p", { class: "text-sm text-ink-3 mt-0.5" }, BANNER)),
      clearBtn),
    chat.el));
  chat.focus();
}
