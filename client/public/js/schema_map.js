// Schema map: every table and view of the default schema on one pannable, zoomable canvas, grouped by domain, with
// tooltips, relation highlighting, a details panel and a full-screen mode. Built only from the public /openapi.json
// (tables are the list endpoints, relations the x-references of their columns), so it works in the app and on /docs.
import { h, icon, fill } from "./ui.js";

const SVGNS = "http://www.w3.org/2000/svg";
const s = (tag, attrs = {}, ...children) => {
  const el = document.createElementNS(SVGNS, tag);
  for (const [k, v] of Object.entries(attrs)) if (v !== null && v !== undefined && v !== false) el.setAttribute(k, v);
  for (const c of children.flat()) if (c !== null && c !== undefined) el.append(c instanceof Node ? c : document.createTextNode(String(c)));
  return el;
};

const DOMAIN_COLORS = ["#6366F1", "#0EA5E9", "#14B8A6", "#22C55E", "#84CC16", "#EAB308", "#F97316", "#EF4444",
  "#EC4899", "#A855F7", "#8B5CF6", "#06B6D4", "#10B981", "#F59E0B"];
const NODE_W = 190, NODE_H = 30, GAP_X = 14, GAP_Y = 10, PAD = 18, HEAD = 40, CLUSTER_GAP = 70;

let modelP = null;
/** {domains: [{name, description, color, tables}], tables: Map(entity -> table)} from /openapi.json. */
export function loadSchemaModel() {
  return (modelP ??= fetch("/openapi.json").then((r) => { if (!r.ok) throw new Error("The API contract could not be loaded."); return r.json(); }).then((doc) => {
    const schemas = doc.components?.schemas || {};
    const tables = new Map();
    for (const [path, item] of Object.entries(doc.paths || {})) {
      const parts = path.split("/").filter(Boolean);
      if (parts.length !== 2 || !item.get) continue;
      const ref = item.get.responses?.["200"]?.content?.["application/json"]?.schema?.properties?.data?.items?.$ref;
      const sc = ref ? schemas[ref.split("/").pop()] : null;
      if (!sc) continue;
      const m = /of ([a-z_]+\.[a-z_0-9]+) rows/.exec(item.get.description || "");
      const entity = m ? m[1] : `${parts[0]}.${parts[1]}`;
      const columns = Object.entries(sc.properties || {}).map(([name, p]) => {
        let type = Array.isArray(p.type) ? p.type.find((t) => t !== "null") : p.type;
        if (p.format && p.format !== "int64") type = p.format;
        if (type === "array") type = `${p.items?.type || "value"}[]`;
        return { name, type: type || "json", ref: p["x-references"] || null, enum: p.enum || null, readOnly: !!p.readOnly, description: p.description || "" };
      });
      tables.set(entity, {
        entity, domain: parts[0], name: entity.split(".")[1], path,
        description: sc.description || "", columns,
        view: !item.post && !doc.paths[`${path}/{id}`]?.patch && !doc.paths[`${path}/{id}`]?.delete,
        refs: [...new Set(columns.map((c) => c.ref).filter((r) => r && r !== entity))], refBy: [],
      });
    }
    for (const t of tables.values()) for (const r of t.refs) tables.get(r)?.refBy.push(t.entity);
    const order = (doc.tags || []).map((x) => x.name);
    const domains = order.filter((d) => [...tables.values()].some((t) => t.domain === d)).map((name, i) => ({
      name, description: (doc.tags || []).find((x) => x.name === name)?.description || "", color: DOMAIN_COLORS[i % DOMAIN_COLORS.length],
      tables: [...tables.values()].filter((t) => t.domain === name).sort((a, b) => a.name.localeCompare(b.name)),
    }));
    return { domains, tables };
  }).catch((e) => { modelP = null; throw e; }));
}

