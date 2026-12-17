// The till (/app/pos/till?register=ID): ring up a sale on a phone, a tablet or a counter screen. Products by screen
// category (search or scan a barcode), a ticket with quantities and discounts, an optional customer (invoice, customer
// account), payment split across methods with change in cash, then a receipt. The register's catalogue and every total
// are priced by the database (pos.till_catalog, pos.price_preview) and the sale is pushed in one idempotent call
// (pos.sale_sync with the ticket's uuid), so a retried payment never sells twice. Park a ticket (a draft), resume it,
// refund a paid one, open and close the session. Without the Cashier role (or in the showroom) the till can be explored
// but not used to sell.
import { get, action, uuid } from "../api.js";
import { canRead, canWrite, isShowroom, state } from "../state.js";
import { h, icon, clear, toast, modal, emptyState, forbiddenState, fmtMoney, debounce, badge } from "../ui.js";
import { problemBox } from "../forms.js";
import { navigate } from "../router.js";
import { loadRegister, ticketDialog, openSessionDialog, closeSessionDialog, STATE, METHOD_ICON } from "./pos.js";
import { openScanner, feedback, cameraAvailable } from "../scanner.js";

const TONES = ["bg-sky-500", "bg-emerald-500", "bg-amber-500", "bg-rose-500", "bg-violet-500", "bg-teal-500", "bg-fuchsia-500", "bg-indigo-500", "bg-orange-500", "bg-lime-600", "bg-cyan-600", "bg-pink-500"];
const hash = (key) => { let x = 0; for (const c of String(key)) x = (x * 31 + c.charCodeAt(0)) | 0; return Math.abs(x); };
const toneOf = (key) => TONES[hash(key) % TONES.length];
// product tiles: a soft tint per category, so the colour says where a product belongs
const TINTS = [
  "bg-sky-100 text-sky-700 dark:bg-sky-400/15 dark:text-sky-300", "bg-emerald-100 text-emerald-700 dark:bg-emerald-400/15 dark:text-emerald-300",
  "bg-amber-100 text-amber-800 dark:bg-amber-400/15 dark:text-amber-300", "bg-rose-100 text-rose-700 dark:bg-rose-400/15 dark:text-rose-300",
  "bg-violet-100 text-violet-700 dark:bg-violet-400/15 dark:text-violet-300", "bg-teal-100 text-teal-700 dark:bg-teal-400/15 dark:text-teal-300",
  "bg-orange-100 text-orange-700 dark:bg-orange-400/15 dark:text-orange-300", "bg-indigo-100 text-indigo-700 dark:bg-indigo-400/15 dark:text-indigo-300"];
const tintOf = (i) => TINTS[hash((i.categories && i.categories[0]) ?? i.category ?? i.product_id) % TINTS.length];
const initials = (name) => String(name || "?").replace(/[^\p{L}\p{N}\s]/gu, "").split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0].toUpperCase()).join("") || "?";
const jf = (f) => JSON.stringify(f);
const round2 = (v) => Math.round(Number(v) * 100) / 100;

