// The landing page's hero tour: a browser window playing four short scenes, from the schema to the screens people use.
// Pure DOM and CSS (no video, no images): each scene is drawn on a 560 × 380 stage that is scaled to the column, so it
// stays sharp and readable on a phone. Scenes advance on their own (pausable, and never when the visitor prefers reduced
// motion); the tabs under the window jump to one.
import { h, icon } from "./ui.js";
import { STATS } from "./stats.js";

const W = 560, H = 380;
const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

// ---------------------------------------------------------------- scene 1: the schema
const DOMAINS = [
  { key: "core", x: 16, y: 44, w: 168, tone: "indigo", tables: ["party", "company", "app_user", "country", "currency"] },
  { key: "accounting", x: 196, y: 44, w: 168, tone: "amber", tables: ["journal_entry", "journal_line", "tax", "account"] },
  { key: "sales", x: 376, y: 44, w: 168, tone: "lime", tables: ["sales_order", "sales_order_line", "quote_template"] },
  { key: "inventory", x: 16, y: 214, w: 168, tone: "orange", tables: ["transfer", "movement", "stock_level", "location"] },
  { key: "mfg", x: 196, y: 214, w: 168, tone: "rose", tables: ["production_order", "work_order", "work_center"] },
  { key: "pos", x: 376, y: 214, w: 168, tone: "sky", tables: ["sale", "session", "register"] },
];
const TONE = {
  indigo: "border-indigo-300/80 bg-indigo-50/80 dark:border-indigo-400/30 dark:bg-indigo-400/10 text-indigo-700 dark:text-indigo-300",
  amber: "border-amber-300/80 bg-amber-50/80 dark:border-amber-400/30 dark:bg-amber-400/10 text-amber-700 dark:text-amber-300",
  lime: "border-lime-300/80 bg-lime-50/80 dark:border-lime-400/30 dark:bg-lime-400/10 text-lime-700 dark:text-lime-300",
  orange: "border-orange-300/80 bg-orange-50/80 dark:border-orange-400/30 dark:bg-orange-400/10 text-orange-700 dark:text-orange-300",
  rose: "border-rose-300/80 bg-rose-50/80 dark:border-rose-400/30 dark:bg-rose-400/10 text-rose-700 dark:text-rose-300",
  sky: "border-sky-300/80 bg-sky-50/80 dark:border-sky-400/30 dark:bg-sky-400/10 text-sky-700 dark:text-sky-300",
};
const ROW = 22, HEAD = 22;
const tablePos = (d, i) => ({ x: d.x + 8, y: d.y + HEAD + 6 + i * ROW, w: d.w - 16 });
// the tables core.party is referenced by, one per domain
const LINKS = [["accounting", "journal_entry"], ["sales", "sales_order"], ["inventory", "transfer"], ["mfg", "production_order"], ["pos", "sale"]];

