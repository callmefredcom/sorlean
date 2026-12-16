// Invoices money view: outstanding / overdue / recently-paid tiles and aging buckets of open invoices,
// with post + register-payment actions for accounting writers.
import { get, post } from "../../api.js";
import { canWrite } from "../../state.js";
import { h, icon, clear, badge, modal, toast, reportError, confirmDialog, fmtMoney, fmtDate, humanizeValue } from "../../ui.js";
import { VIEWS } from "../shell.js";
import { fetchRows, countText, viewPage, boardSkeleton, errorBlock, moneyTotal, kanban, reloadOnCompanyChange } from "./common.js";
import { viewSwitcher } from "./index.js";

const AGING = [["not_due", "Not due"], ["d30", "1–30 days"], ["d60", "31–60 days"], ["d90", "61–90 days"], ["d90p", "90+ days"]];

export async function renderInvoicesMoney(main, res, query) {
  const preset = VIEWS[query.view] || null;
  const { countEl, body } = viewPage(main, {
    title: preset?.title || "Invoices", description: preset?.description || res.description,
    switcher: viewSwitcher(res, query, "bespoke"),
  });
  body.append(boardSkeleton());
  const writer = canWrite(res.schema);

  async function load() {
    let data;
    try {
      data = await fetchRows(res, {
        fields: ["name", "party_id", "company_id", "gross_total", "balance_due", "due_on",
          "payment_status", "state", "type", "currency_id", "updated_at"],
        expand: ["party_id", "currency_id"],
        filter: preset?.filter || { type: { in: ["customer_invoice", "customer_credit_note"] } },
        order: "-date",
      });
    } catch (e) {
      clear(body).append(errorBlock(e, "invoices"));
      return;
    }
    countEl.textContent = countText(data);

    const today = new Date(); today.setHours(0, 0, 0, 0);
    const daysPast = (r) => (r.due_on ? Math.floor((today - new Date(r.due_on + "T00:00:00")) / 86400000) : null);
    const open = data.rows.filter((r) => r.payment_status !== "paid" && r.payment_status !== "reversed" && r.state !== "cancelled");
    const overdue = open.filter((r) => (daysPast(r) ?? 0) > 0);
    const cut = Date.now() - 30 * 86400000;
    const paid30 = data.rows.filter((r) => r.payment_status === "paid" && new Date(r.updated_at) >= cut).length;

    const tile = (label, value, sub, tone) => h("div", { class: "card p-4 min-w-0" },
      h("p", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3" }, label),
      h("p", { class: "text-xl font-semibold tabular-nums mt-1 truncate " + (tone || "text-ink") }, value),
      sub ? h("p", { class: "text-xs text-ink-3 mt-0.5" }, sub) : null);

    const board = h("div", {});
    clear(body).append(
      h("div", { class: "grid grid-cols-1 sm:grid-cols-3 gap-3 px-4 sm:px-6 pb-4" },
        tile("Outstanding", moneyTotal(open, "balance_due"), `${open.length} open invoice${open.length === 1 ? "" : "s"}`),
        tile("Overdue", moneyTotal(overdue, "balance_due"), `${overdue.length} past due`, overdue.length ? "text-rose-600 dark:text-rose-400" : null),
        tile("Paid, last 30 days", String(paid30), "invoices settled")),
      board);

    kanban(board, res, {
      stages: AGING.map(([id, name]) => ({ id, name })),
      rows: open,
      stageIdOf: (r) => {
        const d = daysPast(r);
        return d === null || d <= 0 ? "not_due" : d <= 30 ? "d30" : d <= 60 ? "d60" : d <= 90 ? "d90" : "d90p";
      },
      canMove: false,   // aging follows the due date; payment state only changes through actions
      summary: (rows) => moneyTotal(rows, "balance_due"),
      emptyText: "Nothing due",
      card: (r) => [
        h("div", { class: "flex items-center gap-2" },
          h("p", { class: "text-sm font-medium text-ink truncate flex-1" }, r.name || `#${r.id}`),
          r.type === "customer_credit_note" ? badge("refund", "badge-violet") : null),
        r.party ? h("p", { class: "text-xs text-ink-3 truncate" }, r.party.name) : null,
        h("div", { class: "flex items-center gap-2 pt-0.5" },
          h("span", { class: "text-sm font-semibold tabular-nums" }, fmtMoney(r.balance_due, r.currency?.code)),
          h("span", { class: "flex-1" }),
          r.due_on ? h("span", { class: "text-2xs tabular-nums " + ((daysPast(r) ?? 0) > 0 ? "text-rose-600 dark:text-rose-400 font-medium" : "text-ink-3"), title: "Due date" }, fmtDate(r.due_on)) : null),
        h("div", { class: "flex items-center gap-1.5 pt-1" },
          badge(r.payment_status),
          r.state === "draft" ? badge(r.state) : null,
          h("span", { class: "flex-1" }),
          writer && r.state === "draft"
            ? h("button", { class: "btn btn-sm", onclick: (e) => { e.stopPropagation(); postInvoice(r); } }, "Post")
            : null,
          writer && r.state === "posted" && ["not_paid", "partial"].includes(r.payment_status)
            ? h("button", { class: "btn btn-primary btn-sm", onclick: (e) => { e.stopPropagation(); registerPayment(r); } }, "Register payment")
            : null),
      ],
    });
  }

  async function postInvoice(r) {
    const ok = await confirmDialog({ title: "Post this invoice?", message: `${r.name || "#" + r.id} will be validated and posted to the ledger.`, confirmLabel: "Post" });
    if (!ok) return;
    try {
      await post("/accounting/actions/journal_entry_post", { journal_entry_id: r.id });
      toast(`${r.name || "Invoice"} posted`);
      load();
    } catch (e) { reportError(e, "Could not post"); }
  }

  async function registerPayment(r) {
    // The journal "kind" column is `type`; bank and cash journals can take payments. Fall back to all journals.
    let journals = [];
    try { journals = (await get("/accounting/journals", { filter: { type: { in: ["bank", "cash"] } }, fields: "id,name,code,type,company_id", order: "code", limit: 100 })).data; } catch { /* fall through */ }
    if (!journals.length) {
      try { journals = (await get("/accounting/journals", { fields: "id,name,code,type,company_id", limit: 100 })).data; }
      catch (e) { reportError(e, "Could not load journals"); return; }
    }
    const mine = journals.filter((j) => !r.company_id || j.company_id === r.company_id);
    const options = mine.length ? mine : journals;
    if (!options.length) { toast("No journal available to pay through", { kind: "error" }); return; }
    const sel = h("select", { class: "input", id: "pay-journal" },
      options.map((j) => h("option", { value: j.id }, `${j.name} (${j.code}) — ${humanizeValue(j.type)}`)));
    modal({
      title: "Register a payment", size: "sm",
      body: h("div", { class: "space-y-3" },
        h("p", { class: "text-sm text-ink-2" }, `${fmtMoney(r.balance_due, r.currency?.code)} outstanding on ${r.name || "#" + r.id}${r.party ? ` — ${r.party.name}` : ""}.`),
        h("div", {}, h("label", { class: "label", for: "pay-journal" }, "Pay through"), sel)),
      actions: [
        { label: "Cancel" },
        { label: "Register payment", kind: "primary", onClick: async () => {
          try {
            await post("/accounting/actions/register_payment", { journal_entry_ids: [r.id], journal_id: Number(sel.value) });
            toast("Payment registered");
            load();
            return true;
          } catch (e) { reportError(e, "Could not register the payment"); return false; }
        } },
      ],
    });
  }

  await load();
  reloadOnCompanyChange(main);
}
