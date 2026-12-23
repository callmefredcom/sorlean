// Products catalog: card grid with kind chips, category, list price, and live stock-on-hand chips.
import { get } from "../../api.js";
import { canRead, canWrite, prefs } from "../../state.js";
import { h, icon, clear, fill, badge, emptyState, debounce, fmtMoney, fmtNumber } from "../../ui.js";
import { setQuery } from "../../router.js";
import { openCreateModal } from "../../forms.js";
import { workspaceTitle } from "../shell.js";
import { fetchRows, countText, viewPage, chipRow, gridSkeleton, errorBlock, recordCard, companyLine, reloadOnCompanyChange } from "./common.js";
import { viewSwitcher } from "./index.js";
import { openScanner, cameraAvailable } from "../../scanner.js";
import { openLabels, labelActionFor } from "../../labels.js";
import { productThumbs } from "../../gallery.js";

const KINDS = [
  { key: "all", label: "All" },
  { key: "goods", label: "Goods" },
  { key: "service", label: "Services" },
  { key: "combo", label: "Combos" },
];
const KIND_TONE = { goods: "badge-blue", service: "badge-violet", combo: "badge-amber" };
// the image grid's sizes: the smallest a card may get (the grid fits as many as the width allows); remembered per browser
const SIZES = [["s", "Small", 160], ["m", "Medium", 240], ["l", "Large", 300]];

