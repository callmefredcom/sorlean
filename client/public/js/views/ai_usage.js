// AI usage: which models serve the assistant, what they cost, and every call made with them.
// Model names come from GET /assistant/config (names only — keys never leave the server), prices from
// core.llm_prices, calls from core.llm_calls (row-level security: your own calls, or everyone's for
// administrators). Aggregates are computed here from at most 500 rows per period.
// Everything is rendered with h()/createElementNS: no innerHTML, SVG text via textContent.
import { get } from "../api.js";
import { state, permission, hiddenFields } from "../state.js";
import { h, icon, clear, fill, badge, fmtNumber, fmtDate, fmtDateTime } from "../ui.js";
import { setQuery } from "../router.js";

const SVG = "http://www.w3.org/2000/svg";
const CAP = 500;
const PAGE = 25;
const PERIODS = [["today", "Today"], ["7d", "7 days"], ["all", "All"]];
const FEATURES = { "assistant.sql": "Question → SQL", "assistant.answer": "Answer summary", "assistant.ingest": "Document ingestion", "assistant.workflow": "Workflow drafting" };
const CALL_FIELDS = ["id", "at", "user_id", "feature", "provider", "model", "input_tokens", "output_tokens", "latency_ms", "status", "error_code", "cost"];

function s(tag, attrs, ...children) {
  const el = document.createElementNS(SVG, tag);
  for (const [k, v] of Object.entries(attrs || {})) if (v !== null && v !== undefined) el.setAttribute(k, v);
  for (const c of children) if (c !== null && c !== undefined) el.append(c instanceof Node ? c : document.createTextNode(String(c)));
  return el;
}

/** Calls cost fractions of a cent: keep enough digits to see them ($0.000312), fewer once they add up. */
function fmtCost(v, currency = "USD") {
  if (v === null || v === undefined || v === "") return "—";
  const n = Number(v);
  const digits = n === 0 ? 2 : n < 0.01 ? 6 : n < 1 ? 4 : 2;
  try { return new Intl.NumberFormat(undefined, { style: "currency", currency, minimumFractionDigits: Math.min(digits, 2), maximumFractionDigits: digits }).format(n); }
  catch { return n.toFixed(digits) + " " + currency; }
}
const fmtPrice = (v, currency) => (v === null || v === undefined ? null : fmtCost(v, currency));

function since(period) {
  if (period === "today") { const d = new Date(); d.setHours(0, 0, 0, 0); return d.toISOString(); }
  if (period === "7d") return new Date(Date.now() - 7 * 86400e3).toISOString();
  return null;
}
const dayKey = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;

function callFields() {
  const hidden = hiddenFields("core.llm_call");
  return CALL_FIELDS.filter((f) => !hidden.has(f)).join(",");
}

async function fetchCalls(from, opts = {}) {
  return get("/core/llm_calls", {
    fields: callFields(), order: "-id", limit: opts.limit || CAP, count: opts.count ? "true" : undefined, cursor: opts.cursor,
    filter: from ? { at: { gte: from } } : undefined,
  });
}