function schemaScene() {
  const party = tablePos(DOMAINS[0], 0);
  const from = { x: party.x + party.w, y: party.y + 8 };
  const svgNS = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(svgNS, "svg");
  svg.setAttribute("viewBox", `0 0 ${W} ${H}`); svg.setAttribute("class", "absolute inset-0 w-full h-full pointer-events-none"); svg.setAttribute("aria-hidden", "true");
  const paths = LINKS.map(([dk, tk]) => {
    const d = DOMAINS.find((x) => x.key === dk), t = tablePos(d, d.tables.indexOf(tk));
    const to = { x: t.x, y: t.y + 8 };
    const p = document.createElementNS(svgNS, "path");
    const mx = (from.x + to.x) / 2;
    p.setAttribute("d", `M${from.x} ${from.y} C ${mx} ${from.y}, ${mx} ${to.y}, ${to.x} ${to.y}`);
    p.setAttribute("class", "hero-link stroke-orange-400 dark:stroke-orange-300"); p.setAttribute("fill", "none"); p.setAttribute("stroke-width", "1.4");
    p.setAttribute("stroke-dasharray", "4 3");
    svg.append(p);
    return p;
  });
  const boxes = DOMAINS.map((d) => h("div", { class: `absolute rounded-lg border ${TONE[d.tone]}`, style: `left:${d.x}px;top:${d.y}px;width:${d.w}px;height:${HEAD + 12 + d.tables.length * ROW}px` },
    h("div", { class: "flex items-center justify-between px-2 h-[22px] text-[10px] font-semibold" }, h("span", {}, d.key), h("span", { class: "opacity-70 font-normal" }, `${STATS.domain_tables[d.key]} tables`)),
    ...d.tables.map((t, i) => h("div", { class: "hero-table absolute flex items-center justify-between rounded border border-line bg-surface px-1.5 text-[9.5px] font-mono text-ink-2",
      "data-key": `${d.key}.${t}`, style: `left:8px;top:${HEAD + 6 + i * ROW}px;width:${d.w - 16}px;height:16px` }, h("span", { class: "truncate" }, t), h("span", { class: "text-ink-3" }, String(STATS.table_columns[`${d.key}.${t}`]))))));
  const tip = h("div", { class: "hero-tip absolute rounded-xl border border-line bg-surface shadow-pop px-3.5 py-3 w-[250px]", style: "left:150px;top:118px" },
    h("div", { class: "flex items-center gap-2 font-mono text-[12px] font-semibold text-ink" }, h("span", { class: "w-2 h-2 rounded-full bg-indigo-500" }), "core.party"),
    h("p", { class: "mt-1.5 text-[11px] leading-snug text-ink-2" }, "Any legal or natural person the business deals with: customers, suppliers, contacts."),
    h("p", { class: "mt-1.5 text-[10.5px] text-ink-3" }, `${STATS.table_columns["core.party"]} columns · referenced by ${STATS.party_refs} tables`));
  const head = h("div", { class: "absolute left-4 right-4 top-2.5 flex items-center gap-2 text-[11px] text-ink-3" },
    h("span", { class: "font-semibold text-ink" }, "Schema"), `${STATS.tables} tables · ${STATS.domains} domains · row-level security on every one`);
  const stage = h("div", { class: "absolute inset-0" }, head, ...boxes, svg, tip);
  return {
    url: "sorlean.com/app/schema", el: stage,
    steps: [
      [0, () => { stage.classList.remove("is-on"); paths.forEach((p) => p.classList.remove("is-drawn")); }],
      [400, () => stage.querySelector('[data-key="core.party"]').classList.add("is-hot")],
      [700, () => paths.forEach((p, i) => setTimeout(() => p.classList.add("is-drawn"), i * 180))],
      [1900, () => LINKS.forEach(([d, t]) => stage.querySelector(`[data-key="${d}.${t}"]`).classList.add("is-hot"))],
      [2400, () => stage.classList.add("is-on")],
    ],
    reset: () => { stage.classList.remove("is-on"); paths.forEach((p) => p.classList.remove("is-drawn")); stage.querySelectorAll(".is-hot").forEach((x) => x.classList.remove("is-hot")); },
  };
}

