// Workflow runs on a record: one card per run with a vertical stepper and the current step's single affordance
// (complete, approve/reject, run the action, check a wait, retry a failed step). The same affordance serves the
// task dialog that "My work" opens. Nothing is computed here: every change is a core.workflow_* action and the
// panel re-reads the run afterwards.
import { get, action } from "../api.js";
import { spec, humanize, labelOf, recordHref, singularTitle } from "../spec.js";
import { state, canWrite, isDesigner } from "../state.js";
import { fieldRow, customFieldInput, fieldLabel, fieldKind } from "../fields.js";
import { buildForm, problemBox, shortActionLabel } from "../forms.js";
import { h, icon, badge, stepper, modal, confirmDialog, popover, menuItem, toast, reportError, fmtDate, fmtDateTime, fmtRelative, fmtNumber, fmtMoney, humanizeValue, clear, fill } from "../ui.js";

const PERSON_MODES = new Set(["manual", "action", "approval"]);
const STEP_STATE = { done: "done", skipped: "skipped", failed: "failed", active: "current", pending: "pending" };
const OP_TEXT = { eq: "is", ne: "is not", gt: ">", gte: "≥", lt: "<", lte: "≤", in: "is any of", like: "matches", ilike: "matches", contains: "contains", overlaps: "overlaps" };

const me = () => state.me?.user?.id;
const domainOf = (entity) => String(entity || "").split(".")[0];
const actionOf = (name) => { const [d, n] = String(name || "").split("."); return spec.actions.find((a) => a.domain === d && a.name === n) || null; };
const actionLabel = (name) => { const a = actionOf(name); return a ? shortActionLabel(a) : humanize(String(name || "").split(".").pop()); };

/** A structured condition (the API filter grammar) in words: {"state": {"in": ["posted","paid"]}} → "State is any of Posted, Paid". */
export function filterText(filter, res) {
  if (filter === null || filter === undefined) return "";
  if (typeof filter !== "object") return String(filter);
  const label = (col) => (res?.props[col] ? fieldLabel(res.props[col]) : humanize(col));
  const val = (col, v) => (Array.isArray(v) ? v.map((x) => val(col, x)).join(", ") : res?.props[col]?.enum ? humanizeValue(v) : typeof v === "boolean" ? (v ? "Yes" : "No") : String(v));
  const parts = [];
  for (const [k, v] of Object.entries(filter)) {
    if (k === "and" || k === "or") { parts.push("(" + (Array.isArray(v) ? v : [v]).map((x) => filterText(x, res)).join(` ${k} `) + ")"); continue; }
    if (k === "not") { parts.push("not (" + filterText(v, res) + ")"); continue; }
    if (v !== null && typeof v === "object" && !Array.isArray(v)) {
      for (const [op, x] of Object.entries(v)) {
        if (op === "is_null") parts.push(`${label(k)} ${x ? "is empty" : "is not empty"}`);
        else parts.push(`${label(k)} ${OP_TEXT[op] || op} ${val(k, x)}`);
      }
    } else parts.push(`${label(k)} is ${val(k, v)}`);
  }
  return parts.join(" and ");
}