// clusters: a grid of cards per domain; clusters packed on shelves (largest first) into a roughly 16:10 canvas
function layout(model, aspect = 1.7) {
  const boxes = model.domains.map((d) => {
    const n = d.tables.length, cols = Math.max(2, Math.min(6, Math.ceil(Math.sqrt(n / 1.6))));
    const rows = Math.ceil(n / cols);
    return { d, cols, w: PAD * 2 + cols * NODE_W + (cols - 1) * GAP_X, h: HEAD + PAD + rows * NODE_H + (rows - 1) * GAP_Y + PAD };
  });
  const area = boxes.reduce((a, b) => a + (b.w + CLUSTER_GAP) * (b.h + CLUSTER_GAP), 0);
  const maxW = Math.max(Math.sqrt(area * Math.max(1, Math.min(aspect, 3.4))), Math.max(...boxes.map((b) => b.w)));
  const sorted = [...boxes].sort((a, b) => b.h - a.h);
  let x = 0, y = 0, rowH = 0;
  for (const b of sorted) {
    if (x > 0 && x + b.w > maxW) { x = 0; y += rowH + CLUSTER_GAP; rowH = 0; }
    b.x = x; b.y = y; x += b.w + CLUSTER_GAP; rowH = Math.max(rowH, b.h);
  }
  const pos = new Map();
  for (const b of boxes) b.d.tables.forEach((t, i) => {
    const c = i % b.cols, r = Math.floor(i / b.cols);
    pos.set(t.entity, { x: b.x + PAD + c * (NODE_W + GAP_X), y: b.y + HEAD + r * (NODE_H + GAP_Y), color: b.d.color });
  });
  const width = Math.max(...boxes.map((b) => b.x + b.w)), height = Math.max(...boxes.map((b) => b.y + b.h));
  return { boxes, pos, width, height };
}

const firstSentence = (t) => { const m = /^(.{20,220}?[.!?])(\s|$)/.exec(t || ""); return m ? m[1] : (t || "").slice(0, 220); };
const clip = (t, n) => (t.length > n ? t.slice(0, n - 1) + "…" : t);

/**
 * Mount the map in `host`. opts: {height (inline px, default 600), openHref(entity) -> link to a fuller page or null,
 * title}. Returns {destroy}.
 */