// ------------------------------------------------------------------ page
export async function renderAssistantUsage(main, query) {
  document.title = "AI usage — Sorlean";
  let period = PERIODS.some(([k]) => k === query.p) ? query.p : "7d";
  const isAdmin = permission("core")?.level === "admin";

  const [config, prices] = await Promise.all([
    get("/assistant/config"),
    get("/core/llm_prices", { fields: "model,provider,input_per_mtok,output_per_mtok,currency,source_url,checked_on", limit: 100 }).then((r) => r.data).catch(() => []),
  ]);
  if (!main.isConnected) return;
  const priceOf = new Map(prices.map((p) => [p.model, p]));
  const currencyOf = (model) => priceOf.get(model)?.currency || "USD";

  const seg = h("div", { class: "seg", role: "group", "aria-label": "Period" });
  const kpis = h("div", { class: "grid grid-cols-2 lg:grid-cols-4 gap-3" });
  const breakdown = h("div", { class: "grid grid-cols-1 lg:grid-cols-2 gap-4" });
  const capNote = h("p", { class: "text-xs text-ink-3", hidden: true });
  const chartBox = h("div", { class: "p-4" }, h("div", { class: "skeleton h-40 w-full" }));
  const tbody = h("tbody");
  const more = h("button", { type: "button", class: "btn btn-sm" }, "Load more");
  const moreBar = h("div", { class: "flex justify-center p-3", hidden: true }, more);
  const tableNote = h("p", { class: "px-4 py-6 text-sm text-ink-3 text-center", hidden: true }, "No calls in this period yet. Ask the assistant a question to see it here.");

  clear(main).append(h("div", { class: "px-4 sm:px-6 py-6 space-y-6 animate-fade-in max-w-[1400px]" },
    h("div", { class: "flex flex-wrap items-end gap-3" },
      h("div", { class: "flex-1 min-w-[220px]" },
        h("h1", { class: "text-xl font-semibold tracking-tight flex items-center gap-2" }, icon("gauge", "w-5 h-5 text-accent"), "AI usage"),
        h("p", { class: "text-sm text-ink-3 mt-0.5" }, isAdmin ? "Every language-model call the assistant made in your companies, with tokens and cost."
          : "The language-model calls your assistant questions and document uploads made, with tokens and cost.")),
      seg),
    modelsSection(config, priceOf),
    kpis, capNote, breakdown,
    h("section", { class: "card overflow-hidden" },
      h("div", { class: "flex items-center justify-between px-4 h-11 border-b border-line" },
        h("h2", { class: "text-sm font-semibold" }, "Cost per day"),
        h("span", { class: "text-2xs text-ink-3" }, "Last 14 days")),
      chartBox),
    h("section", { class: "card overflow-hidden" },
      h("div", { class: "flex items-center justify-between px-4 h-11 border-b border-line" },
        h("h2", { class: "text-sm font-semibold" }, "Recent calls"),
        h("span", { class: "text-2xs text-ink-3" }, isAdmin ? "All users" : "Your calls")),
      h("div", { class: "overflow-x-auto scroll-thin" },
        h("table", { class: "tbl" },
          h("thead", {}, h("tr", {}, ["Time", "User", "Feature", "Model", "Tokens in / out", "Latency", "Cost", "Status"].map((t, i) =>
            h("th", { scope: "col", class: i >= 4 && i <= 6 ? "text-right" : "" }, t)))),
          tbody)),
      tableNote,
      moreBar)));

  // user id -> label (your own name; other users' logins for administrators)
  const users = new Map([[state.me.user?.id, state.displayName]]);
  async function resolveUsers(rows) {
    const missing = [...new Set(rows.map((r) => r.user_id).filter((id) => id != null && !users.has(id)))];
    if (!missing.length) return;
    try {
      const res = await get("/core/app_users", { fields: "id,login", filter: { id: { in: missing } }, limit: missing.length });
      for (const u of res.data) users.set(u.id, u.login);
    } catch { /* not readable: show the id */ }
  }
  const userLabel = (id) => (id == null ? "—" : users.get(id) || `#${id}`);

  // ---- period: KPIs + breakdowns from up to 500 rows; recent calls paged by cursor
  let token = 0, cursor = null;
  async function load() {
    const mine = ++token;
    for (const b of seg.children) b.setAttribute("aria-pressed", String(b.dataset.p === period));
    setQuery({ p: period === "7d" ? null : period });
    fill(kpis, [0, 1, 2, 3].map(() => h("div", { class: "card p-4" }, h("div", { class: "skeleton h-4 w-20" }), h("div", { class: "skeleton h-7 w-24 mt-2" }))));
    const from = since(period);
    const [agg, page] = await Promise.all([fetchCalls(from, { count: true }), fetchCalls(from, { limit: PAGE })]);
    await resolveUsers([...agg.data, ...page.data]);
    if (mine !== token || !main.isConnected) return;
    drawKpis(agg);
    clear(tbody); cursor = null;
    appendRows(page);
  }

  function drawKpis(agg) {
    const rows = agg.data, total = agg.total ?? rows.length;
    const sum = (k) => rows.reduce((a, r) => a + (Number(r[k]) || 0), 0);
    const errors = rows.filter((r) => r.status === "error").length;
    const unpriced = rows.filter((r) => r.cost == null && (r.input_tokens != null || r.output_tokens != null)).length;
    const currencies = [...new Set(rows.map((r) => currencyOf(r.model)))];
    const tile = (label, value, sub, ic) => h("div", { class: "card p-4" },
      h("p", { class: "text-xs text-ink-3 flex items-center gap-1.5" }, icon(ic, "w-3.5 h-3.5"), label),
      h("p", { class: "text-2xl font-semibold tracking-tight tabular-nums mt-1 truncate" }, value),
      h("p", { class: "text-xs text-ink-3 mt-0.5 h-4 truncate" }, sub || ""));
    fill(kpis,
      tile("Calls", fmtNumber(total), errors ? `${errors} failed` : "none failed", "bolt"),
      tile("Tokens in", fmtNumber(sum("input_tokens")), "prompt tokens", "upload"),
      tile("Tokens out", fmtNumber(sum("output_tokens")), "completion tokens", "download"),
      tile("Total cost", fmtCost(sum("cost"), currencies.length === 1 ? currencies[0] : "USD"),
        unpriced ? `${unpriced} call${unpriced > 1 ? "s" : ""} without a known price` : "from the published prices", "receipt"));
    capNote.hidden = total <= rows.length;
    capNote.textContent = `500+ calls in this period: the figures above cover the latest ${rows.length} of ${fmtNumber(total)}.`;

    const group = (key, label) => {
      const m = new Map();
      for (const r of rows) {
        const g = m.get(r[key]) || { name: label(r[key]), calls: 0, tokens: 0, cost: 0, currency: currencyOf(r.model) };
        g.calls++; g.tokens += (Number(r.input_tokens) || 0) + (Number(r.output_tokens) || 0); g.cost += Number(r.cost) || 0;
        m.set(r[key], g);
      }
      return [...m.values()].sort((a, b) => b.cost - a.cost || b.calls - a.calls);
    };
    fill(breakdown,
      breakdownCard("Cost by feature", group("feature", (f) => FEATURES[f] || f)),
      breakdownCard("Cost by model", group("model", (m) => m), true));
  }

  function appendRows(page) {
    for (const r of page.data) {
      tbody.append(h("tr", { class: "cursor-default" },
        h("td", { class: "text-ink-2", title: fmtDateTime(r.at) }, fmtDateTime(r.at)),
        h("td", {}, userLabel(r.user_id)),
        h("td", {}, FEATURES[r.feature] || r.feature),
        h("td", { class: "font-mono text-xs", title: `${r.provider} · ${r.model}` }, r.model),
        h("td", { class: "text-right tabular-nums" }, r.input_tokens == null && r.output_tokens == null ? "—" : `${fmtNumber(r.input_tokens ?? 0)} / ${fmtNumber(r.output_tokens ?? 0)}`),
        h("td", { class: "text-right tabular-nums" }, r.latency_ms == null ? "—" : `${fmtNumber(r.latency_ms)} ms`),
        h("td", { class: "text-right tabular-nums" }, fmtCost(r.cost, currencyOf(r.model))),
        h("td", {}, r.status === "ok" ? badge("ok", "badge-green") : h("span", { title: r.error_code || "" }, badge(r.error_code || "error", "badge-red")))));
    }
    cursor = page.next_cursor;
    moreBar.hidden = !cursor;
    tableNote.hidden = tbody.children.length > 0;
  }

  more.addEventListener("click", async () => {
    more.disabled = true;
    try {
      const page = await fetchCalls(since(period), { limit: PAGE, cursor });
      await resolveUsers(page.data);
      appendRows(page);
    } finally { more.disabled = false; }
  });

  for (const [k, label] of PERIODS) {
    seg.append(h("button", { type: "button", "data-p": k, "aria-pressed": String(k === period), onclick: () => { if (period !== k) { period = k; load(); } } }, label));
  }

  // ---- the chart covers the last 14 days whatever the period
  const start = new Date(); start.setHours(0, 0, 0, 0); start.setDate(start.getDate() - 13);
  const daily = fetchCalls(start.toISOString(), { count: true }).then((res) => {
    if (!main.isConnected) return;
    const days = [];
    for (let i = 0; i < 14; i++) { const d = new Date(start); d.setDate(start.getDate() + i); days.push({ key: dayKey(d), date: d, cost: 0, calls: 0 }); }
    const byKey = new Map(days.map((d) => [d.key, d]));
    for (const r of res.data) { const d = byKey.get(dayKey(new Date(r.at))); if (d) { d.cost += Number(r.cost) || 0; d.calls++; } }
    const currencies = [...new Set(res.data.map((r) => currencyOf(r.model)))];
    fill(chartBox, costChart(days, currencies.length === 1 ? currencies[0] : "USD", chartBox.clientWidth - 32),
      (res.total ?? 0) > res.data.length ? h("p", { class: "text-xs text-ink-3 mt-2" }, `500+ calls in 14 days: the chart covers the latest ${res.data.length}.`) : null);
  }).catch((e) => fill(chartBox, h("p", { class: "text-sm text-ink-3" }, e.detail || "Could not load the chart.")));

  await Promise.all([load(), daily]);
}

