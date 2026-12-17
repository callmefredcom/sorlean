// Workflows (/app/workflows): every definition the person may see, with its runs by status; and the runs of one
// workflow (/app/workflows/:id/runs). Designing happens in workflow_editor.js; drafting in the assistant.
import { get } from "../api.js";
import { spec, recordHref, labelOf, singularTitle } from "../spec.js";
import { canRead, isDesigner } from "../state.js";
import { h, icon, clear, fill, badge, emptyState, forbiddenState, fmtRelative, fmtDateTime, fmtDate, humanizeValue } from "../ui.js";
import { navigate, setQuery } from "../router.js";
import { viewPage, chipRow, reloadOnCompanyChange, errorBlock } from "./entity/common.js";
import { openAssistant } from "./shell.js";
import { stageWorkflowMode } from "./assistant.js";
import { recordLabels, recordLink, topicLabel } from "./workflow_panel.js";

const RUN_STATES = ["running", "attention", "done", "rejected", "cancelled"];
const LIVE = new Set(["running", "attention"]);

/** Domains where the signed-in person may design workflows (admin level), as spec domains. */
export const designerDomains = () => spec.domains.map((d) => d.name).filter((d) => isDesigner(d) && [...spec.resources.values()].some((r) => r.schema === d && r.canGet));

// who a step is for, in words: a role, a named person, or a relation to the record
const RELATION = { owner: "Record owner", owner_manager: "Owner's manager", employee_manager: "Employee's manager", initiator: "Whoever started it" };
const PERSON_MODES = new Set(["manual", "action", "approval"]);
const todayIso = () => new Date().toISOString().slice(0, 10);

/** {key, kind: role|user|relation, label} for a step, or null for steps nobody performs (automated, wait). */
function assigneeOf(step, userName) {
  if (!PERSON_MODES.has(step.mode)) return null;
  if (step.assignee_kind === "role" && step.assignee_role_id)
    return { key: `role:${step.assignee_role_id}`, kind: "role", label: step.assignee_role?.name || humanizeValue(step.assignee_role?.code || "role") };
  if (step.assignee_kind === "user" && step.assignee_user_id)
    return { key: `user:${step.assignee_user_id}`, kind: "user", label: userName(step.assignee_user_id) };
  if (RELATION[step.assignee_kind]) return { key: `rel:${step.assignee_kind}`, kind: "relation", label: RELATION[step.assignee_kind] };
  return null;
}

function assigneeChip(a, extra) {
  const cls = a.kind === "role" ? "badge-blue" : a.kind === "user" ? "badge-violet" : "badge-gray";
  const ic = a.kind === "role" ? "users" : a.kind === "user" ? "userCheck" : "workflow";
  const tip = a.kind === "role" ? "Role: the least-loaded person holding it" : a.kind === "user" ? "A named person" : "Worked out from the record when the step starts";
  return h("span", { class: `badge ${cls} whitespace-nowrap`, title: tip }, icon(ic, "w-3 h-3"), a.label, extra ? h("span", { class: "opacity-70" }, extra) : null);
}

export function entityTitle(entity) {
  const r = spec.byEntity.get(entity);
  return r ? singularTitle(r) : entity;
}