// ---------------------------------------------------------------- scene 2: a quotation confirmed
function salesScene() {
  const badge = h("span", { class: "hero-badge inline-flex items-center gap-1 h-5 px-2 rounded text-[10px] font-semibold ring-1 ring-inset bg-sky-50 text-sky-700 ring-sky-200 dark:bg-sky-400/10 dark:text-sky-300 dark:ring-sky-400/20" }, "Quotation");
  const btn = h("span", { class: "hero-btn inline-flex items-center h-7 px-3 rounded-md bg-accent text-accent-ink text-[11px] font-semibold" }, "Confirm");
  const line = (p, q, u, t) => h("div", { class: "grid grid-cols-[1fr_40px_70px_70px] gap-2 px-3 py-1.5 border-t border-line text-[11px]" },
    h("span", { class: "text-ink truncate" }, p), h("span", { class: "text-right tabular-nums text-ink-2" }, q), h("span", { class: "text-right tabular-nums text-ink-2" }, u), h("span", { class: "text-right tabular-nums font-medium text-ink" }, t));
  const toast = h("div", { class: "hero-toast absolute right-4 bottom-4 flex items-center gap-2 rounded-lg border border-line bg-surface shadow-pop px-3 py-2 text-[11px] text-ink" },
    h("span", { class: "w-4 h-4 rounded-full bg-emerald-500 text-white grid place-items-center text-[9px]" }, "✓"), "Confirmed · stock reserved, delivery created");
  const tl = h("div", { class: "space-y-2" },
    h("div", { class: "hero-tl-new flex gap-2 text-[10.5px]" }, h("span", { class: "mt-1 w-1.5 h-1.5 rounded-full bg-emerald-500 shrink-0" }), h("span", { class: "text-ink-2" }, h("b", { class: "text-ink font-medium" }, "Delivery ANT/OUT/00112"), " reserved 3 items")),
    h("div", { class: "flex gap-2 text-[10.5px]" }, h("span", { class: "mt-1 w-1.5 h-1.5 rounded-full bg-zinc-400 shrink-0" }), h("span", { class: "text-ink-3" }, "Maria sent the quotation · 2 days ago")),
    h("div", { class: "flex gap-2 text-[10.5px]" }, h("span", { class: "mt-1 w-1.5 h-1.5 rounded-full bg-zinc-400 shrink-0" }), h("span", { class: "text-ink-3" }, "Quotation created · 3 days ago")));
  const cursor = cursorEl();
  const stage = h("div", { class: "absolute inset-0 p-4" },
    h("div", { class: "text-[10px] text-ink-3" }, "Quotations & Orders › SO1042"),
    h("div", { class: "mt-1 flex items-center gap-2.5" }, h("span", { class: "text-[17px] font-semibold tracking-tight text-ink" }, "SO1042"), badge, h("span", { class: "flex-1" }), btn),
    h("div", { class: "mt-3 grid grid-cols-[1fr_168px] gap-3" },
      h("div", { class: "rounded-lg border border-line bg-surface overflow-hidden" },
        h("div", { class: "px-3 py-2 text-[11px] text-ink-2" }, h("span", { class: "text-ink-3" }, "Customer "), "Brugge Hospitality Group"),
        h("div", { class: "grid grid-cols-[1fr_40px_70px_70px] gap-2 px-3 py-1.5 bg-subtle/70 text-[9px] uppercase tracking-wide font-semibold text-ink-3" }, h("span", {}, "Product"), h("span", { class: "text-right" }, "Qty"), h("span", { class: "text-right" }, "Price"), h("span", { class: "text-right" }, "Total")),
        line("Lounge Sofa 3-Seater", "2", "€1,890", "€3,780"), line("Webcam Full HD", "1", "€89", "€89"), line("Acoustic Wall Panel", "6", "€145", "€870"),
        h("div", { class: "flex justify-between px-3 py-2 border-t border-line text-[11px]" }, h("span", { class: "text-ink-3" }, "Total, VAT included"), h("span", { class: "font-semibold text-ink tabular-nums" }, "€5,734.19"))),
      h("div", { class: "rounded-lg border border-line bg-surface p-3" }, h("div", { class: "text-[9px] uppercase tracking-wide font-semibold text-ink-3 mb-2" }, "Timeline"), tl)),
    toast, cursor);
  return {
    url: "sorlean.com/app/r/sales/sales_orders/1042", el: stage,
    steps: [
      [0, () => moveCursor(cursor, 300, 300)],
      [500, () => moveCursor(cursor, 520, 40)],
      [1500, () => { cursor.classList.add("is-click"); btn.classList.add("is-pressed"); }],
      [1750, () => { btn.classList.remove("is-pressed"); btn.textContent = "Create invoice"; badge.textContent = "Confirmed"; badge.className = badge.className.replace(/bg-sky-50 text-sky-700 ring-sky-200 dark:bg-sky-400\/10 dark:text-sky-300 dark:ring-sky-400\/20/, "bg-emerald-50 text-emerald-700 ring-emerald-200 dark:bg-emerald-400/10 dark:text-emerald-300 dark:ring-emerald-400/20"); badge.classList.add("is-pop"); stage.classList.add("is-on"); }],
      [2100, () => cursor.classList.remove("is-click")],
      [2600, () => moveCursor(cursor, 420, 330)],
    ],
    reset: () => { stage.classList.remove("is-on"); btn.textContent = "Confirm"; badge.textContent = "Quotation"; badge.className = badge.className.replace(/bg-emerald-50 text-emerald-700 ring-emerald-200 dark:bg-emerald-400\/10 dark:text-emerald-300 dark:ring-emerald-400\/20/, "bg-sky-50 text-sky-700 ring-sky-200 dark:bg-sky-400/10 dark:text-sky-300 dark:ring-sky-400/20"); badge.classList.remove("is-pop"); },
  };
}