export async function renderTill(main, query = {}) {
  document.title = "Till — Sorlean";
  if (!canRead("pos")) { clear(main).append(forbiddenState("the till")); return; }
  const canSell = canWrite("pos");

  // the till takes the whole screen: its own slim header, no sidebar
  const root = h("div", { class: "till fixed inset-0 z-[65] bg-bg flex flex-col", role: "application", "aria-label": "Till" });
  clear(main).append(root);
  const prevOverflow = document.body.style.overflow;
  document.body.style.overflow = "hidden";
  root.append(h("div", { class: "flex-1 grid place-items-center" }, h("div", { class: "skeleton w-64 h-8" })));

  let regs = [];
  try { regs = (await get("/pos/registers", { filter: jf({ active: { eq: true } }), order: "name", limit: 50 })).data; }
  catch (e) { root.replaceChildren(shellBar(null), center(e.status === 403 ? forbiddenState("the till") : emptyState({ icon: "alert", title: "Couldn't open the till", message: e.detail || e.message }))); return cleanupOnLeave(); }
  if (!regs.length) { root.replaceChildren(shellBar(null), center(emptyState({ icon: "store", title: "No register yet", message: "Create a register first: its payment methods, warehouse and price list." }))); return cleanupOnLeave(); }
  const regId = Number(query.register) || (regs.length === 1 ? regs[0].id : null);
  if (!regId || !regs.some((r) => r.id === regId)) {
    root.replaceChildren(shellBar(null), center(h("div", { class: "w-full max-w-sm space-y-3 p-4" },
      h("h2", { class: "text-lg font-semibold text-ink" }, "Which register?"),
      ...regs.map((r) => h("button", { type: "button", class: "w-full flex items-center gap-3 rounded-xl border border-line bg-surface px-4 py-3 text-left hover:border-accent",
        onclick: () => navigate(`/app/pos/till?register=${r.id}`) }, icon("store", "w-5 h-5 text-accent"), h("span", { class: "flex-1 font-medium" }, r.name), icon("chevronRight", "w-4 h-4 text-ink-3"))))));
    return cleanupOnLeave();
  }

  let reg, methods, session, catalog;
  try {
    ({ reg, methods, session } = await loadRegister(regId));
    catalog = await action("pos", "till_catalog", { register_id: regId });
  } catch (e) {
    root.replaceChildren(shellBar(null), center(e.status === 403 ? forbiddenState("the till") : emptyState({ icon: "alert", title: "Couldn't open the till", message: e.detail || e.message })));
    return cleanupOnLeave();
  }
  const cur = catalog.currency;
  const money = (v) => fmtMoney(round2(v), cur);
  const open = () => session && session.state === "open";
  if (!open()) { closedScreen(); return cleanupOnLeave(); }

  // ---- the ticket being built
  let cart = [];                 // [{key, item, qty, discount, note}]
  let customer = null;           // {id, name}
  let toInvoice = false;
  let saleUuid = uuid();         // one per ticket: retrying the payment pushes the same sale
  let resumedFrom = null;        // the parked draft this ticket replaces
  let priced = null, pricing = null;
  let cat = "all", q = "";
  const byVariant = new Map(catalog.items.map((i) => [i.variant_id, i]));

  // ---- layout
  const search = h("input", { class: "input h-11 pl-10 text-base sm:text-sm w-full", type: "search", placeholder: "Search or scan a barcode", "aria-label": "Search products or scan a barcode",
    autocomplete: "off", enterkeyhint: "search",
    oninput: () => { q = search.value.trim().toLowerCase(); drawGrid(); },
    onkeydown: async (e) => {
      if (e.key !== "Enter") return;
      e.preventDefault();
      const code = search.value.trim();
      if (!code) return;
      // a scanner types the code and presses Enter: the database says what it is; one search hit is taken as well
      const r = await scanned(code, { quiet: true });
      if (r.ok) { search.value = ""; q = ""; drawGrid(); return; }
      const hits = visibleItems();
      if (hits.length === 1) { add(hits[0]); feedback(true); search.value = ""; q = ""; drawGrid(); }
      else { feedback(false); toast(r.message, { kind: "error" }); }
    } });
  /** A scanned code onto the ticket: catalog.find_code says which product it is, the till checks it sells it. */
  async function scanned(code) {
    let f;
    try { f = await action("catalog", "find_code", { code }); } catch (e) { return { ok: false, message: e.detail || e.message }; }
    if (f.kind === "none") return { ok: false, message: `Nothing has the code ${code}` };
    const item = byVariant.get(f.variant_id);
    if (!item) return { ok: false, message: `${f.name} isn't sold at this till` };
    add(item);
    const count = () => cart.filter((l) => l.item.variant_id === item.variant_id).reduce((a, l) => a + l.qty, 0);
    const say = () => (count() ? item.name : `${item.name}: removed from the ticket`);
    // − / + on the camera screen: the line of the product just scanned (one with no discount or note, like add() uses)
    const adjust = (d) => {
      const line = cart.find((l) => l.item.variant_id === item.variant_id && !l.discount && !l.note) || cart.find((l) => l.item.variant_id === item.variant_id);
      if (d > 0) add(item);
      else if (line) { line.qty -= 1; if (line.qty <= 0) cart = cart.filter((x) => x !== line); changed(); }
      return { ok: true, message: say(), quantity: count() };
    };
    return { ok: true, message: `${item.name} · ${money(item.price)}`, quantity: count(), adjust };
  }
  const camBtn = cameraAvailable() ? h("button", { type: "button", class: "h-11 px-3.5 rounded-lg border border-line bg-surface text-ink-2 hover:border-accent hover:text-ink flex items-center gap-2 shrink-0",
    "aria-label": "Scan with the camera", title: "Scan with the camera",
    onclick: () => openScanner({ title: "Scan products", hint: "Each product goes on the ticket", keepOpen: true, onCode: (code) => scanned(code) }) },
    icon("camera", "w-5 h-5"), h("span", { class: "hidden sm:inline text-sm font-medium" }, "Scan")) : null;
  const chips = h("div", { class: "flex gap-2 overflow-x-auto scroll-thin pb-1 -mx-1 px-1", role: "group", "aria-label": "Categories" });
  const grid = h("div", { class: "grid grid-cols-2 min-[480px]:grid-cols-3 md:grid-cols-4 lg:grid-cols-3 xl:grid-cols-4 2xl:grid-cols-5 gap-2.5 sm:gap-3 content-start" });
  const products = h("section", { class: "flex-1 min-w-0 flex flex-col min-h-0", "aria-label": "Products" },
    h("div", { class: "px-3 sm:px-5 pt-3 sm:pt-4 space-y-3" },
      h("div", { class: "flex gap-2" }, h("div", { class: "relative flex-1 min-w-0" }, h("span", { class: "absolute left-3 top-1/2 -translate-y-1/2 text-ink-3 pointer-events-none" }, icon("barcode", "w-5 h-5")), search), camBtn),
      chips),
    h("div", { class: "flex-1 min-h-0 overflow-y-auto scroll-thin px-3 sm:px-5 pt-3 pb-28 lg:pb-6" }, grid));

  const ticketPanel = h("aside", { class: "hidden lg:flex w-[400px] xl:w-[440px] shrink-0 border-l border-line bg-surface flex-col min-h-0", "aria-label": "Ticket" });
  const mobileBar = h("div", { class: "lg:hidden fixed inset-x-0 bottom-0 z-[66] p-3 pb-[max(0.75rem,env(safe-area-inset-bottom))] bg-gradient-to-t from-bg via-bg to-bg/0" });
  const sheet = h("div", { class: "lg:hidden fixed inset-0 z-[67] hidden" });
  const header = shellBar(reg);
  const announcer = h("div", { class: "sr-only", "aria-live": "polite" });
  root.replaceChildren(header, h("div", { class: "flex-1 min-h-0 flex" }, products, ticketPanel), mobileBar, sheet, announcer);

  // ---- products
  const categories = catalog.categories.length
    ? catalog.categories.map((c) => ({ key: "p" + c.id, name: c.name, match: (i) => (i.categories || []).includes(c.id) }))
    : [...new Set(catalog.items.map((i) => i.category).filter(Boolean))].map((n) => ({ key: "c" + n, name: n, match: (i) => i.category === n }));
  function visibleItems() {
    const c = categories.find((x) => x.key === cat);
    return catalog.items.filter((i) => (!c || c.match(i)) && (!q || `${i.name} ${i.label || ""} ${i.sku || ""} ${i.barcode || ""}`.toLowerCase().includes(q)));
  }
  function drawChips() {
    const all = [{ key: "all", name: "All" }, ...categories];
    chips.replaceChildren(...(categories.length ? all.map((c) => h("button", { type: "button", "aria-pressed": String(cat === c.key),
      class: `shrink-0 h-9 px-3.5 rounded-full text-sm font-medium border transition-colors whitespace-nowrap ${cat === c.key ? "bg-ink text-bg border-ink" : "bg-surface text-ink-2 border-line hover:border-line-strong"}`,
      onclick: () => { cat = c.key; drawChips(); drawGrid(); } }, c.name)) : []));
  }
  function drawGrid() {
    const items = visibleItems();
    if (!catalog.items.length) {
      grid.replaceChildren(h("div", { class: "col-span-full" }, emptyState({ icon: "box", title: "Nothing to sell yet", message: "Choose what the till sells under Point of sale → Products on the till, or tick Available in POS on a product.",
        action: h("a", { href: "/app/pos#products", class: "btn mt-4", onclick: (e) => { e.preventDefault(); navigate("/app/pos#products"); } }, icon("box"), "Choose products") })));
      return;
    }
    if (!items.length) { grid.replaceChildren(h("div", { class: "col-span-full" }, emptyState({ icon: "search", title: "No match", message: q ? `Nothing matches “${q}”.` : "No product in this category." }))); return; }
    grid.replaceChildren(...items.map((i) => {
      const inCart = cart.filter((l) => l.item.variant_id === i.variant_id).reduce((a, l) => a + l.qty, 0);
      return h("button", { type: "button", "data-variant": i.variant_id, "aria-label": `${i.name}${i.label ? " " + i.label : ""}, ${money(i.price)}${inCart ? `, ${inCart} on the ticket` : ""}`,
        class: `till-tile group relative flex flex-col text-left rounded-2xl border ${inCart ? "border-accent/60 ring-1 ring-accent/30" : "border-line"} bg-surface overflow-hidden active:scale-[.97] transition-transform hover:border-accent/50 hover:shadow-pop focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-accent/60`,
        onclick: (e) => { add(i); bump(e.currentTarget); } },
        h("div", { class: `relative h-16 sm:h-20 ${tintOf(i)} grid place-items-center` },
          h("span", { class: "text-xl sm:text-2xl font-semibold tracking-tight" }, initials(i.name)),
          inCart ? h("span", { class: "absolute top-2 right-2 min-w-[1.6rem] h-6 px-1.5 rounded-full bg-accent text-accent-ink text-xs font-bold grid place-items-center shadow tabular-nums" }, String(inCart)) : null),
        h("div", { class: "flex-1 flex flex-col p-2.5 sm:p-3 gap-1" },
          h("span", { class: "text-[13px] sm:text-sm font-medium text-ink leading-snug line-clamp-2" }, i.name),
          i.label ? h("span", { class: "text-2xs text-ink-3 truncate" }, i.label) : null,
          h("span", { class: "mt-auto pt-1 text-sm sm:text-base font-semibold tabular-nums text-ink" }, money(i.price))));
    }));
  }
  function bump(el) { el.classList.remove("till-bump"); void el.offsetWidth; el.classList.add("till-bump"); }

  // ---- ticket logic
  function add(item, n = 1) {
    const line = cart.find((l) => l.item.variant_id === item.variant_id && !l.discount && !l.note);
    if (line) line.qty += n; else cart.push({ key: uuid(), item, qty: n, discount: 0, note: "" });
    announcer.textContent = `${item.name} added`;
    changed();
  }
  function changed() { drawGrid(); drawTicket(); reprice(); }
  const estimate = () => cart.reduce((a, l) => a + l.item.price * l.qty * (1 - l.discount / 100), 0);
  const total = () => (priced && !pricing ? Number(priced.gross) : estimate());
  const lineTotal = (l, idx) => (priced && !pricing && priced.lines[idx] ? Number(priced.lines[idx].gross) : l.item.price * l.qty * (1 - l.discount / 100));
  let seq = 0;
  const reprice = debounce(async () => {
    if (!cart.length) { priced = { gross: 0, net: 0, tax: 0, lines: [] }; pricing = null; drawTicket(); return; }
    const my = ++seq;
    pricing = action("pos", "price_preview", { register_id: reg.id, lines: cart.map((l) => ({ variant_id: l.item.variant_id, quantity: l.qty, discount: l.discount })) });
    try { const r = await pricing; if (my === seq) { priced = r; pricing = null; drawTicket(); } }
    catch { if (my === seq) { pricing = null; priced = null; drawTicket(); } }
  }, 180);
  async function exactTotal() { if (pricing) { try { await pricing; } catch { /* estimate */ } } return total(); }
  function reset() { cart = []; customer = null; toInvoice = false; saleUuid = uuid(); resumedFrom = null; priced = null; changed(); }

  // ---- the ticket (panel on wide screens, sheet on phones)
  function ticketBody({ inSheet = false } = {}) {
    const count = cart.reduce((a, l) => a + l.qty, 0);
    const custBtn = h("button", { type: "button", class: `flex items-center gap-2 min-w-0 h-9 px-3 rounded-full border text-sm ${customer ? "border-accent/40 bg-accent-soft/60 text-ink" : "border-dashed border-line-strong text-ink-2 hover:border-accent"}`,
      onclick: () => pickCustomer() }, icon("users", "w-4 h-4 shrink-0"), h("span", { class: "truncate" }, customer ? customer.name : "Add customer"));
    const head = h("div", { class: "flex items-center gap-2 px-4 pt-4 pb-3 border-b border-line" },
      h("div", { class: "flex-1 min-w-0" }, h("div", { class: "text-sm font-semibold text-ink" }, "Ticket", resumedFrom ? h("span", { class: "ml-2 text-2xs font-normal text-ink-3" }, "resumed") : null),
        h("div", { class: "text-2xs text-ink-3" }, count ? `${count} item${count === 1 ? "" : "s"}` : "Empty")),
      custBtn,
      customer ? h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Remove the customer", onclick: () => { customer = null; toInvoice = false; drawTicket(); } }, icon("x", "w-3.5 h-3.5")) : null,
      inSheet ? h("button", { type: "button", class: "btn btn-ghost btn-icon", "aria-label": "Close the ticket", onclick: () => toggleSheet(false) }, icon("chevronDown")) : null);
    const list = cart.length ? h("ul", { class: "flex-1 min-h-0 overflow-y-auto scroll-thin divide-y divide-line" }, cart.map((l, idx) =>
      h("li", { class: "till-line flex items-center gap-3 px-4 py-3" },
        h("button", { type: "button", class: "flex-1 min-w-0 text-left", onclick: () => editLine(l), "aria-label": `Edit ${l.item.name}` },
          h("div", { class: "text-sm font-medium text-ink truncate" }, l.item.name),
          h("div", { class: "text-2xs text-ink-3 truncate" }, `${money(l.item.price)} each`, l.item.label ? ` · ${l.item.label}` : "",
            l.discount ? h("span", { class: "ml-1 text-emerald-600 dark:text-emerald-400 font-medium" }, `−${l.discount}%`) : null, l.note ? ` · ${l.note}` : "")),
        h("div", { class: "flex items-center gap-1 shrink-0" },
          h("button", { type: "button", class: "w-8 h-8 rounded-full border border-line grid place-items-center text-ink-2 hover:border-line-strong active:scale-95", "aria-label": `One less ${l.item.name}`,
            onclick: () => { l.qty -= 1; if (l.qty <= 0) cart = cart.filter((x) => x !== l); changed(); } }, icon(l.qty <= 1 ? "trash" : "minus", "w-3.5 h-3.5")),
          h("span", { class: "w-7 text-center text-sm font-semibold tabular-nums" }, String(l.qty)),
          h("button", { type: "button", class: "w-8 h-8 rounded-full border border-line grid place-items-center text-ink-2 hover:border-line-strong active:scale-95", "aria-label": `One more ${l.item.name}`,
            onclick: () => { l.qty += 1; changed(); } }, icon("plus", "w-3.5 h-3.5"))),
        h("span", { class: `w-20 text-right text-sm font-semibold tabular-nums ${pricing ? "text-ink-3" : "text-ink"}` }, money(lineTotal(l, idx))))))
      : h("div", { class: "flex-1 grid place-items-center px-6 text-center" }, h("div", { class: "space-y-2" },
        h("div", { class: "w-12 h-12 mx-auto rounded-full bg-muted grid place-items-center text-ink-3" }, icon("receipt", "w-6 h-6")),
        h("p", { class: "text-sm font-medium text-ink" }, "No item yet"), h("p", { class: "text-xs text-ink-3" }, "Tap a product, or scan its barcode.")));
    const invoiceToggle = h("label", { class: `flex items-center gap-2 text-sm ${customer ? "text-ink-2" : "text-ink-3"}`, title: customer ? "" : "Add a customer to invoice the ticket" },
      h("input", { type: "checkbox", class: "w-4 h-4 accent-[rgb(var(--accent))]", checked: toInvoice, disabled: !customer, onchange: (e) => { toInvoice = e.target.checked; } }), "Invoice");
    const totals = h("div", { class: "border-t border-line px-4 pt-3 pb-4 space-y-3 bg-subtle/40" },
      h("div", { class: "space-y-1" },
        h("div", { class: "flex justify-between text-xs text-ink-3" }, h("span", {}, "Before tax"), h("span", { class: "tabular-nums" }, priced && !pricing ? money(priced.net) : "…")),
        h("div", { class: "flex justify-between text-xs text-ink-3" }, h("span", {}, "Tax"), h("span", { class: "tabular-nums" }, priced && !pricing ? money(priced.tax) : "…")),
        h("div", { class: "flex justify-between items-baseline pt-1" }, h("span", { class: "text-sm font-semibold text-ink" }, "Total"),
          h("span", { class: "text-2xl font-semibold tabular-nums tracking-tight text-ink" }, money(total())))),
      h("div", { class: "flex items-center gap-2" }, invoiceToggle, h("span", { class: "flex-1" }),
        h("button", { type: "button", class: "btn btn-sm", disabled: !cart.length || !canSell, onclick: () => park(), title: "Keep this ticket for later" }, icon("pause", "w-3.5 h-3.5"), "Park"),
        h("button", { type: "button", class: "btn btn-sm", disabled: !cart.length, onclick: () => clearTicket(), "aria-label": "Clear the ticket" }, icon("trash", "w-3.5 h-3.5"))),
      h("button", { type: "button", class: "w-full h-14 rounded-xl bg-accent text-accent-ink text-lg font-semibold shadow-sm hover:bg-accent/90 active:scale-[.99] transition disabled:opacity-40 disabled:cursor-not-allowed flex items-center justify-center gap-2",
        disabled: !cart.length || !canSell, onclick: () => charge() }, canSell ? `Charge ${money(total())}` : "Selling needs the Cashier role"),
      !canSell ? h("p", { class: "text-2xs text-ink-3 text-center" }, isShowroom() ? "This shared demo is read-only: set up your own company to ring up sales." : "Ask an administrator for the Cashier role to sell.") : null);
    return [head, list, totals];
  }
  function drawTicket() {
    ticketPanel.replaceChildren(...ticketBody());
    const count = cart.reduce((a, l) => a + l.qty, 0);
    mobileBar.replaceChildren(h("div", { class: "flex gap-2" },
      h("button", { type: "button", class: "flex-1 min-w-0 h-14 rounded-xl border border-line bg-surface shadow-pop flex items-center gap-3 px-4 text-left", onclick: () => toggleSheet(true), "aria-label": "Show the ticket" },
        h("span", { class: "relative" }, icon("receipt", "w-5 h-5 text-ink-2"), count ? h("span", { class: "absolute -top-2 -right-2.5 min-w-[1.25rem] h-5 px-1 rounded-full bg-accent text-accent-ink text-2xs font-bold grid place-items-center tabular-nums" }, String(count)) : null),
        h("span", { class: "flex-1 min-w-0" }, h("span", { class: "block text-2xs text-ink-3" }, count ? "Ticket" : "Empty ticket"), h("span", { class: "block text-base font-semibold tabular-nums text-ink truncate" }, money(total()))),
        icon("chevronDown", "w-4 h-4 text-ink-3 rotate-180")),
      h("button", { type: "button", class: "h-14 px-6 rounded-xl bg-accent text-accent-ink text-base font-semibold shadow-pop disabled:opacity-40", disabled: !cart.length || !canSell, onclick: () => charge() }, "Charge")));
    if (!sheet.classList.contains("hidden")) drawSheet();
  }
  function drawSheet() {
    sheet.replaceChildren(
      h("div", { class: "absolute inset-0 bg-black/40 animate-fade-in", onclick: () => toggleSheet(false) }),
      h("div", { class: "absolute inset-x-0 bottom-0 top-[8vh] rounded-t-2xl bg-surface shadow-modal flex flex-col animate-slide-in pb-[env(safe-area-inset-bottom)]", role: "dialog", "aria-modal": "true", "aria-label": "Ticket" },
        h("div", { class: "mx-auto mt-2 w-10 h-1.5 rounded-full bg-line-strong" }), ...ticketBody({ inSheet: true })));
  }
  function toggleSheet(on) { sheet.classList.toggle("hidden", !on); if (on) { drawSheet(); sheet.querySelector("button")?.focus(); } }

  // ---- a line close up: quantity, discount, note
  function editLine(l) {
    let qty = l.qty, disc = l.discount;
    const qtyEl = h("span", { class: "w-16 text-center text-3xl font-semibold tabular-nums" }, String(qty));
    const discBtns = h("div", { class: "flex flex-wrap gap-2" });
    const custom = h("input", { class: "input w-24 h-10", type: "number", min: 0, max: 100, step: 1, inputmode: "numeric", "aria-label": "Discount in percent", value: [0, 5, 10, 20].includes(disc) ? "" : disc, placeholder: "%",
      oninput: () => { disc = Math.max(0, Math.min(100, Number(custom.value || 0))); drawDisc(); } });
    const drawDisc = () => discBtns.replaceChildren(...[0, 5, 10, 20].map((d) => h("button", { type: "button", "aria-pressed": String(disc === d),
      class: `h-10 px-4 rounded-lg border text-sm font-medium ${disc === d ? "bg-ink text-bg border-ink" : "border-line text-ink-2 hover:border-line-strong"}`,
      onclick: () => { disc = d; custom.value = ""; drawDisc(); } }, d ? `−${d}%` : "None")), custom);
    drawDisc();
    const note = h("input", { class: "input", id: "till-note", maxlength: 120, value: l.note, placeholder: "Gift wrap, size swap…" });
    const step = (d) => { qty = Math.max(1, qty + d); qtyEl.textContent = String(qty); };
    const m = modal({
      title: l.item.name, description: `${money(l.item.price)} each${l.item.label ? " · " + l.item.label : ""}`, size: "sm",
      body: h("div", { class: "space-y-5" },
        h("div", { class: "flex items-center justify-center gap-4" },
          h("button", { type: "button", class: "w-12 h-12 rounded-full border border-line grid place-items-center active:scale-95", "aria-label": "One less", onclick: () => step(-1) }, icon("minus", "w-5 h-5")),
          qtyEl,
          h("button", { type: "button", class: "w-12 h-12 rounded-full border border-line grid place-items-center active:scale-95", "aria-label": "One more", onclick: () => step(1) }, icon("plus", "w-5 h-5"))),
        h("div", { class: "space-y-1.5" }, h("div", { class: "text-sm font-medium text-ink" }, "Discount"), discBtns),
        h("div", { class: "space-y-1.5" }, h("label", { for: "till-note", class: "block text-sm font-medium text-ink" }, "Note"), note)),
      actions: [
        { label: "Remove", kind: "danger", onClick: () => { cart = cart.filter((x) => x !== l); changed(); return true; } },
        { label: "Done", kind: "primary", onClick: () => { l.qty = qty; l.discount = disc; l.note = note.value.trim(); changed(); return true; } },
      ],
    });
    return m.result;
  }

  // ---- customer
  function pickCustomer() {
    const input = h("input", { class: "input h-11", type: "search", placeholder: "Name, e-mail or phone", autofocus: true, "aria-label": "Find a customer" });
    const list = h("ul", { class: "space-y-1 min-h-[12rem]" });
    let ctl = null;
    const find = debounce(async () => {
      ctl?.abort(); ctl = new AbortController();
      const term = input.value.trim();
      try {
        const r = await get("/core/parties", { q: term || undefined, limit: 8, order: term ? undefined : "-updated_at", fields: "id,name,email,phone" }, { signal: ctl.signal });
        list.replaceChildren(...(r.data.length ? r.data.map((p) => h("li", {}, h("button", { type: "button", class: "w-full flex items-center gap-3 rounded-lg px-3 py-2.5 text-left hover:bg-subtle focus:bg-subtle focus:outline-none",
          onclick: () => { customer = { id: p.id, name: p.name }; m.close(); drawTicket(); } },
          h("span", { class: `w-8 h-8 rounded-full grid place-items-center text-white text-xs font-semibold ${toneOf(p.id)}` }, initials(p.name)),
          h("span", { class: "flex-1 min-w-0" }, h("span", { class: "block text-sm font-medium text-ink truncate" }, p.name), h("span", { class: "block text-2xs text-ink-3 truncate" }, p.email || p.phone || "")))))
          : [h("li", { class: "text-sm text-ink-3 px-3 py-6 text-center" }, "No customer found.")]));
      } catch (e) { if (e.name !== "AbortError") list.replaceChildren(h("li", {}, problemBox(e))); }
    }, 200);
    input.oninput = find; find();
    const m = modal({ title: "Customer", description: "For an invoice, the customer's account, or simply to know who bought.", size: "md", body: h("div", { class: "space-y-3" }, input, list), actions: [{ label: "Cancel", value: null }] });
  }

  function clearTicket() { if (resumedFrom) { cart = []; saleUuid = uuid(); resumedFrom = null; customer = null; toInvoice = false; priced = null; changed(); toast("Ticket cleared", { hint: "The parked ticket is still waiting under Tickets." }); return; } reset(); }

  // ---- park and resume
  async function park() {
    try {
      const id = await action("pos", "sale_sync", { session_id: session.id, order: orderPayload(false) });
      if (resumedFrom) await action("pos", "sale_cancel", { sale_id: resumedFrom, reason: "Parked again as a new ticket" }).catch(() => {});
      const s = await get(`/pos/sales/${id}`, { fields: "id,name" });
      toast(`Ticket ${s.name} parked`, { hint: "Find it under Tickets to finish it." });
      reset(); toggleSheet(false); refreshTicketsCount();
    } catch (e) { toast(e.detail || e.message, { kind: "error", hint: e.hint }); }
  }
  async function resume(sale) {
    const lines = (await get("/pos/sale_lines", { filter: jf({ sale_id: { eq: sale.id } }), order: "id", limit: 500 })).data;
    cart = lines.map((l) => ({ key: uuid(), item: byVariant.get(l.variant_id) || { variant_id: l.variant_id, product_id: l.variant_id, name: l.name, price: Number(l.gross_amount) / Math.max(1, Number(l.quantity)) },
      qty: Number(l.quantity), discount: Number(l.discount), note: l.note || "" }));
    customer = sale.party ? { id: sale.party.id, name: sale.party.name } : null;
    toInvoice = !!sale.to_invoice; saleUuid = uuid(); resumedFrom = sale.id; priced = null;
    changed();
    toast(`Ticket ${sale.name} resumed`);
  }
  function orderPayload(withPayments, payments = []) {
    return { uuid: saleUuid, party_id: customer?.id || null, to_invoice: !!(toInvoice && customer), service: "counter", source: "pos",
      lines: cart.map((l) => ({ variant_id: l.item.variant_id, quantity: l.qty, discount: l.discount, note: l.note || null })),
      ...(withPayments ? { payments } : {}) };
  }

  // ---- payment
  async function charge() {
    if (!cart.length || !canSell) return;
    toggleSheet(false);
    const due = round2(await exactTotal());
    const pays = [];               // [{method, amount}]
    let methodId = (methods.find((m) => m.kind === "cash") || methods[0])?.id;
    let entry = "";                // what the keypad typed
    const paid = () => round2(pays.reduce((a, p) => a + p.amount, 0));
    const remaining = () => round2(due - paid());
    const methodOf = (id) => methods.find((m) => m.id === id);
    const overlay = h("div", { class: "fixed inset-0 z-[70] bg-bg flex flex-col animate-fade-in", role: "dialog", "aria-modal": "true", "aria-label": "Payment" });
    const problem = h("div", { hidden: true });
    const close = () => { overlay.remove(); document.removeEventListener("keydown", onKey, true); };
    const onKey = (e) => {
      if (document.querySelector("#modals > *")) return;
      if (e.key === "Escape") { e.preventDefault(); close(); }
      else if (/^[0-9]$/.test(e.key) && !e.target.closest?.("input")) { press(e.key); }
      else if (e.key === "Backspace" && !e.target.closest?.("input")) { press("del"); }
      else if ((e.key === "." || e.key === ",") && !e.target.closest?.("input")) { press("."); }
      else if (e.key === "Enter" && !e.target.closest?.("input,button")) { e.preventDefault(); addOrValidate(); }
    };
    document.addEventListener("keydown", onKey, true);
    root.append(overlay);

    function press(k) {
      if (k === "del") entry = entry.slice(0, -1);
      else if (k === ".") { if (!entry.includes(".")) entry = (entry || "0") + "."; }
      else if (entry.includes(".") && entry.split(".")[1].length >= 2) return;
      else entry = (entry === "0" ? "" : entry) + k;
      draw();
    }
    function addPayment(amount) {
      const m = methodOf(methodId);
      if (!m) return;
      amount = round2(amount);
      if (!(amount > 0)) return;
      if (m.kind !== "cash" && amount > remaining()) amount = remaining();          // only cash can be over: the change comes back in cash
      if (m.kind === "pay_later" && !customer) { problem.hidden = false; problem.replaceChildren(problemBox({ detail: "Add a customer to put the ticket on their account." })); return; }
      problem.hidden = true;
      pays.push({ method: m.id, amount }); entry = ""; draw();
    }
    function addOrValidate() { if (remaining() <= 0) validate(); else addPayment(entry ? Number(entry) : remaining()); }
    async function validate(btn) {
      if (remaining() > 0) return;
      problem.hidden = true;
      btn && (btn.disabled = true);
      const merged = [...pays.reduce((acc, p) => acc.set(p.method, round2((acc.get(p.method) || 0) + p.amount)), new Map())].map(([id, amount]) => ({ payment_method_id: id, amount }));
      try {
        const id = await action("pos", "sale_sync", { session_id: session.id, order: orderPayload(true, merged) });
        if (resumedFrom) await action("pos", "sale_cancel", { sale_id: resumedFrom, reason: "Paid as a new ticket" }).catch(() => {});
        const s = await get(`/pos/sales/${id}`, { fields: "id,name,state,gross_total,paid_amount,to_invoice,invoice_id" });
        const change = round2(Math.max(0, paid() - Number(s.gross_total)));
        const lines = cart.map((l, idx) => ({ name: l.item.name, label: l.item.label, qty: l.qty, discount: l.discount, total: lineTotal(l, idx) }));
        close(); receipt(s, { change, lines, pays: pays.map((p) => ({ name: methodOf(p.method)?.name, amount: p.amount })), customer: customer?.name });
        reset(); refreshTicketsCount();
      } catch (e) {
        btn && (btn.disabled = false);
        problem.hidden = false; problem.replaceChildren(problemBox(e));
      }
    }
    let keypad = window.matchMedia("(min-width: 1024px)").matches;
    function draw() {
      const rem = remaining(), over = rem < 0, done = rem <= 0;
      const m = methodOf(methodId);
      const typed = entry ? Number(entry) : null;
      // what a customer is likely to hand over: the amount rounded up to each note (113.74 -> 115, 120, 150)
      const bills = rem > 0 && m?.kind === "cash" ? [...new Set((reg.settings?.bills || [5, 10, 20, 50, 100]).map(Number).filter((b) => b > 0).map((b) => Math.ceil(rem / b) * b))]
        .filter((v) => v > rem + 0.004).sort((a, b) => a - b).slice(0, 3) : [];
      const quick = rem > 0 ? [rem, ...bills] : [];
      const key = (k, label = k) => h("button", { type: "button", class: "h-14 sm:h-16 rounded-xl bg-surface border border-line text-xl font-semibold text-ink active:scale-95 active:bg-subtle transition",
        onclick: () => press(k), "aria-label": k === "del" ? "Delete" : label }, k === "del" ? icon("chevronLeft", "w-6 h-6 mx-auto") : label);
      const validateBtn = h("button", { type: "button", "data-validate": "",
        class: "h-14 px-8 rounded-xl bg-accent text-accent-ink text-lg font-semibold shadow-sm disabled:opacity-40 disabled:cursor-not-allowed hover:bg-accent/90 active:scale-[.99] transition flex items-center justify-center gap-2 flex-1 sm:flex-none sm:min-w-[16rem]",
        disabled: !done, onclick: (e) => validate(e.currentTarget) }, icon("check", "w-6 h-6"), done ? "Validate" : `${money(rem)} left`);
      overlay.replaceChildren(
        h("div", { class: "h-14 shrink-0 flex items-center gap-2 px-3 sm:px-5 border-b border-line bg-surface pt-[env(safe-area-inset-top)]" },
          h("button", { type: "button", class: "btn btn-ghost h-10 gap-1.5", onclick: close }, icon("chevronLeft"), "Ticket"),
          h("span", { class: "flex-1 text-center text-sm font-semibold text-ink" }, "Payment"),
          h("span", { class: "text-sm text-ink-2 truncate max-w-[8rem] sm:max-w-none" }, customer ? customer.name : "")),
        h("div", { class: "flex-1 min-h-0 overflow-y-auto scroll-thin" }, h("div", { class: "max-w-5xl mx-auto p-4 sm:p-6 grid gap-5 lg:gap-8 lg:grid-cols-2" },
          // what is due and what was paid
          h("div", { class: "space-y-4" },
            h("div", { class: `rounded-2xl border p-5 sm:p-6 text-center transition-colors ${done ? "border-emerald-300/70 bg-emerald-50 dark:border-emerald-400/25 dark:bg-emerald-500/10" : "border-line bg-surface"}` },
              h("div", { class: `text-xs uppercase tracking-wide font-semibold ${done ? "text-emerald-700 dark:text-emerald-300" : "text-ink-3"}` }, done ? (over ? "Change to give" : "Paid in full") : "Left to pay"),
              h("div", { class: `mt-1 text-5xl sm:text-6xl font-semibold tabular-nums tracking-tight ${done ? "text-emerald-700 dark:text-emerald-300" : "text-ink"}` }, money(Math.abs(rem))),
              h("div", { class: "mt-1.5 text-sm text-ink-3" }, `Total ${money(due)}${toInvoice && customer ? " · invoiced to " + customer.name : ""}`)),
            pays.length ? h("ul", { class: "rounded-xl border border-line bg-surface divide-y divide-line" }, pays.map((p, i) => h("li", { class: "flex items-center gap-3 px-4 py-3" },
              icon(METHOD_ICON[methodOf(p.method)?.kind] || "receipt", "w-4 h-4 text-ink-3"), h("span", { class: "flex-1 text-sm text-ink" }, methodOf(p.method)?.name),
              h("span", { class: "text-sm font-semibold tabular-nums" }, money(p.amount)),
              h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Remove this payment", onclick: () => { pays.splice(i, 1); draw(); } }, icon("x", "w-3.5 h-3.5"))))) : null,
            problem),
          // how it is paid
          h("div", { class: "space-y-4" },
            h("div", { class: `grid ${methods.length > 2 ? "grid-cols-3" : "grid-cols-2"} gap-2`, role: "radiogroup", "aria-label": "Payment method" }, methods.map((pm) => {
              const disabled = pm.kind === "pay_later" && !customer;
              return h("button", { type: "button", role: "radio", "aria-checked": String(pm.id === methodId), disabled, title: disabled ? "Add a customer to use their account" : "",
                class: `flex flex-col items-center justify-center gap-1.5 h-20 rounded-xl border text-sm font-medium transition ${pm.id === methodId ? "border-accent ring-2 ring-accent/30 bg-accent-soft/60 text-ink" : "border-line bg-surface text-ink-2 hover:border-line-strong"} disabled:opacity-40`,
                onclick: () => { methodId = pm.id; entry = ""; draw(); } }, icon(METHOD_ICON[pm.kind] || "receipt", "w-6 h-6"), h("span", { class: "text-center leading-tight px-1" }, pm.name));
            })),
            quick.length ? h("div", { class: "space-y-1.5" }, h("div", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3" }, m?.kind === "cash" ? "Received" : "Amount"),
              h("div", { class: "grid grid-cols-2 sm:grid-cols-4 gap-2" }, quick.map((v, i) => h("button", { type: "button",
                class: `h-12 px-3 rounded-xl border text-base font-semibold tabular-nums active:scale-95 transition ${i === 0 ? "border-accent/50 bg-accent-soft/50 text-ink" : "border-line bg-surface text-ink hover:border-line-strong"}`,
                onclick: () => addPayment(v) }, i === 0 ? h("span", {}, h("span", { class: "block text-2xs font-medium text-ink-3 -mb-0.5" }, "Exact"), money(v)) : money(v))))) : null,
            rem > 0 ? (keypad ? h("div", { class: "rounded-xl border border-line bg-subtle/50 p-3 space-y-3" },
              h("div", { class: "flex items-baseline justify-between px-1" }, h("span", { class: "text-sm text-ink-3" }, "Other amount"),
                h("span", { class: `text-3xl font-semibold tabular-nums ${entry ? "text-ink" : "text-ink-3"}` }, entry ? money(typed) : money(0))),
              h("div", { class: "grid grid-cols-3 gap-2" }, ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "del"].map((k) => key(k, k === "." ? (1.1).toLocaleString().charAt(1) : k))),
              h("button", { type: "button", class: "w-full h-12 rounded-xl bg-ink text-bg text-base font-semibold disabled:opacity-40 active:scale-[.99]", disabled: !entry,
                onclick: () => addPayment(Number(entry)) }, entry ? `Add ${money(typed)} ${m ? "in " + m.name.toLowerCase() : ""}` : "Type an amount"))
              : h("button", { type: "button", class: "w-full h-12 rounded-xl border border-dashed border-line-strong text-sm font-medium text-ink-2 hover:border-accent", onclick: () => { keypad = true; draw(); } },
                  "Other amount…")) : null))),
        h("div", { class: "shrink-0 border-t border-line bg-surface px-3 sm:px-5 py-3 pb-[max(0.75rem,env(safe-area-inset-bottom))]" },
          h("div", { class: "max-w-5xl mx-auto flex items-center gap-4" },
            h("div", { class: "hidden sm:block flex-1 min-w-0 text-sm text-ink-2" },
              pays.length ? `Received ${money(paid())} of ${money(due)}` : `Pick a method, then the amount received.`,
              over ? h("span", { class: "ml-2 font-semibold text-emerald-700 dark:text-emerald-300" }, `Change ${money(-rem)}`) : null),
            validateBtn)));
    }
    draw();
    overlay.querySelector('[aria-checked="true"]')?.focus();
  }

  // ---- receipt
  function receipt(s, { change, lines, pays, customer: custName }) {
    const printable = () => {
      const el = h("div", { id: "print-receipt" },
        h("div", { class: "r-center r-strong" }, reg.receipt_header || reg.name),
        h("div", { class: "r-center" }, `${s.name} · ${new Date().toLocaleString()}`),
        custName ? h("div", { class: "r-center" }, custName) : null,
        h("hr"),
        ...lines.map((l) => h("div", { class: "r-row" }, h("span", {}, `${l.qty} × ${l.name}${l.discount ? ` (−${l.discount}%)` : ""}`), h("span", {}, money(l.total)))),
        h("hr"),
        h("div", { class: "r-row r-strong" }, h("span", {}, "Total"), h("span", {}, money(s.gross_total))),
        ...pays.map((p) => h("div", { class: "r-row" }, h("span", {}, p.name), h("span", {}, money(p.amount)))),
        change ? h("div", { class: "r-row" }, h("span", {}, "Change"), h("span", {}, money(change))) : null,
        h("hr"),
        reg.receipt_footer ? h("div", { class: "r-center" }, reg.receipt_footer) : null);
      document.getElementById("print-receipt")?.remove();
      document.body.append(el);
      document.documentElement.classList.add("printing-receipt");
      const done = () => { document.documentElement.classList.remove("printing-receipt"); el.remove(); window.removeEventListener("afterprint", done); };
      window.addEventListener("afterprint", done);
      window.print();
    };
    const overlay = h("div", { class: "fixed inset-0 z-[70] bg-bg flex items-center justify-center p-4 animate-fade-in", role: "dialog", "aria-modal": "true", "aria-label": "Sale complete" });
    const next = h("button", { type: "button", class: "w-full h-14 rounded-xl bg-accent text-accent-ink text-lg font-semibold hover:bg-accent/90 active:scale-[.99]", onclick: () => { overlay.remove(); search.focus(); } }, "New sale");
    overlay.append(h("div", { class: "w-full max-w-sm space-y-6 text-center" },
      h("div", { class: "mx-auto w-20 h-20 rounded-full bg-emerald-500 text-white grid place-items-center till-pop shadow-lg" }, icon("check", "w-10 h-10")),
      h("div", {},
        h("div", { class: "text-sm text-ink-3" }, `${s.name}${s.invoice_id ? " · invoiced" : ""}`),
        h("div", { class: "text-4xl font-semibold tabular-nums tracking-tight text-ink mt-1" }, money(s.gross_total)),
        h("div", { class: "text-sm text-ink-2 mt-1" }, pays.map((p) => p.name).join(" + "))),
      change ? h("div", { class: "rounded-2xl bg-emerald-50 dark:bg-emerald-500/10 border border-emerald-200 dark:border-emerald-400/20 px-4 py-4" },
        h("div", { class: "text-xs uppercase tracking-wide font-semibold text-emerald-700 dark:text-emerald-300" }, "Change to give"),
        h("div", { class: "text-4xl font-semibold tabular-nums text-emerald-700 dark:text-emerald-300 mt-0.5" }, money(change))) : null,
      h("div", { class: "space-y-2" }, next,
        h("button", { type: "button", class: "w-full h-12 rounded-xl border border-line bg-surface text-base font-medium text-ink flex items-center justify-center gap-2 hover:border-line-strong", onclick: printable }, icon("printer", "w-5 h-5"), "Print receipt"))));
    root.append(overlay);
    next.focus();
  }

  // ---- tickets of the session: parked ones to resume or cancel, paid ones to look at or refund
  const ticketsBtn = header.querySelector("[data-tickets]");
  async function refreshTicketsCount() {
    try {
      const r = await get("/pos/sales", { filter: jf({ session_id: { eq: session.id }, state: { eq: "draft" } }), fields: "id", limit: 100 });
      const n = r.data.length;
      const dot = ticketsBtn?.querySelector("[data-count]");
      if (dot) { dot.textContent = String(n); dot.hidden = !n; }
    } catch { /* not critical */ }
  }
  async function ticketsDrawer(tab = "open") {
    const panel = h("div", { class: "space-y-3" });
    const tabs = h("div", { class: "seg" });
    const m = modal({ title: "Tickets", description: `${session.name} · this session`, size: "lg", body: h("div", { class: "space-y-4" }, tabs, panel), actions: [{ label: "Close", value: null }] });
    async function draw() {
      tabs.replaceChildren(...[["open", "Parked"], ["paid", "Paid"]].map(([k, label]) => h("button", { type: "button", "aria-pressed": String(tab === k), onclick: () => { tab = k; draw(); } }, label)));
      panel.replaceChildren(h("div", { class: "skeleton h-32" }));
      const r = await get("/pos/sales", { filter: jf({ session_id: { eq: session.id }, state: tab === "open" ? { eq: "draft" } : { in: ["paid", "done"] } }), order: "-ordered_at", limit: 200,
        fields: "id,name,state,ordered_at,gross_total,party_id,to_invoice,refund_of_id", expand: "party_id" });
      if (!r.data.length) { panel.replaceChildren(h("p", { class: "text-sm text-ink-3 py-8 text-center" }, tab === "open" ? "No parked ticket." : "No paid ticket yet.")); return; }
      panel.replaceChildren(h("ul", { class: "divide-y divide-line rounded-xl border border-line" }, r.data.map((s) => {
        const [label, cls] = STATE[s.state] || [s.state, "badge-gray"];
        return h("li", { class: "flex flex-wrap items-center gap-3 px-4 py-3" },
          h("div", { class: "flex-1 min-w-[10rem]" }, h("div", { class: "text-sm font-medium text-ink" }, s.name, s.refund_of_id ? h("span", { class: "ml-1.5 text-2xs text-rose-600 dark:text-rose-400" }, "refund") : null),
            h("div", { class: "text-2xs text-ink-3" }, new Date(s.ordered_at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }), " · ", s.party?.name || "Walk-in customer")),
          badge(label, cls), h("span", { class: "w-24 text-right text-sm font-semibold tabular-nums" }, money(s.gross_total)),
          tab === "open" ? h("div", { class: "flex gap-2" },
            canSell ? h("button", { type: "button", class: "btn btn-sm btn-primary", onclick: async () => {
              if (cart.length) { toast("Finish or park the current ticket first", { kind: "info" }); return; }
              m.close(); await resume(s);
            } }, "Resume") : null,
            canSell ? h("button", { type: "button", class: "btn btn-sm", onclick: async (e) => {
              e.currentTarget.disabled = true;
              try { await action("pos", "sale_cancel", { sale_id: s.id, reason: "Cancelled at the till" }); toast(`${s.name} cancelled`); draw(); refreshTicketsCount(); }
              catch (err) { toast(err.detail || err.message, { kind: "error" }); }
            } }, "Cancel") : null)
            : h("button", { type: "button", class: "btn btn-sm", onclick: () => { m.close(); ticketDialog(s.id, { currency: cur, methods, register: reg, onChange: () => refreshTicketsCount() }); } }, "Open"));
      })));
    }
    draw();
  }

  // ---- header and the closed register
  function shellBar(r) {
    const back = h("a", { href: "/app/pos", class: "btn btn-ghost btn-icon h-10 w-10", "aria-label": "Leave the till", onclick: (e) => { e.preventDefault(); navigate("/app/pos"); } }, icon("chevronLeft", "w-5 h-5"));
    const left = h("div", { class: "flex items-center gap-2 min-w-0 flex-1" }, back,
      h("span", { class: "grid place-items-center w-8 h-8 rounded-lg bg-accent-soft text-accent shrink-0" }, icon("store", "w-4 h-4")),
      h("div", { class: "min-w-0 leading-tight" }, h("div", { class: "text-sm font-semibold text-ink truncate" }, r ? r.name : "Till"),
        r && session ? h("div", { class: "text-2xs text-ink-3 truncate" }, session.state === "open" ? `${session.name} · ${state.me?.user?.login || ""}` : "Closed") : null));
    const right = h("div", { class: "flex items-center gap-1.5" });
    if (r && session && session.state === "open") {
      right.append(
        h("button", { type: "button", "data-tickets": "", class: "btn h-10 relative", onclick: () => ticketsDrawer("open") }, icon("receipt"), h("span", { class: "hidden sm:inline" }, "Tickets"),
          h("span", { "data-count": "", hidden: true, class: "absolute -top-1.5 -right-1.5 min-w-[1.25rem] h-5 px-1 rounded-full bg-amber-500 text-white text-2xs font-bold grid place-items-center" })),
        canSell ? h("button", { type: "button", class: "btn h-10", onclick: () => closeSessionDialog({ reg: r, session, methods, currency: cur }).then((done) => done && navigate("/app/pos")) },
          icon("lock"), h("span", { class: "hidden sm:inline" }, "Close session")) : null);
    }
    return h("header", { class: "h-14 shrink-0 flex items-center gap-2 px-2 sm:px-4 border-b border-line bg-surface pt-[env(safe-area-inset-top)]" }, left, right);
  }
  function center(el) { return h("div", { class: "flex-1 grid place-items-center overflow-y-auto" }, el); }
  function closedScreen() {
    root.replaceChildren(shellBar(reg), center(h("div", { class: "w-full max-w-sm p-6 text-center space-y-5" },
      h("div", { class: "mx-auto w-16 h-16 rounded-2xl bg-muted grid place-items-center text-ink-3" }, icon("lock", "w-7 h-7")),
      h("div", {}, h("h2", { class: "text-lg font-semibold text-ink" }, `${reg.name} is closed`),
        h("p", { class: "text-sm text-ink-3 mt-1" }, canSell ? "Open a session to start selling: count the cash in the drawer first." : "A cashier opens the session before the first sale.")),
      canSell ? h("button", { type: "button", class: "w-full h-12 rounded-xl bg-accent text-accent-ink font-semibold", onclick: () => openSessionDialog({ reg, last: session, currency: cur }).then((id) => id && navigate(`/app/pos/till?register=${reg.id}`, { replace: true })) },
        "Open session") : null)));
  }

  function cleanupOnLeave() {
    main.addEventListener("view:leave", () => { document.body.style.overflow = prevOverflow; document.getElementById("print-receipt")?.remove(); }, { once: true });
  }

  // keyboard: "/" searches; the till keeps focus on the search for a scanner
  const onKey = (e) => {
    if (document.querySelector("#modals > *") || root.querySelector('[aria-label="Payment"],[aria-label="Sale complete"]')) return;
    if (e.key === "/" && !e.target.closest?.("input,textarea")) { e.preventDefault(); search.focus(); }
  };
  document.addEventListener("keydown", onKey);
  main.addEventListener("view:leave", () => document.removeEventListener("keydown", onKey), { once: true });
  cleanupOnLeave();

  drawChips(); drawGrid(); changed(); refreshTicketsCount();
  if (query.tickets === "open") ticketsDrawer("open");
  if (window.matchMedia("(min-width: 1024px)").matches) search.focus();
}
