// Leads pipeline board: a column per CRM stage with weighted totals; drag or "Move to…" between stages.
import { get } from "../../api.js";
import { canWrite, readonlyFields, hiddenFields } from "../../state.js";
import { h, icon, clear, fill, badge, avatar, fmtMoney } from "../../ui.js";
import { openCreateModal } from "../../forms.js";
import { workspaceTitle } from "../shell.js";
import { fetchRows, countText, viewPage, chipRow, boardSkeleton, errorBlock, moneyTotal, kanban, companyLine, reloadOnCompanyChange } from "./common.js";
import { viewSwitcher } from "./index.js";

export async function renderLeadsBoard(main, res, query) {
  const { countEl, toolbar, body } = viewPage(main, {
    title: workspaceTitle(res), description: res.description,
    switcher: viewSwitcher(res, query, "bespoke"),
    create: res.canCreate && canWrite(res.schema) ? h("button", { class: "btn btn-primary", onclick: () => openCreateModal(res) }, icon("plus"), "New lead") : null,
  });
  body.append(boardSkeleton());

  let stages, data;
  try {
    [stages, data] = await Promise.all([
      get("/core/stages", { filter: { scope: { eq: "crm.lead" } }, order: "sequence", fields: "id,name,sequence", limit: 50 }).then((p) => p.data),
      fetchRows(res, { fields: ["name", "company_name", "owner_id", "expected_revenue", "probability", "stage_id", "status"], expand: ["owner_id"], order: "-id" }),
    ]);
  } catch (e) {
    clear(body).append(errorBlock(e, "leads"));
    return;
  }
  countEl.textContent = countText(data);
  // stage_id is a plain writable column (not action-only); probability may be read-only per role, so it is
  // displayed but never edited here.
  const canMove = canWrite(res.schema) && res.canPatch && "stage_id" in res.input
    && !readonlyFields(res.entity).has("stage_id") && !hiddenFields(res.entity).has("stage_id");

  let status = "all";
  const count = (s) => data.rows.filter((r) => r.status === s).length;

  function draw() {
    fill(toolbar, chipRow([
      { key: "all", label: "All", count: data.rows.length },
      { key: "open", label: "Open", count: count("open") },
      { key: "won", label: "Won", count: count("won") },
      { key: "lost", label: "Lost", count: count("lost") },
    ], status, (k) => { status = k; draw(); }, "Lead status"));
    kanban(body, res, {
      stages,
      rows: status === "all" ? data.rows : data.rows.filter((r) => r.status === status),
      canMove,
      summary: (rows) => {
        const weighted = rows.reduce((a, r) => a + (Number(r.expected_revenue) || 0) * (Number(r.probability) || 0) / 100, 0);
        return [moneyTotal(rows, "expected_revenue", () => null), " · weighted ", fmtMoney(weighted)];
      },
      cardClass: (r) => (r.status !== "open" ? "opacity-70 bg-subtle/80" : ""),
      card: (r) => [
        h("p", { class: "text-sm font-medium text-ink truncate " + (canMove ? "pr-7" : "") }, r.name),
        r.company_name ? h("p", { class: "text-xs text-ink-3 truncate" }, r.company_name) : null,
        companyLine(res, r),
        h("div", { class: "flex items-center gap-2 pt-0.5" },
          h("span", { class: "text-xs font-medium text-ink-2 tabular-nums" }, fmtMoney(r.expected_revenue)),
          Number(r.probability) ? h("span", { class: "text-2xs text-ink-3 tabular-nums", title: "Probability" }, `${Math.round(r.probability)} %`) : null,
          h("span", { class: "flex-1" }),
          r.status !== "open" ? badge(r.status) : null,
          r.owner ? h("span", { title: `Owner: ${r.owner.login}` }, avatar(r.owner.login)) : null),
      ],
    });
  }
  draw();
  reloadOnCompanyChange(main);
}
