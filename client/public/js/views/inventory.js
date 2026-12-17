// Inventory (/app/inventory): the warehouse's day. "To process": the open receipts, deliveries and transfers by kind,
// late ones first, each opening on its page with the scan box. "Stock": inventory.stock_status, what each product has on
// hand, promised and coming per warehouse, and whether it is short, out or low. "Count stock": the stock locations with
// the counts in progress; each opens on its page to scan the shelf and apply the count. The database computes all of it.
import { get } from "../api.js";
import { recordHref } from "../spec.js";
import { canRead, canWrite } from "../state.js";
import { h, icon, clear, badge, emptyState, forbiddenState, fmtNumber, fmtRelative, fmtDate, debounce } from "../ui.js";
import { navigate, setQuery } from "../router.js";
import { viewPage, chipRow, reloadOnCompanyChange } from "./entity/common.js";
import { openScanner, cameraAvailable } from "../scanner.js";

const jf = (f) => JSON.stringify(f);
const KINDS = [
  { code: "incoming", title: "Receipts", icon: "download", empty: "Nothing to receive." },
  { code: "outgoing", title: "Deliveries", icon: "upload", empty: "Nothing to ship." },
  { code: "internal", title: "Internal transfers", icon: "restore", empty: "Nothing to move." },
  { code: "other", title: "Other operations", icon: "settings", empty: "Nothing else." },
];
const STATUS = { short: ["Short", "badge-red", "Open orders need more than there is, even with what is coming"], out: ["Out of stock", "badge-red", "Nothing on hand"],
  low: ["Low", "badge-amber", "Under the reorder minimum once open orders are served"], ok: ["OK", "badge-green", ""] };
const TABS = [{ key: "todo", label: "To process" }, { key: "stock", label: "Stock" }, { key: "count", label: "Count stock" }];

