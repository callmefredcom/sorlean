// The API specification page (/api-spec): /openapi.json made readable. The spec's own guide (info.description) as
// prose, then every operation grouped by domain, filterable, each one opening on its parameters, request body,
// responses and a curl line. The JSON is fetched once as text, so "Copy" hands over exactly what the server serves.
// Domains and operations render when opened: 1,478 operations are cheap as data and slow as DOM.
import { applyTheme, currentTheme } from "./state.js";
import { h, icon, fill, toast, copyButton, debounce, fmtBytes } from "./ui.js";
import { renderMarkdown } from "./docs.js";

const main = document.getElementById("main");
const METHODS = ["get", "post", "patch", "put", "delete"];
const METHOD_BADGE = { GET: "badge-blue", POST: "badge-green", PATCH: "badge-amber", PUT: "badge-violet", DELETE: "badge-red" };
const SPEC_URL = location.origin + "/openapi.json";

document.getElementById("theme")?.addEventListener("click", () => applyTheme(currentTheme() === "dark" ? "light" : "dark"));

let doc = null, raw = "", OPS = [];
const DOMAINS = new Map();   // domain name -> {el, refresh, reveal}
const st = { q: "", method: "" };

(async function start() {
  try {
    const r = await fetch("/openapi.json", { headers: { Accept: "application/json" } });
    if (!r.ok) throw new Error(String(r.status));
    raw = await r.text();
    doc = JSON.parse(raw);
  } catch {
    fill(main, h("div", { class: "max-w-xl py-6" },
      h("h1", { class: "text-2xl font-semibold tracking-tight" }, "The API specification could not be loaded"),
      h("p", { class: "mt-2 text-ink-2" }, "Check your connection and reload the page, or open ", h("a", { href: "/openapi.json", class: "text-accent hover:underline" }, "/openapi.json"), " directly.")));
    return;
  }
  OPS = operations();
  draw();
  openFromHash();
})();

// ------------------------------------------------------------------ the spec as data
const refName = (ref) => ref.split("/").pop();
function resolve(x) {
  let n = 0;
  while (x && x.$ref && n++ < 8) x = x.$ref.split("/").slice(1).reduce((o, k) => o?.[k], doc);
  return x || {};
}

function operations() {
  const out = [];
  for (const [path, item] of Object.entries(doc.paths || {})) {
    for (const m of METHODS) {
      const op = item[m];
      if (!op) continue;
      out.push({ method: m.toUpperCase(), path, op, tag: op.tags?.[0] || "other", id: op.operationId || `${m}-${path}`,
        hay: `${m} ${path} ${op.summary || ""} ${op.operationId || ""} ${op["x-sql-function"] || ""}`.toLowerCase(),
        params: [...(item.parameters || []), ...(op.parameters || [])].map(resolve) });
    }
  }
  return out;
}

/** The fields of a request or response schema: allOf merged, $refs followed, read-only fields left out of inputs. */
function fields(schema, input) {
  const props = {}, required = new Set();
  const walk = (s) => {
    s = resolve(s);
    (s.allOf || []).forEach(walk);
    Object.assign(props, s.properties || {});
    (s.required || []).forEach((r) => required.add(r));
  };
  walk(schema);
  return Object.entries(props).filter(([, p]) => !(input && p.readOnly)).map(([name, p]) => ({ name, schema: p, required: required.has(name) }));
}

function typeOf(s) {
  if (!s) return "";
  if (s.$ref) return refName(s.$ref);
  if (s.allOf) return s.allOf.map(typeOf).filter(Boolean).join(" & ");
  const types = [].concat(s.type || []).filter((t) => t !== "null");
  let t = types.join(" | ") || (s.properties ? "object" : "any");
  if (t === "array") t = `${typeOf(s.items) || "any"}[]`;
  if (s.format) t += ` (${s.format})`;
  return t;
}