// ---- event topics in operational words: the topic (sales.sales_order.confirmed) stays the contract underneath,
// people pick "A quote is confirmed as a sales order". Topics missing here still read sensibly (topicLabel's fallback).
const TOPIC_WORDS = {
  "sales.sales_order.confirmed": "A quote is confirmed as a sales order",
  "sales.sales_order.cancelled": "A sales order is cancelled",
  "crm.lead.converted": "A lead is turned into an opportunity",
  "crm.lead.won": "An opportunity is won",
  "crm.lead.lost": "An opportunity is lost",
  "purchasing.purchase_order.confirmed": "A purchase order is confirmed",
  "accounting.journal_entry.posted": "An invoice, bill or journal entry is posted",
  "accounting.journal_entry.paid": "An invoice or bill is fully paid",
  "accounting.payment.posted": "A payment is recorded",
  "accounting.payment_transaction.done": "An online card payment succeeds",
  "accounting.pack.loaded": "A chart of accounts is installed",
  "inventory.transfer.done": "A delivery or receipt is validated",
  "inventory.movement.done": "A stock movement is completed",
  "mfg.production_order.confirmed": "A manufacturing order is confirmed",
  "mfg.production_order.done": "A manufacturing order is finished",
  "mfg.repair_order.confirmed": "A repair order is confirmed",
  "mfg.repair_order.under_repair": "A repair starts",
  "mfg.repair_order.done": "A repair is finished",
  "hr.employee.created": "A new employee is added",
  "hr.applicant.hired": "A job applicant is hired",
  "hr.expense.submitted": "An expense is submitted for approval",
  "hr.expense.approved": "An expense is approved",
  "hr.expense.refused": "An expense is refused",
  "hr.expense.posted": "An expense is posted to accounting",
  "hr.expense.paid": "An expense is reimbursed",
  "hr.leave.approved": "A time-off request is fully approved",
  "hr.leave.approved_once": "A time-off request gets its first approval",
  "hr.leave.refused": "A time-off request is refused",
  "hr.leave.cancelled": "A time-off request is cancelled",
  "project.task.closed": "A project task is closed",
  "project.milestone.reached": "A project milestone is reached",
  "marketing.event_registration.draft": "Someone registers for an event",
  "marketing.event_registration.cancelled": "An event registration is cancelled",
  "pos.sale.paid": "A shop sale is paid at the till",
  "pos.session.closed": "A till session is closed",
  "web.course.completed": "A learner completes a course",
  "web.survey_response.done": "A survey response is submitted",
  "comms.message.posted": "A message or note is posted on a record",
  "comms.activity.done": "A to-do or meeting is marked done",
  "comms.activity.cancelled": "A to-do or meeting is cancelled",
  "core.company.created": "A new company is set up",
  "core.custom_field.promoted": "A custom field becomes a regular field",
  "core.workflow.run.started": "A workflow starts on a record",
  "core.workflow.run.done": "A workflow finishes",
  "core.workflow.run.rejected": "A workflow ends in a rejection",
  "core.workflow.run.cancelled": "A workflow is cancelled",
  "core.workflow.run.attention": "A workflow needs attention",
  "core.workflow.step.done": "A workflow step is completed",
  "core.workflow.task.assigned": "A workflow task is assigned to someone",
  "core.workflow.task.overdue": "A workflow task becomes overdue",
};
const TOPIC_AREAS = { sales: "Sales", crm: "CRM", purchasing: "Purchasing", accounting: "Accounting", inventory: "Inventory", mfg: "Manufacturing",
  hr: "People", project: "Projects", marketing: "Marketing", pos: "Point of sale", web: "Website", comms: "Messages and activities" };

/** "A quote is confirmed as a sales order" for sales.sales_order.confirmed; unknown topics read "Sale order: confirmed". */
export function topicLabel(topic) {
  if (!topic) return "";
  if (TOPIC_WORDS[topic]) return TOPIC_WORDS[topic];
  const parts = topic.split(".");
  const verb = parts.pop().replace(/_/g, " ");
  const res = spec.byEntity.get(parts.join("."));
  const noun = res ? singularTitle(res) : humanize(parts[parts.length - 1] || topic);
  return `${noun}: ${verb}`;
}

/** The menu group a topic sits in ("Sales", "Workflows", "System" ...). */
export function topicArea(topic) {
  if (topic.startsWith("core.workflow.")) return "Workflows";
  const d = topic.split(".")[0];
  return TOPIC_AREAS[d] || (d === "core" ? "System" : humanize(d));
}

/** A grouped <select> of event topics in words; events about `entity` first. Options carry the topic as value. */
export function topicSelect(topics, { id, value = null, entity = null, empty = "None", disabled = false, onchange } = {}) {
  const hint = h("p", { class: "text-2xs text-ink-3 mt-1 font-mono break-all" });
  const sel = h("select", { class: "input", id, disabled, onchange: () => { showHint(); onchange?.(sel.value || null); } });
  const showHint = () => { hint.textContent = sel.value ? `Event ${sel.value}` : ""; hint.hidden = !sel.value; };
  const draw = (forEntity) => {
    const current = sel.value || value;
    const own = topics.filter((t) => forEntity && t.startsWith(forEntity + "."));
    const groups = new Map();
    for (const t of topics) if (!own.includes(t)) (groups.get(topicArea(t)) || groups.set(topicArea(t), []).get(topicArea(t))).push(t);
    const opt = (t) => h("option", { value: t, selected: t === current, title: t }, topicLabel(t));
    const byLabel = (a, b) => topicLabel(a).localeCompare(topicLabel(b));
    fill(sel, [h("option", { value: "" }, empty),
      own.length ? h("optgroup", { label: `About this ${(singularTitle(spec.byEntity.get(forEntity)) || "record").toLowerCase()}` }, own.sort(byLabel).map(opt)) : null,
      ...[...groups.entries()].sort(([a], [b]) => (a === "Workflows") - (b === "Workflows") || (a === "System") - (b === "System") || a.localeCompare(b))
        .map(([area, ts]) => h("optgroup", { label: area }, ts.sort(byLabel).map(opt))),
      current && !topics.includes(current) ? h("option", { value: current, selected: true }, topicLabel(current)) : null].filter(Boolean));
    sel.value = current || "";
    showHint();
  };
  draw(entity);
  return { el: h("div", {}, sel, hint), select: sel, get: () => sel.value || null, setEntity: draw };
}

