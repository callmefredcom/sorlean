// Quotations & orders on a fulfilment rail: state buckets with totals, fulfilment chips on confirmed
// cards, one-click confirm on drafts. `state` is action-only, so there is no drag here.
import { post } from "../../api.js";
import { canWrite } from "../../state.js";
import { h, icon, clear, badge, modal, toast, reportError, fmtMoney, fmtRelative } from "../../ui.js";
import { openCreateModal } from "../../forms.js";
import { workspaceTitle } from "../shell.js";
import { fetchRows, countText, viewPage, boardSkeleton, errorBlock, moneyTotal, kanban, companyLine, reloadOnCompanyChange } from "./common.js";
import { viewSwitcher } from "./index.js";

const BUCKETS = [["draft", "Draft"], ["sent", "Sent"], ["confirmed", "Confirmed"], ["cancelled", "Cancelled"]];
const INV_TONE = { invoiced: "badge-green", to_invoice: "badge-amber", upsell: "badge-violet", nothing: "badge-gray" };
const DLV_TONE = { full: "badge-green", partial: "badge-amber", pending: "badge-amber", nothing: "badge-gray" };

export async function renderOrdersRail(main, res, query) {
  const { countEl, body } = viewPage(main, {
    title: workspaceTitle(res), description: res.description,
    switcher: viewSwitcher(res, query, "bespoke"),
    create: res.canCreate && canWrite(res.schema) ? h("button", { class: "btn btn-primary", onclick: () => openCreateModal(res) }, icon("plus"), "New quotation") : null,
  });
  body.append(boardSkeleton());
  const canConfirm = canWrite(res.schema);

  async function load() {
    let data;
    try {
      data = await fetchRows(res, {
        fields: ["name", "party_id", "gross_total", "ordered_at", "state", "invoicing_status", "delivery_status", "currency_id"],
        expand: ["party_id", "currency_id"], order: "-ordered_at",
      });
    } catch (e) {
      clear(body).append(errorBlock(e, "quotations and orders"));
      return;
    }
    countEl.textContent = countText(data);
    kanban(body, res, {
      stages: BUCKETS.map(([id, name]) => ({ id, name })),
      rows: data.rows,
      stageIdOf: (r) => r.state,
      canMove: false,   // order state only changes through actions (confirm, cancel ...)
      summary: (rows) => moneyTotal(rows, "gross_total"),
      cardClass: (r) => (r.state === "cancelled" ? "opacity-70 bg-subtle/80" : ""),
      card: (r) => [
        h("div", { class: "flex items-baseline gap-2" },
          h("p", { class: "text-sm font-medium text-ink truncate flex-1" }, r.name || `#${r.id}`),
          h("time", { class: "text-2xs text-ink-3 shrink-0", datetime: r.ordered_at, title: "Ordered" }, fmtRelative(r.ordered_at))),
        r.party ? h("p", { class: "text-xs text-ink-3 truncate" }, r.party.name) : null,
        companyLine(res, r),
        h("div", { class: "flex items-center gap-2 pt-0.5" },
          h("span", { class: "text-sm font-semibold tabular-nums" }, fmtMoney(r.gross_total, r.currency?.code)),
          h("span", { class: "flex-1" }),
          canConfirm && (r.state === "draft" || r.state === "sent")
            ? h("button", { class: "btn btn-primary btn-sm", onclick: (e) => { e.stopPropagation(); confirmOrder(r); } }, icon("bolt", "w-3 h-3"), "Confirm")
            : null),
        r.state === "confirmed" ? h("div", { class: "flex flex-wrap gap-1 pt-1" },
          h("span", { title: "Invoicing" }, badge(r.invoicing_status, INV_TONE[r.invoicing_status])),
          h("span", { title: "Delivery" }, badge(r.delivery_status, DLV_TONE[r.delivery_status]))) : null,
      ],
    });
  }

  function confirmOrder(r) {
    modal({
      title: "Confirm this order?", size: "sm",
      body: h("div", { class: "space-y-2" },
        h("p", { class: "text-sm text-ink-2" }, `${r.name || "#" + r.id}${r.party ? ` — ${r.party.name}` : ""} · ${fmtMoney(r.gross_total, r.currency?.code)}`),
        h("p", { class: "text-sm text-ink-3" }, "Confirming turns this quotation into a sales order; deliveries and invoicing follow from it.")),
      actions: [
        { label: "Cancel" },
        { label: "Confirm order", kind: "primary", onClick: async () => {
          try {
            await post("/sales/actions/order_confirm", { order_id: r.id });
            toast(`${r.name || "Order"} confirmed`);
            load();
            return true;
          } catch (e) { reportError(e, "Could not confirm"); return false; }
        } },
      ],
    });
  }

  await load();
  reloadOnCompanyChange(main);
}