export async function renderInventory(main, query = {}) {
  let tab = TABS.some((t) => t.key === query.tab) ? query.tab : "todo";
  const seg = h("div", { class: "seg", role: "tablist", "aria-label": "Inventory" });
  const { countEl, toolbar, body } = viewPage(main, { title: "Inventory", description: "What to receive, ship and move, where stock stands, and stock counts.", switcher: seg });
  if (!canRead("inventory")) { clear(body).append(forbiddenState("inventory")); return; }
  reloadOnCompanyChange(main);
  const drawSeg = () => seg.replaceChildren(...TABS.map((t) => h("button", { type: "button", role: "tab", "aria-selected": String(tab === t.key), "aria-pressed": String(tab === t.key),
    onclick: () => { if (tab !== t.key) { tab = t.key; setQuery({ tab: tab === "todo" ? undefined : tab }); drawSeg(); show(); } } }, t.label)));
  drawSeg();
  const open = (href) => (e) => { if (e?.metaKey || e?.ctrlKey) return; e?.preventDefault(); if (href) navigate(href); };

  function show() {
    clear(toolbar); countEl.textContent = "";
    clear(body).append(h("div", { class: "px-4 sm:px-6 pb-8" }, h("div", { class: "grid gap-3 md:grid-cols-3" }, [1, 2, 3].map(() => h("div", { class: "skeleton h-64 rounded-xl" })))));
    ({ todo, stock, count })[tab]().catch((e) => clear(body).append(h("div", { class: "px-4 sm:px-6" },
      e.status === 403 ? forbiddenState("this part of inventory") : emptyState({ icon: "alert", title: "Couldn't load inventory", message: e.detail || e.message }))));
  }

  // ---------------------------------------------------------------- to process
  async function todo() {
    const [types, transfers] = await Promise.all([
      get("/inventory/transfer_types", { fields: "id,name,code,warehouse_id", expand: "warehouse_id", limit: 500 }),
      get("/inventory/transfers", { filter: jf({ state: { in: ["draft", "waiting", "ready"] } }), order: "scheduled_at", limit: 1000,
        fields: "id,name,state,scheduled_at,deadline_at,origin,party_id,transfer_type_id,priority", expand: "party_id" }),
    ]);
    const typeOf = new Map(types.data.map((t) => [t.id, t]));
    const warehouses = [...new Map(types.data.filter((t) => t.warehouse).map((t) => [t.warehouse.id, t.warehouse])).values()];
    let wh = warehouses.length > 1 ? "all" : null;
    countEl.textContent = `${transfers.data.length} open`;
    const draw = () => {
      const rows = transfers.data.filter((t) => !wh || wh === "all" || typeOf.get(t.transfer_type_id)?.warehouse_id === Number(wh));
      const now = Date.now();
      const cols = KINDS.map((k) => ({ ...k, rows: rows.filter((t) => { const c = typeOf.get(t.transfer_type_id)?.code; return k.code === "other" ? !["incoming", "outgoing", "internal"].includes(c) : c === k.code; }) }))
        .filter((k) => k.code !== "other" || k.rows.length);
      clear(body).append(h("div", { class: "px-4 sm:px-6 pb-8 grid gap-4 md:grid-cols-2 xl:grid-cols-" + Math.min(cols.length, 4) }, cols.map((k) => {
        const late = k.rows.filter((t) => new Date(t.deadline_at || t.scheduled_at) < now && t.state !== "draft").length;
        const ready = k.rows.filter((t) => t.state === "ready").length;
        return h("section", { class: "min-w-0 rounded-xl border border-line bg-subtle/50 flex flex-col" },
          h("div", { class: "flex items-center gap-2 px-4 py-3 border-b border-line" },
            h("span", { class: "grid place-items-center w-8 h-8 rounded-lg bg-surface border border-line text-ink-2" }, icon(k.icon, "w-4 h-4")),
            h("div", { class: "flex-1 min-w-0" }, h("h2", { class: "text-sm font-semibold text-ink" }, k.title),
              h("p", { class: "text-2xs text-ink-3" }, k.rows.length ? [`${ready} ready`, k.rows.length - ready ? `${k.rows.length - ready} waiting` : null, late ? `${late} late` : null].filter(Boolean).join(" · ") : "")),
            h("span", { class: "text-lg font-semibold tabular-nums text-ink" }, String(k.rows.length))),
          h("div", { class: "p-2 space-y-2 max-h-[65vh] overflow-y-auto scroll-thin" }, k.rows.length ? k.rows.map((t) => {
            const when = new Date(t.deadline_at || t.scheduled_at);
            const isLate = when < now && t.state !== "draft";
            const href = recordHref("inventory.transfer", t.id);
            return h("a", { href: href || "#", onclick: open(href), class: "block rounded-lg border border-line bg-surface p-3 hover:border-accent/50 transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-accent/60" },
              h("div", { class: "flex items-center gap-2" },
                h("span", { class: "font-mono text-xs font-semibold text-ink truncate" }, t.name),
                t.priority ? h("span", { class: "text-amber-500", title: "Urgent" }, "★") : null,
                h("span", { class: "flex-1" }), badge(t.state)),
              h("div", { class: "text-sm text-ink mt-1 truncate" }, t.party?.name || (k.code === "internal" ? typeOf.get(t.transfer_type_id)?.name : "—")),
              h("div", { class: "flex items-center gap-2 text-2xs mt-1" },
                h("span", { class: isLate ? "text-rose-600 dark:text-rose-400 font-medium" : "text-ink-3", title: when.toLocaleString() }, isLate ? `Late · ${fmtRelative(when.toISOString())}` : fmtDate(when.toISOString())),
                t.origin ? h("span", { class: "text-ink-3 truncate" }, `· ${t.origin}`) : null,
                warehouses.length > 1 ? h("span", { class: "text-ink-3 truncate ml-auto" }, typeOf.get(t.transfer_type_id)?.warehouse?.name || "") : null));
          }) : [h("p", { class: "px-2 py-6 text-sm text-ink-3 text-center" }, k.empty)]));
      })));
    };
    function todoToolbar() {
      toolbar.replaceChildren(
        wh ? chipRow([{ key: "all", label: "All warehouses" }, ...warehouses.map((w) => ({ key: String(w.id), label: w.name }))], wh, (k) => { wh = k; todoToolbar(); draw(); }, "Warehouse") : "",
        h("p", { class: "text-xs text-ink-3" }, "Open one to scan its products as you pack or unpack them."));
    }
    todoToolbar();
    draw();
  }

  // ---------------------------------------------------------------- stock
  async function stock() {
    const rows = (await get("/inventory/stock_status", { order: "product", limit: 5000 })).data;
    const warehouses = [...new Map(rows.map((r) => [r.warehouse_id, r.warehouse])).entries()];
    let status = rows.some((r) => r.status !== "ok") ? "attention" : "all", q = "", wh = "all";
    const search = h("input", { class: "input h-8 w-full sm:w-64", type: "search", placeholder: "Product, SKU or barcode…", "aria-label": "Search stock",
      oninput: debounce(() => { q = search.value.trim().toLowerCase(); draw(); }, 120) });
    const scan = cameraAvailable() ? h("button", { type: "button", class: "btn btn-icon", "aria-label": "Scan a barcode to search", title: "Scan a barcode to search",
      onclick: () => openScanner({ title: "Find in stock", hint: "Scan a product's barcode", onCode: (code) => { search.value = code; q = code.toLowerCase(); draw(); return { ok: true, message: code }; } }) }, icon("camera", "w-4 h-4")) : null;
    const chips = h("div");
    const whChips = h("div");
    toolbar.append(h("div", { class: "flex items-center gap-2 w-full sm:w-auto" }, search, scan), chips, whChips);
    const table = h("div", { class: "px-4 sm:px-6 pb-8" });
    clear(body).append(table);
    function draw() {
      const n = (s) => rows.filter((r) => (wh === "all" || r.warehouse_id === Number(wh)) && (s === "all" || (s === "attention" ? r.status !== "ok" : r.status === s))).length;
      chips.replaceChildren(chipRow([{ key: "attention", label: "Needs attention", count: n("attention") }, { key: "short", label: "Short", count: n("short") },
        { key: "out", label: "Out", count: n("out") }, { key: "low", label: "Low", count: n("low") }, { key: "all", label: "All", count: n("all") }], status, (k) => { status = k; draw(); }, "Stock status"));
      whChips.replaceChildren(warehouses.length > 1 ? chipRow([{ key: "all", label: "All warehouses" }, ...warehouses.map(([id, name]) => ({ key: String(id), label: name }))], wh, (k) => { wh = k; draw(); }, "Warehouse") : "");
      const shown = rows.filter((r) => (wh === "all" || r.warehouse_id === Number(wh)) && (status === "all" || (status === "attention" ? r.status !== "ok" : r.status === status))
        && (!q || `${r.product} ${r.sku || ""} ${r.barcode || ""}`.toLowerCase().includes(q)));
      countEl.textContent = `${shown.length} of ${rows.length}`;
      if (!shown.length) {
        table.replaceChildren(emptyState({ icon: status === "attention" && !q ? "check" : "search", title: status === "attention" && !q ? "Nothing needs attention" : "No product matches",
          message: status === "attention" && !q ? "Every stocked product covers its open orders and its reorder minimum." : null }));
        return;
      }
      const num = (v, strong) => h("td", { class: `text-right tabular-nums ${strong ? "font-semibold text-ink" : "text-ink-2"}` }, v === null || v === undefined ? "—" : fmtNumber(v));
      table.replaceChildren(h("div", { class: "rounded-xl border border-line bg-surface overflow-x-auto scroll-thin" }, h("table", { class: "tbl" },
        h("thead", {}, h("tr", {}, ["Product", warehouses.length > 1 ? "Warehouse" : null, "On hand", "Reserved", "Available", "Incoming", "Outgoing", "Forecast", "Min", "Status"]
          .filter(Boolean).map((c, i) => h("th", { class: i && !["Warehouse", "Status"].includes(c) ? "text-right" : "" }, c)))),
        h("tbody", {}, shown.slice(0, 1000).map((r) => {
          const href = recordHref("catalog.product", r.product_id);
          const [label, cls, why] = STATUS[r.status] || STATUS.ok;
          return h("tr", { tabindex: "0", onclick: () => href && navigate(href), onkeydown: (e) => { if (e.key === "Enter" && href) navigate(href); } },
            h("td", { class: "max-w-[22rem]" }, h("div", { class: "font-medium text-ink truncate" }, r.product), r.sku || r.barcode ? h("div", { class: "text-2xs text-ink-3 font-mono truncate" }, [r.sku, r.barcode].filter(Boolean).join(" · ")) : null),
            warehouses.length > 1 ? h("td", { class: "text-ink-2" }, r.warehouse) : null,
            num(r.on_hand, true), num(r.reserved), num(r.available), num(r.incoming), num(r.outgoing),
            h("td", { class: `text-right tabular-nums font-semibold ${Number(r.forecast) < 0 ? "text-rose-600 dark:text-rose-400" : "text-ink"}` }, fmtNumber(r.forecast)),
            num(r.min_qty), h("td", { title: why }, badge(label, cls)));
        })))), shown.length > 1000 ? h("p", { class: "text-xs text-ink-3 mt-2" }, `The first 1,000 of ${shown.length}: search to narrow.`) : "");
    }
    draw();
  }

  // ---------------------------------------------------------------- count stock
  async function count() {
    const [locs, counted] = await Promise.all([
      get("/inventory/locations", { filter: jf({ kind: { eq: "internal" }, active: { eq: true } }), order: "path", limit: 1000, fields: "id,name,path,warehouse_id", expand: "warehouse_id" }),
      get("/inventory/stock_levels", { filter: jf({ counted_qty: { is_null: false } }), fields: "location_id,counted_qty,quantity", limit: 5000 }).catch(() => ({ data: [] })),
    ]);
    const progress = new Map();
    for (const c of counted.data) { const x = progress.get(c.location_id) || { n: 0, diff: 0 }; x.n += 1; if (Number(c.counted_qty) !== Number(c.quantity)) x.diff += 1; progress.set(c.location_id, x); }
    countEl.textContent = `${locs.data.length} location${locs.data.length === 1 ? "" : "s"}`;
    toolbar.append(h("p", { class: "text-xs text-ink-3 max-w-3xl" }, "Open a location, scan what is on the shelf (a scanner or the camera), then ⋯ → Apply count. Stock only changes when the count is applied; products not scanned keep their quantity."));
    if (!locs.data.length) { clear(body).append(emptyState({ icon: "box", title: "No stock location", message: "Warehouses get their stock locations when they are created." })); return; }
    const byWh = new Map();
    for (const l of locs.data) { const k = l.warehouse?.name || "Other locations"; if (!byWh.has(k)) byWh.set(k, []); byWh.get(k).push(l); }
    clear(body).append(h("div", { class: "px-4 sm:px-6 pb-8 space-y-6" }, [...byWh].map(([name, list]) => h("section", { class: "space-y-2" },
      h("h2", { class: "text-sm font-semibold text-ink" }, name),
      h("div", { class: "grid gap-3 sm:grid-cols-2 xl:grid-cols-3" }, list.map((l) => {
        const p = progress.get(l.id);
        const href = recordHref("inventory.location", l.id);
        return h("a", { href: href || "#", onclick: open(href), class: `flex items-center gap-3 rounded-xl border bg-surface p-4 hover:border-accent/50 transition-colors ${p ? "border-amber-300/80 dark:border-amber-400/30" : "border-line"}` },
          h("span", { class: `grid place-items-center w-10 h-10 rounded-lg ${p ? "bg-amber-100 text-amber-700 dark:bg-amber-400/15 dark:text-amber-300" : "bg-accent-soft text-accent"}` }, icon("barcode", "w-5 h-5")),
          h("div", { class: "flex-1 min-w-0" }, h("div", { class: "text-sm font-medium text-ink truncate" }, l.path || l.name),
            h("div", { class: "text-2xs text-ink-3" }, p ? `Count in progress · ${p.n} product${p.n === 1 ? "" : "s"} counted${p.diff ? ` · ${p.diff} differ` : ""}` : "No count in progress")),
          h("span", { class: "btn btn-sm" }, canWrite("inventory") ? (p ? "Continue" : "Count") : "Open"));
      }))))));
  }

  show();
}