// ------------------------------------------------------------------ sections
function modelsSection(config, priceOf) {
  const card = (role, purpose, cfg, configured) => {
    const p = cfg.model ? priceOf.get(cfg.model) : null;
    const known = p && p.input_per_mtok != null && p.output_per_mtok != null;
    return h("div", { class: "card p-4 space-y-2 min-w-0" },
      h("div", { class: "flex items-center gap-2" },
        h("span", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 flex-1" }, role),
        configured ? null : badge("not configured", "badge-amber")),
      h("p", { class: "text-sm text-ink-2" }, purpose),
      h("p", { class: "font-mono text-sm break-all" }, cfg.model || "—"),
      h("p", { class: "text-xs text-ink-3" }, "Provider: ", h("span", { class: "text-ink-2" }, p?.provider || cfg.provider)),
      known
        ? h("div", { class: "text-sm space-y-0.5" },
            h("p", { class: "tabular-nums" }, h("span", { class: "text-ink-3" }, "Input "), fmtPrice(p.input_per_mtok, p.currency), h("span", { class: "text-ink-3" }, " / 1M tokens")),
            h("p", { class: "tabular-nums" }, h("span", { class: "text-ink-3" }, "Output "), fmtPrice(p.output_per_mtok, p.currency), h("span", { class: "text-ink-3" }, " / 1M tokens")))
        : badge("price unknown", "badge-gray"),
      p?.source_url ? h("p", { class: "text-xs text-ink-3 flex flex-wrap items-center gap-x-2" },
        h("a", { href: p.source_url, target: "_blank", rel: "noopener noreferrer", class: "inline-flex items-center gap-1 text-accent hover:underline" }, "Price source", icon("external", "w-3 h-3")),
        p.checked_on ? `checked ${fmtDate(p.checked_on)}` : null) : null);
  };
  return h("section", { class: "space-y-2", "aria-label": "Models in use" },
    h("h2", { class: "text-sm font-semibold" }, "Models in use"),
    h("div", { class: "grid grid-cols-1 md:grid-cols-2 gap-3" },
      card("Text", "Turns questions into SQL and writes the answers.", config.text, config.configured?.text),
      card("Vision", "Reads receipts, bills and order confirmations for ingestion.", config.vision, config.configured?.vision)),
    h("p", { class: "text-xs text-ink-3 flex items-center gap-1.5" }, icon("lock", "w-3.5 h-3.5"), "API keys are server-side and never shown."));
}

function breakdownCard(title, groups, mono = false) {
  const max = Math.max(...groups.map((g) => g.cost), 0);
  return h("section", { class: "card overflow-hidden" },
    h("div", { class: "flex items-center px-4 h-11 border-b border-line" }, h("h2", { class: "text-sm font-semibold" }, title)),
    groups.length
      ? h("ul", { class: "divide-y divide-line" }, groups.map((g) => h("li", { class: "px-4 py-2.5 space-y-1.5" },
          h("div", { class: "flex items-baseline gap-3" },
            h("span", { class: "flex-1 min-w-0 truncate text-sm " + (mono ? "font-mono text-xs" : ""), title: g.name }, g.name),
            h("span", { class: "text-xs text-ink-3 tabular-nums whitespace-nowrap" }, `${fmtNumber(g.calls)} call${g.calls === 1 ? "" : "s"} · ${fmtNumber(g.tokens)} tok`),
            h("span", { class: "text-sm font-medium tabular-nums whitespace-nowrap" }, fmtCost(g.cost, g.currency))),
          h("div", { class: "h-1.5 rounded-full bg-muted overflow-hidden" },
            h("div", { class: "h-full rounded-full bg-accent", style: { width: `${max > 0 ? Math.max(2, (g.cost / max) * 100) : 0}%` } })))))
      : h("p", { class: "px-4 py-6 text-sm text-ink-3 text-center" }, "No calls in this period."));
}

/** Vertical bars, one per day; axis and grid in theme tokens so it reads in light and dark. Drawn at the
 *  container's pixel width (1 unit = 1px), so labels stay 11px on a phone and on a wide screen. */
function costChart(days, currency, width) {
  const W = Math.max(280, Math.round(width) || 640), H = 200, L = 64, R = 8, T = 10, B = 26;
  const max = Math.max(...days.map((d) => d.cost), 0);
  const top = max > 0 ? max * 1.15 : 0.001;
  const yOf = (v) => T + (H - T - B) * (1 - v / top);
  const slot = (W - L - R) / days.length, bw = Math.min(28, slot * 0.62);
  const svg = s("svg", { viewBox: `0 0 ${W} ${H}`, role: "img", class: "w-full h-auto", "aria-label": `Cost per day over the last 14 days, highest ${fmtCost(max, currency)}` });
  for (const t of [0, top / 2, top]) {
    svg.append(s("line", { x1: L, x2: W - R, y1: yOf(t), y2: yOf(t), style: "stroke: rgb(var(--line))", "stroke-width": t === 0 ? 1.5 : 1 }));
    svg.append(s("text", { x: L - 8, y: yOf(t) + 4, "text-anchor": "end", "font-size": 11, style: "fill: rgb(var(--ink-3))" }, fmtCost(t, currency)));
  }
  days.forEach((d, i) => {
    const cx = L + slot * i + slot / 2;
    if (d.cost > 0) {
      const y0 = yOf(d.cost);
      svg.append(s("rect", { x: cx - bw / 2, y: y0, width: bw, height: Math.max(1, yOf(0) - y0), rx: 3, style: "fill: var(--series-1)" },
        s("title", {}, `${fmtDate(d.key)}: ${fmtCost(d.cost, currency)} (${d.calls} call${d.calls === 1 ? "" : "s"})`)));
    } else if (d.calls) {
      svg.append(s("rect", { x: cx - bw / 2, y: yOf(0) - 2, width: bw, height: 2, rx: 1, style: "fill: rgb(var(--ink-3))" },
        s("title", {}, `${fmtDate(d.key)}: ${d.calls} call${d.calls === 1 ? "" : "s"}, no known cost`)));
    }
    const every = Math.ceil(44 / slot);   // room for a "Dec 14" label
    if ((days.length - 1 - i) % every === 0) {
      svg.append(s("text", { x: cx, y: H - 8, "text-anchor": "middle", "font-size": 11, style: "fill: rgb(var(--ink-3))" },
        d.date.toLocaleDateString(undefined, { day: "numeric", month: "short" })));
    }
  });
  return svg;
}