const matches = (o) => (!st.method || o.method === st.method) && st.q.split(/\s+/).filter(Boolean).every((w) => o.hay.includes(w));
const filtering = () => !!(st.q || st.method);

// ------------------------------------------------------------------ page
function draw() {
  const info = doc.info || {};
  const tags = doc.tags || [];
  const actions = OPS.filter((o) => o.path.includes("/actions/")).length;
  const guide = info.description ? renderMarkdown(info.description, { hrefFor: (slug, a) => `/docs/${slug}` + (a ? `#${a}` : "") }) : null;
  if (guide) guide.el.querySelector("p")?.remove();   // the one-line summary, already said in the intro

  const copyJson = h("button", { type: "button", class: "btn btn-primary", onclick: async () => {
    try { await navigator.clipboard.writeText(raw); toast(`Specification copied (${fmtBytes(raw.length)} of JSON)`); }
    catch { toast("Copying is blocked here: download the file instead", { kind: "error" }); }
  } }, icon("copy", "w-4 h-4"), "Copy JSON");

  const stat = (n, label) => h("div", { class: "card px-4 py-3" },
    h("div", { class: "text-xl font-semibold tabular-nums text-ink" }, n.toLocaleString("en")), h("div", { class: "text-xs text-ink-3" }, label));

  const tocLink = (href, text, extra) => h("a", { href, class: "flex items-center gap-2 py-1 text-sm text-ink-2 hover:text-ink" }, h("span", { class: "truncate" }, text), extra || null);

  fill(main,
    h("div", { class: "max-w-3xl" },
      h("p", { class: "text-xs font-medium uppercase tracking-wide text-accent" }, `OpenAPI ${doc.openapi || "3.1"} · version ${info.version || "?"}`),
      h("h1", { class: "mt-1 text-2xl sm:text-3xl font-semibold tracking-tight" }, info.title || "API specification"),
      h("p", { class: "mt-3 text-ink-2 leading-7" },
        "This is the contract of the SORlean REST API: every table you may read or write, and every business action (confirm an order, post an invoice, validate a transfer). ",
        "It is generated from the PostgreSQL catalog: tables become resources, ", h("code", { class: "font-mono text-sm" }, "CHECK"), " lists become enums, foreign keys become references, column comments become descriptions and SQL functions marked ",
        h("code", { class: "font-mono text-sm" }, "@action"), " become operations. Schema and API cannot drift apart."),
      h("p", { class: "mt-3 text-ink-2 leading-7" },
        "The browser app is built from this file, and so can your integrations and AI agents. Give an agent the address below and it knows everything the API can do. Reading the specification needs no API key; calling the API does."),
      h("div", { class: "mt-5 flex flex-wrap gap-2" }, copyJson,
        h("a", { href: "/openapi.json", download: "sorlean-openapi.json", class: "btn" }, icon("download", "w-4 h-4"), "Download JSON"),
        h("a", { href: "/openapi.yaml", download: "sorlean-openapi.yaml", class: "btn" }, icon("download", "w-4 h-4"), "Download YAML"),
        h("a", { href: "/app/api", class: "btn btn-ghost" }, icon("code", "w-4 h-4"), "Open the playground")),
      h("div", { class: "mt-4 flex items-center gap-2 rounded-lg border border-line bg-subtle px-3 py-2 text-sm min-w-0" },
        h("span", { class: "badge badge-blue font-mono shrink-0" }, "GET"),
        h("code", { class: "font-mono text-ink truncate" }, SPEC_URL), copyButton(SPEC_URL, { title: "Copy the address" })),
      h("p", { class: "mt-2 text-xs text-ink-3" }, `Base URL for calls: ${location.origin} (every path also works under /api/v1). Send your key as Authorization: Bearer <key>.`)),

    h("div", { class: "mt-8 grid grid-cols-2 sm:grid-cols-5 gap-3" },
      stat(Object.keys(doc.paths || {}).length, "Paths"), stat(OPS.length, "Operations"), stat(actions, "Actions"),
      stat(Object.keys(doc.components?.schemas || {}).length, "Schemas"), stat(tags.length, "Domains")),

    h("div", { class: "mt-10 grid lg:grid-cols-[220px_minmax(0,1fr)] gap-10" },
      h("aside", { class: "hidden lg:block" }, h("nav", { class: "sticky top-20 max-h-[calc(100vh-6rem)] overflow-y-auto scroll-thin pr-2", "aria-label": "On this page" },
        guide ? [h("p", { class: "text-2xs font-semibold uppercase tracking-wide text-ink-3 mb-1" }, "Guide"),
          guide.headings.filter((x) => x.level === 2).map((x) => tocLink("#" + x.id, x.text))] : null,
        h("p", { class: "text-2xs font-semibold uppercase tracking-wide text-ink-3 mt-5 mb-1" }, "Domains"),
        tags.map((t) => tocLink("#domain-" + t.name, t.name, h("span", { class: "ml-auto text-2xs text-ink-3 tabular-nums" }, OPS.filter((o) => o.tag === t.name).length))),
        h("p", { class: "text-2xs font-semibold uppercase tracking-wide text-ink-3 mt-5 mb-1" }, "More"),
        tocLink("#raw", "Raw JSON"))),
      h("div", { class: "min-w-0" },
        guide ? h("section", { "aria-label": "Guide", class: "-mt-11" }, guide.el) : null,
        endpoints(tags),
        rawSection())));
}

