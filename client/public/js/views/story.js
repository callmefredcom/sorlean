// Follow this order (/app/story/<sales order id>, or /app/story/latest): one sales order's life in one place, from the
// quotation to the payment: the order, its deliveries and its invoices, with every business event and change on them,
// who did it, and how long each stage took. Everything is read through the API with the person's rights.
import { get } from "../api.js";
import { recordHref } from "../spec.js";
import { h, icon, fill, emptyState, fmtMoney, fmtDateTime, avatar } from "../ui.js";
import { loadPeople, personName, streamRow, labelsFor } from "./activity.js";

const STAGES = [["quoted", "Quoted", "cart"], ["confirmed", "Confirmed", "check"], ["shipped", "Shipped", "warehouse"], ["invoiced", "Invoiced", "receipt"], ["paid", "Paid", "cash"]];

const ago = (from, to) => {
  const m = Math.max(0, Math.round((new Date(to) - new Date(from)) / 60000));
  return m < 60 ? `${m} min` : m < 1440 ? `${Math.floor(m / 60)} h ${String(m % 60).padStart(2, "0")}` : `${Math.floor(m / 1440)} d ${Math.floor((m % 1440) / 60)} h`;
};

/** An order worth following: one people recently confirmed (not one the seed made in a single transaction), the furthest
 *  along of those; else the most advanced recent order. */
async function latestOrder() {
  const ev = await get("/core/events", { topic: "sales.sales_order.confirmed", order: "-id", limit: 40, fields: "entity_id,user_id" }).then((p) => p.data).catch(() => []);
  const ids = [...new Set(ev.filter((e) => e.user_id).map((e) => e.entity_id))].slice(0, 20);
  const rank = (o) => (o.invoicing_status === "invoiced" ? 2 : o.state === "confirmed" ? 1 : 0);
  if (ids.length) {
    const rows = (await get("/sales/sales_orders", { filter: { id: { in: ids } }, fields: "id,state,invoicing_status", limit: ids.length })).data;
    if (rows.length) return rows.sort((a, b) => rank(b) - rank(a) || ids.indexOf(a.id) - ids.indexOf(b.id))[0].id;
  }
  const rows = (await get("/sales/sales_orders", { order: "-id", limit: 30, fields: "id,state,invoicing_status" })).data;
  return (rows.find((o) => o.invoicing_status === "invoiced") || rows.find((o) => o.state === "confirmed") || rows[0])?.id;
}

