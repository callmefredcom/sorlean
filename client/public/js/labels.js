// Printing labels: any action the specification marks x-labels (catalog.product_labels) returns what goes on each label;
// this dialog lays the labels out on an A4 sheet or a label roll, previews them and prints. Nothing here knows which
// table the labels come from.
import { action } from "./api.js";
import { h, icon, modal, fmtMoney, toast } from "./ui.js";
import { problemBox } from "./forms.js";
import { barcodeSvg } from "./barcodes.js";
import { prefs } from "./state.js";
import { spec } from "./spec.js";

/** The action that returns label data for records of an entity (x-labels, its *_ids argument pointing at the entity), or null. */
export function labelActionFor(entity) {
  return spec.actions.find((a) => a.labels && Object.values(a.params).some((p) => /_ids$/.test(p.name) && p.itemsRef === entity)) || null;
}

// label formats: [key, name, page CSS size, columns, label width x height in mm, page margins in mm, gap in mm]
const FORMATS = {
  a4_24: { name: "A4 sheet · 24 labels (70 × 37 mm)", page: "A4", cols: 3, w: 70, hgt: 37, margin: [0, 0], gap: 0, perPage: 24 },
  a4_21: { name: "A4 sheet · 21 labels (63.5 × 38.1 mm)", page: "A4", cols: 3, w: 63.5, hgt: 38.1, margin: [15.15, 7.2], gap: 2.5, perPage: 21 },
  a4_65: { name: "A4 sheet · 65 small labels (38.1 × 21.2 mm)", page: "A4", cols: 5, w: 38.1, hgt: 21.2, margin: [10.7, 4.7], gap: 2.5, perPage: 65 },
  roll_50: { name: "Label printer · 50 × 30 mm", page: "50mm 30mm", cols: 1, w: 50, hgt: 30, margin: [0, 0], gap: 0, perPage: 1 },
  roll_62: { name: "Label printer · 62 × 29 mm", page: "62mm 29mm", cols: 1, w: 62, hgt: 29, margin: [0, 0], gap: 0, perPage: 1 },
};

/** One label as an element, sized in mm. */
function labelEl(item, f, { price, name }) {
  const small = f.hgt < 25;
  const svg = barcodeSvg(item.code, item.symbology, { height: 40, text: true });
  if (svg) { svg.style.width = "100%"; svg.style.height = small ? "9mm" : "14mm"; }
  return h("div", { class: "lbl", style: `width:${f.w}mm;height:${f.hgt}mm` },
    name ? h("div", { class: "lbl-name" }, item.name, item.label ? h("span", { class: "lbl-var" }, ` · ${item.label}`) : null) : null,
    price && item.price !== null && item.price !== undefined ? h("div", { class: "lbl-price" }, fmtMoney(item.price, item.currency)) : null,
    svg ? h("div", { class: "lbl-bars" }, svg) : h("div", { class: "lbl-none" }, "No barcode"));
}

/** Pages of labels for printing (or previewing): copies of each item in order, then filled page by page. */
function sheet(items, copies, f, opts) {
  const all = items.flatMap((it) => Array.from({ length: Math.max(0, copies.get(it.variant_id) || 0) }, () => it));
  const pages = [];
  for (let i = 0; i < all.length; i += f.perPage) pages.push(all.slice(i, i + f.perPage));
  return pages.map((pg) => h("div", { class: "lbl-page", style: `padding:${f.margin[0]}mm ${f.margin[1]}mm;grid-template-columns:repeat(${f.cols}, ${f.w}mm);gap:${f.gap}mm ${f.gap}mm` },
    pg.map((it) => labelEl(it, f, opts))));
}

