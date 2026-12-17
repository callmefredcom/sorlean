// Point of sale (/app/pos): the registers at a glance. For each register, today's session (open or the last one closed),
// its takings, tickets, payment methods, sales by hour and best sellers; the recent tickets with their lines and payments;
// the past sessions with their cash count. Cashiers (pos write) open and close sessions here and refund tickets; the
// till itself is /app/pos/till (views/till.js), which shares the dialogs below. The database decides everything:
// pos.session_open / session_close, pos.sale_refund + sale_pay, pos.sale_cancel.
import { get, post, patch, del, action } from "../api.js";
import { recordHref } from "../spec.js";
import { canRead, canWrite, isShowroom } from "../state.js";
import { h, icon, clear, toast, modal, emptyState, forbiddenState, fmtMoney, fmtDate, fmtRelative, badge, popover, debounce } from "../ui.js";
import { problemBox } from "../forms.js";
import { navigate } from "../router.js";
import { openLabels, labelActionFor } from "../labels.js";
import { viewPage, reloadOnCompanyChange } from "./entity/common.js";

export const STATE = { draft: ["Open", "badge-amber"], paid: ["Paid", "badge-green"], done: ["Closed", "badge-gray"], cancelled: ["Cancelled", "badge-gray"] };
export const METHOD_ICON = { cash: "cash", bank: "card", pay_later: "users", online: "globe" };
const METHOD_TONE = { cash: "bg-emerald-500", bank: "bg-sky-500", pay_later: "bg-violet-500", online: "bg-amber-500" };
const time = (iso) => new Date(iso).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
const jf = (f) => JSON.stringify(f);

/** Everything a register's screen needs: the register, its payment methods, its current (or last) session. */
export async function loadRegister(id) {
  const reg = await get(`/pos/registers/${id}`);
  const [methods, sessions] = await Promise.all([
    reg.payment_method_ids?.length ? get("/pos/payment_methods", { filter: jf({ id: { in: reg.payment_method_ids }, active: { eq: true } }), order: "sequence,name", limit: 50 }) : { data: [] },
    get("/pos/sessions", { filter: jf({ register_id: { eq: id } }), order: "-id", limit: 5, expand: "user_id" }),
  ]);
  // the open session if there is one (a register has at most one), else the latest
  return { reg, methods: methods.data, session: sessions.data.find((x) => x.state !== "closed") || sessions.data[0] || null };
}