export async function renderWorkflows(main, query = {}) {
  const res = spec.resources.get("core/workflows");
  const designer = designerDomains().length > 0;
  const { countEl, toolbar, body } = viewPage(main, {
    title: "Workflows", description: "The steps a record goes through — approvals, hand-offs, automated actions — defined as data and advanced by the database.",
    create: designer ? h("div", { class: "flex items-center gap-2" },
      h("button", { class: "btn", onclick: () => { stageWorkflowMode(null); openAssistant(); } }, icon("sparkles", "w-3.5 h-3.5 text-accent"), h("span", { class: "hidden sm:inline" }, "Draft with AI")),
      h("a", { href: "/app/workflows/new", class: "btn btn-primary" }, icon("plus"), "New workflow")) : null,
  });
  if (!res || !canRead("core")) { clear(body).append(forbiddenState("workflows")); return; }
  let scope = ["archived", "all"].includes(query.show) ? query.show : "active";
  let view = query.view === "assignees" ? "assignees" : "list";
  body.append(h("div", { class: "px-4 sm:px-6 space-y-2" }, [1, 2, 3].map(() => h("div", { class: "skeleton h-10" }))));

  let rows, runs, steps = [], tasks = [], users = new Map(), holders = new Map();
  const userName = (id) => users.get(id) || `User #${id}`;
  async function load() {
    try {
      [rows, runs] = await Promise.all([
        get("/core/workflows", { order: "-id", limit: 200, trash: scope === "archived" ? "only" : "exclude", ...(scope === "active" ? { active: true } : {}),
          fields: "id,name,entity,trigger_topic,trigger_filter,manual_start,version,active,family_id,updated_at,deleted_at" }).then((r) => r.data),
        get("/core/workflow_runs", { fields: "id,workflow_id,status", limit: 500 }).then((r) => r.data).catch(() => []),
      ]);
    } catch (e) {
      clear(body).append(errorBlock(e, "workflows"));
      return;
    }
    // steps, open tasks and people: best effort (a missing right only hides that part)
    const ids = rows.map((w) => w.id);
    [steps, tasks, users, holders] = await Promise.all([
      ids.length ? get("/core/workflow_steps", { filter: { workflow_id: { in: ids } }, fields: "id,workflow_id,label,sequence,mode,assignee_kind,assignee_role_id,assignee_user_id",
        expand: "assignee_role_id", order: "workflow_id,sequence", limit: 500 }).then((r) => r.data).catch(() => []) : [],
      get("/core/workflow_tasks", { filter: { state: "planned" }, fields: "id,owner_id,due_on,step_id,workflow_id,workflow_name,step_label", limit: 500 }).then((r) => r.data).catch(() => []),
      get("/core/app_users", { fields: "id,login,party_id", expand: "party_id", limit: 500 })
        .then((r) => new Map(r.data.map((u) => [u.id, u.party?.name || u.login]))).catch(() => new Map()),
      get("/core/user_roles", { limit: 500 }).then((r) => {
        const m = new Map();
        for (const x of r.data) (m.get(x.role_id) || m.set(x.role_id, []).get(x.role_id)).push(x.user_id);
        return m;
      }).catch(() => new Map()),
    ]);
    if (!main.isConnected) return;
    draw();
  }

  function draw() {
    const counts = new Map();   // workflow_id -> {status: n}
    for (const r of runs) {
      const c = counts.get(r.workflow_id) || {};
      c[r.status] = (c[r.status] || 0) + 1;
      counts.set(r.workflow_id, c);
    }
    fill(toolbar, chipRow([{ key: "active", label: "Active" }, { key: "all", label: "All versions" }, { key: "archived", label: "Archived" }], scope,
      (k) => { scope = k; setQuery({ show: k === "active" ? undefined : k }); load(); }, "Which workflows"),
      h("span", { class: "flex-1" }),
      chipRow([{ key: "list", label: "Workflows" }, { key: "assignees", label: "By assignee" }], view,
        (k) => { view = k; setQuery({ view: k === "list" ? undefined : k }); draw(); }, "View"));
    countEl.textContent = String(rows.length);
    if (!rows.length) {
      fill(body, emptyState({
        icon: "workflow",
        title: scope === "archived" ? "No archived workflows" : "No workflows yet",
        message: scope === "archived" ? "Archived definitions land here and can be restored from their page." : designer ? "Describe one to the assistant, or build it step by step." : "Nothing here that your roles let you see.",
        action: scope !== "archived" && designer ? h("div", { class: "flex gap-2 mt-4" },
          h("button", { class: "btn", onclick: () => { stageWorkflowMode(null); openAssistant(); } }, icon("sparkles", "w-3.5 h-3.5 text-accent"), "Draft with AI"),
          h("a", { href: "/app/workflows/new", class: "btn btn-primary" }, icon("plus"), "New workflow")) : null,
      }));
      return;
    }
    if (view === "assignees") { drawAssignees(); return; }
    const byWorkflow = new Map();   // workflow id -> unique assignees in step order
    for (const st of steps) {
      const a = assigneeOf(st, userName);
      if (!a) continue;
      const list = byWorkflow.get(st.workflow_id) || byWorkflow.set(st.workflow_id, []).get(st.workflow_id);
      if (!list.some((x) => x.key === a.key)) list.push(a);
    }
    const table = h("table", { class: "tbl" }, h("caption", { class: "sr-only" }, "Workflows"),
      h("thead", {}, h("tr", {}, ["Name", "On", "Starts", "Assigned to", "Version", "Runs", "Updated"].map((t) => h("th", { scope: "col" }, t)))),
      h("tbody", {}, rows.map((w) => {
        const href = `/app/workflows/${w.id}`;
        const c = counts.get(w.id) || {};
        const live = (c.running || 0) + (c.attention || 0);
        return h("tr", { tabindex: "0", "aria-label": `Open ${w.name}`, onclick: () => navigate(href), onkeydown: (e) => { if (e.key === "Enter") navigate(href); } },
          h("td", { class: "font-medium text-ink" }, h("span", { class: "inline-flex items-center gap-2" }, icon("workflow", "w-3.5 h-3.5 text-ink-3"), w.name,
            w.deleted_at ? h("span", { class: "badge badge-red" }, "Archived") : !w.active ? h("span", { class: "badge badge-gray" }, "Inactive") : null)),
          h("td", { class: "text-ink-2" }, entityTitle(w.entity)),
          h("td", { class: "text-ink-2" }, w.trigger_topic ? h("span", { class: "inline-flex items-center gap-1" }, icon("bolt", "w-3 h-3 text-ink-3"), h("span", { class: "text-xs", title: w.trigger_topic }, topicLabel(w.trigger_topic)), w.trigger_filter ? h("span", { class: "text-2xs text-ink-3" }, "· filtered") : null) : h("span", { class: "text-ink-3" }, w.manual_start ? "By hand" : "—")),
          h("td", {}, (byWorkflow.get(w.id) || []).length
            ? h("div", { class: "flex flex-wrap gap-1 max-w-[320px]" }, byWorkflow.get(w.id).map((a) => assigneeChip(a)))
            : h("span", { class: "text-ink-3 text-xs" }, "Fully automatic")),
          h("td", { class: "text-ink-2 tabular-nums" }, `v${w.version}`),
          h("td", {}, h("a", { href: `${href}/runs`, class: "inline-flex items-center gap-1.5 hover:underline underline-offset-2", onclick: (e) => e.stopPropagation(), "aria-label": `Runs of ${w.name}` },
            RUN_STATES.filter((s) => c[s]).map((s) => h("span", { class: "badge " + (s === "attention" ? "badge-amber" : s === "running" ? "badge-blue" : s === "done" ? "badge-green" : "badge-gray"), title: humanizeValue(s) }, String(c[s]), " ", humanizeValue(s).toLowerCase())),
            !Object.keys(c).length ? h("span", { class: "text-ink-3 text-xs" }, "No runs") : live ? null : null)),
          h("td", { class: "text-ink-3" }, h("time", { datetime: w.updated_at, title: fmtDateTime(w.updated_at) }, fmtRelative(w.updated_at))));
      })));
    fill(body, h("div", { class: "overflow-auto scroll-thin border-y border-line bg-surface" }, table));
  }

  // who is assigned what: roles, named people and relations from the step definitions, with the open tasks behind them
  function drawAssignees() {
    const wfName = new Map(rows.map((w) => [w.id, w.name]));
    const stepAssignee = new Map();
    const groups = new Map();   // assignee key -> {a, steps: Map("workflow · step" -> n), stepIds:Set}
    for (const st of steps) {
      const a = assigneeOf(st, userName);
      if (!a) continue;
      stepAssignee.set(st.id, a);
      const g = groups.get(a.key) || groups.set(a.key, { a, steps: new Map(), stepIds: new Set() }).get(a.key);
      const k = `${wfName.get(st.workflow_id) || "Workflow"} · ${st.label}`;
      g.steps.set(k, (g.steps.get(k) || 0) + 1);
      g.stepIds.add(st.id);
    }
    const t0 = todayIso();
    const openOf = (ids) => { const ts = tasks.filter((t) => ids.has(t.step_id)); return { n: ts.length, late: ts.filter((t) => t.due_on && t.due_on < t0).length }; };
    const order = { role: 0, user: 1, relation: 2 };
    const list = [...groups.values()].sort((x, y) => order[x.a.kind] - order[y.a.kind] || x.a.label.localeCompare(y.a.label));
    const taskCell = (o) => o.n ? h("span", { class: "inline-flex items-center gap-1.5" }, h("span", { class: "badge badge-blue" }, `${o.n} open`),
      o.late ? h("span", { class: "badge badge-red" }, `${o.late} overdue`) : null) : h("span", { class: "text-ink-3 text-xs" }, "None");
    const stepList = (m) => h("ul", { class: "space-y-0.5" }, [...m.entries()].map(([k, n]) =>
      h("li", { class: "text-xs text-ink-2" }, k, n > 1 ? h("span", { class: "text-ink-3" }, ` ×${n}`) : null)));

    const defs = h("section", { class: "space-y-2" },
      h("h2", { class: "px-4 sm:px-6 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "Who the steps are for"),
      list.length ? h("div", { class: "overflow-auto scroll-thin border-y border-line bg-surface" }, h("table", { class: "tbl" }, h("caption", { class: "sr-only" }, "Assignees of workflow steps"),
        h("thead", {}, h("tr", {}, ["Assignee", "Steps", "People", "Open tasks"].map((t) => h("th", { scope: "col" }, t)))),
        h("tbody", {}, list.map((g) => {
          const people = g.a.kind === "role" ? (holders.get(Number(g.a.key.slice(5))) || []).map(userName)
            : g.a.kind === "user" ? [g.a.label] : null;
          return h("tr", {},
            h("td", { class: "align-top" }, assigneeChip(g.a)),
            h("td", { class: "align-top" }, stepList(g.steps)),
            h("td", { class: "align-top text-xs text-ink-2 max-w-[260px]" }, people === null ? h("span", { class: "text-ink-3" }, "Depends on the record")
              : people.length ? people.join(", ") : h("span", { class: "text-amber-700 dark:text-amber-300" }, "Nobody holds this role")),
            h("td", { class: "align-top" }, taskCell(openOf(g.stepIds))));
        })))) : h("p", { class: "px-4 sm:px-6 text-sm text-ink-3" }, "No step in these workflows is assigned to anyone: they run automatically."));

    const byPerson = new Map();
    for (const t of tasks) {
      const p = byPerson.get(t.owner_id) || byPerson.set(t.owner_id, { n: 0, late: 0, next: null, steps: new Map(), via: new Map() }).get(t.owner_id);
      p.n++; if (t.due_on && t.due_on < t0) p.late++;
      if (t.due_on && (!p.next || t.due_on < p.next)) p.next = t.due_on;
      const k = `${t.workflow_name} · ${t.step_label}`; p.steps.set(k, (p.steps.get(k) || 0) + 1);
      const a = stepAssignee.get(t.step_id); if (a) p.via.set(a.key, a); else p.fallback = true;
    }
    const people = [...byPerson.entries()].sort((x, y) => y[1].late - x[1].late || y[1].n - x[1].n);
    const now = h("section", { class: "space-y-2" },
      h("h2", { class: "px-4 sm:px-6 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "Who has workflow tasks open now"),
      people.length ? h("div", { class: "overflow-auto scroll-thin border-y border-line bg-surface" }, h("table", { class: "tbl" }, h("caption", { class: "sr-only" }, "People with open workflow tasks"),
        h("thead", {}, h("tr", {}, ["Person", "Open", "Next due", "Working on", "Assigned as"].map((t) => h("th", { scope: "col" }, t)))),
        h("tbody", {}, people.map(([id, p]) => h("tr", {},
          h("td", { class: "align-top font-medium text-ink whitespace-nowrap" }, userName(id)),
          h("td", { class: "align-top" }, taskCell(p)),
          h("td", { class: "align-top text-xs whitespace-nowrap " + (p.next && p.next < t0 ? "text-rose-600 dark:text-rose-400 font-medium" : "text-ink-2") }, p.next ? fmtDate(p.next) : "—"),
          h("td", { class: "align-top" }, stepList(p.steps)),
          h("td", { class: "align-top" }, h("div", { class: "flex flex-wrap gap-1" }, [...p.via.values()].map((a) => assigneeChip(a)),
            p.fallback ? h("span", { class: "badge badge-amber whitespace-nowrap", title: "An automated step failed or found nobody, so the task fell back to this person" }, icon("alert", "w-3 h-3"), "Fallback") : null)))))))
        : h("p", { class: "px-4 sm:px-6 text-sm text-ink-3" }, "Nobody has an open workflow task you can see."));
    fill(body, h("div", { class: "space-y-6 pb-6" }, defs, now));
  }

  reloadOnCompanyChange(main);
  await load();
}

/** The runs of one workflow: status, record, current step, who started it and when. */
export async function renderWorkflowRuns(main, id) {
  const { countEl, toolbar, body } = viewPage(main, { title: "Runs", description: "" });
  body.append(h("div", { class: "px-4 sm:px-6 space-y-2" }, [1, 2, 3].map(() => h("div", { class: "skeleton h-10" }))));
  let wf, runs, steps;
  try {
    wf = await get(`/core/workflows/${id}`, { fields: "id,name,entity,version,active" });
    [runs, steps] = await Promise.all([
      get("/core/workflow_runs", { workflow_id: id, order: "-id", limit: 200, expand: "started_by,current_step_run_id" }).then((r) => r.data),
      get("/core/workflow_steps", { workflow_id: id, fields: "id,label,sequence", order: "sequence", limit: 100 }).then((r) => r.data).catch(() => []),
    ]);
  } catch (e) {
    if (e.status === 404) { clear(body).append(emptyState({ icon: "search", title: "Not found", message: `Workflow #${id} doesn't exist or isn't visible to you.`, action: h("a", { href: "/app/workflows", class: "btn mt-4" }, "Back to workflows") })); return; }
    clear(body).append(errorBlock(e, "these runs"));
    return;
  }
  if (!main.isConnected) return;
  document.title = `${wf.name} · runs — SORlean`;
  main.querySelector("h1").textContent = `${wf.name} · runs`;
  main.querySelector("h1").parentElement.parentElement.append(h("nav", { class: "flex items-center gap-1 text-xs text-ink-3 mt-1", "aria-label": "Breadcrumb" },
    h("a", { href: "/app/workflows", class: "hover:text-ink hover:underline underline-offset-2" }, "Workflows"), icon("chevronRight", "w-3 h-3"),
    h("a", { href: `/app/workflows/${wf.id}`, class: "hover:text-ink hover:underline underline-offset-2" }, wf.name), icon("chevronRight", "w-3 h-3"), h("span", {}, "Runs")));
  const stepLabel = new Map(steps.map((s) => [s.id, s.label]));
  const labels = await recordLabels(wf.entity, runs.map((r) => r.entity_id));
  if (!main.isConnected) return;
  const userRes = spec.byEntity.get("core.app_user");
  let chip = "all";
  draw();
  reloadOnCompanyChange(main);

  function draw() {
    const shown = runs.filter((r) => chip === "all" || (chip === "live" ? LIVE.has(r.status) : r.status === chip));
    fill(toolbar, chipRow([
      { key: "all", label: "All", count: runs.length },
      { key: "live", label: "Active", count: runs.filter((r) => LIVE.has(r.status)).length },
      ...RUN_STATES.filter((s) => !LIVE.has(s)).map((s) => ({ key: s, label: humanizeValue(s), count: runs.filter((r) => r.status === s).length })),
    ].filter((c) => c.count || c.key === "all"), chip, (k) => { chip = k; draw(); }, "Run status"));
    countEl.textContent = String(runs.length);
    if (!shown.length) { fill(body, emptyState({ icon: "workflow", title: runs.length ? "No runs with this status" : "No runs yet", message: runs.length ? "Pick another status." : "Runs appear when the trigger fires or someone starts the workflow on a record." })); return; }
    fill(body, h("div", { class: "overflow-auto scroll-thin border-y border-line bg-surface" }, h("table", { class: "tbl" }, h("caption", { class: "sr-only" }, "Runs"),
      h("thead", {}, h("tr", {}, ["Status", entityTitle(wf.entity), "Current step", "Started by", "Started", "Finished"].map((t) => h("th", { scope: "col" }, t)))),
      h("tbody", {}, shown.map((r) => {
        const href = labels.has(r.entity_id) ? recordHref(r.entity, r.entity_id) : null;
        const cur = r.current_step_run ? stepLabel.get(r.current_step_run.step_id) : null;
        return h("tr", { tabindex: "0", onclick: () => href && navigate(href), onkeydown: (e) => { if (e.key === "Enter" && href) navigate(href); } },
          h("td", {}, badge(r.status), r.version !== wf.version ? h("span", { class: "ml-1.5 text-2xs text-ink-3" }, `v${r.version}`) : null),
          h("td", { class: "font-medium text-ink" }, recordLink(r.entity, r.entity_id, labels)),
          h("td", { class: "text-ink-2" }, LIVE.has(r.status) ? (cur || "—") : h("span", { class: "text-ink-3" }, humanizeValue(r.outcome || r.status))),
          h("td", { class: "text-ink-2" }, r.started_by_expanded ? labelOf(userRes, r.started_by_expanded) : h("span", { class: "text-ink-3" }, "Event")),
          h("td", { class: "text-ink-3" }, h("time", { datetime: r.started_at, title: fmtDateTime(r.started_at) }, fmtRelative(r.started_at))),
          h("td", { class: "text-ink-3" }, r.finished_at ? h("time", { datetime: r.finished_at, title: fmtDateTime(r.finished_at) }, fmtRelative(r.finished_at)) : "—"));
      })))));
  }
}