// ---------------------------------------------------------------- scene 3: the plant floor
function floorScene() {
  const STATE = {
    run: ["Running", "bg-emerald-500", "border-emerald-300/80 dark:border-emerald-400/25 bg-emerald-50/70 dark:bg-emerald-400/[0.07]", "text-emerald-700 dark:text-emerald-300"],
    down: ["Down", "bg-rose-500", "border-rose-300 dark:border-rose-400/40 bg-rose-50 dark:bg-rose-500/[0.12] hero-alarm", "text-rose-700 dark:text-rose-300"],
    plan: ["Planned", "bg-amber-500", "border-amber-300/80 dark:border-amber-400/30 bg-amber-50/70 dark:bg-amber-400/[0.08]", "text-amber-700 dark:text-amber-300"],
    idle: ["Idle", "bg-zinc-400", "border-line bg-surface", "text-ink-3"],
  };
  const timers = [];
  const tile = (code, name, st, secs, detail, oee) => {
    const [label, dot, tone, text] = STATE[st];
    const t = h("span", { class: `text-[19px] leading-tight font-semibold tabular-nums tracking-tight ${st === "down" ? text : "text-ink"}` });
    if (secs !== null) timers.push([t, secs]); else t.textContent = "—";
    return h("div", { class: `relative rounded-lg border ${tone} px-2 pt-2 pb-1.5 overflow-hidden` },
      h("span", { class: `absolute inset-x-0 top-0 h-[3px] ${dot}` }),
      h("div", { class: "flex items-center gap-1 text-[9.5px] min-w-0" }, h("span", { class: "font-mono font-semibold text-ink-2 px-1 rounded bg-surface ring-1 ring-line shrink-0" }, code),
        h("span", { class: "font-semibold text-ink truncate" }, name), h("span", { class: "flex-1" }), h("span", { class: `w-1.5 h-1.5 rounded-full shrink-0 ${dot}` }), h("span", { class: `font-semibold uppercase text-[8px] shrink-0 ${text}` }, label)),
      h("div", { class: "flex items-baseline justify-between gap-1" }, t, oee ? h("span", { class: `text-[9.5px] font-semibold tabular-nums ${oee >= 85 ? "text-emerald-600 dark:text-emerald-400" : oee >= 70 ? "text-amber-600 dark:text-amber-400" : "text-rose-600 dark:text-rose-400"}` }, `OEE ${oee}%`) : null),
      h("div", { class: `text-[9.5px] truncate ${st === "run" ? "text-ink-2" : text}` }, detail));
  };
  const count = (n, label, dot) => h("div", { class: "flex items-center gap-2 rounded-lg border border-line bg-surface px-2.5 py-1.5" }, h("span", { class: `w-2 h-2 rounded-full ${dot}` }), h("span", { class: "text-[9.5px] text-ink-2 flex-1" }, label), h("span", { class: "text-[15px] font-semibold tabular-nums text-ink" }, n));
  const stage = h("div", { class: "absolute inset-0 p-4" },
    h("div", { class: "flex items-baseline gap-2" }, h("span", { class: "text-[15px] font-semibold text-ink" }, "Plant floor"), h("span", { class: "inline-flex items-center gap-1 text-[10px] text-ink-3" }, h("span", { class: "w-1.5 h-1.5 rounded-full bg-emerald-500 hero-ping" }), "Live"),
      h("span", { class: "flex-1" }), h("span", { class: "text-[10px] text-ink-3" }, "Antwerp plant · Morning shift")),
    h("div", { class: "mt-2 grid grid-cols-4 gap-2" }, count("2", "Down", "bg-rose-500"), count("1", "Planned", "bg-amber-500"), count("2", "Running", "bg-emerald-500"), count("1", "Idle", "bg-zinc-400")),
    h("div", { class: "mt-3 text-[10px] font-semibold text-ink" }, "Booth line ", h("span", { class: "font-normal text-ink-3" }, "· flow →")),
    h("div", { class: "mt-1.5 grid grid-cols-3 gap-2" }, tile("ASM", "Assembly line", "run", 3340, "Frame assembly · 1 operator", 100), tile("UPH", "Upholstery", "plan", 1540, "Sewing machine service", 92), tile("PCK", "Packing station", "down", 2140, "Breakdown · label printer", 61)),
    h("div", { class: "mt-3 text-[10px] font-semibold text-ink" }, "Panel line"),
    h("div", { class: "mt-1.5 grid grid-cols-3 gap-2" }, tile("CNC", "CNC router", "down", 760, "Changeover to oak", 86), tile("EDG", "Edge bander", "run", 610, "Edge banding · 2 operators", 94), tile("RPR", "Repair bench", "idle", null, "Waiting for work", 0)));
  let tick = null;
  const draw = (add = 0) => timers.forEach(([el, s]) => { const v = s + add; el.textContent = `${Math.floor(v / 60)}:${String(v % 60).padStart(2, "0")}`; });
  draw();
  return {
    url: "sorlean.com/app/floor", el: stage,
    steps: [[0, () => { let n = 0; clearInterval(tick); tick = setInterval(() => draw(++n), 1000); }]],
    reset: () => { clearInterval(tick); draw(); },
  };
}