/** The dialog: format, copies per product, price and name on or off, preview, print. */
export async function openLabels(a, ids, { title = "Print labels" } = {}) {
  const idParam = Object.keys(a.params).find((k) => /_ids$/.test(k));
  const body = h("div", { class: "space-y-4" }, h("div", { class: "skeleton h-40" }));
  const m = modal({ title, size: "xl", body, actions: [{ label: "Close", value: null }] });
  let items;
  try { items = await action(a.domain, a.name, { [idParam]: ids }); } catch (e) { body.replaceChildren(problemBox(e)); return; }
  if (!items?.length) { body.replaceChildren(h("p", { class: "text-sm text-ink-3" }, "Nothing to print.")); return; }
  let fmt = prefs.get("labels.format", "a4_24"); if (!FORMATS[fmt]) fmt = "a4_24";
  const opts = { price: prefs.get("labels.price", true), name: true };
  const copies = new Map(items.map((it) => [it.variant_id, 1]));
  const preview = h("div", { class: "lbl-preview rounded-lg border border-line bg-muted/40 p-3 overflow-auto max-h-[52vh]" });
  const missing = items.filter((it) => !it.symbology);
  const draw = () => {
    const f = FORMATS[fmt];
    const pages = sheet(items, copies, f, opts);
    preview.replaceChildren(...[...(pages.length ? pages.slice(0, 2) : [h("p", { class: "text-sm text-ink-3 p-4" }, "Set at least one copy.")]),
      pages.length > 2 ? h("p", { class: "text-xs text-ink-3 p-2" }, `… and ${pages.length - 2} more page${pages.length - 2 === 1 ? "" : "s"}`) : null].filter(Boolean));
    total.textContent = `${[...copies.values()].reduce((s, n) => s + n, 0)} labels · ${pages.length} ${f.perPage === 1 ? "label" : "page"}${pages.length === 1 ? "" : "s"}`;
  };
  const total = h("span", { class: "text-xs text-ink-3" });
  const formatSel = h("select", { class: "input", id: "lbl-format", onchange: () => { fmt = formatSel.value; prefs.set("labels.format", fmt); draw(); } },
    Object.entries(FORMATS).map(([k, f]) => h("option", { value: k, selected: k === fmt }, f.name)));
  const priceBox = h("label", { class: "flex items-center gap-2 text-sm text-ink-2" }, h("input", { type: "checkbox", class: "w-4 h-4", checked: opts.price,
    onchange: (e) => { opts.price = e.target.checked; prefs.set("labels.price", opts.price); draw(); } }), "Show the price");
  const list = h("ul", { class: "divide-y divide-line rounded-lg border border-line max-h-56 overflow-y-auto scroll-thin" }, items.map((it) => {
    const n = h("input", { class: "input h-8 w-20 text-right tabular-nums", type: "number", min: 0, max: 999, value: 1, inputmode: "numeric", "aria-label": `Copies of ${it.name}`,
      oninput: () => { copies.set(it.variant_id, Math.max(0, Math.min(999, Number(n.value) || 0))); draw(); } });
    return h("li", { class: "flex items-center gap-3 px-3 py-2" },
      h("div", { class: "flex-1 min-w-0" }, h("div", { class: "text-sm text-ink truncate" }, it.name, it.label ? h("span", { class: "text-ink-3" }, ` · ${it.label}`) : null),
        h("div", { class: `text-2xs ${it.symbology ? "text-ink-3 font-mono" : "text-amber-700 dark:text-amber-300"}` }, it.symbology ? `${it.code} · ${it.symbology.toUpperCase()}` : "No barcode or SKU to print")),
      n);
  }));
  body.replaceChildren(...[
    missing.length ? h("div", { class: "flex gap-2.5 rounded-lg border border-amber-300/70 dark:border-amber-400/30 bg-amber-50 dark:bg-amber-400/10 p-3 text-sm text-ink-2" },
      icon("alert", "w-4 h-4 mt-0.5 text-amber-600 shrink-0"),
      h("span", {}, `${missing.length} variant${missing.length === 1 ? " has" : "s have"} no barcode or SKU: the label shows the name only. “Assign barcodes” on the product gives them an in-store barcode.`)) : null,
    h("div", { class: "grid gap-4 md:grid-cols-[minmax(0,1fr)_minmax(0,1.3fr)]" },
      h("div", { class: "space-y-3" },
        h("div", {}, h("label", { for: "lbl-format", class: "block text-sm font-medium text-ink mb-1.5" }, "Format"), formatSel),
        priceBox,
        h("div", {}, h("div", { class: "text-sm font-medium text-ink mb-1.5" }, "Copies"), list)),
      h("div", { class: "space-y-1.5 min-w-0" }, h("div", { class: "flex items-baseline justify-between" }, h("span", { class: "text-sm font-medium text-ink" }, "Preview"), total), preview))].filter(Boolean));
  const printBtn = h("button", { type: "button", class: "btn btn-primary" }, icon("printer"), "Print");
  printBtn.onclick = () => {
    const f = FORMATS[fmt];
    const pages = sheet(items, copies, f, opts);
    if (!pages.length) { toast("Set at least one copy", { kind: "info" }); return; }
    const style = h("style", { id: "print-labels-page" }, `@page { size: ${f.page}; margin: 0; }`);
    const host = h("div", { id: "print-labels" }, pages);
    document.getElementById("print-labels")?.remove(); document.getElementById("print-labels-page")?.remove();
    document.head.append(style); document.body.append(host);
    document.documentElement.classList.add("printing-labels");
    const done = () => { document.documentElement.classList.remove("printing-labels"); host.remove(); style.remove(); window.removeEventListener("afterprint", done); };
    window.addEventListener("afterprint", done);
    window.print();
  };
  m.footer.prepend(printBtn);
  draw();
}