/** What a wait or action step is waiting for, in words. */
export function waitText(step, res) {
  const bits = [];
  if (step.condition_filter) bits.push(filterText(step.condition_filter, res));
  if (step.condition_sql) bits.push("an SQL condition");
  const cond = bits.join(" and ");
  const topic = step.wait_topic ? `“${topicLabel(step.wait_topic).replace(/^./, (c) => c.toLowerCase())}”` : null;
  if (cond && topic) return `${cond} (also checked on ${topic})`;
  return cond || topic || "an event about this record";
}

/** Labels of records of one entity, in one query: Map(id -> label). Unreadable entity → empty map (never a dead link). */
export async function recordLabels(entity, ids) {
  const res = spec.byEntity.get(entity);
  ids = [...new Set(ids.filter((x) => x !== null && x !== undefined))];
  if (!res?.props.id || !ids.length || !recordHref(res, ids[0])) return new Map();
  try {
    const page = await get(res.path, { filter: { id: { in: ids } }, fields: ["id", res.labelField].filter((f, i, a) => a.indexOf(f) === i).join(","), limit: ids.length });
    return new Map(page.data.map((r) => [r.id, labelOf(res, r)]));
  } catch { return new Map(); }
}

/** A link to the record a run concerns, labeled, or plain text when the user can't open it. */
export function recordLink(entity, id, labels) {
  const res = spec.byEntity.get(entity);
  const label = labels?.get(id) || (res ? `${singularTitle(res)} #${id}` : `#${id}`);
  const href = labels?.has(id) ? recordHref(res, id) : null;
  return href ? h("a", { href, class: "text-ink hover:text-accent hover:underline underline-offset-2" }, label) : h("span", {}, label);
}

/** One snapshot value, typed by the record's property when known (money, dates, references via their <col>_label). */
function snapshotValue(k, v, snapshot, res) {
  if (v === null || v === undefined || v === "") return "—";
  const p = res?.props[k];
  const kind = p ? fieldKind(p) : null;
  if (kind === "fk" || /_id$/.test(k)) { const lbl = snapshot[k + "_label"]; return lbl !== undefined && lbl !== null ? String(lbl) : `#${v}`; }
  if (kind === "money") return fmtMoney(v, snapshot.currency_code || snapshot.currency_id_label || undefined);
  if (kind === "date") return fmtDate(v);
  if (kind === "datetime") return fmtDateTime(v);
  if (typeof v === "boolean") return v ? "Yes" : "No";
  if (typeof v === "number") return fmtNumber(v);
  if (kind === "enum") return humanizeValue(v);
  return typeof v === "object" ? JSON.stringify(v) : String(v);
}

/** The step's show_fields snapshot (facts copied from the record when the task was created; "<col>_label" keys carry reference labels). */
export function snapshotFacts(snapshot, res) {
  const entries = snapshot && typeof snapshot === "object" ? Object.entries(snapshot).filter(([k]) => !/_label$/.test(k)) : [];
  if (!entries.length) return null;
  return h("dl", { class: "grid grid-cols-[auto_1fr] gap-x-3 gap-y-1 text-xs rounded-md bg-subtle/70 px-3 py-2" },
    entries.map(([k, v]) => [h("dt", { class: "text-ink-3" }, res?.props[k] ? fieldLabel(res.props[k]) : humanize(k)), h("dd", { class: "text-ink break-words min-w-0" }, snapshotValue(k, v, snapshot, res))]));
}

// ------------------------------------------------------------------ the affordance of one step
/**
 * stepAffordance({sr, step, run, res, onChange}) → element. sr: the step run (status active|failed, due_on, error_*,
 * result.snapshot, assignee_id, activity {owner_id}); step: the definition (mode, instructions, capture, action,
 * action_args, condition_*, wait_topic); run: {id, entity, entity_id, status}; res: the record's resource (may be null).
 */