// ---------------------------------------------------------------- scene 4: the till
function tillScene() {
  const ITEMS = [["Coffee Beans Arabica 1 kg", 29.65, "bg-emerald-100 text-emerald-700 dark:bg-emerald-400/15 dark:text-emerald-300"], ["Biscuit Assortment", 47.19, "bg-emerald-100 text-emerald-700 dark:bg-emerald-400/15 dark:text-emerald-300"],
    ["A4 Copy Paper (5 reams)", 33.28, "bg-amber-100 text-amber-800 dark:bg-amber-400/15 dark:text-amber-300"], ["Ballpoint Pens (50)", 17.55, "bg-amber-100 text-amber-800 dark:bg-amber-400/15 dark:text-amber-300"],
    ["Notebook A5 Dotted", 8.35, "bg-amber-100 text-amber-800 dark:bg-amber-400/15 dark:text-amber-300"], ["Oat Drink Barista (12)", 36.18, "bg-emerald-100 text-emerald-700 dark:bg-emerald-400/15 dark:text-emerald-300"]];
  const eur = (v) => "€" + v.toFixed(2);
  const ini = (n) => n.split(/\s+/).slice(0, 2).map((w) => w[0]).join("").toUpperCase();
  const tiles = ITEMS.map(([n, p, tint]) => h("div", { class: "hero-tile rounded-lg border border-line bg-surface overflow-hidden" },
    h("div", { class: `h-8 grid place-items-center text-[12px] font-semibold ${tint}` }, ini(n)),
    h("div", { class: "px-1.5 py-1" }, h("div", { class: "text-[9.5px] leading-tight text-ink truncate" }, n), h("div", { class: "text-[10.5px] font-semibold tabular-nums text-ink" }, eur(p)))));
  const lines = h("div", { class: "flex-1 space-y-1 p-2" });
  const total = h("span", { class: "text-[18px] font-semibold tabular-nums tracking-tight text-ink" }, eur(0));
  const charge = h("span", { class: "hero-charge block text-center rounded-lg bg-accent text-accent-ink text-[12px] font-semibold py-2" }, "Charge €0.00");
  const paidTotal = h("div", { class: "text-[22px] font-semibold tabular-nums text-ink" });
  const paidChange = h("div", { class: "mt-1 inline-block rounded-md bg-emerald-50 dark:bg-emerald-500/10 px-2 py-0.5 text-[11px] font-semibold text-emerald-700 dark:text-emerald-300" });
  const paidHow = h("div", { class: "mt-2 text-[11px] text-ink-3" });
  const done = h("div", { class: "hero-paid absolute inset-0 grid place-items-center bg-bg/50" },
    h("div", { class: "text-center rounded-2xl border border-line bg-surface shadow-pop px-8 py-5" }, h("div", { class: "mx-auto w-12 h-12 rounded-full bg-emerald-500 text-white grid place-items-center text-[22px] hero-pop" }, "✓"),
      paidHow, paidTotal, paidChange));
  const cursor = cursorEl();
  const stage = h("div", { class: "absolute inset-0 flex" },
    h("div", { class: "flex-1 p-3 space-y-2" },
      h("div", { class: "h-7 rounded-md border border-line bg-surface flex items-center gap-1.5 px-2 text-[10px] text-ink-3" }, h("span", { class: "font-mono tracking-[-1px]" }, "||||"), "Search or scan a barcode", h("span", { class: "flex-1" }), h("span", { class: "rounded border border-line px-1.5 py-px text-ink-2" }, "Scan")),
      h("div", { class: "flex gap-1.5 text-[9.5px]" }, ...["All", "Coffee & tea", "Office supplies"].map((c, i) => h("span", { class: `rounded-full px-2 py-0.5 border ${i ? "border-line text-ink-2" : "bg-ink text-bg border-ink"}` }, c))),
      h("div", { class: "grid grid-cols-3 gap-1.5" }, tiles)),
    h("div", { class: "w-[180px] border-l border-line bg-surface flex flex-col" },
      h("div", { class: "px-2.5 py-2 border-b border-line text-[11px] font-semibold text-ink" }, "Ticket"), lines,
      h("div", { class: "border-t border-line p-2.5 space-y-2 bg-subtle/50" }, h("div", { class: "flex items-baseline justify-between" }, h("span", { class: "text-[10.5px] font-semibold text-ink" }, "Total"), total), charge)),
    done, cursor);
  const ticket = new Map(); let sum = 0;
  const tap = (i) => {
    const [n, p] = ITEMS[i];
    tiles[i].classList.remove("is-bump"); void tiles[i].offsetWidth; tiles[i].classList.add("is-bump");
    ticket.set(n, (ticket.get(n) || 0) + 1); sum += p;
    lines.replaceChildren(...[...ticket].map(([name, q]) => h("div", { class: "hero-line flex items-center gap-1.5 text-[10px]" }, h("span", { class: "rounded bg-muted px-1 font-semibold tabular-nums text-ink" }, `${q}×`), h("span", { class: "flex-1 truncate text-ink" }, name),
      h("span", { class: "tabular-nums text-ink-2" }, eur(q * ITEMS.find((x) => x[0] === name)[1])))));
    total.textContent = eur(sum); charge.textContent = `Charge ${eur(sum)}`;
  };
  const at = (i) => ({ x: 69 + (i % 3) * 121, y: 104 + Math.floor(i / 3) * 70 });
  const go = (i) => moveCursor(cursor, at(i).x, at(i).y);
  return {
    url: "sorlean.com/app/pos/till", el: stage,
    steps: [
      [0, () => moveCursor(cursor, 200, 320)], [300, () => go(0)], [900, () => { cursor.classList.add("is-click"); tap(0); }], [1100, () => cursor.classList.remove("is-click")],
      [1400, () => go(2)], [2000, () => { cursor.classList.add("is-click"); tap(2); }], [2200, () => cursor.classList.remove("is-click")],
      [2450, () => { cursor.classList.add("is-click"); tap(2); }], [2650, () => cursor.classList.remove("is-click")],
      [2900, () => go(3)], [3500, () => { cursor.classList.add("is-click"); tap(3); }], [3700, () => cursor.classList.remove("is-click")],
      [4000, () => moveCursor(cursor, 470, 350)], [4600, () => { cursor.classList.add("is-click"); charge.classList.add("is-pressed"); }],
      [4850, () => {
        cursor.classList.remove("is-click"); charge.classList.remove("is-pressed");
        const given = Math.ceil((sum + 0.01) / 10) * 10;   // the note the customer hands over
        paidHow.textContent = `POS1/00031 · Cash ${eur(given)}`; paidTotal.textContent = eur(sum); paidChange.textContent = `Change to give ${eur(given - sum)}`;
        stage.classList.add("is-on");
      }],
    ],
    reset: () => { stage.classList.remove("is-on"); ticket.clear(); sum = 0; lines.replaceChildren(); total.textContent = eur(0); charge.textContent = "Charge €0.00"; },
  };
}