// ------------------------------------------------------------------ the overview
export async function renderPos(main) {
  const { countEl, body } = viewPage(main, { title: "Point of sale", description: "Your registers today: takings, tickets and cash, and the sessions before." });
  if (!canRead("pos")) { clear(body).append(forbiddenState("the point of sale")); return; }
  reloadOnCompanyChange(main);
  const wrap = h("div", { class: "px-4 sm:px-6 pb-10 space-y-8" });
  clear(body).append(wrap);
  wrap.append(h("div", { class: "skeleton h-64 rounded-2xl" }), h("div", { class: "grid lg:grid-cols-2 gap-4" }, h("div", { class: "skeleton h-72 rounded-xl" }), h("div", { class: "skeleton h-72 rounded-xl" })));

  async function load() {
    try {
      const regs = (await get("/pos/registers", { filter: jf({ active: { eq: true } }), order: "name", limit: 50 })).data;
      countEl.textContent = regs.length ? `${regs.length} register${regs.length === 1 ? "" : "s"}` : "";
      if (!regs.length) {
        clear(wrap).append(emptyState({ icon: "store", title: "No register yet",
          message: "A register is a shop or a counter: its payment methods, its warehouse and its price list. Create one, mark products as available in POS, and the till is ready.",
          action: h("a", { href: "/app/help/point-of-sale", class: "btn mt-4" }, icon("info"), "How the point of sale works") }));
        return;
      }
      const blocks = await Promise.all(regs.map(registerBlock));
      const sessions = await sessionsTable(regs);
      clear(wrap).append(...blocks, productsPanel(regs), sessions);
      if (location.hash === "#products") wrap.querySelector("#products")?.scrollIntoView({ block: "start" });
    } catch (e) {
      clear(wrap).append(e.status === 403 ? forbiddenState("the point of sale") : emptyState({ icon: "alert", title: "Couldn't load the point of sale", message: e.detail || e.message }));
    }
  }

  async function registerBlock(reg) {
    const { methods, session } = await loadRegister(reg.id);
    const cur = (await get("/core/companies/" + reg.company_id, { fields: "id,currency_id", expand: "currency_id" }).catch(() => null))?.currency?.code;
    const money = (v) => fmtMoney(v, cur);
    const open = session && session.state !== "closed";
    const sales = session ? (await get("/pos/sales", { filter: jf({ session_id: { eq: session.id } }), order: "-ordered_at", limit: 1000,
      fields: "id,name,state,ordered_at,gross_total,party_id,refund_of_id,to_invoice", expand: "party_id" })).data : [];
    const ids = sales.map((s) => s.id);
    const [pays, lines] = ids.length ? await Promise.all([
      get("/pos/payments", { filter: jf({ sale_id: { in: ids } }), limit: 5000, fields: "id,sale_id,payment_method_id,amount,is_change" }),
      get("/pos/sale_lines", { filter: jf({ sale_id: { in: sales.filter((s) => s.state === "paid" || s.state === "done").map((s) => s.id).concat([0]) } }), limit: 5000, fields: "variant_id,name,quantity,gross_amount" }),
    ]) : [{ data: [] }, { data: [] }];
    const counted = sales.filter((s) => s.state === "paid" || s.state === "done");
    const takings = counted.reduce((a, s) => a + Number(s.gross_total), 0);
    const tickets = counted.filter((s) => !s.refund_of_id).length, refunds = counted.filter((s) => s.refund_of_id).length;
    const drafts = sales.filter((s) => s.state === "draft");
    const byMethod = methods.map((m) => ({ m, amount: pays.data.filter((p) => p.payment_method_id === m.id && counted.some((s) => s.id === p.sale_id)).reduce((a, p) => a + Number(p.amount), 0) }))
      .filter((x) => x.amount !== 0);
    const positive = byMethod.reduce((a, x) => a + Math.max(0, x.amount), 0) || 1;

    // hour by hour
    const hours = new Map();
    for (const s of counted) { const hr = new Date(s.ordered_at).getHours(); hours.set(hr, (hours.get(hr) || 0) + Number(s.gross_total)); }
    const span = hours.size ? [Math.min(...hours.keys(), 9), Math.max(...hours.keys(), 17)] : [9, 17];
    const maxHour = Math.max(1, ...hours.values());
    const hourBars = h("div", { class: "flex items-end gap-1 h-28", role: "img", "aria-label": "Takings by hour" },
      Array.from({ length: span[1] - span[0] + 1 }, (_, i) => {
        const hr = span[0] + i, v = hours.get(hr) || 0;
        return h("div", { class: "flex-1 flex flex-col items-center gap-1 min-w-0 h-full justify-end", title: `${String(hr).padStart(2, "0")}:00 — ${money(v)}` },
          h("div", { class: `w-full rounded-t-md ${v ? "bg-accent" : "bg-muted"} transition-all`, style: `height:${v ? Math.max(6, (v / maxHour) * 100) : 4}%` }),
          h("span", { class: "text-2xs text-ink-3 tabular-nums" }, String(hr)));
      }));

    // best sellers
    const prod = new Map();
    for (const l of lines.data) {
      const x = prod.get(l.variant_id) || { name: l.name || "Product", qty: 0, gross: 0 }; x.qty += Number(l.quantity); x.gross += Number(l.gross_amount); prod.set(l.variant_id, x);
    }
    const top = [...prod.values()].filter((x) => x.qty > 0).sort((a, b) => b.gross - a.gross).slice(0, 6);
    const topMax = Math.max(1, ...top.map((x) => x.gross));

    const actions = [];
    if (canWrite("pos")) {
      actions.push(h("a", { href: `/app/pos/till?register=${reg.id}`, class: "btn btn-primary h-10 px-4 text-sm", onclick: (e) => { e.preventDefault(); navigate(`/app/pos/till?register=${reg.id}`); } },
        icon("store"), open ? "Open the till" : "Go to the till"));
      if (open) actions.push(h("button", { type: "button", class: "btn h-10", onclick: () => closeSessionDialog({ reg, session, methods, currency: cur }).then((done) => done && load()) }, icon("lock"), "Close session"));
      else actions.push(h("button", { type: "button", class: "btn h-10", onclick: () => openSessionDialog({ reg, last: session, currency: cur }).then((id) => id && load()) }, icon("play"), "Open session"));
    } else if (isShowroom() || canRead("pos")) {
      actions.push(h("a", { href: `/app/pos/till?register=${reg.id}`, class: "btn h-10", onclick: (e) => { e.preventDefault(); navigate(`/app/pos/till?register=${reg.id}`); } }, icon("eye"), "Look at the till"));
    }

    const stat = (label, value, sub) => h("div", { class: "min-w-0" }, h("div", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3" }, label),
      h("div", { class: "text-xl font-semibold tabular-nums text-ink mt-0.5" }, value), sub ? h("div", { class: "text-2xs text-ink-3 mt-0.5" }, sub) : null);

    const hero = h("section", { class: "min-w-0 rounded-2xl border border-line bg-surface overflow-hidden" },
      h("div", { class: `h-1 ${open ? "bg-emerald-500" : "bg-zinc-300 dark:bg-zinc-600"}` }),
      h("div", { class: "p-5 sm:p-6 grid gap-6 lg:grid-cols-[minmax(0,1.1fr)_minmax(0,1fr)]" },
        h("div", { class: "space-y-5 min-w-0" },
          h("div", { class: "flex flex-wrap items-start gap-3" },
            h("span", { class: "grid place-items-center w-11 h-11 rounded-xl bg-accent-soft text-accent shrink-0" }, icon("store", "w-5 h-5")),
            h("div", { class: "flex-1 min-w-0" },
              h("h2", { class: "text-base font-semibold text-ink truncate" }, reg.name),
              h("div", { class: "flex items-center gap-2 text-xs text-ink-3 mt-0.5 min-w-0" },
                open ? h("span", { class: "inline-flex items-center gap-1.5 text-emerald-700 dark:text-emerald-300 font-medium shrink-0" },
                  h("span", { class: "relative flex w-2 h-2" }, h("span", { class: "absolute inline-flex w-full h-full rounded-full bg-emerald-400 opacity-60 animate-ping pulse" }), h("span", { class: "relative w-2 h-2 rounded-full bg-emerald-500" })), "Open")
                  : h("span", { class: "inline-flex items-center gap-1.5 font-medium shrink-0" }, h("span", { class: "w-2 h-2 rounded-full bg-zinc-400" }), "Closed"),
                h("span", { class: "truncate" }, session ? [session.name || "Session", open ? "since " + time(session.opened_at) : "closed " + fmtRelative(session.closed_at), session.user?.login].filter(Boolean).join(" · ") : "never opened"))),
            h("div", { class: "flex flex-wrap gap-2 w-full sm:w-auto" }, actions)),
          h("div", {},
            h("div", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3" }, open ? "Takings this session" : session ? "Takings of the last session" : "Takings"),
            h("div", { class: "text-4xl sm:text-5xl font-semibold tracking-tight tabular-nums text-ink mt-1" }, money(takings))),
          h("div", { class: "grid grid-cols-3 gap-4" },
            stat("Tickets", String(tickets), refunds ? `${refunds} refund${refunds === 1 ? "" : "s"}` : "no refund"),
            stat("Average ticket", tickets ? money(takings / Math.max(1, tickets)) : "—"),
            stat("Cash in drawer", session ? money(Number(session.cash_opening) + pays.data.filter((p) => methods.find((m) => m.id === p.payment_method_id)?.kind === "cash" && counted.some((s) => s.id === p.sale_id)).reduce((a, p) => a + Number(p.amount), 0)) : "—",
              session ? `float ${money(session.cash_opening)}` : null)),
          drafts.length ? h("div", { class: "flex items-start gap-2.5 rounded-lg border border-amber-300/70 dark:border-amber-400/30 bg-amber-50 dark:bg-amber-400/10 px-3 py-2.5 text-sm" },
            icon("clock", "w-4 h-4 mt-0.5 text-amber-600 dark:text-amber-300"),
            h("div", { class: "flex-1 min-w-0" },
              h("div", { class: "font-medium text-ink" }, `${drafts.length} ticket${drafts.length === 1 ? "" : "s"} waiting at the counter`),
              h("div", { class: "text-xs text-ink-2" }, "Unpaid tickets must be paid or cancelled before the session closes.")),
            canWrite("pos") ? h("a", { href: `/app/pos/till?register=${reg.id}&tickets=open`, class: "btn btn-sm", onclick: (e) => { e.preventDefault(); navigate(`/app/pos/till?register=${reg.id}&tickets=open`); } }, "Resolve") : null) : null),
        h("div", { class: "space-y-5 min-w-0" },
          h("div", { class: "space-y-2" },
            h("div", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "By payment method"),
            byMethod.length ? h("div", { class: "space-y-2.5" },
              h("div", { class: "flex h-3 rounded-full overflow-hidden bg-muted" }, byMethod.filter((x) => x.amount > 0).map((x) =>
                h("div", { class: METHOD_TONE[x.m.kind] || "bg-zinc-400", style: `width:${(x.amount / positive) * 100}%`, title: `${x.m.name}: ${money(x.amount)}` }))),
              h("div", { class: "flex flex-wrap gap-x-5 gap-y-2" }, byMethod.map((x) =>
                h("div", { class: "flex items-center gap-2 text-sm" }, h("span", { class: `w-2.5 h-2.5 rounded-sm shrink-0 ${METHOD_TONE[x.m.kind] || "bg-zinc-400"}` }),
                  h("span", { class: "text-ink-2" }, x.m.name), h("span", { class: "font-medium tabular-nums text-ink" }, money(x.amount))))))
              : h("p", { class: "text-sm text-ink-3" }, "Nothing paid yet.")),
          h("div", { class: "space-y-2" }, h("div", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "By hour"), hourBars))));

    const recent = h("section", { class: "min-w-0 rounded-xl border border-line bg-surface" },
      h("div", { class: "flex items-center gap-2 px-4 py-3 border-b border-line" }, h("h3", { class: "text-sm font-semibold text-ink" }, "Recent tickets"),
        h("span", { class: "text-xs text-ink-3" }, session ? session.name : "")),
      sales.length ? h("ul", { class: "divide-y divide-line max-h-[26rem] overflow-y-auto scroll-thin" }, sales.slice(0, 40).map((s) => {
        const sp = pays.data.filter((p) => p.sale_id === s.id && !p.is_change);
        const kinds = [...new Set(sp.map((p) => methods.find((m) => m.id === p.payment_method_id)?.kind).filter(Boolean))];
        const [label, cls] = STATE[s.state] || [s.state, "badge-gray"];
        return h("li", {}, h("button", { type: "button", class: "w-full flex items-center gap-3 px-4 py-2.5 text-left hover:bg-subtle/70 focus-visible:bg-subtle focus:outline-none",
          onclick: () => ticketDialog(s.id, { currency: cur, methods, onChange: load }) },
          h("span", { class: "w-12 text-xs tabular-nums text-ink-3 shrink-0" }, time(s.ordered_at)),
          h("div", { class: "flex-1 min-w-0" },
            h("div", { class: "text-sm font-medium text-ink truncate" }, s.name, s.refund_of_id ? h("span", { class: "ml-1.5 text-2xs font-normal text-rose-600 dark:text-rose-400" }, "refund") : null),
            h("div", { class: "text-2xs text-ink-3 truncate" }, s.party?.name || "Walk-in customer", s.to_invoice ? " · invoiced" : "")),
          h("span", { class: "hidden sm:flex items-center gap-1 text-ink-3" }, kinds.map((k) => icon(METHOD_ICON[k] || "receipt", "w-3.5 h-3.5"))),
          badge(label, cls),
          h("span", { class: `w-20 sm:w-24 shrink-0 text-right text-sm font-semibold tabular-nums ${Number(s.gross_total) < 0 ? "text-rose-600 dark:text-rose-400" : "text-ink"}` }, money(s.gross_total))));
      })) : h("p", { class: "px-4 py-6 text-sm text-ink-3" }, "No ticket yet."));

    const best = h("section", { class: "min-w-0 rounded-xl border border-line bg-surface" },
      h("div", { class: "px-4 py-3 border-b border-line" }, h("h3", { class: "text-sm font-semibold text-ink" }, "Best sellers")),
      top.length ? h("ul", { class: "p-4 space-y-3" }, top.map((x, i) => h("li", { class: "space-y-1" },
        h("div", { class: "flex items-baseline gap-2 text-sm" }, h("span", { class: "text-2xs tabular-nums text-ink-3 w-4" }, String(i + 1)),
          h("span", { class: "flex-1 min-w-0 truncate text-ink" }, x.name), h("span", { class: "text-xs text-ink-3 tabular-nums" }, `× ${Number(x.qty)}`),
          h("span", { class: "font-medium tabular-nums text-ink w-24 text-right" }, money(x.gross))),
        h("div", { class: "ml-6 h-1.5 rounded-full bg-muted overflow-hidden" }, h("div", { class: "h-full rounded-full bg-accent/80", style: `width:${(x.gross / topMax) * 100}%` })))))
        : h("p", { class: "px-4 py-6 text-sm text-ink-3" }, "Nothing sold yet."));

    return h("div", { class: "space-y-4" }, hero, h("div", { class: "grid gap-4 lg:grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)]" }, recent, best));
  }

  async function sessionsTable(regs) {
    const rows = (await get("/pos/sessions", { filter: jf({ register_id: { in: regs.map((r) => r.id) } }), order: "-id", limit: 12, expand: "user_id,register_id,journal_entry_id" })).data;
    if (!rows.length) return h("div");
    const totals = new Map();
    const sales = await get("/pos/sales", { filter: jf({ session_id: { in: rows.map((r) => r.id) }, state: { in: ["paid", "done"] } }), fields: "session_id,gross_total", limit: 5000 });
    for (const s of sales.data) { const t = totals.get(s.session_id) || { n: 0, sum: 0 }; t.n += 1; t.sum += Number(s.gross_total); totals.set(s.session_id, t); }
    return h("section", { class: "min-w-0 rounded-xl border border-line bg-surface overflow-hidden" },
      h("div", { class: "px-4 py-3 border-b border-line" }, h("h3", { class: "text-sm font-semibold text-ink" }, "Sessions")),
      h("div", { class: "overflow-x-auto scroll-thin" }, h("table", { class: "tbl" },
        h("thead", {}, h("tr", {}, ["Session", "Register", "Cashier", "Opened", "Closed", "Tickets", "Takings", "Cash difference", "Entry"].map((c, i) => h("th", { class: i >= 5 && i <= 7 ? "text-right" : "" }, c)))),
        h("tbody", {}, rows.map((r) => {
          const t = totals.get(r.id) || { n: 0, sum: 0 };
          const diff = r.cash_closing_counted !== null && r.cash_closing_expected !== null ? Number(r.cash_closing_counted) - Number(r.cash_closing_expected) : null;
          const href = recordHref("pos.session", r.id);
          const entryHref = r.journal_entry_id ? recordHref("accounting.journal_entry", r.journal_entry?.id ?? r.journal_entry_id) : null;
          return h("tr", { tabindex: "0", onclick: () => href && navigate(href), onkeydown: (e) => { if (e.key === "Enter" && href) navigate(href); } },
            h("td", { class: "font-medium" }, r.name || `#${r.id}`), h("td", {}, r.register?.name || ""), h("td", {}, r.user?.login || ""),
            h("td", {}, `${fmtDate(r.opened_at)} ${time(r.opened_at)}`), h("td", {}, r.closed_at ? `${fmtDate(r.closed_at)} ${time(r.closed_at)}` : badge("Open", "badge-green")),
            h("td", { class: "text-right tabular-nums" }, String(t.n)), h("td", { class: "text-right tabular-nums font-medium" }, fmtMoney(t.sum)),
            h("td", { class: `text-right tabular-nums ${diff ? (diff > 0 ? "text-emerald-600 dark:text-emerald-400" : "text-rose-600 dark:text-rose-400") : "text-ink-3"}` }, diff === null ? "—" : diff === 0 ? "none" : (diff > 0 ? "+" : "") + fmtMoney(diff)),
            h("td", {}, entryHref ? h("a", { href: entryHref, class: "text-accent hover:underline", onclick: (e) => { e.stopPropagation(); e.preventDefault(); navigate(entryHref); } }, r.journal_entry?.name || "Entry") : ""));
        })))));
  }

  load();
}

// ------------------------------------------------------------------ what the till sells
/** Products on the till: which products the registers sell and under which screen categories. Cashiers (pos write) change
 *  it with pos.product_set_till, without editing the catalogue; everyone else who reads the point of sale sees it. */
function productsPanel(regs) {
  const canEdit = canWrite("pos");
  const companyIds = [...new Set(regs.map((r) => r.company_id))];   // the registers' companies: their own catalogue and the shared products
  let products = [], cats = [], filter = "on", q = "", selected = new Set();
  const countEl = h("span", { class: "text-xs text-ink-3" });
  const listEl = h("div", { class: "divide-y divide-line max-h-[32rem] overflow-y-auto scroll-thin" }, [1, 2, 3].map(() => h("div", { class: "px-4 py-3" }, h("div", { class: "skeleton h-6" }))));
  const bulk = h("div", { class: "hidden items-center gap-2 px-4 py-2 border-b border-line bg-accent-soft/40 text-sm" });
  const search = h("input", { class: "input h-8 w-full sm:w-56", type: "search", placeholder: "Search products…", "aria-label": "Search products",
    oninput: debounce(() => { q = search.value.trim().toLowerCase(); draw(); }, 120) });
  const chips = h("div", { class: "seg" });
  const catBtn = canEdit ? h("button", { type: "button", class: "btn btn-sm", onclick: () => manageCategories() }, icon("grid", "w-3.5 h-3.5"), "POS categories") : null;
  const section = h("section", { id: "products", class: "min-w-0 rounded-xl border border-line bg-surface overflow-hidden scroll-mt-20" },
    h("div", { class: "flex flex-wrap items-center gap-x-3 gap-y-2 px-4 py-3 border-b border-line" },
      h("div", { class: "flex-1 min-w-[12rem]" }, h("h3", { class: "text-sm font-semibold text-ink" }, "Products on the till"),
        h("p", { class: "text-xs text-ink-3" }, canEdit ? "Switch a product on to sell it at the registers; file it under POS categories to get it under the till's chips." : "What the registers sell. A cashier changes it here.")),
      countEl),
    h("div", { class: "flex flex-wrap items-center gap-2 px-4 py-2.5 border-b border-line bg-subtle/40" }, search, chips, h("span", { class: "flex-1" }), catBtn),
    bulk, listEl);

  async function load() {
    try {
      const [pr, pc] = await Promise.all([
        get("/catalog/products", { filter: JSON.stringify({ active: { eq: true }, can_sell: { eq: true }, or: [{ company_id: { in: companyIds } }, { company_id: { is_null: true } }] }),
          order: "name", limit: 2000, fields: "id,name,sales_price,is_pos_available,pos_category_ids,category_id,kind,company_id", expand: "category_id,company_id" }),
        get("/pos/categories", { order: "sequence,name", limit: 500 }),
      ]);
      products = pr.data; cats = pc.data;
      draw();
    } catch (e) { listEl.replaceChildren(h("div", { class: "p-4" }, problemBox(e))); }
  }
  const catName = (id) => cats.find((c) => c.id === id)?.name;
  async function setTill(ids, available, categoryIds) {
    try {
      await action("pos", "product_set_till", { product_ids: ids, available: available ?? null, category_ids: categoryIds ?? null });
      for (const p of products) if (ids.includes(p.id)) {
        if (available !== undefined && available !== null) p.is_pos_available = available;
        if (categoryIds) p.pos_category_ids = categoryIds;
      }
      draw();
      return true;
    } catch (e) { toast(e.detail || e.message, { kind: "error", hint: e.hint }); return false; }
  }
  function visible() {
    return products.filter((p) => (filter === "all" || (filter === "on") === !!p.is_pos_available) && (!q || `${p.name} ${p.category?.name || ""}`.toLowerCase().includes(q)));
  }
  function draw() {
    const on = products.filter((p) => p.is_pos_available).length;
    countEl.textContent = `${on} of ${products.length} products on the till`;
    chips.replaceChildren(...[["on", `On the till · ${on}`], ["off", `Not on the till · ${products.length - on}`], ["all", "All"]].map(([k, label]) =>
      h("button", { type: "button", "aria-pressed": String(filter === k), onclick: () => { filter = k; selected.clear(); draw(); } }, label)));
    const rows = visible();
    selected = new Set([...selected].filter((id) => rows.some((r) => r.id === id)));
    // bulk actions on the ticked products
    bulk.classList.toggle("hidden", !selected.size); bulk.classList.toggle("flex", !!selected.size);
    bulk.replaceChildren(h("span", { class: "font-medium text-ink" }, `${selected.size} selected`), h("span", { class: "flex-1" }),
      h("button", { type: "button", class: "btn btn-sm", onclick: async () => { if (await setTill([...selected], true)) { toast(`${selected.size} on the till`); selected.clear(); draw(); } } }, icon("plus", "w-3.5 h-3.5"), "Put on the till"),
      h("button", { type: "button", class: "btn btn-sm", onclick: async () => { if (await setTill([...selected], false)) { toast(`${selected.size} taken off the till`); selected.clear(); draw(); } } }, icon("minus", "w-3.5 h-3.5"), "Take off"),
      h("button", { type: "button", class: "btn btn-sm", onclick: (e) => categoryPicker(e.currentTarget, [], (ids) => setTill([...selected], null, ids), "Set for the selection") }, icon("grid", "w-3.5 h-3.5"), "Categories…"),
      labelActionFor("catalog.product") ? h("button", { type: "button", class: "btn btn-sm", onclick: () => openLabels(labelActionFor("catalog.product"), [...selected]) }, icon("printer", "w-3.5 h-3.5"), "Print labels") : null);
    if (!products.length) { listEl.replaceChildren(h("p", { class: "px-4 py-8 text-sm text-ink-3 text-center" }, "No sellable product in the catalogue yet.")); return; }
    if (!rows.length) {
      listEl.replaceChildren(h("p", { class: "px-4 py-8 text-sm text-ink-3 text-center" },
        filter === "on" && !q ? "Nothing is on the till yet. Pick products under “Not on the till” and switch them on." : "No product matches."));
      return;
    }
    const allOn = canEdit && rows.every((r) => selected.has(r.id));
    listEl.replaceChildren(
      canEdit ? h("label", { class: "flex items-center gap-3 px-4 py-2 text-2xs uppercase tracking-wide font-semibold text-ink-3 bg-subtle/30 cursor-pointer" },
        h("input", { type: "checkbox", class: "w-4 h-4", checked: allOn, "aria-label": "Select every product shown", onchange: (e) => { rows.forEach((r) => (e.target.checked ? selected.add(r.id) : selected.delete(r.id))); draw(); } }),
        `Select all ${rows.length}`) : null,
      ...rows.map((p) => {
        const on = !!p.is_pos_available;
        const catIds = p.pos_category_ids || [];
        return h("div", { class: "flex items-center gap-3 px-4 py-2.5" },
          canEdit ? h("input", { type: "checkbox", class: "w-4 h-4 shrink-0", checked: selected.has(p.id), "aria-label": `Select ${p.name}`,
            onchange: (e) => { e.target.checked ? selected.add(p.id) : selected.delete(p.id); draw(); } }) : null,
          h("div", { class: "flex-1 min-w-0" },
            h("div", { class: "text-sm text-ink truncate" }, p.name),
            h("div", { class: "flex flex-wrap items-center gap-1 mt-0.5" },
              p.category?.name ? h("span", { class: "text-2xs text-ink-3 mr-1" }, p.category.name) : null,
              companyIds.length > 1 && p.company?.name ? h("span", { class: "text-2xs text-ink-3 mr-1" }, "· " + p.company.name) : null,
              ...catIds.filter(catName).map((c) => h("span", { class: "badge badge-blue" }, catName(c))),
              canEdit ? h("button", { type: "button", class: "text-2xs text-accent hover:underline", "aria-label": `POS categories of ${p.name}`,
                onclick: (e) => categoryPicker(e.currentTarget, catIds, (ids) => setTill([p.id], null, ids)) }, catIds.length ? "edit" : "+ POS category") : null)),
          h("span", { class: "hidden sm:inline w-24 text-right text-sm tabular-nums text-ink-2" }, fmtMoney(p.sales_price)),
          h("button", { type: "button", role: "switch", "aria-checked": String(on), "aria-label": `${p.name} on the till`, disabled: !canEdit,
            class: `relative w-10 h-6 rounded-full shrink-0 transition-colors ${on ? "bg-accent" : "bg-muted ring-1 ring-inset ring-line-strong"} disabled:opacity-60`,
            onclick: () => setTill([p.id], !on).then((ok) => ok && toast(on ? `${p.name} taken off the till` : `${p.name} is on the till`)) },
            h("span", { class: `absolute top-0.5 left-0.5 w-5 h-5 rounded-full bg-white shadow transition-transform ${on ? "translate-x-4" : ""}` })));
      }));
  }
  /** Choose POS categories (multi): ticks, Apply. */
  function categoryPicker(anchor, current, onApply, title = "POS categories") {
    const chosen = new Set(current);
    if (!cats.length) { manageCategories(); return; }
    const list = h("div", { class: "max-h-64 overflow-y-auto scroll-thin" });
    const drawList = () => list.replaceChildren(...cats.map((c) => h("label", { class: "menu-item cursor-pointer" },
      h("input", { type: "checkbox", class: "w-4 h-4", checked: chosen.has(c.id), onchange: (e) => { e.target.checked ? chosen.add(c.id) : chosen.delete(c.id); } }),
      h("span", { class: "flex-1 truncate" }, c.name))));
    drawList();
    const close = popover(anchor, h("div", { class: "w-64 p-1 space-y-1" },
      h("div", { class: "px-2 pt-1 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, title), list,
      h("div", { class: "flex gap-2 p-1 border-t border-line" },
        h("button", { type: "button", class: "btn btn-sm flex-1", onclick: () => { close(); manageCategories(); } }, "Manage…"),
        h("button", { type: "button", class: "btn btn-sm btn-primary flex-1", onclick: async () => { close(); await onApply([...chosen]); } }, "Apply"))), { role: "dialog" });
  }
  /** Create, rename and delete the till's screen categories. */
  function manageCategories() {
    const problem = h("div", { hidden: true });
    const listBox = h("ul", { class: "divide-y divide-line rounded-lg border border-line" });
    const name = h("input", { class: "input flex-1", placeholder: "New category, e.g. Pastries", maxlength: 60, "aria-label": "New category name",
      onkeydown: (e) => { if (e.key === "Enter") { e.preventDefault(); add(); } } });
    const fail = (e) => { problem.hidden = false; problem.replaceChildren(problemBox(e)); };
    async function add() {
      const n = name.value.trim(); if (!n) return;
      try { const c = await post("/pos/categories", { name: n, sequence: (cats.length + 1) * 10 }); cats.push(c); name.value = ""; drawCats(); draw(); } catch (e) { fail(e); }
    }
    function drawCats() {
      listBox.replaceChildren(...(cats.length ? cats.map((c) => {
        const used = products.filter((p) => (p.pos_category_ids || []).includes(c.id)).length;
        const input = h("input", { class: "input h-8 flex-1", value: c.name, maxlength: 60, "aria-label": `Name of ${c.name}`,
          onchange: async () => { const v = input.value.trim(); if (!v || v === c.name) { input.value = c.name; return; } try { await patch(`/pos/categories/${c.id}`, { name: v }); c.name = v; draw(); toast("Category renamed"); } catch (e) { fail(e); } } });
        return h("li", { class: "flex items-center gap-2 px-3 py-2" }, input, h("span", { class: "text-2xs text-ink-3 w-20 text-right" }, `${used} product${used === 1 ? "" : "s"}`),
          h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": `Delete ${c.name}`, onclick: async () => {
            try {
              const ids = products.filter((p) => (p.pos_category_ids || []).includes(c.id));
              for (const p of ids) await action("pos", "product_set_till", { product_ids: [p.id], category_ids: p.pos_category_ids.filter((x) => x !== c.id) }).then(() => { p.pos_category_ids = p.pos_category_ids.filter((x) => x !== c.id); });
              await del(`/pos/categories/${c.id}`); cats = cats.filter((x) => x !== c); drawCats(); draw(); toast(`${c.name} deleted`);
            } catch (e) { fail(e); }
          } }, icon("trash", "w-3.5 h-3.5")));
      }) : [h("li", { class: "px-3 py-4 text-sm text-ink-3" }, "No category yet. Categories become the chips at the top of the till.")]));
    }
    drawCats();
    modal({ title: "POS categories", description: "The chips at the top of the till. A product can be in several.", size: "md",
      body: h("div", { class: "space-y-3" }, problem, listBox, h("div", { class: "flex gap-2" }, name, h("button", { type: "button", class: "btn btn-primary", onclick: add }, icon("plus"), "Add"))),
      actions: [{ label: "Done", value: null }] });
  }
  load();
  return section;
}

// ------------------------------------------------------------------ shared dialogs (the overview and the till)
/** A ticket close up: lines, totals, payments, customer; Refund when it was paid and the register has an open session. */
export async function ticketDialog(id, { currency, methods = [], onChange, register } = {}) {
  const body = h("div", { class: "space-y-4" }, h("div", { class: "skeleton h-40" }));
  const m = modal({ title: "Ticket", size: "md", body, actions: [{ label: "Close", value: null }] });
  try {
    const [s, lines, pays] = await Promise.all([
      get(`/pos/sales/${id}`, { expand: "party_id,session_id,refund_of_id,invoice_id" }),
      get("/pos/sale_lines", { filter: jf({ sale_id: { eq: id } }), order: "id", limit: 500 }),
      get("/pos/payments", { filter: jf({ sale_id: { eq: id } }), order: "id", limit: 100, expand: "payment_method_id" }),
    ]);
    const money = (v) => fmtMoney(v, currency);
    m.el.querySelector("h2").textContent = `Ticket ${s.name || "#" + s.id}`;
    const [label, cls] = STATE[s.state] || [s.state, "badge-gray"];
    const rows = (k, v, strong) => h("div", { class: `flex items-baseline justify-between gap-3 ${strong ? "text-base font-semibold text-ink" : "text-sm text-ink-2"}` }, h("span", {}, k), h("span", { class: "tabular-nums" }, v));
    const invoiceHref = s.invoice_id ? recordHref("accounting.journal_entry", s.invoice?.id ?? s.invoice_id) : null;
    body.replaceChildren(
      h("div", { class: "flex flex-wrap items-center gap-2 text-sm text-ink-2" }, badge(label, cls),
        h("span", {}, `${fmtDate(s.ordered_at)} ${time(s.ordered_at)}`), h("span", { class: "text-ink-3" }, "·"), h("span", {}, s.party?.name || "Walk-in customer"),
        s.refund_of ? h("span", { class: "text-rose-600 dark:text-rose-400" }, `· refund of ${s.refund_of.name}`) : null),
      h("ul", { class: "divide-y divide-line rounded-lg border border-line" }, lines.data.map((l) => h("li", { class: "flex items-start gap-3 px-3 py-2.5" },
        h("span", { class: "min-w-[2.25rem] h-6 px-1.5 rounded-md bg-muted text-xs font-semibold tabular-nums grid place-items-center text-ink" }, `${Number(l.quantity)}×`),
        h("div", { class: "flex-1 min-w-0" }, h("div", { class: "text-sm text-ink" }, l.name),
          h("div", { class: "text-2xs text-ink-3" }, `${money(l.unit_price)} each${Number(l.discount) ? ` · −${Number(l.discount)}%` : ""}${l.note ? " · " + l.note : ""}`)),
        h("span", { class: "text-sm font-medium tabular-nums text-ink" }, money(l.gross_amount))))),
      h("div", { class: "space-y-1 px-1" }, rows("Before tax", money(s.net_total)), rows("Tax", money(s.tax_total)), rows("Total", money(s.gross_total), true)),
      pays.data.length ? h("div", { class: "rounded-lg bg-subtle/60 border border-line px-3 py-2.5 space-y-1.5" }, pays.data.map((p) =>
        h("div", { class: "flex items-center gap-2 text-sm" }, icon(p.is_change ? "restore" : METHOD_ICON[p.payment_method?.kind] || "receipt", "w-4 h-4 text-ink-3"),
          h("span", { class: "flex-1 text-ink-2" }, p.is_change ? "Change given" : p.payment_method?.name || "Payment", p.transaction_ref ? h("span", { class: "text-2xs text-ink-3 ml-1.5 font-mono" }, p.transaction_ref) : null),
          h("span", { class: "tabular-nums text-ink" }, money(p.amount))))) : null,
      h("div", { class: "flex flex-wrap gap-2" },
        invoiceHref ? h("a", { href: invoiceHref, class: "btn btn-sm", onclick: (e) => { e.preventDefault(); m.close(); navigate(invoiceHref); } }, icon("receipt", "w-3.5 h-3.5"), "Invoice") : null,
        recordHref("pos.sale", s.id) ? h("a", { href: recordHref("pos.sale", s.id), class: "btn btn-sm", onclick: (e) => { e.preventDefault(); m.close(); navigate(recordHref("pos.sale", s.id)); } }, icon("external", "w-3.5 h-3.5"), "Record") : null));
    const refundable = canWrite("pos") && (s.state === "paid" || s.state === "done") && !s.refund_of_id && Number(s.gross_total) > 0;
    if (refundable) {
      const btn = h("button", { type: "button", class: "btn btn-danger" }, icon("restore"), "Refund");
      btn.onclick = () => { m.close(); refundDialog(s, lines.data, { currency, methods, register }).then((done) => done && onChange?.()); };
      m.footer.prepend(btn);
    }
  } catch (e) {
    body.replaceChildren(problemBox(e));
  }
  return m.result;
}

/** Refund some or all of a paid ticket: pick the quantities and how the money goes back; pos.sale_refund then pos.sale_pay. */
export async function refundDialog(sale, lines, { currency, methods = [] } = {}) {
  const money = (v) => fmtMoney(v, currency);
  const back = methods.filter((m) => m.kind === "cash" || m.kind === "bank");
  let method = back.find((m) => m.kind === "cash")?.id || back[0]?.id;
  const qty = new Map(lines.filter((l) => Number(l.quantity) > 0).map((l) => [l.id, Number(l.quantity)]));
  const problem = h("div", { hidden: true });
  const totalEl = h("span", { class: "tabular-nums" });
  const amount = () => lines.reduce((a, l) => a + (Number(l.quantity) ? (Number(l.gross_amount) / Number(l.quantity)) * (qty.get(l.id) || 0) : 0), 0);
  const list = h("ul", { class: "divide-y divide-line rounded-lg border border-line" });
  const drawLines = () => {
    list.replaceChildren(...lines.filter((l) => Number(l.quantity) > 0).map((l) => {
      const q = qty.get(l.id) || 0, max = Number(l.quantity);
      const step = (d) => { qty.set(l.id, Math.max(0, Math.min(max, q + d))); drawLines(); };
      return h("li", { class: `flex items-center gap-3 px-3 py-2.5 ${q ? "" : "opacity-60"}` },
        h("div", { class: "flex-1 min-w-0" }, h("div", { class: "text-sm text-ink truncate" }, l.name), h("div", { class: "text-2xs text-ink-3" }, `sold ${max} · ${money(Number(l.gross_amount) / max)} each`)),
        h("div", { class: "flex items-center gap-1" },
          h("button", { type: "button", class: "btn btn-icon btn-sm", "aria-label": `One less ${l.name}`, disabled: q <= 0, onclick: () => step(-1) }, icon("minus", "w-3.5 h-3.5")),
          h("span", { class: "w-8 text-center text-sm font-semibold tabular-nums" }, String(q)),
          h("button", { type: "button", class: "btn btn-icon btn-sm", "aria-label": `One more ${l.name}`, disabled: q >= max, onclick: () => step(1) }, icon("plus", "w-3.5 h-3.5"))));
    }));
    totalEl.textContent = money(-amount());
  };
  drawLines();
  const methodRow = h("div", { class: "grid grid-cols-2 gap-2", role: "radiogroup", "aria-label": "Give the money back by" });
  const drawMethods = () => methodRow.replaceChildren(...back.map((pm) => h("button", { type: "button", role: "radio", "aria-checked": String(pm.id === method),
    class: `flex items-center gap-2 rounded-lg border px-3 py-2.5 text-sm text-left ${pm.id === method ? "border-accent ring-2 ring-accent/30 bg-accent-soft/50" : "border-line hover:border-line-strong"}`,
    onclick: () => { method = pm.id; drawMethods(); } }, icon(METHOD_ICON[pm.kind] || "receipt"), pm.name)));
  drawMethods();
  const m = modal({
    title: `Refund ${sale.name}`, size: "md", description: "Choose what comes back; the goods return to stock and the money goes back the way you pick.",
    body: h("div", { class: "space-y-4" }, problem, list,
      h("div", {}, h("div", { class: "text-sm font-medium text-ink mb-1.5" }, "Give the money back by"), back.length ? methodRow : h("p", { class: "text-sm text-ink-3" }, "This register has no cash or card method.")),
      h("div", { class: "flex items-baseline justify-between rounded-lg bg-rose-50 dark:bg-rose-500/10 px-3 py-2.5 text-rose-700 dark:text-rose-300" }, h("span", { class: "text-sm font-medium" }, "To give back"), h("span", { class: "text-lg font-semibold" }, totalEl))),
    actions: [
      { label: "Cancel", value: false },
      { label: "Refund", kind: "danger", onClick: async () => {
        problem.hidden = true;
        if (!amount()) { problem.hidden = false; problem.replaceChildren(problemBox({ detail: "Choose at least one item to refund." })); return false; }
        if (!method) { problem.hidden = false; problem.replaceChildren(problemBox({ detail: "Choose how the money goes back." })); return false; }
        let refundId = null;
        try {
          refundId = await action("pos", "sale_refund", { sale_id: sale.id, quantities: Object.fromEntries([...qty].filter(([, q]) => q > 0).map(([k, q]) => [String(k), q])) });
          const r = await get(`/pos/sales/${refundId}`, { fields: "id,name,gross_total" });
          await action("pos", "sale_pay", { sale_id: refundId, payments: [{ payment_method_id: method, amount: Number(r.gross_total) }] });
          toast(`Refunded ${money(-Number(r.gross_total))}`, { hint: `${r.name} · ${back.find((x) => x.id === method)?.name}` });
          return true;
        } catch (e) {
          if (refundId) await action("pos", "sale_cancel", { sale_id: refundId, reason: "Refund not completed" }).catch(() => {});
          problem.hidden = false; problem.replaceChildren(problemBox(e));
          return false;
        }
      } },
    ],
  });
  return m.result.then((v) => v === true);
}

/** Open a session: count the float in the drawer. Returns the session id. */
export function openSessionDialog({ reg, last, currency }) {
  const problem = h("div", { hidden: true });
  const float = h("input", { class: "input text-lg tabular-nums h-11", id: "pos-float", type: "number", step: "0.01", min: "0", inputmode: "decimal",
    value: last?.cash_closing_counted ?? 150, autofocus: true });
  const note = h("input", { class: "input", id: "pos-open-note", maxlength: 200, placeholder: "Optional" });
  const m = modal({
    title: `Open ${reg.name}`, size: "sm", description: "Count the cash in the drawer before the first sale.",
    body: h("div", { class: "space-y-3" }, problem,
      h("div", {}, h("label", { for: "pos-float", class: "block text-sm font-medium text-ink mb-1.5" }, `Opening float${currency ? " (" + currency + ")" : ""}`), float),
      h("div", {}, h("label", { for: "pos-open-note", class: "block text-sm font-medium text-ink mb-1.5" }, "Note"), note)),
    actions: [
      { label: "Cancel", value: null },
      { label: "Open session", kind: "primary", onClick: async () => {
        problem.hidden = true;
        try {
          const id = await action("pos", "session_open", { register_id: reg.id, cash_opening: Number(float.value || 0), note: note.value.trim() || null });
          toast(`${reg.name} is open`);
          return id;
        } catch (e) { problem.hidden = false; problem.replaceChildren(problemBox(e)); return false; }
      } },
    ],
  });
  return m.result;
}

/** Close a session: the expected cash against the count, the unpaid tickets to settle first, then one posted entry. */
export async function closeSessionDialog({ reg, session, methods, currency }) {
  const money = (v) => fmtMoney(v, currency);
  const sales = (await get("/pos/sales", { filter: jf({ session_id: { eq: session.id } }), fields: "id,name,state,gross_total,ordered_at", limit: 2000 })).data;
  const ids = sales.filter((s) => s.state === "paid" || s.state === "done").map((s) => s.id);
  const cashIds = methods.filter((x) => x.kind === "cash").map((x) => x.id);
  const pays = ids.length && cashIds.length ? (await get("/pos/payments", { filter: jf({ sale_id: { in: ids }, payment_method_id: { in: cashIds } }), fields: "amount", limit: 5000 })).data : [];
  const cashSales = pays.reduce((a, p) => a + Number(p.amount), 0);
  const expected = Number(session.cash_opening) + cashSales;
  let drafts = sales.filter((s) => s.state === "draft");
  const problem = h("div", { hidden: true });
  const counted = h("input", { class: "input text-lg tabular-nums h-11", id: "pos-count", type: "number", step: "0.01", inputmode: "decimal", placeholder: expected.toFixed(2), autofocus: true });
  const diffEl = h("div", { class: "text-sm" });
  const showDiff = () => {
    if (counted.value === "") { diffEl.className = "text-sm text-ink-3"; diffEl.textContent = "Leave empty if the drawer holds exactly what is expected."; return; }
    const d = Number(counted.value) - expected;
    diffEl.className = `text-sm font-medium ${Math.abs(d) < 0.005 ? "text-emerald-600 dark:text-emerald-400" : "text-amber-700 dark:text-amber-300"}`;
    diffEl.textContent = Math.abs(d) < 0.005 ? "The drawer matches." : `${d > 0 ? "Over" : "Short"} by ${money(Math.abs(d))}: booked as a cash difference.`;
  };
  counted.oninput = showDiff; showDiff();
  const note = h("input", { class: "input", id: "pos-close-note", maxlength: 200, placeholder: "Optional" });
  const draftBox = h("div");
  const drawDrafts = () => draftBox.replaceChildren(...(drafts.length ? [h("div", { class: "rounded-lg border border-amber-300/70 dark:border-amber-400/30 bg-amber-50 dark:bg-amber-400/10 p-3 space-y-2" },
    h("div", { class: "text-sm font-medium text-ink" }, `${drafts.length} unpaid ticket${drafts.length === 1 ? "" : "s"}: pay or cancel before closing`),
    ...drafts.map((d) => h("div", { class: "flex items-center gap-2 text-sm" }, h("span", { class: "flex-1 text-ink-2" }, `${d.name} · ${time(d.ordered_at)}`), h("span", { class: "tabular-nums" }, money(d.gross_total)),
      h("button", { type: "button", class: "btn btn-sm", onclick: async (e) => {
        e.currentTarget.disabled = true;
        try { await action("pos", "sale_cancel", { sale_id: d.id, reason: "Cancelled at closing" }); drafts = drafts.filter((x) => x.id !== d.id); drawDrafts(); toast(`${d.name} cancelled`); }
        catch (err) { problem.hidden = false; problem.replaceChildren(problemBox(err)); }
      } }, "Cancel ticket"))))] : []));
  drawDrafts();
  const line = (k, v, strong) => h("div", { class: `flex justify-between gap-3 ${strong ? "text-base font-semibold text-ink pt-1.5 border-t border-line" : "text-sm text-ink-2"}` }, h("span", {}, k), h("span", { class: "tabular-nums" }, v));
  const m = modal({
    title: `Close ${session.name || reg.name}`, size: "sm", description: "Count the drawer. Closing posts one entry with the session's sales, taxes and payments.",
    body: h("div", { class: "space-y-4" }, problem, draftBox,
      h("div", { class: "rounded-lg bg-subtle/60 border border-line p-3 space-y-1" }, line("Opening float", money(session.cash_opening)), line("Cash taken", money(cashSales)), line("Expected in the drawer", money(expected), true)),
      h("div", { class: "space-y-1.5" }, h("label", { for: "pos-count", class: "block text-sm font-medium text-ink" }, "Cash counted"), counted, diffEl),
      h("div", {}, h("label", { for: "pos-close-note", class: "block text-sm font-medium text-ink mb-1.5" }, "Note"), note)),
    actions: [
      { label: "Cancel", value: false },
      { label: "Close session", kind: "primary", onClick: async () => {
        problem.hidden = true;
        try {
          await action("pos", "session_close", { session_id: session.id, cash_counted: counted.value === "" ? null : Number(counted.value), note: note.value.trim() || null });
          toast(`${session.name || reg.name} closed`, { hint: "The session's entry is posted." });
          return true;
        } catch (e) { problem.hidden = false; problem.replaceChildren(problemBox(e)); return false; }
      } },
    ],
  });
  return m.result.then((v) => v === true);
}