export function stepAffordance({ sr, step, run, res, onChange }) {
  const domain = domainOf(run.entity);
  const mine = sr.assignee_id === me() || sr.activity?.owner_id === me();
  const designer = isDesigner(domain);
  const mayAct = mine || designer || (PERSON_MODES.has(step.mode) && step.mode !== "approval" && canWrite(domain));
  const root = h("div", { class: "space-y-3" });
  const alertBox = h("div", { role: "alert", hidden: true });
  let busy = false;

  const facts = snapshotFacts(sr.result?.snapshot, res);
  const who = sr.activity?.owner ? labelOf(spec.byEntity.get("core.app_user"), sr.activity.owner) : sr.assignee ? labelOf(spec.byEntity.get("core.app_user"), sr.assignee) : null;
  const dueLine = sr.due_on ? h("span", { class: "inline-flex items-center gap-1 " + (sr.due_on < today() ? "text-rose-600 dark:text-rose-400 font-medium" : "text-ink-3") }, icon("clock", "w-3.5 h-3.5"), `${sr.due_on < today() ? "Overdue since" : "Due"} ${fmtDate(sr.due_on)}`) : null;
  const assignedLine = (who || dueLine) ? h("p", { class: "text-xs text-ink-3 flex flex-wrap items-center gap-x-3 gap-y-1" },
    who ? h("span", { class: "inline-flex items-center gap-1" }, icon("userCheck", "w-3.5 h-3.5"), mine ? "Assigned to you" : `Assigned to ${who}`) : null, dueLine) : null;

  /** Capture inputs for the step (values land in result.captured). Returns {el, collect()} or null. */
  function captureForm() {
    const defs = Array.isArray(step.capture) ? step.capture : [];
    if (!defs.length) return null;
    const controls = defs.map((def) => {
      const { p, ctl } = customFieldInput({ ...def, help: def.help || "" }, null, {});
      return { def, ctl, row: fieldRow(p, ctl, { label: def.label || humanize(def.key), required: !!def.required }) };
    });
    return {
      el: h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-x-4 gap-y-3" }, controls.map((c) => c.row.el)),
      collect() {
        const out = {}; let ok = true;
        for (const c of controls) {
          const v = c.ctl.get();
          if (v === undefined) { ok = false; continue; }
          const empty = v === null || v === "" || (Array.isArray(v) && !v.length);
          if (c.def.required && empty && c.def.data_type !== "boolean") { c.ctl.setError("Required"); ok = false; continue; }
          if (!empty) out[c.def.key] = v;
        }
        if (!ok) controls.find((c) => c.ctl.input?.getAttribute?.("aria-invalid") === "true")?.ctl.focus();
        return ok ? out : null;
      },
      /** A problem+json pointing at captured.<key> lands on that input; true when shown. */
      showError(e) {
        const key = String(e.field || "").replace(/^captured\./, "");
        const c = controls.find((x) => x.def.key === key);
        if (!c) return false;
        c.ctl.setError(e.hint ? `${e.detail} — ${e.hint}` : e.detail); c.ctl.focus();
        return true;
      },
    };
  }

  async function run_(fn, buttons) {
    if (busy) return;
    busy = true; alertBox.hidden = true;
    buttons.forEach((b) => (b.disabled = true));
    try {
      await fn();
      onChange?.();
    } catch (e) {
      if (e.status === 401) return;
      if (e.field && captureCtl?.showError?.(e)) return;
      alertBox.hidden = false; alertBox.replaceChildren(problemBox(e));
    } finally {
      busy = false;
      buttons.forEach((b) => (b.disabled = false));
    }
  }
  let captureCtl = null;
  const complete = (outcome, feedback, captured) => action("core", "workflow_step_complete", { step_run_id: sr.id, outcome, feedback: feedback || undefined, captured: captured || {} });

  const instructions = step.instructions ? h("p", { class: "text-sm text-ink-2 whitespace-pre-wrap" }, step.instructions) : null;

  if (sr.status === "failed") {
    const retry = h("button", { class: "btn btn-primary btn-sm", type: "button" }, icon("restore", "w-3.5 h-3.5"), "Retry");
    const manual = h("button", { class: "btn btn-sm", type: "button" }, "Complete manually");
    retry.addEventListener("click", () => run_(async () => { await action("core", "workflow_retry", { step_run_id: sr.id }); toast("Step retried"); }, [retry, manual]));
    manual.addEventListener("click", async () => {
      const ok = await confirmDialog({ title: "Complete this step by hand?", message: `“${step.label}” will be marked done without running${step.action ? ` ${actionLabel(step.action)}` : " its action"}; the run moves on to the next step.`, confirmLabel: "Mark done" });
      if (ok) run_(async () => { await complete("done"); toast("Step completed"); }, [retry, manual]);
    });
    fill(root,
      h("div", { class: "flex gap-2.5 p-3 rounded-lg text-sm bg-amber-50 dark:bg-amber-400/10 text-amber-800 dark:text-amber-200" },
        icon("alert", "w-4 h-4 mt-0.5 shrink-0"),
        h("div", { class: "min-w-0 space-y-1" },
          h("p", { class: "font-medium" }, sr.error_code === "no_assignee" ? "Nobody could be assigned" : `The step failed${sr.error_code ? `: ${humanizeValue(sr.error_code)}` : ""}`),
          sr.error_hint ? h("p", { class: "break-words opacity-90" }, sr.error_hint) : null,
          sr.error_code ? h("p", { class: "text-2xs font-mono opacity-70" }, sr.error_code) : null)),
      assignedLine, facts,
      mayAct ? h("div", { class: "flex flex-wrap items-center gap-2" }, retry, manual) : h("p", { class: "text-xs text-ink-3" }, "The person holding the attention task can retry it."),
      alertBox);
    return root;
  }

  if (sr.status !== "active" || run.status !== "running") {
    fill(root, assignedLine, facts);
    return root;
  }

  switch (step.mode) {
    case "wait": {
      const check = h("button", { class: "btn btn-sm", type: "button" }, icon("restore", "w-3.5 h-3.5"), "Check now");
      check.addEventListener("click", () => run_(async () => {
        const status = await action("core", "workflow_check", { run_id: run.id });
        toast(status === "running" ? "Still waiting — the condition doesn't hold yet." : `Run is now ${humanizeValue(status || "")}`, { kind: "info" });
      }, [check]));
      fill(root,
        h("p", { class: "text-sm text-ink-2 flex gap-2" }, icon("clock", "w-4 h-4 mt-0.5 text-ink-3 shrink-0"), h("span", {}, "Waiting for ", h("span", { class: "text-ink" }, waitText(step, res)), ".")),
        instructions, assignedLine, facts,
        h("div", { class: "flex items-center gap-2" }, check), alertBox);
      return root;
    }
    case "automated":
      fill(root, h("p", { class: "text-sm text-ink-2 flex gap-2" }, icon("bolt", "w-4 h-4 mt-0.5 text-ink-3 shrink-0"), `Running ${actionLabel(step.action)}…`), facts);
      return root;
    case "approval": {
      captureCtl = captureForm();
      const comment = h("textarea", { class: "input", rows: 2, placeholder: "Comment (required to reject)", "aria-label": "Comment" });
      const commentErr = h("p", { class: "field-error", hidden: true, role: "alert" });
      const approve = h("button", { class: "btn btn-primary btn-sm", type: "button" }, icon("check", "w-3.5 h-3.5"), "Approve");
      const reject = h("button", { class: "btn btn-sm text-rose-700 dark:text-rose-300", type: "button" }, icon("x", "w-3.5 h-3.5"), "Reject");
      comment.addEventListener("input", () => { commentErr.hidden = true; comment.classList.remove("input-error"); });
      approve.addEventListener("click", () => {
        const captured = captureCtl ? captureCtl.collect() : {};
        if (!captured) return;
        run_(async () => { await complete("approved", comment.value.trim(), captured); toast(`“${step.label}” approved`); }, [approve, reject]);
      });
      reject.addEventListener("click", async () => {
        const text = comment.value.trim();
        if (!text) { commentErr.hidden = false; commentErr.replaceChildren(icon("alert", "w-3.5 h-3.5 mt-px"), "Say why you reject it."); comment.classList.add("input-error"); comment.focus(); return; }
        const captured = captureCtl ? captureCtl.collect() : {};
        if (!captured) return;
        const ok = await confirmDialog({ title: "Reject this step?", message: step.reject_action ? `${actionLabel(step.reject_action)} runs on the record with your rights, and the run ${step.on_reject === "goto" ? "goes back to an earlier step" : "ends as rejected"}.` : `The run ${step.on_reject === "goto" ? "goes back to an earlier step" : "ends as rejected"}.`, confirmLabel: "Reject", danger: true });
        if (ok) run_(async () => { await complete("rejected", text, captured); toast(`“${step.label}” rejected`, { kind: "info" }); }, [approve, reject]);
      });
      fill(root, instructions, assignedLine, facts,
        mayAct ? [captureCtl?.el, h("div", {}, comment, commentErr), h("div", { class: "flex flex-wrap items-center gap-2" }, approve, reject,
          step.action ? h("span", { class: "text-2xs text-ink-3" }, `Approving runs ${actionLabel(step.action)}`) : null)] : h("p", { class: "text-xs text-ink-3" }, "Waiting for the approver."),
        alertBox);
      return root;
    }
    case "action": {
      captureCtl = captureForm();
      const a = actionOf(step.action);
      const runBtn = h("button", { class: "btn btn-primary btn-sm", type: "button" }, icon("play", "w-3.5 h-3.5"), `Run ${actionLabel(step.action)}`);
      const done = h("button", { class: "btn btn-sm", type: "button" }, "Mark done");
      runBtn.addEventListener("click", () => {
        const captured = captureCtl ? captureCtl.collect() : {};
        if (!captured) return;
        runStepAction(sr, step, a, { captured, onDone: () => onChange?.() });
      });
      done.addEventListener("click", () => {
        const captured = captureCtl ? captureCtl.collect() : {};
        if (!captured) return;
        run_(async () => { await complete("done", null, captured); toast(`“${step.label}” done`); }, [runBtn, done]);
      });
      fill(root, instructions, assignedLine, facts,
        step.condition_filter || step.condition_sql ? h("p", { class: "text-xs text-ink-3" }, "Completes by itself once ", waitText(step, res), ".") : null,
        mayAct ? [captureCtl?.el, h("div", { class: "flex flex-wrap items-center gap-2" }, runBtn, done)] : h("p", { class: "text-xs text-ink-3" }, "Waiting for the assignee."),
        alertBox);
      return root;
    }
    default: {   // manual
      captureCtl = captureForm();
      const done = h("button", { class: "btn btn-primary btn-sm", type: "button" }, icon("check", "w-3.5 h-3.5"), "Mark complete");
      done.addEventListener("click", () => {
        const captured = captureCtl ? captureCtl.collect() : {};
        if (!captured) return;
        run_(async () => { await complete("done", null, captured); toast(`“${step.label}” completed`); }, [done]);
      });
      fill(root, instructions, assignedLine, facts,
        mayAct ? [captureCtl?.el, h("div", { class: "flex items-center gap-2" }, done)] : h("p", { class: "text-xs text-ink-3" }, "Waiting for the assignee."),
        alertBox);
      return root;
    }
  }
}