function cursorEl() {
  const NS = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(NS, "svg"); svg.setAttribute("viewBox", "0 0 24 24"); svg.setAttribute("width", "20"); svg.setAttribute("height", "20");
  const p = document.createElementNS(NS, "path"); p.setAttribute("d", "M4 2l14 9-6.5 1.5L15 20l-3 1.5-3.5-7.5L4 18z"); p.setAttribute("fill", "#111"); p.setAttribute("stroke", "#fff"); p.setAttribute("stroke-width", "1.5");
  svg.append(p);
  return h("div", { class: "hero-cursor absolute left-0 top-0 z-10", "aria-hidden": "true" }, h("span", { class: "hero-ripple" }), svg);
}
const moveCursor = (c, x, y) => { c.style.transform = `translate(${x}px, ${y}px)`; };

// ---------------------------------------------------------------- the tour
const SCENES = [
  { make: schemaScene, tab: "Schema", title: "One PostgreSQL schema holds the business", text: "Every table, relation, rule and permission lives in the database: the API and every screen are generated from it." },
  { make: salesScene, tab: "Sales", title: "Screens call the database's own actions", text: "Confirming an order runs one SQL function that checks credit, reserves stock and records the event: the same call an agent makes." },
  { make: floorScene, tab: "Plant floor", title: "Live views for the shop floor", text: "Stations, stops and today's OEE, straight from a view in the schema, for a wall screen or a phone." },
  { make: tillScene, tab: "Till", title: "A till that runs on a phone", text: "Tap or scan products, take cash or card, give change: the database prices the ticket and posts the day." },
];
const DURATION = 6500;