export async function renderStory(main, which) {
  document.title = "Follow this order — SORlean";
  fill(main, h("div", { class: "max-w-4xl mx-auto px-4 sm:px-6 py-6 space-y-4" }, h("div", { class: "skeleton h-8 w-64" }), h("div", { class: "skeleton h-24" }), h("div", { class: "skeleton h-64" })));
  let id = which === "latest" ? await latestOrder().catch(() => null) : Number(which);
  if (!id) { fill(main, emptyState({ icon: "cart", title: "No order to follow yet", message: "When a quotation is sent, its story starts here." })); return; }
  let order;
  try { order = await get(`/sales/sales_orders/${id}`, { expand: "party_id,currency_id" }); }
  catch (e) { fill(main, emptyState({ icon: "cart", title: "This order can't be opened", message: e.status === 404 ? "It does not exist, or your roles don't let you see it." : e.detail || e.message })); return; }

  const [transfers, invoices] = await Promise.all([
    get("/inventory/transfers", { group_key: `sales.sales_order:${id}`, fields: "id,name,state", limit: 20 }).then((p) => p.data).catch(() => []),
    order.name ? get("/accounting/journal_entries", { origin: order.name, fields: "id,name,state,type,payment_status,gross_total", limit: 20 }).then((p) => p.data).catch(() => []) : [],
  ]);
  const refs = [["sales.sales_order", [id]], ["inventory.transfer", transfers.map((t) => t.id)], ["accounting.journal_entry", invoices.map((i) => i.id)]].filter(([, ids]) => ids.length);
  const filter = { or: refs.map(([entity, ids]) => ({ entity, entity_id: { in: ids } })) };
  const [events, audits] = await Promise.all([
    get("/core/events", { filter, order: "id", limit: 300 }).then((p) => p.data).catch(() => []),
    get("/core/audit_logs", { filter, order: "id", limit: 300 }).then((p) => p.data).catch(() => []),
  ]);
  // the story: every event, and the changes that move it on (created, state and payment changes); field edits stay in History
  const moves = (a) => a.operation !== "update" || ["state", "payment_status", "invoicing_status"].some((k) => k in (a.changes || {}));
  const items = [...events.map((x) => ({ ...x, kind: "event", t: x.occurred_at })), ...audits.filter(moves).map((x) => ({ ...x, kind: "audit", t: x.at }))]
    .sort((a, b) => String(a.t).localeCompare(String(b.t)));
  await loadPeople(items.map((x) => x.user_id));
  const labels = new Map();
  await labelsFor(items, labels);

  // where the order stands, and when each stage was reached
  const at = (pred) => items.find(pred)?.t || null;
  const reached = {
    quoted: at((x) => x.kind === "audit" && x.entity === "sales.sales_order" && x.operation === "insert") || order.created_at,
    confirmed: at((x) => x.topic === "sales.sales_order.confirmed") || (order.state === "confirmed" ? order.updated_at : null),
    shipped: transfers.length && transfers.every((t) => t.state === "done" || t.state === "cancelled") ? at((x) => x.topic === "inventory.transfer.done") || "done" : null,
    invoiced: invoices.some((i) => i.state === "posted") ? at((x) => x.topic === "accounting.journal_entry.posted") || "done" : null,
    paid: invoices.length && invoices.every((i) => i.payment_status === "paid" || i.state !== "posted") && invoices.some((i) => i.payment_status === "paid")
      ? at((x) => x.topic === "accounting.journal_entry.paid") || "done" : null,
  };
  const start = reached.quoted;
  const people = [...new Set(items.map((x) => x.user_id).filter(Boolean))];
  const last = STAGES.filter(([k]) => reached[k]).pop();

  fill(main, h("div", { class: "max-w-4xl mx-auto px-4 sm:px-6 py-6 space-y-6" },
    h("div", {},
      h("p", { class: "text-xs font-medium uppercase tracking-wide text-accent" }, "Follow this order"),
      h("h1", { class: "mt-1 text-2xl font-semibold tracking-tight" }, `${order.name || "Quotation #" + id} for ${order.party?.name || "a customer"}`),
      h("p", { class: "mt-2 text-ink-2 leading-7" }, `${fmtMoney(order.gross_total, order.currency?.code)} · `,
        last ? `${last[1].toLowerCase()} ${reached[last[0]] && reached[last[0]] !== "done" && start ? ago(start, reached[last[0]]) + " after it was quoted" : ""}` : "just quoted",
        people.length ? ` · ${people.length} ${people.length === 1 ? "person" : "people"} worked on it` : ""),
      h("div", { class: "mt-3 flex flex-wrap gap-2" },
        recordHref("sales.sales_order", id) ? h("a", { href: recordHref("sales.sales_order", id), class: "btn btn-sm" }, icon("external", "w-3.5 h-3.5"), "Open the order") : null,
        h("a", { href: "/app/story/latest", class: "btn btn-ghost btn-sm" }, "Another order"))),
    // the stages
    h("ol", { class: "grid grid-cols-5 gap-1 sm:gap-2" }, STAGES.map(([k, label, ic], i) => {
      const t = reached[k], done = !!t;
      return h("li", { class: `rounded-lg border p-2 sm:p-3 text-center ${done ? "border-emerald-500/40 bg-emerald-500/10" : "border-line bg-surface opacity-60"}` },
        h("span", { class: `mx-auto w-7 h-7 rounded-full grid place-items-center ${done ? "bg-emerald-500 text-white" : "bg-subtle text-ink-3"}` }, icon(done ? "check" : ic, "w-3.5 h-3.5")),
        h("p", { class: "mt-1.5 text-xs sm:text-sm font-medium text-ink" }, label),
        h("p", { class: "text-2xs text-ink-3 tabular-nums" }, done && t !== "done" && i && start ? `+${ago(start, t)}` : done ? (i ? "done" : fmtDateTime(t).split(",")[0]) : "not yet"));
    })),
    people.length ? h("div", { class: "flex flex-wrap gap-2" }, people.map((u) => h("span", { class: "inline-flex items-center gap-1.5 h-7 pl-1 pr-2.5 rounded-full bg-subtle text-xs text-ink-2" },
      avatar(personName(u), "w-5 h-5 text-2xs"), personName(u)))) : null,
    h("div", {},
      h("p", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 mb-2" }, `Its story (${items.length})`),
      h("ol", { class: "card divide-y divide-line overflow-hidden" }, items.length ? items.map((x) => streamRow(x, labels)) : h("li", { class: "px-4 py-8 text-center text-sm text-ink-3" }, "Nothing recorded yet."))),
    h("p", { class: "text-xs text-ink-3" }, "The order, its deliveries and its invoices: every business event, and every change that moved it on. Field-by-field edits are in each record's History; ",
      h("span", { class: "font-medium" }, "Why?"), " on a line shows what caused it and what happened with it.")));
}
