// Workflow designer (/app/workflows/new, /app/workflows/:id): the definition (entity, trigger, condition) and its steps,
// saved row by row through the normal REST resources. The database validates everything (actions, columns, topics,
// mode rules) and freezes the steps while runs are active; this page only arranges the inputs and shows its answers.
import { get, post, patch, del, action } from "../api.js";
import { spec, humanize, isBaseField, labelOf } from "../spec.js";
import { canRead, isDesigner } from "../state.js";
import { createInput, fieldRow, fieldLabel, fkPicker } from "../fields.js";
import { buildForm, problemBox, shortActionLabel } from "../forms.js";
import { h, icon, clear, fill, badge, stepper, toast, reportError, confirmDialog, emptyState, forbiddenState, humanizeValue, fmtRelative } from "../ui.js";
import { navigate } from "../router.js";
import { openFilterBuilder, filterJson, describeFilter } from "./list.js";
import { designerDomains, entityTitle } from "./workflows.js";
import { filterText, topicSelect } from "./workflow_panel.js";

const DRAFT_KEY = "leanerp.workflow.draft";
const PERSON_MODES = new Set(["manual", "action", "approval"]);
const ACTION_MODES = new Set(["action", "automated", "approval"]);
const CONDITION_MODES = new Set(["wait", "action"]);
const CAPTURE_TYPES = ["text", "number", "boolean", "date", "datetime", "select", "multiselect", "json"];
const MODE_HELP = {
  manual: "A person does something and marks the step done (optionally filling in capture fields).",
  action: "A person runs the action below from the task; the step also completes by itself once the condition holds.",
  automated: "The database runs the action, trusted — nobody is involved. A failure puts the run in attention.",
  wait: "The run pauses until the condition holds; checked on every event about the record (and on the wait topic).",
  approval: "A person approves (the action runs with their rights) or rejects (the reject action runs; the run ends or goes back).",
};
const NEW_STEP = () => ({ sequence: 10, label: "", instructions: null, mode: "manual", assignee_kind: "role", assignee_role_id: null, assignee_user_id: null, action: null, action_args: {},
  reject_action: null, reject_action_args: {}, condition_filter: null, condition_sql: null, wait_topic: null, skip_filter: null, skip_sql: null, due_days: null, escalate: false,
  on_reject: "end", reject_goto_step_id: null, capture: [], show_fields: [], _local: true });

let carryPending = null;   // {workflowId, steps}: steps still to save after a new workflow was created, across the navigation to its page
let topicsCache = null;

async function eventTopics() {
  if (topicsCache) return topicsCache;
  try { topicsCache = (await action("core", "event_topics")) || []; } catch { topicsCache = []; }
  return topicsCache;
}

/** Chips of the entity's filter grammar {col: {op: v}} (and-ed), or null when the filter needs the raw editor. */
function toChips(filter) {
  if (filter === null || filter === undefined) return [];
  if (typeof filter !== "object" || Array.isArray(filter)) return null;
  const keys = Object.keys(filter);
  if (keys.length === 1 && keys[0] === "and") { const parts = filter.and.map(toChips); return parts.some((p) => p === null) ? null : parts.flat(); }
  const out = [];
  for (const [k, v] of keys.map((k) => [k, filter[k]])) {
    if (k === "or" || k === "not" || k === "and") return null;
    if (v !== null && typeof v === "object" && !Array.isArray(v)) {
      const ops = Object.entries(v);
      if (ops.length !== 1) return null;
      const [op, x] = ops[0];
      if (op === "is_null") out.push({ field: k, op: x ? "is_null" : "not_null" });
      else if (op === "ilike" && typeof x === "string" && /^%.*%$/.test(x)) out.push({ field: k, op: "ilike", value: x.slice(1, -1) });
      else if (op === "contains" && Array.isArray(x) && x.length === 1) out.push({ field: k, op: "contains", value: x[0] });
      else out.push({ field: k, op, value: x });
    } else out.push({ field: k, op: "eq", value: v });
  }
  return out;
}
const fromChips = (chips) => (!chips.length ? null : chips.length === 1 ? filterJson(chips[0]) : { and: chips.map(filterJson) });

/**
 * A condition on the entity's columns: chips built with the list's filter builder, a JSON fallback for or/not shapes,
 * and — for core administrators only — a raw SQL predicate. Returns {el, get() -> {filter, sql}, setRes(res)}.
 */
function conditionEditor(res, filter, sql, { sqlAllowed, onChange, label = "condition" } = {}) {
  let chips = toChips(filter);
  let raw = chips === null ? filter : null;
  const chipsEl = h("div", { class: "flex flex-wrap items-center gap-1.5" });
  const addBtn = h("button", { type: "button", class: "btn btn-sm", "aria-haspopup": "dialog" }, icon("plus", "w-3.5 h-3.5"), `Add ${label}`);
  const jsonTa = h("textarea", { class: "input font-mono text-xs", rows: 3, spellcheck: "false", "aria-label": `${humanize(label)} as JSON`, value: raw ? JSON.stringify(raw, null, 2) : "" });
  const jsonErr = h("p", { class: "field-error", hidden: true });
  const jsonBox = h("details", { class: "group/j", open: chips === null },
    h("summary", { class: "list-none cursor-pointer select-none inline-flex items-center gap-1 text-2xs text-ink-3 hover:text-ink" }, icon("chevronRight", "w-3 h-3 transition-transform group-open/j:rotate-90"), "Edit as JSON (or / not)"),
    h("div", { class: "mt-1 space-y-1" }, jsonTa, jsonErr));
  const sqlTa = sqlAllowed ? h("textarea", { class: "input font-mono text-xs", rows: 2, spellcheck: "false", placeholder: "r.gross_total > (select ...)", "aria-label": "SQL predicate", value: sql || "" }) : null;
  const sqlBox = sqlAllowed ? h("details", { class: "group/s", open: !!sql },
    h("summary", { class: "list-none cursor-pointer select-none inline-flex items-center gap-1 text-2xs text-ink-3 hover:text-ink" }, icon("chevronRight", "w-3 h-3 transition-transform group-open/s:rotate-90"), icon("lock", "w-3 h-3"), "SQL (core admins)"),
    h("div", { class: "mt-1 space-y-1" }, sqlTa, h("p", { class: "text-2xs text-ink-3" }, "A predicate over the record alias r (and e.payload); ANDed with the structured condition. Dry-run on save."))) : null;
  const el = h("div", { class: "space-y-1.5" }, chipsEl, jsonBox, sqlBox);

  function drawChips() {
    const r = res;
    fill(chipsEl,
      chips === null ? h("span", { class: "text-xs text-ink-3" }, "Defined as JSON below") : chips.map((f, i) => {
        const d = r ? describeFilter(r, f) : { field: humanize(f.field), op: f.op, value: String(f.value ?? "") };
        return h("span", { class: "chip" }, h("span", { class: "font-medium" }, d.field), h("span", { class: "text-ink-3" }, d.op), d.value ? h("span", {}, d.value) : null,
          h("button", { type: "button", class: "ml-0.5 p-0.5 rounded hover:bg-accent/15", "aria-label": `Remove ${d.field}`, onclick: () => { chips.splice(i, 1); drawChips(); onChange?.(); } }, icon("x", "w-3 h-3")));
      }),
      chips !== null && !chips.length ? h("span", { class: "text-xs text-ink-3" }, "Always") : null,
      chips !== null && r ? addBtn : null);
  }
  addBtn.addEventListener("click", () => openFilterBuilder(addBtn, res, (f) => { chips.push(f); drawChips(); onChange?.(); }));
  jsonTa.addEventListener("input", () => {
    jsonErr.hidden = true; jsonTa.classList.remove("input-error");
    if (!jsonTa.value.trim()) { raw = null; chips = chips === null ? [] : chips; drawChips(); onChange?.(); return; }
    try { raw = JSON.parse(jsonTa.value); chips = null; drawChips(); onChange?.(); }
    catch { jsonErr.hidden = false; jsonErr.replaceChildren(icon("alert", "w-3.5 h-3.5 mt-px"), "Not valid JSON"); }
  });
  sqlTa?.addEventListener("input", () => onChange?.());
  drawChips();
  return {
    el,
    get: () => ({ filter: chips === null ? raw : fromChips(chips), sql: sqlTa && sqlTa.value.trim() ? sqlTa.value.trim() : null }),
    setRes(r) { res = r; if (r !== res) { chips = []; raw = null; jsonTa.value = ""; } drawChips(); },
  };
}