export function mountHeroTour(host) {
  const scenes = SCENES.map((s) => ({ ...s, ...s.make() }));
  let current = 0, timers = [], cycle = null, playing = !reduce;
  const url = h("span", { class: "truncate" });
  const stage = h("div", { class: "absolute left-0 top-0 origin-top-left", style: `width:${W}px;height:${H}px` }, scenes.map((s) => {
    s.el.classList.add("hero-scene"); s.el.setAttribute("aria-hidden", "true"); return s.el;
  }));
  const viewport = h("div", { class: "relative overflow-hidden bg-bg", style: `aspect-ratio:${W}/${H}` }, stage);
  const fit = () => { stage.style.transform = `scale(${viewport.clientWidth / W})`; };
  new ResizeObserver(fit).observe(viewport);
  const caption = h("div", { class: "min-h-[4.5rem]", "aria-live": "polite" });
  const tabs = h("div", { class: "flex flex-wrap items-center gap-1.5", role: "tablist", "aria-label": "Tour of SORlean" });
  const pauseBtn = h("button", { type: "button", class: "ml-auto inline-flex items-center gap-1.5 h-8 px-2.5 rounded-md text-xs text-ink-2 hover:bg-muted", onclick: () => setPlaying(!playing) });
  const frame = h("div", { class: "rounded-2xl border border-line bg-surface shadow-[0_24px_60px_-20px_rgba(0,0,0,.35)] overflow-hidden" },
    h("div", { class: "flex items-center gap-2 h-9 px-3 border-b border-line bg-subtle/70" },
      h("span", { class: "flex gap-1.5" }, ...["bg-rose-400", "bg-amber-400", "bg-emerald-400"].map((c) => h("span", { class: `w-2.5 h-2.5 rounded-full ${c}` }))),
      h("span", { class: "flex-1 min-w-0 mx-2 h-6 rounded-md bg-bg border border-line flex items-center gap-1.5 px-2 text-[11px] text-ink-3 font-mono" }, icon("lock", "w-3 h-3 text-emerald-600 shrink-0"), url)),
    viewport);
  host.replaceChildren(h("div", { class: "space-y-4", role: "region", "aria-roledescription": "carousel", "aria-label": "A short tour: the schema, then the screens built on it" },
    frame, h("div", { class: "flex items-start gap-3" }, tabs, pauseBtn), caption));

  function drawTabs() {
    tabs.replaceChildren(...scenes.map((s, i) => h("button", { type: "button", role: "tab", "aria-selected": String(i === current), "aria-label": `${i + 1}. ${s.tab}`,
      class: `relative overflow-hidden h-8 px-3 rounded-full text-xs font-medium border transition-colors ${i === current ? "border-accent/50 bg-accent-soft text-ink" : "border-line text-ink-2 hover:border-line-strong"}`,
      onclick: () => show(i, true) }, i === current && playing ? h("span", { class: "hero-progress absolute left-0 bottom-0 h-0.5 bg-accent", style: `animation-duration:${DURATION}ms` }) : null, s.tab)));
    pauseBtn.replaceChildren(h("span", { "aria-hidden": "true" }, playing ? "❚❚" : "▶"), playing ? "Pause" : "Play");
    pauseBtn.setAttribute("aria-label", playing ? "Pause the tour" : "Play the tour");
  }
  function show(i, byUser = false) {
    timers.forEach(clearTimeout); timers = [];
    scenes[current].el.classList.remove("is-active"); scenes[current].el.setAttribute("aria-hidden", "true");
    scenes.forEach((s) => s.reset?.());
    current = i;
    const s = scenes[i];
    s.el.classList.add("is-active"); s.el.removeAttribute("aria-hidden");
    url.textContent = s.url;
    caption.replaceChildren(h("p", { class: "text-sm font-semibold text-ink" }, s.title), h("p", { class: "mt-1 text-sm text-ink-2 leading-relaxed" }, s.text));
    if (reduce) { for (const [, fn] of s.steps) fn(); }   // the end state, without motion
    else for (const [t, fn] of s.steps) timers.push(setTimeout(fn, t));
    if (byUser && playing) restartCycle(); else if (!cycle && playing) restartCycle();
    drawTabs();
  }
  function restartCycle() { clearInterval(cycle); cycle = playing ? setInterval(() => show((current + 1) % scenes.length), DURATION) : null; }
  function setPlaying(on) { playing = on; restartCycle(); drawTabs(); }
  // pause while the visitor reads it (hover or keyboard focus), and when it is off screen
  frame.addEventListener("mouseenter", () => { if (playing) { clearInterval(cycle); cycle = null; tabs.querySelector(".hero-progress")?.classList.add("is-paused"); } });
  frame.addEventListener("mouseleave", () => { if (playing && !cycle) { restartCycle(); show(current); } });
  new IntersectionObserver(([e]) => { if (!e.isIntersecting) { clearInterval(cycle); cycle = null; } else if (playing && !cycle) show(current); }).observe(host);
  fit();
  show(0);
}