// ------------------------------------------------------------------ endpoints, by domain
function endpoints(tags) {
  const filter = h("input", { type: "search", class: "input pl-8", placeholder: "Filter by path, summary or operationId…", "aria-label": "Filter operations" });
  const method = h("select", { class: "input w-auto", "aria-label": "Method" }, h("option", { value: "" }, "All methods"), METHODS.map((m) => h("option", { value: m.toUpperCase() }, m.toUpperCase())));
  const status = h("p", { class: "text-xs text-ink-3", "aria-live": "polite" });
  const empty = h("p", { class: "hidden py-8 text-center text-sm text-ink-3" }, "No operation matches. Try fewer words.");
  const domains = tags.map((t) => domainSection(t));
  const known = new Set(tags.map((t) => t.name));
  if (OPS.some((o) => !known.has(o.tag))) domains.push(domainSection({ name: "other", description: "Operations without a domain." }));

  const apply = () => {
    let total = 0;
    domains.forEach((d) => { total += d.refresh(); });
    status.textContent = filtering() ? `${total.toLocaleString("en")} of ${OPS.length.toLocaleString("en")} operations` : "";
    empty.classList.toggle("hidden", total > 0);
  };
  filter.addEventListener("input", debounce(() => { st.q = filter.value.trim().toLowerCase(); apply(); }, 150));
  method.addEventListener("change", () => { st.method = method.value; apply(); });

  return h("section", { id: "endpoints", class: "scroll-mt-24", "aria-labelledby": "endpoints-h" },
    h("h2", { id: "endpoints-h", class: "text-xl font-semibold tracking-tight mt-11 mb-1 pt-1 border-t border-line text-ink" }, "Endpoints"),
    h("p", { class: "text-[15px] leading-7 text-ink-2 mb-4" }, "Every operation, grouped by domain. Open one for its parameters, request body, responses and a curl line to start from."),
    h("div", { class: "sticky top-14 z-10 -mx-1 px-1 py-2 bg-bg/95 backdrop-blur flex flex-wrap items-center gap-2" },
      h("div", { class: "relative flex-1 min-w-[200px]" }, h("span", { class: "absolute left-2.5 top-2 text-ink-3" }, icon("search", "w-4 h-4")), filter),
      method, status),
    h("div", { class: "mt-2 space-y-2" }, domains.map((d) => d.el)), empty);
}