/** "Run <action>" on an action step: a dialog for the parameters the designer didn't map, then core.workflow_run_action. */
function runStepAction(sr, step, a, { captured, onDone }) {
  const mapped = new Set(Object.keys(step.action_args || {}).map((k) => k.replace(/^p_/, "")));
  let idTaken = false;
  const params = a ? Object.values(a.params).filter((p) => {
    if (mapped.has(p.name)) return false;
    if (!idTaken && a.required.includes(p.name) && /_ids?$/.test(p.name)) { idTaken = true; return false; }   // the record id, filled by the database
    return true;
  }) : [];
  const fields = params.map((p0) => {
    const p = { ...p0, required: a.required.includes(p0.name) };
    if (p.ref) { const t = spec.byEntity.get(p.ref); if (!t?.props.id) p.ref = null; }
    return { p, value: p.default ?? null, required: p.required, help: p.description && p.description !== "Optional." ? p.description : null };
  });
  const call = async (args) => {
    const body = { step_run_id: sr.id, args: Object.fromEntries(Object.entries(args).map(([k, v]) => ["p_" + k, v])) };
    const result = await action("core", "workflow_run_action", body);
    const shown = result === null || result === undefined || typeof result === "object" ? "" : String(result);
    toast(`${actionLabel(step.action)} — done`, { hint: shown ? `Result: ${shown}` : undefined });
    onDone?.(result);
  };
  if (!fields.length) {
    return call({}).catch((e) => reportError(e, actionLabel(step.action)));
  }
  const form = buildForm(fields, { primaryCount: 6 });
  const alertBox = h("div", { role: "alert", hidden: true });
  modal({
    title: `Run ${actionLabel(step.action)}`, size: "lg",
    body: h("div", { class: "space-y-4" },
      a?.description ? h("p", { class: "text-sm text-ink-2" }, a.description.split("\n\n")[0]) : null,
      form.el, alertBox,
      h("p", { class: "text-2xs text-ink-3 flex items-center gap-1" }, icon("bolt", "w-3 h-3"), "Runs with your rights; the step is done when it succeeds.")),
    actions: [
      { label: "Cancel" },
      { label: "Run", kind: "primary", onClick: async () => {
        const args = form.collect(false);
        if (!args) return false;
        try { await call(args); return true; } catch (e) {
          if (e.field && form.showErrors({ ...e, field: String(e.field).replace(/^p_/, "") })) return false;
          if (e.status === 401) return true;
          alertBox.hidden = false; alertBox.replaceChildren(problemBox(e));
          return false;
        }
      } },
    ],
  });
}