export async function mountSchemaMap(host, opts = {}) {
  const model = await loadSchemaModel();
  const height = opts.height || 600;
  const L = layout(model, 1.35 * (host.getBoundingClientRect().width || 1000) / Math.max(200, height - 110));   // fill the frame (shelves waste some width)
  let k = 1, tx = 0, ty = 0, pinned = null, hovered = null, showAll = false, full = false;

  // ---- svg scene
  const edgesG = s("g", { "stroke-linecap": "round" });
  const hotEdgesG = s("g", { "stroke-linecap": "round" });
  const clustersG = s("g"), nodesG = s("g"), farG = s("g", { "pointer-events": "none" });
  const scene = s("g", {}, clustersG, edgesG, hotEdgesG, nodesG, farG);
  const svg = s("svg", { class: "absolute inset-0 w-full h-full select-none touch-none cursor-grab", role: "img",
    "aria-label": `Map of the Sorlean schema: ${model.tables.size} tables and views in ${model.domains.length} domains` }, scene);

  for (const b of L.boxes) {
    clustersG.append(s("g", { "data-domain": b.d.name },
      s("rect", { x: b.x, y: b.y, width: b.w, height: b.h, rx: 16, fill: b.d.color, "fill-opacity": 0.07, stroke: b.d.color, "stroke-opacity": 0.35 }),
      s("text", { x: b.x + PAD, y: b.y + 26, "font-size": 15, "font-weight": 650, fill: b.d.color }, b.d.name),
      s("text", { x: b.x + b.w - PAD, y: b.y + 26, "font-size": 12, "text-anchor": "end", style: "fill: rgb(var(--ink-3))" }, `${b.d.tables.length} tables`)));
    // zoomed out: one big readable name per domain over its faded cards
    const size = Math.min(64, b.w / Math.max(6, b.d.name.length) * 1.5);
    farG.append(s("text", { x: b.x + b.w / 2, y: b.y + b.h / 2 + size * 0.35, "font-size": size, "font-weight": 700, "text-anchor": "middle", fill: b.d.color,
      style: "paint-order: stroke; stroke: rgb(var(--bg)); stroke-width: 6px" }, b.d.name),
      s("text", { x: b.x + b.w / 2, y: b.y + b.h / 2 + size * 0.35 + 34, "font-size": 22, "text-anchor": "middle", style: "fill: rgb(var(--ink-2)); paint-order: stroke; stroke: rgb(var(--bg)); stroke-width: 5px" }, `${b.d.tables.length} tables`));
  }
  const edgePath = (a, b) => {
    const pa = L.pos.get(a), pb = L.pos.get(b);
    if (!pa || !pb) return null;
    const x1 = pa.x + NODE_W / 2, y1 = pa.y + NODE_H / 2, x2 = pb.x + NODE_W / 2, y2 = pb.y + NODE_H / 2;
    const dx = (x2 - x1) * 0.5;
    return `M${x1} ${y1} C${x1 + dx} ${y1 + (y2 - y1) * 0.1} ${x2 - dx} ${y2 - (y2 - y1) * 0.1} ${x2} ${y2}`;
  };
  const allEdges = [];
  for (const t of model.tables.values()) for (const r of t.refs) { const d = edgePath(t.entity, r); if (d) allEdges.push(s("path", { d, fill: "none", stroke: "currentColor", "stroke-width": 1, class: "text-ink-3", "stroke-opacity": 0.18 })); }

  const nodeEls = new Map();
  for (const t of model.tables.values()) {
    const p = L.pos.get(t.entity);
    const g = s("g", { "data-entity": t.entity, class: "cursor-pointer", tabindex: "0", role: "button", "aria-label": `${t.entity}: ${firstSentence(t.description)}` },
      s("rect", { x: p.x, y: p.y, width: NODE_W, height: NODE_H, rx: 7, style: "fill: rgb(var(--surface))", stroke: p.color, "stroke-opacity": 0.55, "stroke-width": 1, "stroke-dasharray": t.view ? "4 3" : null }),
      s("rect", { x: p.x, y: p.y, width: 4, height: NODE_H, rx: 2, fill: p.color }),
      s("text", { x: p.x + 12, y: p.y + 19.5, "font-size": 12, "font-family": "ui-monospace, SFMono-Regular, Menlo, monospace", style: "fill: rgb(var(--ink))" }, clip(t.name, 21)),
      s("text", { x: p.x + NODE_W - 8, y: p.y + 19.5, "font-size": 10.5, "text-anchor": "end", style: "fill: rgb(var(--ink-3))" }, String(t.columns.length)));
    nodeEls.set(t.entity, g);
    nodesG.append(g);
  }

  // ---- chrome: toolbar, tooltip, details panel
  const tip = h("div", { class: "pointer-events-none absolute z-20 max-w-[320px] rounded-lg border border-line bg-surface shadow-pop px-3 py-2.5 text-xs", hidden: true, role: "tooltip" });
  const panel = h("aside", { class: "absolute top-14 right-3 bottom-3 z-20 w-[300px] max-w-[calc(100%-1.5rem)] rounded-xl border border-line bg-surface shadow-pop flex flex-col overflow-hidden", hidden: true, "aria-label": "Table details" });
  const search = h("input", { type: "search", class: "input h-8 text-xs w-44 sm:w-56", placeholder: "Find a table…", "aria-label": "Find a table on the map", list: "" });
  const results = h("ul", { class: "absolute top-full mt-1 left-0 w-72 max-h-72 overflow-y-auto scroll-thin rounded-lg border border-line bg-surface shadow-pop py-1 z-30", hidden: true, role: "listbox" });
  const btn = (ic, label, fn) => h("button", { type: "button", class: "btn btn-sm btn-icon", "aria-label": label, title: label, onclick: fn }, icon(ic, "w-3.5 h-3.5"));
  const relBtn = h("button", { type: "button", class: "btn btn-sm", "aria-pressed": "false", onclick: () => { showAll = !showAll; relBtn.setAttribute("aria-pressed", String(showAll)); relBtn.classList.toggle("bg-accent-soft", showAll); drawEdges(); } }, "All relations");
  const fullBtn = h("button", { type: "button", class: "btn btn-sm", onclick: () => setFull(!full) }, icon("columns", "w-3.5 h-3.5"), h("span", {}, "Full screen"));
  const zoomLabel = h("span", { class: "text-2xs text-ink-3 tabular-nums w-10 text-center" });
  const legend = h("div", { class: "flex flex-nowrap gap-1" }, model.domains.map((d) => h("button", {
    type: "button", class: "inline-flex items-center gap-1.5 rounded-full border border-line bg-surface/90 px-2 py-0.5 text-2xs text-ink-2 hover:text-ink hover:border-line-strong",
    title: d.description || d.name, onclick: () => focusBox(L.boxes.find((b) => b.d === d)),
  }, h("span", { class: "w-2 h-2 rounded-full", style: `background:${d.color}` }), d.name)));

  const toolbar = h("div", { class: "absolute top-3 left-3 right-3 z-20 flex flex-wrap items-center gap-2" },
    h("div", { class: "relative" }, search, results),
    h("div", { class: "flex items-center gap-1 rounded-lg border border-line bg-surface/90 p-0.5" },
      btn("plus", "Zoom in", () => zoomAt(1.25)), zoomLabel, btn("x", "Zoom out", () => zoomAt(0.8)), btn("grid", "Fit everything", fit)),
    relBtn,
    h("span", { class: "flex-1" }),
    fullBtn);
  const footer = h("div", { class: "absolute left-3 bottom-3 z-10 right-3 pointer-events-none flex items-end gap-3" },
    h("div", { class: "pointer-events-auto min-w-0 overflow-x-auto scroll-thin pb-0.5" }, legend),
    h("p", { class: "hidden md:block ml-auto shrink-0 text-2xs text-ink-3 bg-surface/80 rounded px-2 py-1" }, "Drag to pan · scroll or pinch to zoom · click a table for details · Esc to close"));
  // the minus icon: reuse "x" would be confusing; draw a dash instead
  toolbar.querySelector('[aria-label="Zoom out"]').replaceChildren(h("span", { class: "block w-3 h-px bg-current", "aria-hidden": "true" }));

  const stage = h("div", { class: "absolute inset-0 overflow-hidden bg-bg", style: "background-image: radial-gradient(rgb(var(--line)) 1px, transparent 1px); background-size: 22px 22px" }, svg);
  const frame = h("div", { class: "relative rounded-xl border border-line overflow-hidden", style: `height:${height}px`, tabindex: "0", "aria-label": "Schema map (use arrow keys to pan, + and - to zoom)" },
    stage, toolbar, footer, tip, panel);
  fill(host, frame);

  // ---- view transform
  const apply = () => {
    scene.setAttribute("transform", `translate(${tx} ${ty}) scale(${k})`);
    zoomLabel.textContent = `${Math.round(k * 100)}%`;
    const far = k < 0.5 && !(pinned || hovered);
    farG.style.display = far ? "" : "none";
    nodesG.style.opacity = far ? "0.35" : "";
  };
  function fit() {
    const r = stage.getBoundingClientRect();
    k = Math.min((r.width - 40) / L.width, (r.height - 120) / L.height);
    k = Math.max(0.12, Math.min(k, 1.4));
    tx = (r.width - L.width * k) / 2; ty = 56 + (r.height - 100 - L.height * k) / 2;
    apply();
  }
  function zoomAt(f, cx, cy) {
    const r = stage.getBoundingClientRect();
    cx ??= r.width / 2; cy ??= r.height / 2;
    const nk = Math.max(0.1, Math.min(3, k * f));
    tx = cx - ((cx - tx) * nk) / k; ty = cy - ((cy - ty) * nk) / k; k = nk;
    apply();
  }
  function focusRect(x, y, w, hh, maxK = 1.2) {
    const r = stage.getBoundingClientRect();
    k = Math.max(0.2, Math.min(maxK, Math.min((r.width - 80) / w, (r.height - 160) / hh)));
    tx = r.width / 2 - (x + w / 2) * k; ty = r.height / 2 + 10 - (y + hh / 2) * k;
    scene.style.transition = "transform .35s ease"; apply(); setTimeout(() => { scene.style.transition = ""; }, 380);
  }
  const focusBox = (b) => b && focusRect(b.x, b.y, b.w, b.h, 1.1);
  const focusTable = (entity) => { const p = L.pos.get(entity); if (p) focusRect(p.x - 160, p.y - 120, NODE_W + 320, NODE_H + 240, 1.3); };

  // pan and pinch with pointer events; wheel zooms at the cursor
  const pointers = new Map();
  let drag = null, pinch = null, moved = false, downOn = null;
  svg.addEventListener("pointerdown", (e) => {
    downOn = e.target.closest?.("[data-entity]")?.dataset.entity || null;   // capture retargets later events to the svg
    pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    svg.setPointerCapture(e.pointerId);
    moved = false;
    if (pointers.size === 1) { drag = { x: e.clientX, y: e.clientY, tx, ty }; svg.classList.replace("cursor-grab", "cursor-grabbing"); }
    if (pointers.size === 2) { const [a, b] = [...pointers.values()]; pinch = { d: Math.hypot(a.x - b.x, a.y - b.y), k }; drag = null; }
  });
  svg.addEventListener("pointermove", (e) => {
    if (pointers.has(e.pointerId)) pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    if (pinch && pointers.size === 2) {
      const [a, b] = [...pointers.values()], r = stage.getBoundingClientRect();
      const d = Math.hypot(a.x - b.x, a.y - b.y);
      zoomAt((pinch.k * d) / pinch.d / k, (a.x + b.x) / 2 - r.left, (a.y + b.y) / 2 - r.top);
      moved = true;
      return;
    }
    if (drag) {
      const dx = e.clientX - drag.x, dy = e.clientY - drag.y;
      if (Math.abs(dx) + Math.abs(dy) > 3) moved = true;
      tx = drag.tx + dx; ty = drag.ty + dy; apply();
      tip.hidden = true;
      return;
    }
    hover(e);
  });
  const up = (e) => { pointers.delete(e.pointerId); if (pointers.size < 2) pinch = null; if (!pointers.size) { drag = null; svg.classList.replace("cursor-grabbing", "cursor-grab"); } };
  svg.addEventListener("pointerup", (e) => { const wasTap = !moved && pointers.size === 1; up(e); if (wasTap && e.button === 0) pin(downOn); });
  svg.addEventListener("pointercancel", up);
  svg.addEventListener("pointerleave", () => { if (!drag) { tip.hidden = true; setHover(null); } });
  stage.addEventListener("wheel", (e) => {
    e.preventDefault();
    const r = stage.getBoundingClientRect();
    if (e.ctrlKey || e.metaKey || Math.abs(e.deltaY) >= Math.abs(e.deltaX)) zoomAt(Math.exp(-e.deltaY * (e.ctrlKey ? 0.01 : 0.0022)), e.clientX - r.left, e.clientY - r.top);
    else { tx -= e.deltaX; apply(); }
  }, { passive: false });
  svg.addEventListener("keydown", (e) => {
    const g = e.target.closest?.("[data-entity]");
    if (g && (e.key === "Enter" || e.key === " ")) { e.preventDefault(); pin(g.dataset.entity); focusTable(g.dataset.entity); }
  });
  svg.addEventListener("focusin", (e) => { const g = e.target.closest?.("[data-entity]"); if (g) setHover(g.dataset.entity); });
  frame.addEventListener("keydown", (e) => {
    if (e.target === search) return;
    const step = 60;
    if (e.key === "Escape") { if (pinned) pin(null); else if (full) setFull(false); else return; e.preventDefault(); }
    else if (e.key === "+" || e.key === "=") zoomAt(1.2);
    else if (e.key === "-") zoomAt(1 / 1.2);
    else if (e.key === "0") fit();
    else if (e.key === "ArrowLeft") { tx += step; apply(); }
    else if (e.key === "ArrowRight") { tx -= step; apply(); }
    else if (e.key === "ArrowUp" && !e.target.closest?.("[data-entity]")) { ty += step; apply(); }
    else if (e.key === "ArrowDown" && !e.target.closest?.("[data-entity]")) { ty -= step; apply(); }
    else return;
    e.preventDefault();
  });

  // ---- hover, relations, tooltip
  function setHover(entity) {
    if (hovered === entity) return;
    hovered = entity;
    drawEdges();
    apply();
  }
  function hover(e) {
    const g = e.target.closest?.("[data-entity]");
    const entity = g ? g.dataset.entity : null;
    setHover(entity);
    if (!entity) { tip.hidden = true; return; }
    const t = model.tables.get(entity), r = frame.getBoundingClientRect();
    fill(tip,
      h("div", { class: "flex items-center gap-1.5 mb-1" },
        h("span", { class: "w-2 h-2 rounded-full shrink-0", style: `background:${L.pos.get(entity).color}` }),
        h("span", { class: "font-mono font-semibold text-ink text-[12.5px] break-all" }, t.entity),
        t.view ? h("span", { class: "badge badge-gray" }, "read-only") : null),
      t.description ? h("p", { class: "text-ink-2 leading-5" }, firstSentence(t.description)) : null,
      h("p", { class: "mt-1.5 text-ink-3" }, `${t.columns.length} columns`,
        t.refs.length ? ` · references ${t.refs.length}` : "", t.refBy.length ? ` · referenced by ${t.refBy.length}` : ""),
      t.refs.length ? h("p", { class: "mt-1 text-ink-3 break-words" }, "→ ", h("span", { class: "font-mono" }, clip(t.refs.join(", "), 160))) : null,
      h("p", { class: "mt-1.5 text-2xs text-ink-3" }, "Click for columns"));
    tip.hidden = false;
    const x = e.clientX - r.left + 14, y = e.clientY - r.top + 14;
    tip.style.left = `${Math.min(x, r.width - 330)}px`;
    tip.style.top = `${Math.min(y, r.height - tip.offsetHeight - 8)}px`;
  }
  function drawEdges() {
    const focus = pinned || hovered;
    edgesG.replaceChildren(...(showAll ? allEdges : []));
    edgesG.setAttribute("opacity", focus ? 0.35 : 1);
    hotEdgesG.replaceChildren();
    for (const [entity, g] of nodeEls) g.setAttribute("opacity", 1);
    if (!focus) return;
    const t = model.tables.get(focus);
    const near = new Set([focus, ...t.refs, ...t.refBy]);
    for (const [entity, g] of nodeEls) g.setAttribute("opacity", near.has(entity) ? 1 : 0.28);
    for (const r of t.refs) { const d = edgePath(focus, r); if (d) hotEdgesG.append(s("path", { d, fill: "none", stroke: "#6366F1", "stroke-width": 2, "stroke-opacity": 0.85 })); }
    for (const r of t.refBy) { const d = edgePath(r, focus); if (d) hotEdgesG.append(s("path", { d, fill: "none", stroke: "#F97316", "stroke-width": 1.6, "stroke-opacity": 0.75, "stroke-dasharray": "5 4" })); }
    nodesG.append(nodeEls.get(focus));   // on top
  }

  // ---- pinned details panel
  function pin(entity) {
    pinned = entity;
    tip.hidden = true;
    drawEdges();
    apply();
    if (!entity) { panel.hidden = true; return; }
    const t = model.tables.get(entity), color = L.pos.get(entity).color;
    const jump = (e2) => h("button", { type: "button", class: "font-mono text-accent hover:underline text-left break-all", onclick: () => { pin(e2); focusTable(e2); } }, e2);
    const href = opts.openHref?.(entity);
    fill(panel,
      h("div", { class: "px-3 pt-3 pb-2 border-b border-line" },
        h("div", { class: "flex items-start gap-2" },
          h("span", { class: "mt-1.5 w-2.5 h-2.5 rounded-full shrink-0", style: `background:${color}` }),
          h("div", { class: "flex-1 min-w-0" },
            h("p", { class: "font-mono font-semibold text-ink break-all" }, t.entity),
            h("p", { class: "text-2xs text-ink-3" }, `${t.domain} · ${t.columns.length} columns${t.view ? " · read-only" : ""}`)),
          h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Close details", onclick: () => pin(null) }, icon("x", "w-3.5 h-3.5"))),
        t.description ? h("p", { class: "mt-2 text-xs text-ink-2 leading-5" }, t.description) : null,
        href ? h("a", { href, class: "mt-2 inline-flex items-center gap-1 text-xs text-accent hover:underline" }, "Open in the schema explorer", icon("chevronRight", "w-3 h-3")) : null),
      h("div", { class: "flex-1 overflow-y-auto scroll-thin px-3 py-2 text-xs" },
        h("table", { class: "w-full" }, h("tbody", {}, t.columns.map((c) => h("tr", { class: "align-top" },
          h("td", { class: "py-1 pr-2 font-mono text-ink break-all", title: c.description }, c.name),
          h("td", { class: "py-1 text-ink-3 text-right" }, c.ref ? jump(c.ref) : c.enum ? h("span", { title: c.enum.join(", ") }, "enum") : c.type))))),
        t.refBy.length ? h("div", { class: "mt-3 pt-2 border-t border-line" },
          h("p", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 mb-1" }, `Referenced by ${t.refBy.length}`),
          h("div", { class: "flex flex-col gap-0.5" }, t.refBy.map(jump))) : null));
    panel.hidden = false;
  }

  // ---- search
  let sel = -1, matches = [];
  const runSearch = () => {
    const q = search.value.trim().toLowerCase();
    matches = q ? [...model.tables.values()].filter((t) => t.entity.includes(q) || t.description.toLowerCase().includes(q))
      .sort((a, b) => (a.name.startsWith(q) ? 0 : a.entity.includes(q) ? 1 : 2) - (b.name.startsWith(q) ? 0 : b.entity.includes(q) ? 1 : 2) || a.entity.localeCompare(b.entity)).slice(0, 12) : [];
    sel = matches.length ? 0 : -1;
    fill(results, matches.length ? matches.map((t, i) => h("li", {
      role: "option", "aria-selected": String(i === sel), class: "px-3 py-1.5 cursor-pointer text-xs aria-selected:bg-accent-soft hover:bg-subtle",
      onmousedown: (e) => { e.preventDefault(); choose(t.entity); },
    }, h("span", { class: "font-mono text-ink" }, t.entity), h("span", { class: "block text-ink-3 truncate" }, firstSentence(t.description))))
      : q ? h("li", { class: "px-3 py-2 text-xs text-ink-3" }, "No table matches.") : null);
    results.hidden = !q;
  };
  const choose = (entity) => { results.hidden = true; search.value = entity; pin(entity); focusTable(entity); };
  search.addEventListener("input", runSearch);
  search.addEventListener("blur", () => setTimeout(() => { results.hidden = true; }, 120));
  search.addEventListener("keydown", (e) => {
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault(); if (!matches.length) return;
      sel = (sel + (e.key === "ArrowDown" ? 1 : -1) + matches.length) % matches.length;
      [...results.children].forEach((li, i) => li.setAttribute("aria-selected", String(i === sel)));
    } else if (e.key === "Enter" && matches[sel]) { e.preventDefault(); choose(matches[sel].entity); }
    else if (e.key === "Escape") { results.hidden = true; }
  });

  // ---- full screen (an overlay over the page; Esc or Minimize returns)
  const placeholder = h("div", { style: `height:${height}px` });
  let watch = null;
  function setFull(on) {
    clearInterval(watch);
    if (on) watch = setInterval(() => { if (!placeholder.isConnected) { setFull(false); frame.remove(); } }, 800);   // page left while full screen
    full = on;
    if (on) {
      frame.after(placeholder);
      document.body.append(frame);
      frame.className = "fixed inset-0 z-[85] overflow-hidden bg-bg";
      frame.style.height = "";
      document.documentElement.style.overflow = "hidden";
    } else {
      placeholder.replaceWith(frame);
      frame.className = "relative rounded-xl border border-line overflow-hidden";
      frame.style.height = `${height}px`;
      document.documentElement.style.overflow = "";
    }
    fill(fullBtn, icon("columns", "w-3.5 h-3.5"), h("span", {}, on ? "Minimize" : "Full screen"));
    fullBtn.setAttribute("aria-label", on ? "Minimize the map" : "Show the map full screen");
    requestAnimationFrame(fit);
    frame.focus({ preventScroll: true });
  }

  const ro = new ResizeObserver(() => { if (!scene.getAttribute("transform")) fit(); });
  ro.observe(stage);
  requestAnimationFrame(fit);
  drawEdges();
  return {
    destroy() { ro.disconnect(); if (full) setFull(false); frame.remove(); },
    focus: (entity) => { pin(entity); focusTable(entity); },
  };
}