// ------------------------------------------------------------------ the page
export async function renderWorkflowEditor(main, id, query = {}) {
  const res = spec.resources.get("core/workflows"), stepRes = spec.resources.get("core/workflow_steps");
  if (!res || !stepRes || !canRead("core")) { clear(main).append(forbiddenState("the workflow designer")); return; }
  clear(main).append(h("div", { class: "px-4 sm:px-6 py-6 space-y-4" }, h("div", { class: "skeleton h-6 w-64" }), h("div", { class: "skeleton h-40 w-full" })));
  const domains = designerDomains();
  const sqlAllowed = isDesigner("core");

  // ---- load: the definition and its steps, or a draft handed over by the assistant
  let wf = null, steps = [], pending = [], activeRuns = 0;
  if (id) {
    try {
      wf = await get(`/core/workflows/${id}`, { expand: "owner_id" });
      [steps, activeRuns] = await Promise.all([
        get("/core/workflow_steps", { workflow_id: id, order: "sequence,id", limit: 100, expand: "assignee_role_id,assignee_user_id" }).then((r) => r.data),
        get("/core/workflow_runs", { workflow_id: id, filter: { status: { in: ["running", "attention"] } }, count: "true", limit: 1, fields: "id" }).then((r) => r.total ?? r.data.length).catch(() => 0),
      ]);
    } catch (e) {
      if (e.status === 403) { clear(main).append(forbiddenState("this workflow")); return; }
      if (e.status === 404) { clear(main).append(emptyState({ icon: "search", title: "Not found", message: `Workflow #${id} doesn't exist or isn't visible to you.`, action: h("a", { href: "/app/workflows", class: "btn mt-4" }, "Back to workflows") })); return; }
      throw e;
    }
    if (carryPending?.workflowId === id) { pending = carryPending.steps; carryPending = null; }
  } else {
    if (!domains.length) { clear(main).append(forbiddenState("the workflow designer (admin access to a domain is needed)")); return; }
    wf = { entity: spec.byEntity.has(`${domains[0]}.${domains[0]}`) ? `${domains[0]}.${domains[0]}` : entityOptions()[0]?.entity || "", name: "", description: null, trigger_topic: null, trigger_filter: null, trigger_sql: null, manual_start: true, active: true, owner_id: null, version: 1 };
    if (query.draft === "1") {
      let d = null;
      try { d = JSON.parse(sessionStorage.getItem(DRAFT_KEY) || "null"); } catch { /* no draft */ }
      const creates = d?.proposal?.creates || [];
      if (creates[0]?.body) {
        const b = creates[0].body;
        if (b.entity && spec.byEntity.has(b.entity)) wf.entity = b.entity;
        Object.assign(wf, { name: b.name || "", description: b.description ?? null, trigger_topic: b.trigger_topic ?? null, trigger_filter: b.trigger_filter ?? null, manual_start: b.manual_start ?? true });
        pending = creates.slice(1).map((c, i) => ({ ...NEW_STEP(), ...c.body, sequence: c.body.sequence || (i + 1) * 10, _local: true, _ref: `$${i + 1}.id` }));
      }
      if (!creates.length) toast("No draft to open — describe the workflow to the assistant first.", { kind: "info" });
    }
  }
  if (!main.isConnected) return;
  const entityRes = () => spec.byEntity.get(wf.entity) || null;
  const designer = () => isDesigner(wf.entity.split(".")[0]);
  const isNew = !id;
  const topics = await eventTopics();
  document.title = `${isNew ? "New workflow" : wf.name} — Workflows — LeanERP`;

  // a reader who may not design: the definition as a read-only summary, no forms
  if (!isNew && !designer()) {
    clear(main).append(h("div", { class: "animate-fade-in" }, pageHeader(), h("div", { class: "px-4 sm:px-6 py-5 max-w-3xl space-y-4" },
      h("section", { class: "card p-4 sm:p-5" }, h("h2", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 mb-3" }, "Steps"),
        steps.length ? stepper(steps.map((s) => ({ label: s.label, state: "pending", meta: s.mode !== "manual" ? humanizeValue(s.mode) : null })), { vertical: true }) : h("p", { class: "text-sm text-ink-3" }, "No steps.")),
      forbiddenState("the designer for this workflow (admin access to " + wf.entity.split(".")[0] + " is needed)"))));
    return;
  }

  // ---- header
  function pageHeader() {
    const locked = activeRuns > 0;
    return h("div", { class: "px-4 sm:px-6 pt-4 pb-4 border-b border-line bg-surface" },
      h("nav", { class: "flex items-center gap-1 text-xs text-ink-3 mb-2", "aria-label": "Breadcrumb" },
        h("a", { href: "/app/workflows", class: "hover:text-ink hover:underline underline-offset-2" }, "Workflows"), icon("chevronRight", "w-3 h-3"), h("span", { class: "truncate text-ink-2" }, isNew ? "New workflow" : wf.name)),
      h("div", { class: "flex flex-wrap items-center gap-x-3 gap-y-2" },
        h("h1", { class: "text-xl font-semibold tracking-tight break-words min-w-0" }, isNew ? "New workflow" : wf.name),
        isNew ? null : h("span", { class: "badge badge-gray" }, `v${wf.version}`),
        isNew ? null : wf.deleted_at ? h("span", { class: "badge badge-red" }, "Archived") : wf.active ? h("span", { class: "badge badge-green" }, "Active") : h("span", { class: "badge badge-gray" }, "Inactive"),
        locked ? h("span", { class: "badge badge-amber" }, icon("lock", "w-3 h-3"), `${activeRuns} active run${activeRuns > 1 ? "s" : ""}`) : null,
        h("span", { class: "flex-1" }),
        isNew ? null : h("div", { class: "flex items-center gap-2" },
          h("a", { href: `/app/workflows/${wf.id}/runs`, class: "btn" }, icon("play", "w-3.5 h-3.5"), "Runs"),
          designer() && !wf.deleted_at ? h("button", { class: "btn", onclick: newVersion, title: "Copy this definition into an editable next version; this one becomes inactive" }, icon("copy", "w-3.5 h-3.5"), `Create version ${wf.version + 1}`) : null,
          designer() && !wf.deleted_at ? h("button", { class: "btn btn-icon", "aria-label": "Archive this workflow", title: "Archive", onclick: archive }, icon("trash")) : null)),
      h("p", { class: "text-xs text-ink-3 mt-1" }, `On ${entityTitle(wf.entity)} records`, h("span", { class: "font-mono" }, ` · ${wf.entity}`), isNew ? "" : ` · #${wf.id}`));
  }

  async function newVersion() {
    const ok = await confirmDialog({ title: `Create version ${wf.version + 1}?`, message: "The definition and its steps are copied into a new, editable version. This version becomes inactive; running runs finish on it.", confirmLabel: "Create version" });
    if (!ok) return;
    try {
      const newId = await action("core", "workflow_new_version", { workflow_id: wf.id });
      toast(`Version ${wf.version + 1} created — edit it here`);
      navigate(`/app/workflows/${newId}`);
    } catch (e) { reportError(e, "Could not create a version"); }
  }
  async function archive() {
    const ok = await confirmDialog({ title: `Archive “${wf.name}”?`, message: "The definition is moved to the trash: it no longer starts, and existing runs keep their history. It can be restored.", confirmLabel: "Archive", danger: true });
    if (!ok) return;
    try {
      await del(`/core/workflows/${wf.id}`);
      navigate("/app/workflows");
      toast(`“${wf.name}” archived`, { action: { label: "Undo", run: async () => { try { await post(`/core/workflows/${wf.id}/restore`, {}); toast("Restored"); navigate(`/app/workflows/${wf.id}`); } catch (e) { reportError(e, "Could not restore"); } } } });
    } catch (e) { reportError(e, "Could not archive"); }
  }

  // ---- the definition form
  function entityOptions() {
    return [...spec.byEntity.values()].filter((r) => r.canGet && domains.includes(r.schema) && !/^(core\.(workflow|audit_log|event|job|llm_call|api_key|attachment|custom_field|automation|hook|rls_rule)|comms\.)/.test(r.entity))
      .sort((a, b) => a.title.localeCompare(b.title));
  }
  const entitySel = h("select", { class: "input", id: "wf-entity", disabled: !isNew }, entityOptions().map((r) => h("option", { value: r.entity, selected: r.entity === wf.entity }, `${r.title} (${r.entity})`)));
  if (!isNew && !entityOptions().some((r) => r.entity === wf.entity)) entitySel.append(h("option", { value: wf.entity, selected: true }, wf.entity));
  const topicPick = topicSelect(topics, { id: "wf-topic", value: wf.trigger_topic, entity: wf.entity, empty: "Nothing: started by hand only" });
  const drawTopics = () => topicPick.setEntity(wf.entity);
  const trigger = conditionEditor(entityRes(), wf.trigger_filter, wf.trigger_sql, { sqlAllowed, label: "condition" });
  const formProps = ["name", "description", "manual_start", "active", "owner_id"].filter((n) => res.input[n]).map((n) => {
    const p = { ...res.input[n], required: n === "name" };
    return { p, value: wf[n] ?? p.default ?? null, required: p.required, help: n === "manual_start" ? "People may start a run from a record (Start workflow)." : n === "owner_id" ? "Last-resort assignee when a step finds nobody." : n === "active" ? "Inactive versions neither trigger nor start." : null };
  });
  const form = buildForm(formProps, { primaryCount: 8 });
  if (wf.owner && form.controls.get("owner_id")) form.controls.get("owner_id").ctl.set(wf.owner_id, labelOf(spec.byEntity.get("core.app_user"), wf.owner));
  const triggerRow = h("div", { class: "space-y-3 pt-3 border-t border-line mt-3" },
    h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-x-4 gap-y-3" },
      h("div", {}, h("label", { class: "label", for: "wf-entity" }, "Entity", isNew ? h("span", { class: "text-rose-500 ml-1", "aria-hidden": "true" }, "*") : h("span", { class: "ml-2 inline-flex items-center gap-1 text-2xs text-ink-3 font-normal" }, icon("lock", "w-3 h-3"), "Set at creation")), entitySel),
      h("div", {}, h("label", { class: "label", for: "wf-topic" }, "Starts when"), topicPick.el, h("p", { class: "text-2xs text-ink-3 mt-1" }, "A run starts on the record this happens to."))),
    h("div", {}, h("p", { class: "label" }, "Trigger condition"), trigger.el, h("p", { class: "text-2xs text-ink-3 mt-1" }, "Evaluated on the record when the event fires; empty = always.")));
  const headerAlert = h("div", { role: "alert", hidden: true });
  const saveBtn = h("button", { class: "btn btn-primary", type: "button", onclick: saveHeader }, isNew ? "Create workflow" : "Save");
  entitySel.addEventListener("change", () => { wf.entity = entitySel.value; drawTopics(); trigger.setRes(entityRes()); drawSteps(); drawPreview(); });

  async function saveHeader() {
    const vals = form.collect(isNew ? false : true);
    if (!vals) return;
    const cond = trigger.get();
    const body = { ...vals };
    if (isNew) body.entity = wf.entity;
    const topic = topicPick.get();
    if (isNew || topic !== (wf.trigger_topic || null)) body.trigger_topic = topic;
    if (isNew || JSON.stringify(cond.filter ?? null) !== JSON.stringify(wf.trigger_filter ?? null)) body.trigger_filter = cond.filter;
    if (sqlAllowed && (isNew || (cond.sql || null) !== (wf.trigger_sql || null))) body.trigger_sql = cond.sql;
    if (isNew && !body.name) { form.controls.get("name").ctl.setError("Required"); return; }
    if (!isNew && !Object.keys(body).length) { toast("Nothing to save", { kind: "info" }); return; }
    saveBtn.disabled = true; headerAlert.hidden = true;
    try {
      if (isNew) {
        const row = await post("/core/workflows", body);
        toast(`“${row.name}” created`);
        if (pending.length) carryPending = { workflowId: row.id, steps: pending.map((s) => ({ ...s, workflow_id: row.id })) };
        try { sessionStorage.removeItem(DRAFT_KEY); } catch { /* ignore */ }
        navigate(`/app/workflows/${row.id}`, { replace: true });
        return;
      }
      wf = { ...wf, ...(await patch(`/core/workflows/${wf.id}`, body)) };
      toast("Saved");
      for (const [n, c] of form.controls) c.value = wf[n] ?? null;
      main.querySelector("h1").textContent = wf.name;
    } catch (e) {
      if (e.field === "trigger_filter" || e.field === "trigger_sql" || e.field === "trigger_topic" || !form.showErrors(e)) { headerAlert.hidden = false; headerAlert.replaceChildren(problemBox(e)); }
    } finally { saveBtn.disabled = false; }
  }

  // ---- steps
  const stepsList = h("ol", { class: "space-y-2", "aria-label": "Steps" });
  const previewEl = h("div", {});
  const lockedBanner = () => (activeRuns > 0 ? h("div", { class: "flex flex-wrap items-center gap-3 p-3 rounded-lg bg-amber-50 dark:bg-amber-400/10 text-amber-800 dark:text-amber-200 text-sm" },
    icon("lock", "w-4 h-4 shrink-0"), h("span", { class: "flex-1 min-w-0" }, `Locked — ${activeRuns} active run${activeRuns > 1 ? "s" : ""}. Steps are frozen while runs are in progress.`),
    h("button", { class: "btn btn-sm", onclick: newVersion }, `Create version ${wf.version + 1}`)) : null);
  const allSteps = () => [...steps, ...pending].sort((a, b) => a.sequence - b.sequence);
  const editing = new Set();   // step keys currently open as a form
  const keyOf = (s) => (s.id ? `s${s.id}` : s._key || (s._key = "p" + Math.random().toString(36).slice(2)));

  function drawPreview() {
    const items = allSteps();
    fill(previewEl, items.length ? stepper(items.map((s) => ({ label: s.label || "Untitled step", state: "pending", meta: s.mode !== "manual" ? humanizeValue(s.mode) : null, hint: stepSummary(s) })), { vertical: true })
      : h("p", { class: "text-sm text-ink-3" }, "No steps yet."));
  }
  function stepSummary(s) {
    const bits = [];
    if (PERSON_MODES.has(s.mode)) bits.push(s.assignee_kind === "role" ? (s.assignee_role?.name || (s.assignee_role_id ? `role #${s.assignee_role_id}` : "a role")) : s.assignee_kind === "user" ? (s.assignee_user ? labelOf(spec.byEntity.get("core.app_user"), s.assignee_user) : "a user") : humanize(s.assignee_kind || ""));
    if (s.action) bits.push(actionText(s.action));
    if (CONDITION_MODES.has(s.mode) && (s.condition_filter || s.condition_sql)) bits.push("until " + filterText(s.condition_filter, entityRes()) + (s.condition_sql ? " + SQL" : ""));
    if (s.due_days !== null && s.due_days !== undefined) bits.push(`${s.due_days} working day${s.due_days === 1 ? "" : "s"}`);
    return bits.filter(Boolean).join(" · ") || null;
  }
  const actionText = (name) => { const [d, n] = String(name).split("."); const a = spec.actions.find((x) => x.domain === d && x.name === n); return a ? shortActionLabel(a) : name; };

  function drawSteps() {
    const locked = activeRuns > 0 || !!wf.deleted_at;
    const items = allSteps();
    fill(stepsList, items.length ? items.map((s, i) => stepRow(s, i, items, locked)) : h("li", { class: "text-sm text-ink-3 py-2" }, isNew ? "Create the workflow first, then add its steps — or add them now and they are saved with it." : "No steps yet. Add the first one."));
    drawPreview();
  }

  function stepRow(s, i, items, locked) {
    const key = keyOf(s);
    const open = editing.has(key) || (s._local && !s.id && !isNew);
    const dot = h("span", { class: "step-dot " + (s._local ? "is-current" : ""), "aria-hidden": "true" }, String(i + 1));
    const head = h("div", { class: "flex items-start gap-3 px-3 py-2.5" },
      dot,
      h("div", { class: "flex-1 min-w-0" },
        h("p", { class: "text-sm font-medium text-ink flex items-center gap-2 flex-wrap" }, s.label || h("span", { class: "text-ink-3 font-normal" }, "Untitled step"),
          h("span", { class: "badge " + (s.mode === "automated" ? "badge-violet" : s.mode === "approval" ? "badge-amber" : s.mode === "wait" ? "badge-blue" : "badge-gray") }, humanizeValue(s.mode)),
          s._local ? h("span", { class: "badge badge-amber" }, "Not saved") : null),
        h("p", { class: "text-xs text-ink-3 truncate" }, stepSummary(s) || `Sequence ${s.sequence}`)),
      h("div", { class: "flex items-center gap-0.5 shrink-0" },
        h("button", { class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Move up", disabled: locked || i === 0 || s._local || items[i - 1]._local, onclick: () => swap(items[i - 1], s) }, icon("arrowUp", "w-3.5 h-3.5")),
        h("button", { class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Move down", disabled: locked || i === items.length - 1 || s._local || items[i + 1]._local, onclick: () => swap(s, items[i + 1]) }, icon("arrowDown", "w-3.5 h-3.5")),
        h("button", { class: "btn btn-ghost btn-sm", "aria-expanded": open ? "true" : "false", disabled: locked && !open, onclick: () => { editing.has(key) ? editing.delete(key) : editing.add(key); drawSteps(); } }, open ? "Close" : locked ? "View" : "Edit"),
        h("button", { class: "btn btn-ghost btn-icon btn-sm text-rose-600 dark:text-rose-400", "aria-label": "Delete step", disabled: locked, onclick: () => removeStep(s) }, icon("trash", "w-3.5 h-3.5"))));
    if (locked && !open) head.querySelector("[aria-expanded]").disabled = false;
    return h("li", { class: "card overflow-hidden " + (s._local ? "border-amber-300/60 dark:border-amber-400/30" : "") }, head, open ? h("div", { class: "border-t border-line p-3 sm:p-4 bg-subtle/40" }, stepForm(s, items, locked)) : null);
  }

  async function swap(a, b) {
    // adjacent saved steps trade sequences through a free number: (workflow_id, sequence) is unique
    const tmp = Math.max(...allSteps().map((x) => x.sequence)) + 10;
    try {
      await patch(`/core/workflow_steps/${a.id}`, { sequence: tmp });
      await patch(`/core/workflow_steps/${b.id}`, { sequence: a.sequence });
      await patch(`/core/workflow_steps/${a.id}`, { sequence: b.sequence });
      [a.sequence, b.sequence] = [b.sequence, a.sequence];
      if (allSteps().some((s) => /\$result\./.test(JSON.stringify(s.action_args || {}) + JSON.stringify(s.reject_action_args || {})))) toast("Steps reordered — check the $result.<sequence> mappings.", { kind: "info" });
      drawSteps();
    } catch (e) { reportError(e, "Could not reorder"); reloadSteps(); }
  }
  async function removeStep(s) {
    if (s._local) { pending = pending.filter((x) => x !== s); drawSteps(); return; }
    const ok = await confirmDialog({ title: "Delete this step?", message: `“${s.label}” is removed from the definition. Steps that already ran in a finished run can't be deleted.`, confirmLabel: "Delete", danger: true });
    if (!ok) return;
    try { await del(`/core/workflow_steps/${s.id}`); toast("Step deleted"); await reloadSteps(); } catch (e) { reportError(e, "Could not delete the step"); }
  }
  async function reloadSteps() {
    try { steps = (await get("/core/workflow_steps", { workflow_id: wf.id, order: "sequence,id", limit: 100 })).data; } catch (e) { reportError(e, "Could not reload the steps"); }
    drawSteps();
  }
  function addStep() {
    const s = { ...NEW_STEP(), sequence: Math.max(0, ...allSteps().map((x) => x.sequence)) + 10, workflow_id: wf.id };
    pending.push(s);
    editing.add(keyOf(s));
    drawSteps();
    stepsList.lastElementChild?.querySelector("input")?.focus();
  }

  // ---- one step's form
  function stepForm(s, items, locked) {
    const eRes = entityRes();
    const ro = locked;
    const d = { ...s, action_args: { ...(s.action_args || {}) }, reject_action_args: { ...(s.reject_action_args || {}) }, capture: (s.capture || []).map((c) => ({ ...c })), show_fields: [...(s.show_fields || [])] };
    const sections = h("div", { class: "space-y-4" });
    const alertBox = h("div", { role: "alert", hidden: true });
    const fieldErrs = new Map();   // field -> setError
    const inputId = (n) => `st-${keyOf(s)}-${n}`;
    const row = (name, label, ctlEl, help, req) => {
      const err = h("p", { class: "field-error", hidden: true, role: "alert" });
      fieldErrs.set(name, (msg) => { err.hidden = !msg; err.replaceChildren(msg ? icon("alert", "w-3.5 h-3.5 mt-px") : "", msg || ""); ctlEl.classList?.toggle("input-error", !!msg); });
      return h("div", { class: "min-w-0" }, h("label", { class: "label", for: inputId(name) }, label, req ? h("span", { class: "text-rose-500 ml-1", "aria-hidden": "true" }, "*") : null), ctlEl, help ? h("p", { class: "text-2xs text-ink-3 mt-1" }, help) : null, err);
    };
    const text = (name, opts = {}) => h("input", { class: "input " + (opts.class || ""), id: inputId(name), type: opts.type || "text", value: d[name] ?? "", disabled: ro, placeholder: opts.placeholder, min: opts.min, autocomplete: "off",
      oninput: (e) => { d[name] = opts.type === "number" ? (e.target.value === "" ? null : Number(e.target.value)) : (e.target.value === "" ? null : e.target.value); if (name === "label") { s.label = d.label; drawPreview(); } } });
    const select = (name, options, onchange) => h("select", { class: "input", id: inputId(name), disabled: ro, onchange: (e) => { d[name] = e.target.value === "" ? null : e.target.value; onchange?.(); } },
      options.map(([v, l]) => h("option", { value: v, selected: (d[name] ?? "") === v }, l)));

    // the action picker: non read-only actions, the entity's domain first; parameter mapping inputs underneath
    const actionOptions = () => {
      const dom = wf.entity.split(".")[0];
      const list = spec.actions.filter((a) => !a.readOnly && !/^workflow_|^event_topics$/.test(a.name)).sort((a, b) => ((b.domain === dom) - (a.domain === dom)) || a.domain.localeCompare(b.domain) || a.summary.localeCompare(b.summary));
      const groups = new Map();
      for (const a of list) (groups.get(a.domain) || groups.set(a.domain, []).get(a.domain)).push(a);
      return [...groups].map(([dm, as]) => h("optgroup", { label: humanize(dm) + (dm === dom ? " (this entity's domain)" : "") }, as.map((a) => h("option", { value: `${a.domain}.${a.name}` }, `${a.summary} — ${a.domain}.${a.name}`))));
    };
    const suggestions = (withFeedback) => [
      "$record_id", "$initiator", ...(withFeedback ? ["$feedback"] : []),
      ...Object.keys(eRes?.props || {}).filter((c) => c !== "search_vector").map((c) => `$record.${c}`),
      ...items.filter((x) => x.sequence < d.sequence && (x.mode === "automated" || x.mode === "action")).map((x) => `$result.${x.sequence}`),
    ];
    const mappingBlock = (argsKey, actionKey, withFeedback) => {
      const box = h("div", { class: "space-y-2" });
      const listId = inputId(argsKey + "-dl");
      const draw = () => {
        const [dm, nm] = String(d[actionKey] || "").split(".");
        const a = spec.actions.find((x) => x.domain === dm && x.name === nm);
        if (!a) { fill(box); return; }
        const args = d[argsKey];
        let idTaken = false;
        fill(box,
          h("p", { class: "text-2xs text-ink-3" }, "Parameters: a value, or $record.<column>, $record_id, $initiator", withFeedback ? ", $feedback" : "", ", $result.<sequence>. The first required id parameter defaults to the record."),
          h("datalist", { id: listId }, suggestions(withFeedback).map((v) => h("option", { value: v }))),
          h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-x-4 gap-y-2" }, Object.values(a.params).map((p) => {
            const key = "p_" + p.name;
            const auto = !idTaken && a.required.includes(p.name) && /_ids?$/.test(p.name) && !(key in args);
            if (auto) idTaken = true;
            const cur = args[key] ?? args[p.name];
            const inp = h("input", { class: "input font-mono text-xs", list: listId, disabled: ro, "aria-label": p.name, autocomplete: "off",
              value: cur === undefined || cur === null ? "" : typeof cur === "object" ? JSON.stringify(cur) : String(cur),
              placeholder: auto ? "the record id (default)" : a.required.includes(p.name) ? "required" : "optional",
              oninput: (e) => { const v = e.target.value.trim(); delete args[p.name]; if (!v) delete args[key]; else args[key] = literal(v); } });
            return h("div", {}, h("label", { class: "label font-mono text-2xs" }, p.name, a.required.includes(p.name) ? h("span", { class: "text-rose-500 ml-0.5" }, "*") : null), inp, p.description && !/^Id of a |^Optional\.$/.test(p.description) ? h("p", { class: "text-2xs text-ink-3 mt-0.5 truncate", title: p.description }, p.description) : null);
          })));
      };
      draw();
      return { el: box, draw };
    };
    const literal = (v) => (/^-?\d+(\.\d+)?$/.test(v) ? Number(v) : v === "true" ? true : v === "false" ? false : v);

    const modeSel = select("mode", stepRes.input.mode.enum.map((m) => [m, humanizeValue(m)]), () => build());
    const kindSel = select("assignee_kind", (stepRes.input.assignee_kind.enum || []).map((k) => [k, humanize(k)]), () => build());
    const rolePick = fkPicker({ ...stepRes.input.assignee_role_id, nullable: true }, d.assignee_role_id, { id: inputId("assignee_role_id"), disabled: ro, label: s.assignee_role?.name, onChange: () => { d.assignee_role_id = rolePick.get(); } });
    const userPick = fkPicker({ ...stepRes.input.assignee_user_id, nullable: true }, d.assignee_user_id, { id: inputId("assignee_user_id"), disabled: ro, label: s.assignee_user ? labelOf(spec.byEntity.get("core.app_user"), s.assignee_user) : undefined, onChange: () => { d.assignee_user_id = userPick.get(); } });
    const actionSel = h("select", { class: "input", id: inputId("action"), disabled: ro, onchange: (e) => { d.action = e.target.value || null; d.action_args = {}; actionMap.draw(); } }, h("option", { value: "" }, "—"), actionOptions());
    actionSel.value = d.action || "";
    const actionMap = mappingBlock("action_args", "action", false);
    const rejectSel = h("select", { class: "input", id: inputId("reject_action"), disabled: ro, onchange: (e) => { d.reject_action = e.target.value || null; d.reject_action_args = {}; rejectMap.draw(); } }, h("option", { value: "" }, "—"), actionOptions());
    rejectSel.value = d.reject_action || "";
    const rejectMap = mappingBlock("reject_action_args", "reject_action", true);
    const condition = conditionEditor(eRes, d.condition_filter, d.condition_sql, { sqlAllowed, label: "condition" });
    const skip = conditionEditor(eRes, d.skip_filter, d.skip_sql, { sqlAllowed, label: "skip rule" });
    const waitTopic = topicSelect(topics, { id: inputId("wait_topic"), value: d.wait_topic, entity: wf.entity, disabled: ro, empty: "Only changes to this record", onchange: (v) => { d.wait_topic = v; } });
    const onRejectSel = select("on_reject", [["end", "End the run (rejected)"], ["goto", "Go back to an earlier step"]], () => build());
    const gotoSel = h("select", { class: "input", id: inputId("reject_goto_step_id"), disabled: ro, onchange: (e) => { d.reject_goto_step_id = e.target.value ? Number(e.target.value) : null; } },
      h("option", { value: "" }, "—"), items.filter((x) => x.id && x.sequence < d.sequence).map((x) => h("option", { value: x.id, selected: x.id === d.reject_goto_step_id }, `${x.sequence} · ${x.label}`)));
    const escalate = h("input", { type: "checkbox", id: inputId("escalate"), class: "w-4 h-4 accent-[rgb(var(--accent))]", checked: !!d.escalate, disabled: ro, onchange: (e) => { d.escalate = e.target.checked; } });

    // capture mini-editor
    const captureBody = h("div", { class: "space-y-2" });
    const drawCapture = () => fill(captureBody,
      d.capture.map((c, i) => h("div", { class: "grid grid-cols-2 sm:grid-cols-[1fr_1fr_auto_1fr_auto_auto] gap-2 items-end" },
        h("input", { class: "input text-xs", value: c.key || "", placeholder: "key", "aria-label": "Key", disabled: ro, oninput: (e) => { c.key = e.target.value.replace(/[^A-Za-z0-9_]/g, "_").toLowerCase(); } }),
        h("input", { class: "input text-xs", value: c.label || "", placeholder: "Label", "aria-label": "Label", disabled: ro, oninput: (e) => { c.label = e.target.value; } }),
        h("select", { class: "input text-xs", "aria-label": "Type", disabled: ro, onchange: (e) => { c.data_type = e.target.value; drawCapture(); } }, CAPTURE_TYPES.map((t) => h("option", { value: t, selected: (c.data_type || "text") === t }, t))),
        ["select", "multiselect"].includes(c.data_type) ? h("input", { class: "input text-xs", value: Array.isArray(c.options) ? c.options.join(", ") : "", placeholder: "options, comma-separated", "aria-label": "Options", disabled: ro, oninput: (e) => { c.options = e.target.value.split(",").map((x) => x.trim()).filter(Boolean); } }) : h("span", {}),
        h("label", { class: "inline-flex items-center gap-1.5 h-8 text-xs text-ink-2" }, h("input", { type: "checkbox", class: "w-4 h-4 accent-[rgb(var(--accent))]", checked: !!c.required, disabled: ro, onchange: (e) => { c.required = e.target.checked; } }), "Required"),
        h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Remove field", disabled: ro, onclick: () => { d.capture.splice(i, 1); drawCapture(); } }, icon("x", "w-3.5 h-3.5")))),
      ro ? null : h("button", { type: "button", class: "btn btn-sm", onclick: () => { d.capture.push({ key: "", label: "", data_type: "text" }); drawCapture(); } }, icon("plus", "w-3.5 h-3.5"), "Add capture field"));
    drawCapture();

    // show_fields: columns of the entity copied into the task
    const showFields = h("div", { class: "flex flex-wrap gap-1.5", role: "group", "aria-label": "Fields shown in the task" },
      Object.values(eRes?.props || {}).filter((p) => !isBaseField(p.name) && !["extra", "search_vector"].includes(p.name)).map((p) => {
        const on = d.show_fields.includes(p.name);
        const b = h("button", { type: "button", role: "switch", "aria-checked": on ? "true" : "false", disabled: ro,
          class: "inline-flex items-center gap-1 h-6 px-2 rounded-full text-xs border " + (on ? "bg-accent-soft border-accent/40 text-ink" : "border-line text-ink-3 hover:text-ink"),
          onclick: () => { const i = d.show_fields.indexOf(p.name); i >= 0 ? d.show_fields.splice(i, 1) : d.show_fields.push(p.name); b.setAttribute("aria-checked", i >= 0 ? "false" : "true"); b.className = "inline-flex items-center gap-1 h-6 px-2 rounded-full text-xs border " + (i >= 0 ? "border-line text-ink-3 hover:text-ink" : "bg-accent-soft border-accent/40 text-ink"); } },
        fieldLabel(p));
        return b;
      }));

    const saveStep = h("button", { type: "button", class: "btn btn-primary btn-sm" }, s._local ? "Save step" : "Save");
    const cancel = h("button", { type: "button", class: "btn btn-ghost btn-sm", onclick: () => { if (s._local && !s.label && !isNew) pending = pending.filter((x) => x !== s); editing.delete(keyOf(s)); drawSteps(); } }, ro ? "Close" : "Cancel");
    saveStep.addEventListener("click", async () => {
      fieldErrs.forEach((set) => set(null)); alertBox.hidden = true;
      if (!d.label) { fieldErrs.get("label")?.("Required"); return; }
      const body = collect();
      if (isNew) { Object.assign(s, body, { _local: true }); editing.delete(keyOf(s)); drawSteps(); return; }   // saved with the workflow
      saveStep.disabled = true;
      try {
        if (s.id) await patch(`/core/workflow_steps/${s.id}`, body);
        else await post("/core/workflow_steps", { ...body, workflow_id: wf.id });
        toast(s.id ? "Step saved" : "Step added");
        pending = pending.filter((x) => x !== s);
        editing.delete(keyOf(s));
        await reloadSteps();
      } catch (e) {
        const f = String(e.field || "").replace(/^captured\./, "");
        if (f && fieldErrs.get(f)) fieldErrs.get(f)(e.hint ? `${e.detail} — ${e.hint}` : e.detail);
        else { alertBox.hidden = false; alertBox.replaceChildren(problemBox(e)); }
      } finally { saveStep.disabled = false; }
    });

    function collect() {
      const m = d.mode;
      const person = PERSON_MODES.has(m), withAction = ACTION_MODES.has(m), withCond = CONDITION_MODES.has(m);
      const cond = condition.get(), sk = skip.get();
      return {
        sequence: d.sequence, label: d.label, instructions: d.instructions || null, mode: m,
        assignee_kind: person ? d.assignee_kind : null,
        assignee_role_id: person && d.assignee_kind === "role" ? d.assignee_role_id : null,
        assignee_user_id: person && d.assignee_kind === "user" ? d.assignee_user_id : null,
        action: withAction ? d.action : null, action_args: withAction && d.action ? d.action_args : {},
        reject_action: m === "approval" ? d.reject_action : null, reject_action_args: m === "approval" && d.reject_action ? d.reject_action_args : {},
        condition_filter: withCond ? cond.filter : null, ...(sqlAllowed ? { condition_sql: withCond ? cond.sql : null } : {}),
        wait_topic: m === "wait" ? d.wait_topic : null,
        skip_filter: sk.filter, ...(sqlAllowed ? { skip_sql: sk.sql } : {}),
        due_days: person || m === "wait" ? d.due_days : null, escalate: !!d.escalate,
        on_reject: m === "approval" ? d.on_reject : "end", reject_goto_step_id: m === "approval" && d.on_reject === "goto" ? d.reject_goto_step_id : null,
        capture: person ? d.capture.filter((c) => c.key).map((c) => ({ key: c.key, label: c.label || humanize(c.key), data_type: c.data_type || "text", ...(c.options?.length ? { options: c.options } : {}), ...(c.required ? { required: true } : {}) })) : [],
        show_fields: person ? d.show_fields : [],
      };
    }

    function build() {
      const m = d.mode;
      const person = PERSON_MODES.has(m), withAction = ACTION_MODES.has(m), withCond = CONDITION_MODES.has(m);
      fill(sections,
        h("div", { class: "grid grid-cols-1 sm:grid-cols-[1fr_180px_110px] gap-x-4 gap-y-3" },
          row("label", "Label", text("label"), null, true),
          row("mode", "Mode", modeSel, null),
          row("sequence", "Sequence", text("sequence", { type: "number", min: "1" }), null)),
        h("p", { class: "text-xs text-ink-3 flex gap-1.5" }, icon("info", "w-3.5 h-3.5 mt-0.5 shrink-0"), MODE_HELP[m]),
        row("instructions", "Instructions", h("textarea", { class: "input", id: inputId("instructions"), rows: 2, disabled: ro, value: d.instructions ?? "", placeholder: "What the person should check or do", oninput: (e) => { d.instructions = e.target.value || null; } }), "Shown in the task."),
        person ? h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-x-4 gap-y-3" },
          row("assignee_kind", "Assigned to", kindSel, "role: the least-loaded holder in the company · owner: the record's owner · managers: via the org chart"),
          d.assignee_kind === "role" ? row("assignee_role_id", "Role", rolePick.el, null, true) : d.assignee_kind === "user" ? row("assignee_user_id", "User", userPick.el, null, true) : null,
          row("due_days", "Due in (working days)", text("due_days", { type: "number", min: "0", placeholder: "no deadline" }), null),
          h("div", { class: "min-w-0" }, h("p", { class: "label" }, "Overdue"), h("label", { class: "inline-flex items-center gap-2 h-8 text-sm text-ink-2 cursor-pointer", for: inputId("escalate") }, escalate, "Also task the assignee's manager"))) : null,
        m === "wait" ? h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-x-4 gap-y-3" },
          row("due_days", "Expected within (working days)", text("due_days", { type: "number", min: "0", placeholder: "no deadline" }), "Flagged (and escalated when ticked) once overdue."),
          h("div", { class: "min-w-0" }, h("p", { class: "label" }, "Overdue"), h("label", { class: "inline-flex items-center gap-2 h-8 text-sm text-ink-2 cursor-pointer", for: inputId("escalate") }, escalate, "Task the workflow owner's manager"))) : null,
        withAction ? h("div", { class: "space-y-2 pt-3 border-t border-line" },
          row("action", m === "approval" ? "Action on approval" : "Action", actionSel, m === "approval" ? "Optional: runs with the approver's rights." : m === "automated" ? "Runs trusted, as the database." : "The assignee runs it from the task (Run button), with their rights.", m !== "approval"),
          actionMap.el) : null,
        m === "approval" ? h("div", { class: "space-y-2 pt-3 border-t border-line" },
          h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-x-4 gap-y-3" },
            row("reject_action", "Action on rejection", rejectSel, "Optional, e.g. cancel the order; $feedback carries the comment."),
            row("on_reject", "Then", onRejectSel, null),
            d.on_reject === "goto" ? row("reject_goto_step_id", "Back to step", gotoSel, "An earlier, saved step; the steps from there are redone.", true) : null),
          rejectMap.el) : null,
        withCond ? h("div", { class: "space-y-2 pt-3 border-t border-line" },
          h("div", {}, h("p", { class: "label" }, m === "wait" ? "Wait until" : "Also completes when", m === "wait" ? h("span", { class: "text-rose-500 ml-1", "aria-hidden": "true" }, "*") : null), condition.el,
            h("p", { class: "field-error", hidden: true, role: "alert", id: inputId("condition_filter-err") })),
          m === "wait" ? row("wait_topic", "Also re-check when", waitTopic.el, "For conditions about another record (the invoice of an order): whenever this happens anywhere, the wait is checked again.") : null) : null,
        h("details", { class: "group/skip pt-3 border-t border-line", open: !!(d.skip_filter || d.skip_sql) },
          h("summary", { class: "list-none cursor-pointer select-none inline-flex items-center gap-1 text-xs font-medium text-ink-2 hover:text-ink" }, icon("chevronRight", "w-3.5 h-3.5 transition-transform group-open/skip:rotate-90"), "Skip this step when…"),
          h("div", { class: "mt-2" }, skip.el)),
        person ? h("details", { class: "group/cap pt-3 border-t border-line", open: d.capture.length > 0 },
          h("summary", { class: "list-none cursor-pointer select-none inline-flex items-center gap-1 text-xs font-medium text-ink-2 hover:text-ink" }, icon("chevronRight", "w-3.5 h-3.5 transition-transform group-open/cap:rotate-90"), `Capture fields${d.capture.length ? ` (${d.capture.length})` : ""}`),
          h("p", { class: "text-2xs text-ink-3 mt-1 mb-2" }, "Filled in when the step is completed; stored with the step run."), captureBody) : null,
        person ? h("details", { class: "group/sf pt-3 border-t border-line", open: d.show_fields.length > 0 },
          h("summary", { class: "list-none cursor-pointer select-none inline-flex items-center gap-1 text-xs font-medium text-ink-2 hover:text-ink" }, icon("chevronRight", "w-3.5 h-3.5 transition-transform group-open/sf:rotate-90"), `Facts shown in the task${d.show_fields.length ? ` (${d.show_fields.length})` : ""}`),
          h("p", { class: "text-2xs text-ink-3 mt-1 mb-2" }, "Record columns copied into the task when it is created, so an assignee without access to the record still sees them."), showFields) : null,
        alertBox,
        h("div", { class: "flex items-center gap-2 pt-2" }, ro ? null : saveStep, cancel));
      // problem+json on the condition points at condition_filter / condition_sql: show it under the editor
      fieldErrs.set("condition_filter", (msg) => { const e = sections.querySelector(`#${inputId("condition_filter-err")}`); if (e) { e.hidden = !msg; e.replaceChildren(msg ? icon("alert", "w-3.5 h-3.5 mt-px") : "", msg || ""); } });
      fieldErrs.set("condition_sql", fieldErrs.get("condition_filter"));
    }
    build();
    return sections;
  }

  // ---- layout
  const addBtn = h("button", { class: "btn btn-sm", onclick: addStep, disabled: activeRuns > 0 || !!wf.deleted_at }, icon("plus", "w-3.5 h-3.5"), "Add step");
  const saveAllPending = async () => {
    // steps carried over from a draft (or added before the first save): saved in order, "$N.id" references resolved to the rows created so far
    const created = [wf];
    for (const s of [...pending]) {
      const body = { ...s };
      for (const k of ["_local", "_key", "_ref", "assignee_role", "reject_goto_sequence"]) delete body[k];
      body.workflow_id = wf.id;
      if (typeof body.reject_goto_step_id === "string") { const m = /^\$(\d+)\.id$/.exec(body.reject_goto_step_id); body.reject_goto_step_id = m && created[Number(m[1])] ? created[Number(m[1])].id : null; }
      try {
        const row = await post("/core/workflow_steps", body);
        created.push(row);
        pending = pending.filter((x) => x !== s);
      } catch (e) {
        created.push(null);
        reportError(e, `Step “${s.label}” was not saved`);
        break;
      }
    }
    await reloadSteps();
    if (!pending.length) toast("All steps saved");
  };
  const pendingBar = () => (!isNew && pending.length ? h("div", { class: "flex flex-wrap items-center gap-3 p-3 rounded-lg bg-accent-soft/60 text-sm" },
    icon("sparkles", "w-4 h-4 text-accent shrink-0"), h("span", { class: "flex-1 min-w-0" }, `${pending.length} drafted step${pending.length > 1 ? "s" : ""} not saved yet.`),
    h("button", { class: "btn btn-sm btn-primary", onclick: async (e) => { e.currentTarget.disabled = true; await saveAllPending(); drawLayout(); } }, "Save them all")) : null);

  const layout = h("div", { class: "animate-fade-in" });
  function drawLayout() {
    fill(layout, pageHeader(),
      h("div", { class: "grid grid-cols-1 xl:grid-cols-[minmax(0,1fr)_340px] gap-5 px-4 sm:px-6 py-5" },
        h("div", { class: "min-w-0 space-y-4" },
          wf.deleted_at ? h("div", { class: "flex items-center gap-3 p-2.5 rounded-lg bg-rose-50 dark:bg-rose-500/10 text-sm text-rose-700 dark:text-rose-300" }, icon("trash"), h("span", { class: "flex-1" }, `Archived ${fmtRelative(wf.deleted_at)}.`),
            h("button", { class: "btn btn-sm", onclick: async () => { try { await post(`/core/workflows/${wf.id}/restore`, {}); toast("Restored"); navigate(location.pathname, { replace: true }); } catch (e) { reportError(e, "Could not restore"); } } }, icon("restore", "w-3.5 h-3.5"), "Restore")) : null,
          !isNew && !wf.active && !wf.deleted_at ? h("p", { class: "text-xs text-ink-3 flex items-center gap-1.5 px-1" }, icon("info", "w-3.5 h-3.5"), "This version is inactive: it neither triggers nor starts. Runs that began on it finish on it.") : null,
          h("section", { class: "card p-4 sm:p-5" },
            h("h2", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 mb-3" }, "Definition"),
            form.el, triggerRow, headerAlert,
            h("div", { class: "flex items-center gap-2 pt-4" }, saveBtn, isNew ? h("a", { href: "/app/workflows", class: "btn btn-ghost" }, "Cancel") : null)),
          h("section", { class: "card p-4 sm:p-5 space-y-3" },
            h("div", { class: "flex items-center gap-2" }, h("h2", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 flex-1" }, "Steps"), addBtn),
            lockedBanner(), pendingBar(), stepsList)),
        h("aside", { class: "min-w-0 xl:sticky xl:top-[72px] xl:self-start space-y-4" },
          h("section", { class: "card p-4" }, h("h2", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 mb-3" }, "Preview"), previewEl),
          h("section", { class: "card p-4 text-xs text-ink-3 space-y-1.5" },
            h("p", { class: "font-medium text-ink-2" }, "How it runs"),
            h("p", {}, "The database advances a run on events: automated steps run trusted, people get a task in My work, waits re-check their condition, approvals branch."),
            h("p", {}, "Due dates count working days on the assignee's calendar. Steps are frozen while runs are active; create a version to change them.")))));
  }
  drawSteps();
  drawLayout();
  clear(main).append(layout);
  if (isNew) form.controls.get("name")?.ctl.focus();
}
