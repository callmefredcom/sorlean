// "Why did this happen?": an event or an audit entry carries the database transaction it was written in (txid) and the
// request's cause (core.event.cause, core.audit_log.cause): the API action, a direct write, a scheduled job or a step of
// the living company's team. This modal says which, in words, and lists everything else that happened in the same
// transaction (the delivery created when an order was confirmed, the lead marked won, the workflow started ...), as
// far as the person may read it: row security still decides.
import { get } from "../api.js";
import { spec, humanize } from "../spec.js";
import { h, icon, fill, modal } from "../ui.js";
import { loadPeople, personName, streamRow, labelsFor } from "./activity.js";

// the living company's steps (server/alive.py), by kind
const TEAM = { lead: "captured a lead", quote: "quoted a lead", requote: "quoted a customer", lost: "closed a lost lead", confirm: "confirmed a quotation",
  ship: "shipped an order", invoice: "drafted an invoice", post: "posted an invoice or a bill", collect: "recorded a customer payment",
  buy: "ordered from a supplier", receive: "received goods", bill: "entered a supplier bill", pay: "paid a supplier", produce: "ran production",
  fix_stop: "got a station running again", report_stop: "reported a stoppage", run_wo: "started a work order", output: "recorded output",
  hire: "hired or refused a candidate", recruit: "added a candidate", expense: "filed an expense", approve: "approved an expense",
  customer: "added a customer", chatter: "posted a message" };

/** The cause of a change, in words: {title, detail}. */
export function describeCause(cause, who) {
  if (!cause) return { title: "The database itself", detail: "Seeding, an upgrade or maintenance: no request, no person." };
  if (cause.startsWith("job:")) return { title: `The scheduled job ${cause.slice(4)}`, detail: "Jobs run on their own (core.job), on the owner's connection." };
  if (cause.startsWith("team:")) {
    const k = cause.slice(5);
    return { title: `${who} ${TEAM[k] || humanize(k).toLowerCase()}`, detail: "A step of the living company's virtual team: the same API path, keys and role checks as a person." };
  }
  const m = /^([a-z_]+)\.([a-z_]+)$/.exec(cause);
  if (m) {
    const a = spec.actions.find((x) => x.domain === m[1] && x.name === m[2]);
    return { title: `${who} ran ${a ? a.summary.toLowerCase() : humanize(m[2]).toLowerCase()}`,
      detail: `The action ${cause} (POST /${m[1]}/actions/${m[2]}): one SQL function, run in one transaction, which checked ${who === "The system" ? "its" : "their"} rights first.`, action: a };
  }
  const w = /^(POST|PATCH|PUT|DELETE) \/(.*)$/.exec(cause);
  if (w) {
    const verb = { POST: "created", PATCH: "changed", PUT: "replaced", DELETE: "deleted" }[w[1]];
    return { title: `${who} ${verb} a record directly`, detail: `A direct write through the API (${cause}): the table's own rules (triggers, row security) did the rest.` };
  }
  return { title: cause, detail: "" };
}

/** The "Why?" modal for one timeline item ({kind: event|audit, txid, cause, user_id, ...}). */
export async function explain(item) {
  const body = h("div", { class: "space-y-4" }, h("div", { class: "skeleton h-16" }), h("div", { class: "skeleton h-32" }));
  modal({ title: "Why did this happen?", size: "lg", body });
  await loadPeople([item.user_id]);
  const c = describeCause(item.cause, personName(item.user_id));
  const head = h("div", { class: "rounded-lg border border-accent/30 bg-accent-soft/50 p-4 flex gap-3" },
    h("span", { class: "w-8 h-8 rounded-full bg-accent text-accent-ink grid place-items-center shrink-0" }, icon(item.cause?.startsWith("job:") ? "clock" : item.cause?.startsWith("team:") ? "users" : "bolt", "w-4 h-4")),
    h("div", { class: "min-w-0" }, h("p", { class: "font-medium text-ink" }, c.title), c.detail ? h("p", { class: "text-sm text-ink-2 mt-1 leading-6" }, c.detail) : null,
      c.action?.description ? h("p", { class: "text-sm text-ink-3 mt-2 leading-6" }, c.action.description.split("\n\n")[0]) : null));
  if (!item.txid) { fill(body, head, h("p", { class: "text-sm text-ink-3" }, "This entry was written before SORlean recorded transactions: what happened with it is not known.")); return; }
  try {
    const q = { filter: { txid: item.txid }, order: "id", limit: 200 };
    const [ev, au] = await Promise.all([get("/core/events", q).then((p) => p.data).catch(() => []), get("/core/audit_logs", q).then((p) => p.data).catch(() => [])]);
    const items = [...ev.map((x) => ({ ...x, kind: "event" })), ...au.map((x) => ({ ...x, kind: "audit" }))]
      .sort((a, b) => String(a.kind === "event" ? a.occurred_at : a.at).localeCompare(String(b.kind === "event" ? b.occurred_at : b.at)) || (a.kind === "audit" ? -1 : 1));
    await loadPeople(items.map((x) => x.user_id));
    const labels = new Map();
    await labelsFor(items, labels);
    const self = (x) => x.kind === item.kind && x.id === item.id;
    fill(body, head,
      h("div", {}, h("p", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 mb-2" }, `Everything that happened together (${items.length})`),
        h("p", { class: "text-xs text-ink-3 mb-2" }, "All in one database transaction: either all of it happened, or none of it. You see what your roles let you read."),
        h("ol", { class: "card divide-y divide-line overflow-hidden" }, items.map((x) => {
          const row = streamRow(x, labels, { compact: true, why: false });
          if (self(x)) row.firstChild.classList.add("bg-accent-soft/40");
          return row;
        }))));
  } catch (e) {
    fill(body, head, h("p", { class: "text-sm text-ink-3" }, e.detail || e.message));
  }
}