function today() {
  const d = new Date(); const pad = (n) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

// ------------------------------------------------------------------ the panel on a record page
/**
 * workflowPanel(res, id, {onChange}) → {el, reload, dispose}. Hidden while the record has no run.
 * onChange fires after any action here (the record itself may have changed: an invoice got created, a state moved).
 */
export function workflowPanel(res, id, { onChange } = {}) {
  const body = h("div", { class: "divide-y divide-line" });
  const count = h("span", { class: "text-2xs text-ink-3 tabular-nums font-normal" });
  const el = h("section", { class: "card overflow-hidden", hidden: true, "aria-label": "Workflow" },
    h("div", { class: "flex items-center gap-2 px-4 h-11 border-b border-line" },
      icon("workflow", "w-4 h-4 text-accent"), h("h2", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 flex-1 flex items-center gap-1.5" }, "Workflow", count)),
    body);
  let gen = 0, disposed = false;
  const changed = () => { reload(); onChange?.(); };

  async function reload() {
    const my = ++gen;
    let runs, stepRuns = [];
    try {
      runs = (await get("/core/workflow_runs", { entity: res.entity, entity_id: id, expand: "workflow_id,started_by", order: "-id", limit: 20 })).data;
      if (runs.length) stepRuns = (await get("/core/workflow_step_runs", { filter: { run_id: { in: runs.map((r) => r.id) } }, expand: "step_id,activity_id,assignee_id", order: "sequence,id", limit: 500 })).data;
    } catch (e) {
      if (disposed || my !== gen || e.status === 401 || e.name === "AbortError") return;
      if (e.status === 403) { el.hidden = true; return; }   // no read access to workflow runs: the record page stands on its own
      el.hidden = false;
      fill(body, h("p", { class: "px-4 py-4 text-sm text-ink-3" }, e.hint ? `${e.detail} — ${e.hint}` : e.detail || e.message));
      return;
    }
    if (disposed || my !== gen) return;
    if (!runs.length) { el.hidden = true; clear(body); return; }
    el.hidden = false;
    const live = runs.filter((r) => ["running", "attention"].includes(r.status));
    count.textContent = live.length ? `${live.length} active` : "";
    fill(body, runs.map((r) => runCard(r, stepRuns.filter((s) => s.run_id === r.id))));
  }

  function runCard(run, srs) {
    const live = ["running", "attention"].includes(run.status);
    const wf = run.workflow || { name: `Workflow #${run.workflow_id}` };
    const current = srs.find((s) => s.id === run.current_step_run_id) || srs.find((s) => ["active", "failed"].includes(s.status));
    const userRes = spec.byEntity.get("core.app_user");
    const by = run.started_by_expanded ? labelOf(userRes, run.started_by_expanded) : null;
    const items = srs.map((s) => ({
      label: s.step?.label || `Step ${s.sequence}`,
      state: STEP_STATE[s.status] || "pending",
      meta: s.step?.mode && s.step.mode !== "manual" ? humanizeValue(s.step.mode) : null,
      hint: stepHint(s, userRes),
    }));
    const menuBtn = h("button", { class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Run menu", "aria-haspopup": "menu" }, icon("more", "w-3.5 h-3.5"));
    menuBtn.addEventListener("click", () => popover(menuBtn, h("div", { class: "w-56" },
      h("p", { class: "px-2 pt-1 pb-1 text-2xs text-ink-3" }, `Version ${run.version} · started ${fmtRelative(run.started_at)}${by ? ` by ${by}` : ""}`),
      live ? menuItem("Cancel run…", () => cancelRun(run, wf), { icon: "x", danger: true }) : null,
      recordHref("core.workflow", run.workflow_id) ? h("a", { href: `/app/workflows/${run.workflow_id}`, class: "menu-item", role: "menuitem" }, icon("workflow", "w-4 h-4 text-ink-3"), h("span", { class: "flex-1" }, "Open the definition")) : null), { align: "right" }));
    const head = h("div", { class: "flex items-center gap-2 min-w-0" },
      badge(run.status), h("span", { class: "text-sm font-medium truncate flex-1 min-w-0" }, wf.name),
      h("span", { class: "text-2xs text-ink-3 tabular-nums" }, `v${run.version}`), menuBtn);
    const steps = stepper(items, { vertical: true });
    const affordance = live && current?.step ? h("div", { class: "rounded-lg border border-line p-3" },
      h("p", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 mb-2" }, `Step ${srs.indexOf(current) + 1} of ${srs.length} · ${current.step.label}`),
      stepAffordance({ sr: current, step: current.step, run, res, onChange: changed })) : null;
    const outcome = !live ? h("p", { class: "text-xs text-ink-3" }, `${humanizeValue(run.outcome || run.status)} ${fmtRelative(run.finished_at || run.updated_at)}${run.note ? ` — ${run.note}` : ""}`) : null;
    if (!live) {
      return h("details", { class: "group/run" },
        h("summary", { class: "list-none cursor-pointer select-none px-4 py-2.5 flex items-center gap-2 hover:bg-subtle/60" },
          icon("chevronRight", "w-3 h-3 text-ink-3 transition-transform group-open/run:rotate-90"), head),
        h("div", { class: "px-4 pb-4 pl-9 space-y-3" }, outcome, steps));
    }
    return h("div", { class: "px-4 py-3 space-y-3" }, head, steps, affordance);
  }

  function stepHint(s, userRes) {
    if (s.status === "done") return `Done ${fmtRelative(s.done_at)}${s.result?.outcome && s.result.outcome !== "done" ? ` · ${humanizeValue(s.result.outcome)}` : ""}${s.result?.feedback ? ` — ${s.result.feedback}` : ""}`;
    if (s.status === "skipped") return "Skipped";
    if (s.status === "failed") return s.error_code === "no_assignee" ? "Nobody to assign" : "Failed — needs attention";
    if (s.status === "active") {
      const who = s.activity?.owner ? labelOf(userRes, s.activity.owner) : s.assignee ? labelOf(userRes, s.assignee) : null;
      return [who ? (s.assignee_id === me() || s.activity?.owner_id === me() ? "You" : who) : null, s.due_on ? `due ${fmtDate(s.due_on)}` : null].filter(Boolean).join(" · ") || null;
    }
    return null;
  }

  async function cancelRun(run, wf) {
    const reason = h("textarea", { class: "input", rows: 2, placeholder: "Reason (optional)", "aria-label": "Reason" });
    const m = modal({
      title: `Cancel “${wf.name}”?`, size: "sm",
      body: h("div", { class: "space-y-3" }, h("p", { class: "text-sm text-ink-2" }, "The run stops here and its open tasks are cancelled. This can't be undone."), reason),
      actions: [{ label: "Keep running" }, { label: "Cancel run", kind: "danger", onClick: async () => {
        try { await action("core", "workflow_run_cancel", { run_id: run.id, reason: reason.value.trim() || undefined }); toast("Run cancelled", { kind: "info" }); changed(); return true; }
        catch (e) { reportError(e, "Could not cancel"); return false; }
      } }],
    });
    return m.result;
  }

  reload();
  return { el, reload, dispose: () => { disposed = true; gen++; } };
}

// ------------------------------------------------------------------ "Start workflow" on a record
/**
 * startWorkflowControl(res, row, onDone) → {el, available, openChooser(anchor)}: a secondary button that appears once the
 * record's entity has workflows a person may start; picking one confirms, then core.workflow_start.
 */
export function startWorkflowControl(res, row, onDone) {
  const el = h("span", { class: "contents" });
  let workflows = [];
  const ctl = { el, get available() { return workflows.length > 0; }, openChooser };
  (async () => {
    try {
      workflows = (await get("/core/workflows", { entity: res.entity, active: true, manual_start: true, fields: "id,name,description,version", order: "name", limit: 50 })).data;
    } catch { workflows = []; }
    if (!workflows.length) return;
    const btn = h("button", { class: "btn", "aria-haspopup": "menu", title: "Start a workflow on this record" }, icon("play", "w-3.5 h-3.5"), h("span", { class: "hidden sm:inline" }, "Start workflow"));
    btn.addEventListener("click", () => openChooser(btn));
    fill(el, btn);
  })();
  function openChooser(anchor) {
    popover(anchor, h("div", { class: "w-72" },
      h("p", { class: "px-2 pt-1 pb-1 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "Start workflow"),
      workflows.map((w) => menuItem(w.name, () => start(w), { icon: "workflow", hint: w.version > 1 ? `v${w.version}` : undefined }))), { align: "right" });
  }
  async function start(w) {
    const ok = await confirmDialog({ title: `Start “${w.name}”?`, message: `${w.description ? w.description + " " : ""}A run starts on ${labelOf(res, row)} now and its first step is assigned right away.`, confirmLabel: "Start" });
    if (!ok) return;
    try {
      await action("core", "workflow_start", { workflow_id: w.id, entity_id: row.id });
      toast(`“${w.name}” started`);
      onDone?.();
    } catch (e) { reportError(e, "Could not start the workflow"); }
  }
  return ctl;
}

// ------------------------------------------------------------------ the task dialog ("My work", Activities tab)
/** taskDialog(task, {onDone}): a core.workflow_task row in a modal with the step's affordance; onDone after any action. */
export function taskDialog(task, { onDone } = {}) {
  const res = spec.byEntity.get(task.entity) || null;
  const body = h("div", { class: "space-y-3" }, h("div", { class: "skeleton h-20" }));
  const m = modal({
    title: task.step_label || task.summary || "Task",
    description: `${task.workflow_name || "Workflow"} · step ${(task.steps_done ?? 0) + 1} of ${task.step_count ?? "?"}`,
    size: "lg", body,
    actions: [{ label: "Close" }],
  });
  (async () => {
    let step = null;
    try { step = await get(`/core/workflow_steps/${task.step_id}`); } catch { /* not visible: fall back to what the task carries */ }
    step = step || { mode: task.mode, label: task.step_label, instructions: task.instructions, capture: task.capture, action: null, action_args: {} };
    const sr = { id: task.step_run_id || task.id, status: task.step_status, due_on: task.step_due_on ?? task.due_on, error_code: task.error_code, error_hint: task.error_hint,
      result: { snapshot: task.snapshot }, assignee_id: task.owner_id, activity: { owner_id: task.owner_id } };
    const run = { id: task.run_id, entity: task.entity, entity_id: task.entity_id, status: task.run_status };
    const labels = await recordLabels(task.entity, [task.entity_id]);
    if (!document.body.contains(m.el)) return;
    fill(body,
      h("p", { class: "text-xs text-ink-3 flex items-center gap-1.5" }, icon("external", "w-3.5 h-3.5"), res ? `${singularTitle(res)}: ` : "Record: ", recordLink(task.entity, task.entity_id, labels)),
      stepAffordance({ sr, step, run, res, onChange: () => { m.close(true); onDone?.(); } }));
  })();
  return m.result;
}