export async function renderProductsCatalog(main, res, query) {
  const title = workspaceTitle(res);
  const { countEl, toolbar, body } = viewPage(main, {
    title, description: res.description,
    switcher: viewSwitcher(res, query, "bespoke"),
    create: res.canCreate && canWrite(res.schema) ? h("button", { class: "btn btn-primary", onclick: () => openCreateModal(res) }, icon("plus"), "New product") : null,
  });
  let kind = "all";
  let q = query.q || "";

  const searchInput = res.search ? h("input", { type: "search", class: "input pl-8 w-full sm:w-64", placeholder: `Search ${title.toLowerCase()}…`, value: q, "aria-label": "Search products" }) : null;
  searchInput?.addEventListener("input", debounce(() => {
    q = searchInput.value.trim();
    setQuery({ q: q || undefined });
    load();
  }, 250));
  // a barcode or SKU typed or scanned into the search finds its product: the database indexes the variants' codes
  const scanBtn = searchInput && cameraAvailable() ? h("button", { type: "button", class: "btn btn-icon", "aria-label": "Scan a barcode to search", title: "Scan a barcode to search",
    onclick: () => openScanner({ title: "Find a product", hint: "Scan its barcode", onCode: (code) => { searchInput.value = code; q = code; setQuery({ q }); load(); return { ok: true, message: code }; } }) },
    icon("camera", "w-4 h-4")) : null;
  const labelsAction = labelActionFor(res.entity);
  let shown = [];
  const labelsBtn = labelsAction ? h("button", { type: "button", class: "btn", title: "Barcode labels for the products shown",
    onclick: () => (shown.length ? openLabels(labelsAction, shown.slice(0, 200).map((r) => r.id), { title: `Labels for ${Math.min(shown.length, 200)} product${shown.length === 1 ? "" : "s"}` }) : null) },
    icon("printer"), h("span", { class: "hidden sm:inline" }, "Print labels")) : null;
  let size = SIZES.some(([k]) => k === prefs.get("catalog.size")) ? prefs.get("catalog.size") : "m";
  const sizeSeg = h("div", { class: "seg", role: "group", "aria-label": "Image size" },
    SIZES.map(([k, l]) => h("button", { type: "button", "data-size": k, "aria-pressed": String(k === size), title: `${l} images`,
      onclick: () => { size = k; prefs.set("catalog.size", k); for (const b of sizeSeg.children) b.setAttribute("aria-pressed", String(b.dataset.size === k)); applySize(); } }, l)));
  const applySize = () => { const g = body.querySelector("[data-grid]"); if (g) g.style.gridTemplateColumns = `repeat(auto-fill, minmax(min(${SIZES.find(([k]) => k === size)[2]}px, 100%), 1fr))`; };
  function drawToolbar() {
    fill(toolbar,
      searchInput ? h("div", { class: "flex items-center gap-2 w-full sm:w-auto" }, h("div", { class: "relative flex-1 sm:flex-none" }, h("span", { class: "absolute left-2.5 top-2 text-ink-3 pointer-events-none" }, icon("search", "w-4 h-4")), searchInput), scanBtn) : null,
      chipRow(KINDS, kind, (k) => { kind = k; drawToolbar(); load(); }, "Product kind"),
      h("span", { class: "flex-1 hidden sm:block" }), sizeSeg, labelsBtn);
  }
  drawToolbar();

  // Stock on hand comes from inventory.stock_status (per product, variant and warehouse); summed per product.
  // Not stock_on_hand: that view values the stock at the variant's cost, which users who may not read costs cannot query.
  // Users without inventory access simply get no stock chips.
  let stock;   // Map(product_id -> qty) | null when unreadable
  async function loadStock() {
    if (stock !== undefined) return;
    if (!canRead("inventory")) { stock = null; return; }
    try {
      const page = await get("/inventory/stock_status", { fields: "product_id,on_hand", limit: 500 });
      stock = new Map();
      for (const s of page.data) if (s.product_id != null) stock.set(s.product_id, (stock.get(s.product_id) || 0) + Number(s.on_hand || 0));
    } catch { stock = null; }
  }

  let ctrl = null;
  async function load() {
    ctrl?.abort();
    const mine = ctrl = new AbortController();
    if (!body.firstChild) body.append(gridSkeleton());
    body.firstChild.classList?.add("opacity-60");
    try {
      const [data] = await Promise.all([
        fetchRows(res, {
          fields: ["name", "kind", "is_stocked", "category_id", "sales_price"],
          expand: ["category_id"],
          filter: kind === "all" ? undefined : { kind: { eq: kind } },
          q, order: "name", signal: mine.signal,
        }),
        loadStock(),
      ]);
      if (mine !== ctrl) return;
      countEl.textContent = countText(data);
      draw(data.rows);
    } catch (e) {
      if (e.name === "AbortError" || mine !== ctrl || e.status === 401) return;
      countEl.textContent = "";
      clear(body).append(errorBlock(e, "products"));
    }
  }

  function draw(rows) {
    shown = rows;
    if (!rows.length) {
      clear(body).append(emptyState({ icon: "box", title: q ? "No matching products" : "No products here" }));
      return;
    }
    clear(body).append(h("div", { class: "px-4 sm:px-6 pb-6" }, h("div", { class: "grid gap-3", "data-grid": "" }, rows.map((r) => {
      const qty = stock && r.is_stocked ? stock.get(r.id) || 0 : null;
      const out = qty !== null && qty <= 0;
      return recordCard(res, r, [
        h("div", { class: "aspect-[4/3] -mx-1 -mt-1 mb-1 rounded-md bg-subtle overflow-hidden grid place-items-center text-ink-3", "data-thumb": r.id }, icon("box", "w-6 h-6")),
        h("div", { class: "flex items-start gap-2" },
          h("p", { class: "text-sm font-medium text-ink flex-1 min-w-0" }, r.name),
          badge(r.kind, KIND_TONE[r.kind])),
        h("p", { class: "text-xs text-ink-3 truncate" }, r.category?.name || "Uncategorised"),
        companyLine(res, r),
        h("div", { class: "flex items-center gap-2 pt-1" },
          h("span", { class: "text-sm font-semibold tabular-nums" }, fmtMoney(r.sales_price)),
          h("span", { class: "flex-1" }),
          qty === null ? null : out
            ? h("span", { class: "badge badge-red" }, "Out of stock")
            : h("span", { class: "badge badge-green", title: "Stock on hand" }, `On hand: ${fmtNumber(qty)}`)),
      ], { class: out ? "opacity-75" : "" });
    }))));
    applySize();
    // the main images (public files: shown straight from the bucket or /media), filled in once they are known
    productThumbs(rows.map((r) => r.id)).then((thumbs) => {
      for (const box of body.querySelectorAll("[data-thumb]")) {
        const t = thumbs.get(Number(box.dataset.thumb));
        if (t) box.replaceChildren(h("img", { src: t.src, alt: t.alt, loading: "lazy", decoding: "async", class: "w-full h-full object-cover" }));
      }
    });
  }

  await load();
  reloadOnCompanyChange(main);
}