function domainSection(tag) {
  const all = OPS.filter((o) => o.tag === tag.name);
  const count = h("span", { class: "badge badge-gray tabular-nums" }, String(all.length));
  const list = h("div", { class: "border-t border-line divide-y divide-line" });
  let drawn = false;
  const el = h("details", { id: "domain-" + tag.name, class: "card scroll-mt-28 group/domain" },
    h("summary", { class: "flex items-start gap-3 px-4 py-3 cursor-pointer select-none list-none [&::-webkit-details-marker]:hidden" },
      icon("chevronRight", "w-4 h-4 mt-0.5 text-ink-3 transition-transform group-open/domain:rotate-90"),
      h("div", { class: "min-w-0 flex-1" }, h("div", { class: "font-semibold text-ink font-mono text-sm" }, tag.name),
        tag.description ? h("div", { class: "text-sm text-ink-3 mt-0.5" }, tag.description) : null),
      count),
    list);
  const render = () => { fill(list, all.filter(matches).map(opRow)); drawn = true; };
  el.addEventListener("toggle", () => { if (el.open && !drawn) render(); });
  const section = {
    el,
    refresh() {
      const n = all.filter(matches).length;
      count.textContent = filtering() ? `${n} / ${all.length}` : String(all.length);
      el.classList.toggle("hidden", n === 0);
      drawn = false;
      if (filtering() && n) el.open = true;
      if (el.open) render();
      return n;
    },
    reveal() { el.open = true; if (!drawn) render(); },
  };
  DOMAINS.set(tag.name, section);
  return section;
}

function methodBadge(method) {
  return h("span", { class: `badge ${METHOD_BADGE[method] || "badge-gray"} w-14 justify-center font-mono shrink-0` }, method);
}

function opRow(o) {
  const body = h("div", { class: "px-4 pb-4 pt-1 sm:pl-[5.25rem]" });
  let drawn = false;
  const el = h("details", { id: "op-" + o.id, class: "group/op scroll-mt-28" },
    h("summary", { class: "flex flex-wrap sm:flex-nowrap items-center gap-x-3 gap-y-1 px-4 py-2 cursor-pointer list-none [&::-webkit-details-marker]:hidden hover:bg-subtle/60" },
      methodBadge(o.method),
      h("code", { class: "font-mono text-[13px] text-ink break-all sm:break-normal sm:whitespace-nowrap" }, o.path),
      h("span", { class: "text-sm text-ink-3 sm:ml-auto sm:text-right sm:truncate min-w-0 basis-full sm:basis-auto" }, (o.op.summary || "").replace(/…$/, ""))),
    body);
  el.addEventListener("toggle", () => {
    if (el.open && !drawn) { fill(body, opDetail(o)); drawn = true; }
    if (el.open) history.replaceState(null, "", "#op-" + o.id);
  });
  return el;
}

