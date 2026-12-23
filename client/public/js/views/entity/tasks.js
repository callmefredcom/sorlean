// Tasks kanban: a column per project.task stage; drag or "Move to…" between stages, Mine/Overdue chips.
import { get } from "../../api.js";
import { state, canWrite, readonlyFields, hiddenFields } from "../../state.js";
import { h, icon, clear, fill, avatar, fmtDate } from "../../ui.js";
import { openCreateModal } from "../../forms.js";
import { workspaceTitle } from "../shell.js";
import { fetchRows, countText, viewPage, chipRow, boardSkeleton, errorBlock, kanban, companyLine, reloadOnCompanyChange } from "./common.js";
import { viewSwitcher } from "./index.js";

const OPEN_STATES = new Set(["in_progress", "changes_requested", "approved", "waiting"]);

export async function renderTasksKanban(main, res, query) {
  const { countEl, toolbar, body } = viewPage(main, {
    title: workspaceTitle(res), description: res.description,
    switcher: viewSwitcher(res, query, "bespoke"),
    create: res.canCreate && canWrite(res.schema) ? h("button", { class: "btn btn-primary", onclick: () => openCreateModal(res) }, icon("plus"), "New task") : null,
  });
  body.append(boardSkeleton());

  let stages, data;
  try {
    [stages, data] = await Promise.all([
      get("/core/stages", { filter: { scope: { eq: "project.task" } }, order: "sequence", fields: "id,name,sequence", limit: 50 }).then((p) => p.data),
      fetchRows(res, {
        fields: ["name", "project_id", "owner_id", "deadline_at", "priority", "stage_id", "state"],
        expand: ["project_id", "owner_id"], order: "-id",
      }),
    ]);
  } catch (e) {
    clear(body).append(errorBlock(e, "tasks"));
    return;
  }
  countEl.textContent = countText(data);
  const canMove = canWrite(res.schema) && res.canPatch && "stage_id" in res.input
    && !readonlyFields(res.entity).has("stage_id") && !hiddenFields(res.entity).has("stage_id");
  const overdue = (r) => r.deadline_at && new Date(r.deadline_at) < Date.now() && OPEN_STATES.has(r.state);
  const mine = (r) => r.owner_id === state.me?.user?.id;
  const ownerVisible = !hiddenFields(res.entity).has("owner_id");

  let chip = "all";
  function draw() {
    const chips = [
      { key: "all", label: "All", count: data.rows.length },
      ownerVisible ? { key: "mine", label: "Mine", count: data.rows.filter(mine).length } : null,
      { key: "overdue", label: "Overdue", count: data.rows.filter(overdue).length },
    ].filter(Boolean);
    fill(toolbar, chipRow(chips, chip, (k) => { chip = k; draw(); }, "Task filters"));
    kanban(body, res, {
      stages,
      rows: chip === "mine" ? data.rows.filter(mine) : chip === "overdue" ? data.rows.filter(overdue) : data.rows,
      canMove,
      cardClass: (r) => (r.state === "cancelled" ? "opacity-70 bg-subtle/80" : ""),
      card: (r) => [
        h("p", { class: "text-sm font-medium text-ink " + (canMove ? "pr-7" : "") }, r.name),
        r.project ? h("p", { class: "text-xs text-ink-3 truncate" }, r.project.name) : null,
        companyLine(res, r),
        h("div", { class: "flex items-center gap-2 pt-0.5" },
          r.deadline_at ? h("time", { class: "text-2xs tabular-nums " + (overdue(r) ? "text-rose-600 dark:text-rose-400 font-medium" : "text-ink-3"), datetime: r.deadline_at, title: "Deadline" }, fmtDate(r.deadline_at)) : null,
          Number(r.priority) ? h("span", { class: "text-2xs text-amber-500 tracking-tight", role: "img", "aria-label": `Priority ${r.priority}` }, "★".repeat(Math.min(3, Number(r.priority)))) : null,
          h("span", { class: "flex-1" }),
          r.owner ? h("span", { title: `Owner: ${r.owner.login}` }, avatar(r.owner.login)) : null),
      ],
    });
  }
  draw();
  reloadOnCompanyChange(main);
}
