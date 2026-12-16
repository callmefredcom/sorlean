// My work (/app/work): the signed-in person's planned activities, with workflow tasks carrying their step context,
// grouped by due date. A plain activity is marked done here; a workflow task opens its step (the same affordance as
// the record's Workflow panel), so "My work" is an inbox, not a second engine.
import { get, post } from "../api.js";
import { spec, recordHref } from "../spec.js";
import { state, canRead } from "../state.js";
import { h, icon, clear, fill, badge, toast, reportError, emptyState, forbiddenState, fmtDate, humanizeValue } from "../ui.js";
import { viewPage, chipRow, reloadOnCompanyChange, errorBlock } from "./entity/common.js";
import { taskDialog, recordLabels, recordLink } from "./workflow_panel.js";

const GROUPS = [["overdue", "Overdue"], ["today", "Today"], ["week", "This week"], ["later", "Later"]];
const MODE_VERB = { approval: "Review", action: "Run", manual: "Complete", wait: "Check" };

function isoDate(d) { const pad = (n) => String(n).padStart(2, "0"); return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`; }

export async function renderWork(main) {
  const me = state.me?.user?.id;
  const { countEl, toolbar, body } = viewPage(main, { title: "My work", description: "Your planned activities and workflow tasks, by due date." });
  if (!canRead("comms")) { clear(body).append(forbiddenState("your work")); return; }
  body.append(h("div", { class: "px-4 sm:px-6 space-y-2" }, [1, 2, 3].map(() => h("div", { class: "skeleton h-12" }))));

  let acts, tasks;
  try {
    [acts, tasks] = await Promise.all([
      get("/comms/activities", { owner_id: me, state: "planned", order: "due_on,id", limit: 200, expand: "type_id" }).then((r) => r.data),
      get("/core/workflow_tasks", { filter: { owner_id: me, state: "planned" }, order: "due_on,id", limit: 200 }).then((r) => r.data).catch((e) => { if (e.status === 403) return []; throw e; }),
    ]);
  } catch (e) {
    clear(body).append(errorBlock(e, "your work"));
    return;
  }
  if (!main.isConnected) return;

  // one item per activity: workflow tasks first (they carry the step), the remaining plain activities after
  const taskIds = new Set(tasks.map((t) => t.activity_id));
  const items = [
    ...tasks.map((t) => ({ kind: "workflow", id: t.activity_id, due: t.due_on, summary: t.summary || t.step_label, entity: t.entity, entity_id: t.entity_id, task: t })),
    ...acts.filter((a) => !taskIds.has(a.id)).map((a) => ({ kind: "activity", id: a.id, due: a.due_on, summary: a.summary || a.type?.name || "Activity", entity: a.entity, entity_id: a.entity_id, act: a })),
  ].sort((a, b) => String(a.due || "9999").localeCompare(String(b.due || "9999")) || a.id - b.id);

  // record labels, one query per entity (unreadable records keep a plain "#id")
  const byEntity = new Map();
  for (const it of items) if (it.entity) (byEntity.get(it.entity) || byEntity.set(it.entity, []).get(it.entity)).push(it.entity_id);
  const labels = new Map();
  await Promise.all([...byEntity].map(async ([entity, ids]) => labels.set(entity, await recordLabels(entity, ids))));
  if (!main.isConnected) return;

  const today = isoDate(new Date());
  const endOfWeek = new Date(); endOfWeek.setDate(endOfWeek.getDate() + ((7 - endOfWeek.getDay()) % 7 || 7));   // next Sunday
  const weekEnd = isoDate(endOfWeek);
  const groupOf = (it) => (!it.due ? "later" : it.due < today ? "overdue" : it.due === today ? "today" : it.due <= weekEnd ? "week" : "later");

  let chip = "all";
  const list = h("div", { class: "px-4 sm:px-6 pb-8 space-y-5" });
  body.replaceChildren(list);
  reloadOnCompanyChange(main);
  draw();

  function draw() {
    const shown = items.filter((it) => chip === "all" || (chip === "workflow") === (it.kind === "workflow"));
    fill(toolbar, chipRow([
      { key: "all", label: "All", count: items.length },
      { key: "workflow", label: "Workflow", count: items.filter((it) => it.kind === "workflow").length },
      { key: "other", label: "Other", count: items.filter((it) => it.kind !== "workflow").length },
    ], chip, (k) => { chip = k; draw(); }, "Work filters"));
    countEl.textContent = String(items.length);
    if (!shown.length) {
      fill(list, emptyState({ icon: "inbox", title: items.length ? "Nothing in this group" : "You're all caught up", message: items.length ? "Try another filter." : "Activities assigned to you and workflow steps waiting on you show up here." }));
      return;
    }
    fill(list, GROUPS.map(([key, label]) => {
      const rows = shown.filter((it) => groupOf(it) === key);
      if (!rows.length) return null;
      return h("section", { "aria-label": label },
        h("h2", { class: "text-2xs uppercase tracking-wide font-semibold mb-1.5 flex items-center gap-1.5 " + (key === "overdue" ? "text-rose-600 dark:text-rose-400" : "text-ink-3") }, label, h("span", { class: "font-normal tabular-nums" }, String(rows.length))),
        h("ul", { class: "card divide-y divide-line overflow-hidden", role: "list" }, rows.map((it) => row(it, key === "overdue"))));
    }));
  }

  function row(it, overdue) {
    const res = spec.byEntity.get(it.entity);
    const t = it.task;
    const primary = it.kind === "workflow"
      ? h("button", { class: "btn btn-sm btn-primary whitespace-nowrap", onclick: (e) => { e.stopPropagation(); open(it); } },
        t.step_status === "failed" ? "Fix" : MODE_VERB[t.mode] || "Open")
      : h("button", { class: "btn btn-sm whitespace-nowrap", onclick: (e) => { e.stopPropagation(); done(it, e.currentTarget); } }, icon("check", "w-3.5 h-3.5"), "Done");
    const li = h("li", {
      class: "flex items-start gap-3 px-4 py-3 hover:bg-subtle/60 focus-visible:bg-subtle/60 outline-none", tabindex: "0",
      "aria-label": it.summary,
      onkeydown: (e) => {
        if (e.target !== e.currentTarget) return;
        if (e.key === "Enter") { e.preventDefault(); primary.click(); }
        if (e.key === "ArrowDown") { e.preventDefault(); (li.nextElementSibling || li.closest("section")?.nextElementSibling?.querySelector("li"))?.focus(); }
        if (e.key === "ArrowUp") { e.preventDefault(); (li.previousElementSibling || li.closest("section")?.previousElementSibling?.querySelector("li:last-child"))?.focus(); }
      },
    },
    h("span", { class: "mt-0.5 w-8 h-8 rounded-md grid place-items-center shrink-0 " + (it.kind === "workflow" ? (t.step_status === "failed" ? "bg-amber-50 text-amber-700 dark:bg-amber-400/10 dark:text-amber-300" : "bg-accent-soft text-accent") : "bg-subtle text-ink-3") },
      icon(it.kind === "workflow" ? (t.mode === "approval" ? "userCheck" : t.step_status === "failed" ? "alert" : "workflow") : it.act.type?.category === "approval" ? "userCheck" : "clock", "w-4 h-4")),
    h("div", { class: "flex-1 min-w-0" },
      h("p", { class: "text-sm font-medium text-ink break-words" }, it.summary),
      h("p", { class: "text-xs text-ink-3 flex flex-wrap items-center gap-x-2 gap-y-0.5 mt-0.5" },
        res ? h("span", { class: "inline-flex items-center gap-1 min-w-0" }, recordLink(it.entity, it.entity_id, labels.get(it.entity))) : null,
        it.kind === "workflow" ? h("span", {}, `Step ${(t.steps_done ?? 0) + 1} of ${t.step_count ?? "?"} · ${t.workflow_name}`) : it.act.type?.name ? h("span", {}, it.act.type.name) : null,
        it.kind === "workflow" && t.step_status === "failed" ? badge("failed") : null,
        it.due ? h("span", { class: "inline-flex items-center gap-1 " + (overdue ? "text-rose-600 dark:text-rose-400 font-medium" : "") }, icon("clock", "w-3 h-3"), overdue ? `since ${fmtDate(it.due)}` : fmtDate(it.due)) : h("span", {}, "No due date"),
        it.kind === "workflow" && t.mode ? h("span", { class: "text-2xs" }, humanizeValue(t.mode)) : null),
      it.kind === "workflow" && t.instructions ? h("p", { class: "text-xs text-ink-2 mt-1 line-clamp-2" }, t.instructions) : it.act?.note ? h("p", { class: "text-xs text-ink-2 mt-1 line-clamp-2" }, it.act.note) : null),
    primary);
    return li;
  }

  function open(it) {
    taskDialog(it.task, { onDone: () => reload() });
  }

  async function done(it, btn) {
    btn.disabled = true;
    try {
      await post("/comms/actions/activity_done", { activity_id: it.id });
      toast("Activity done");
      reload();
    } catch (e) {
      btn.disabled = false;
      reportError(e, "Could not complete");
    }
  }

  function reload() {
    if (main.isConnected) renderWork(main);
  }
}

export { recordHref };