// ------------------------------------------------------------------ one operation
const inlineCode = (s) => String(s).split(/(`[^`]+`)/).map((p, i) => (i % 2 ? h("code", { class: "font-mono text-[0.9em] px-1 rounded bg-subtle border border-line text-ink" }, p.slice(1, -1)) : p));
const prose = (text) => String(text || "").split(/\n\s*\n/).filter((s) => s.trim()).map((s) => h("p", { class: "text-sm leading-6 text-ink-2" }, inlineCode(s.replace(/\n/g, " ").trim())));
const heading = (text) => h("h4", { class: "text-2xs font-semibold uppercase tracking-wide text-ink-3 mt-5 mb-2" }, text);

function fieldTable(rows, withIn) {
  return h("div", { class: "overflow-x-auto scroll-thin rounded-lg border border-line" }, h("table", { class: "w-full text-sm" },
    h("thead", { class: "bg-subtle" }, h("tr", {}, ["Name", withIn ? "In" : null, "Type", "Description"].filter(Boolean).map((c) => h("th", { scope: "col", class: "text-left font-semibold text-ink px-3 py-1.5 whitespace-nowrap" }, c)))),
    h("tbody", { class: "divide-y divide-line" }, rows.map((r) => {
      const s = r.schema || resolve(r.content?.["application/json"]?.schema) || {};
      const enums = s.enum || s.items?.enum;
      return h("tr", {},
        h("td", { class: "px-3 py-1.5 align-top whitespace-nowrap" }, h("code", { class: "font-mono text-[13px] text-ink" }, r.name), r.required ? h("span", { class: "text-rose-600 ml-0.5", title: "Required" }, "*") : null),
        withIn ? h("td", { class: "px-3 py-1.5 align-top text-ink-3" }, r.in) : null,
        h("td", { class: "px-3 py-1.5 align-top whitespace-nowrap font-mono text-xs text-ink-2" }, r.content ? "JSON" : typeOf(s)),
        h("td", { class: "px-3 py-1.5 align-top text-ink-2 leading-6 min-w-[240px]" },
          inlineCode(r.description || s.description || ""),
          s["x-references"] ? h("span", { class: "block text-xs text-ink-3" }, "References ", h("code", { class: "font-mono" }, s["x-references"])) : null,
          enums ? h("span", { class: "flex flex-wrap gap-1 mt-1" }, enums.map((v) => h("span", { class: "badge badge-gray font-mono" }, String(v)))) : null));
    }))));
}

function example(s) {
  if (s.enum) return s.enum[0];
  const t = [].concat(s.type || []).find((x) => x !== "null");
  return { integer: 1, number: 1, boolean: true, array: [], object: {} }[t] ?? (s.format === "date" ? "2026-01-31" : "…");
}

function curl(o, bodyFields) {
  const path = o.path.replace(/\{(\w+)\}/g, "1");
  const lines = [`curl${o.method === "GET" ? "" : " -X " + o.method} "${location.origin}${path}"`, `  -H "Authorization: Bearer $KEY"`];
  if (o.op.requestBody?.content?.["application/json"]) {
    const req = Object.fromEntries(bodyFields.filter((f) => f.required).map((f) => [f.name, example(resolve(f.schema))]));
    lines.push(`  -H "Content-Type: application/json"`, `  -d '${JSON.stringify(req)}'`);
  }
  return lines.join(" \\\n");
}

function opDetail(o) {
  const op = o.op;
  const reqSchema = op.requestBody?.content?.["application/json"]?.schema;
  const bodyFields = reqSchema ? fields(reqSchema, true) : [];
  const params = o.params.filter((p) => p.in !== "header" || p.name !== "Authorization");
  const when = op["x-when"] && Object.entries(op["x-when"]).map(([k, v]) => `${k} is ${[].concat(v).join(" or ")}`).join(", ");
  const cmd = curl(o, bodyFields);
  const playground = `/app/api?method=${o.method}&path=${encodeURIComponent(o.path)}`;

  return [
    h("div", { class: "space-y-2" }, prose(op.description)),
    h("div", { class: "mt-3 flex flex-wrap items-center gap-1.5" },
      h("span", { class: "badge badge-gray font-mono" }, o.id, copyButton(o.id, { title: "Copy the operationId" })),
      op["x-sql-function"] ? h("span", { class: "badge badge-violet font-mono", title: "The SQL function behind this action" }, icon("database", "w-3 h-3"), op["x-sql-function"]) : null,
      op["x-read-only"] === true ? h("span", { class: "badge badge-blue" }, "Reads only") : op["x-read-only"] === false ? h("span", { class: "badge badge-amber" }, "Changes data") : null,
      when ? h("span", { class: "badge badge-gray" }, "Allowed when " + when) : null),
    params.length ? [heading("Parameters"), fieldTable(params, true)] : null,
    reqSchema ? [heading("Request body" + (reqSchema.$ref ? ` · ${refName(reqSchema.$ref)}` : "")),
      bodyFields.length ? fieldTable(bodyFields, false) : h("p", { class: "text-sm text-ink-3" }, typeOf(reqSchema))] : null,
    heading("Responses"),
    h("ul", { class: "space-y-1" }, Object.entries(op.responses || {}).map(([code, r]) => {
      const res = resolve(r), schema = res.content?.["application/json"]?.schema || res.content?.["application/problem+json"]?.schema;
      const ok = code.startsWith("2");
      return h("li", { class: "flex items-baseline gap-2 text-sm" },
        h("span", { class: `badge ${ok ? "badge-green" : code.startsWith("4") ? "badge-amber" : "badge-gray"} font-mono w-10 justify-center shrink-0` }, code),
        h("span", { class: "text-ink-2" }, inlineCode(res.description || "")),
        ok && schema ? h("code", { class: "font-mono text-xs text-ink-3" }, typeOf(schema)) : null);
    })),
    heading("Try it"),
    h("div", { class: "relative" },
      h("pre", { class: "rounded-lg border border-line bg-subtle pl-4 pr-24 py-3 overflow-x-auto scroll-thin text-[12.5px] leading-6 font-mono text-ink", tabindex: "0" }, h("code", {}, cmd)),
      h("div", { class: "absolute top-2 right-2" }, copyButton(cmd, { label: "Copy", title: "Copy the curl command" }))),
    h("div", { class: "mt-3 flex flex-wrap gap-2" },
      h("a", { href: playground, class: "btn btn-sm" }, icon("play", "w-3.5 h-3.5"), "Open in the playground"),
      h("span", { class: "text-xs text-ink-3 self-center" }, "The playground runs it as you, once signed in to the demo.")),
  ];
}

// ------------------------------------------------------------------ raw JSON, on request
function rawSection() {
  const host = h("div", { class: "border-t border-line" });
  let drawn = false;
  const el = h("details", { class: "card group/raw" },
    h("summary", { class: "flex items-center gap-3 px-4 py-3 cursor-pointer select-none list-none [&::-webkit-details-marker]:hidden" },
      icon("chevronRight", "w-4 h-4 text-ink-3 transition-transform group-open/raw:rotate-90"),
      h("span", { class: "font-medium text-ink text-sm" }, "Show the raw JSON"),
      h("span", { class: "ml-auto text-xs text-ink-3" }, fmtBytes(raw.length))),
    host);
  el.addEventListener("toggle", () => {
    if (!el.open || drawn) return;
    drawn = true;
    fill(host, h("pre", { class: "max-h-[70vh] overflow-auto scroll-thin p-4 text-[12px] leading-5 font-mono text-ink-2", tabindex: "0" }, JSON.stringify(doc, null, 2)));
  });
  return h("section", { id: "raw", class: "scroll-mt-24", "aria-labelledby": "raw-h" },
    h("h2", { id: "raw-h", class: "text-xl font-semibold tracking-tight mt-11 mb-1 pt-1 border-t border-line text-ink" }, "Raw JSON"),
    h("p", { class: "text-[15px] leading-7 text-ink-2 mb-4" }, "The same document your tools read. Copy or download it from the top of the page; it is here to look something up without leaving."),
    el);
}

// ------------------------------------------------------------------ deep links (#op-<operationId>, #domain-<name>)
function openFromHash() {
  const id = decodeURIComponent(location.hash.slice(1));
  const o = id.startsWith("op-") && OPS.find((x) => "op-" + x.id === id);
  const domain = DOMAINS.get(o ? o.tag : id.replace(/^domain-/, ""));
  if (!o && !(domain && id.startsWith("domain-"))) return;
  domain.reveal();
  const target = document.getElementById(id);
  if (target && o) target.open = true;
  target?.scrollIntoView({ block: "start" });
}
