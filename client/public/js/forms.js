// Generic forms: create a row from the Input schema, run an action with its arguments.
import { post, action as runActionCall } from "./api.js";
import { spec, humanize, isBaseField, recordHref, singular, singularTitle } from "./spec.js";
export { singular };
import { state, hiddenFields, readonlyFields, canRead } from "./state.js";
import { createInput, fieldRow, fieldKind, helpText } from "./fields.js";
import { h, icon, modal, toast } from "./ui.js";
import { navigate } from "./router.js";

const IMPORTANT = ["name", "title", "party_id", "email", "phone", "kind", "type", "order_id", "journal_entry_id", "project_id", "variant_id", "product_id", "quantity", "unit_price", "sales_price", "expected_revenue", "owner_id", "date", "description"];

export function rankFields(names, required = []) {
  const score = (n) => (required.includes(n) ? 0 : IMPORTANT.includes(n) ? 1 + IMPORTANT.indexOf(n) / 100 : 2);
  return [...names].sort((a, b) => score(a) - score(b));
}

/**
 * Build a form for a set of properties. Returns {el, controls, collect(), showErrors(err)}.
 * fields: [{p, value, locked, lockReason, required}]
 */
export function buildForm(fields, opts = {}) {
  const controls = new Map();
  const primary = h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-x-4 gap-y-3" });
  const more = h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-x-4 gap-y-3 pt-3" });
  let moreCount = 0;
  fields.forEach((f, i) => {
    const ctl = createInput(f.p, f.value, { disabled: f.locked, label: f.label });
    const wide = ["longtext", "json"].includes(fieldKind(f.p));
    const row = fieldRow(f.p, ctl, { required: f.required, lockReason: f.lockReason, help: f.help, class: wide ? "sm:col-span-2" : "" });
    controls.set(f.p.name, { ...f, ctl, row });
    const isPrimary = f.required || f.locked || i < (opts.primaryCount ?? 8);
    (isPrimary ? primary : more).append(row.el);
    if (!isPrimary) moreCount++;
  });
  const el = h("div", { class: "space-y-1" }, primary,
    moreCount ? h("details", { class: "group mt-3" },
      h("summary", { class: "cursor-pointer select-none list-none inline-flex items-center gap-1 text-xs font-medium text-ink-2 hover:text-ink py-1" },
        icon("chevronRight", "w-3.5 h-3.5 transition-transform group-open:rotate-90"), `${moreCount} more field${moreCount > 1 ? "s" : ""}`),
      more) : null);

  function collect(onlyChanged) {
    const values = {}; let ok = true;
    for (const [name, c] of controls) {
      if (c.locked && !c.send) continue;
      const v = c.ctl.get();
      if (v === undefined) { ok = false; continue; }
      const empty = v === null || v === "" || (Array.isArray(v) && !v.length);
      if (c.required && empty && fieldKind(c.p) !== "bool") { c.ctl.setError("Required"); ok = false; continue; }
      if (onlyChanged && JSON.stringify(v ?? null) === JSON.stringify(c.value ?? null)) continue;
      if (!onlyChanged && empty && !c.required) continue;
      if (!onlyChanged && fieldKind(c.p) === "bool" && v === (c.p.default ?? false) && !c.required) continue;
      values[name] = v;
    }
    if (!ok) [...controls.values()].find((c) => c.ctl.el.getAttribute?.("aria-invalid") === "true" || c.ctl.input?.getAttribute?.("aria-invalid") === "true")?.ctl.focus();
    return ok ? values : null;
  }

  /** Show a problem+json error next to its field; returns true if it was shown inline. */
  function showErrors(err) {
    const c = err?.field && controls.get(err.field);
    if (!c) return false;
    c.ctl.setError(err.hint ? `${err.detail} — ${err.hint}` : err.detail);
    if (c.row.el.closest("details")) c.row.el.closest("details").open = true;
    c.ctl.focus();
    return true;
  }
  return { el, controls, collect, showErrors };
}

/** Writable fields of a resource for the current user. */
export function writableProps(res) {
  const hidden = hiddenFields(res.entity), ro = readonlyFields(res.entity);
  return Object.values(res.input).filter((p) => !hidden.has(p.name) && !ro.has(p.name) && p.name !== "extra" && !isBaseField(p.name));
}

/** New-record modal. presets lock FK values (e.g. {order_id: 12} when adding a line). */
export function openCreateModal(res, { presets = {}, presetLabels = {}, onCreated, navigateTo = true } = {}) {
  const props = writableProps(res).filter((p) => !(p.name === "company_id" && !res.createRequired.includes("company_id") && state.companies.length <= 1));
  const names = rankFields(props.map((p) => p.name), res.createRequired);
  const fields = names.map((n) => {
    const p = { ...res.input[n], required: res.createRequired.includes(n) };
    const locked = n in presets;
    return { p, value: locked ? presets[n] : p.default ?? null, required: p.required, locked, send: locked, help: helpText({ ...p, name: n }) };
  });
  const form = buildForm(fields);
  for (const [n, label] of Object.entries(presetLabels)) form.controls.get(n)?.ctl.set(presets[n], label);
  const alertBox = h("div", { role: "alert", class: "mt-4", hidden: true });
  const m = modal({
    title: `New ${singularTitle(res).toLowerCase()}`, description: res.description, size: "lg",
    body: h("form", { onsubmit: (e) => { e.preventDefault(); m.footer.querySelector(".btn-primary")?.click(); } }, form.el, alertBox, h("button", { type: "submit", hidden: true })),
    actions: [
      { label: "Cancel" },
      { label: "Create", kind: "primary", onClick: async () => {
        const body = form.collect(false);
        if (!body) return false;
        try {
          const row = await post(res.path, body);
          toast(`${singularTitle(res)} created`);
          onCreated?.(row);
          if (navigateTo && row?.id && res.canGet) navigate(recordHref(res, row.id));
          return row;
        } catch (e) {
          if (!form.showErrors(e) && e.status !== 401) { alertBox.hidden = false; alertBox.replaceChildren(problemBox(e)); }
          return false;
        }
      } },
    ],
  });
  return m.result;
}

/** Dialog / button label for an action: its name without the entity prefix, humanized (order_confirm -> Confirm). */
export function shortActionLabel(a) {
  if (a.label) return a.label;
  // drop the entity the action belongs to: vat_filing_mark_submitted -> Mark submitted (longest table name of its schema first)
  const tables = [...spec.resources.values()].filter((r) => r.schema === a.domain).map((r) => r.table).sort((x, y) => y.length - x.length);
  const own = tables.find((t) => a.name.startsWith(t + "_") && a.name.length > t.length + 1);
  const n = own ? a.name.slice(own.length + 1) : a.name.replace(/^(order|journal_entry|movement|lead|transfer|production|payment|applicant|task|project)_/, "");
  return humanize(n);
}

/** Run a business action on a record: modal for the remaining arguments, Idempotency-Key, toast, refresh. */
export function runAction(a, id, { onDone } = {}) {
  const rest = Object.values(a.params).filter((p) => p.name !== a.idParam);
  const fields = rankFields(rest.map((p) => p.name), a.required).map((n) => {
    const p = { ...a.params[n], required: a.required.includes(n) };
    // A reference argument gets the record form's picker only when its target is in the spec and readable.
    if (p.ref) {
      const target = spec.byEntity.get(p.ref);
      if (!target?.props.id || !canRead(target.schema)) p.ref = null;
    }
    if (p.itemsRef) {
      const target = spec.byEntity.get(p.itemsRef);
      if (!target?.props.id || !canRead(target.schema)) p.itemsRef = null;
    }
    return { p, value: p.default ?? null, required: p.required, help: p.description && p.description !== "Optional." ? p.description : null };
  });
  const form = buildForm(fields, { primaryCount: 6 });
  const desc = a.description.split("\n\n")[0];
  const alertBox = h("div", { role: "alert", hidden: true });
  const m = modal({
    title: shortActionLabel(a),
    size: fields.length ? "lg" : "sm",
    body: h("div", { class: "space-y-4" },
      h("p", { class: "text-sm text-ink-2" }, desc),
      fields.length ? form.el : null,
      alertBox,
      h("p", { class: "text-2xs text-ink-3 flex items-center gap-1" }, icon(a.readOnly ? "info" : "bolt", "w-3 h-3"),
        a.readOnly ? "Read-only: changes nothing." : "Runs atomically with an idempotency key, so a retry can't repeat it.")),
    actions: [
      { label: "Cancel" },
      { label: a.readOnly ? "Run" : "Confirm", kind: "primary", onClick: async () => {
        const args = form.collect(false);
        if (!args) return false;
        args[a.idParam] = a.many ? [id] : id;
        try {
          const result = await runActionCall(a.domain, a.name, args);
          const shown = result === null || result === undefined ? "" : typeof result === "object" ? "" : String(result);
          toast(`${shortActionLabel(a)} — done`, { hint: shown ? `Result: ${shown}` : undefined });
          if (result && typeof result === "object") showResult(a, result);
          onDone?.(result);
          return true;
        } catch (e) {
          if (form.showErrors(e)) return false;
          if (e.status === 401) return true;
          // Keep the problem inside the dialog so the user can read it, adjust and retry or cancel.
          alertBox.hidden = false;
          alertBox.replaceChildren(problemBox(e));
          return false;
        }
      } },
    ],
  });
  return m.result;
}

/** Inline rendering of a problem+json error (detail, hint, code). */
export function problemBox(e) {
  const forbidden = e.status === 403;
  return h("div", { class: "flex gap-2.5 p-3 rounded-lg text-sm " + (forbidden ? "bg-amber-50 dark:bg-amber-400/10 text-amber-800 dark:text-amber-200" : "bg-rose-50 dark:bg-rose-500/10 text-rose-700 dark:text-rose-300") },
    icon(forbidden ? "shield" : "alert", "w-4 h-4 mt-0.5"),
    h("div", { class: "min-w-0 space-y-1" },
      h("p", { class: "font-medium" }, forbidden ? "Your roles don't allow this" : "The server said no"),
      h("p", { class: "break-words" }, e.detail || e.message),
      e.hint ? h("p", { class: "opacity-80" }, e.hint) : null,
      e.code ? h("p", { class: "text-2xs font-mono opacity-70" }, `${e.status} ${e.code}`) : null));
}

// An action that produces a document returns {filename, content_type, content}: offer it as a file, not as JSON.
const isFileResult = (r) => r && typeof r === "object" && !Array.isArray(r) && typeof r.filename === "string" && typeof r.content === "string";

export function downloadFile(filename, content, type = "application/octet-stream", encoding = null) {
  const data = encoding === "base64" ? Uint8Array.from(atob(content), (c) => c.charCodeAt(0)) : content;
  const url = URL.createObjectURL(new Blob([data], { type }));
  const link = h("a", { href: url, download: filename, hidden: true });
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

/** Readable preview: JSON pretty-printed, XML indented one element per line. */
function prettyContent(content, type) {
  if (/json/.test(type)) { try { return JSON.stringify(JSON.parse(content), null, 2); } catch { return content; } }
  if (/xml/.test(type) && content.split("\n").length < 5) {   // one long line: indent it
    let depth = 0;
    return content.replace(/>\s*</g, ">\n<").split("\n").map((line) => {
      if (/^<\//.test(line)) depth = Math.max(0, depth - 1);
      const out = "  ".repeat(depth) + line;
      if (/^<[^!?/][^>]*[^/]>$/.test(line) && !/<\/[^>]+>$/.test(line)) depth++;
      return out;
    }).join("\n");
  }
  return content;
}

function showFileResult(a, r) {
  const type = r.content_type || "application/octet-stream";
  const size = new Blob([r.content]).size;
  const ext = (r.filename.split(".").pop() || "").toUpperCase();
  const download = () => { downloadFile(r.filename, r.content, type, r.encoding || null); toast(`Downloaded ${r.filename}`); return false; };
  modal({
    title: a.summary, size: "lg",
    body: h("div", { class: "space-y-3" },
      h("div", { class: "flex items-center gap-3 p-3 rounded-lg border border-line bg-surface" },
        h("span", { class: "grid place-items-center w-10 h-10 rounded-lg bg-accent-soft text-accent text-2xs font-bold shrink-0" }, ext.slice(0, 4) || "FILE"),
        h("div", { class: "flex-1 min-w-0" },
          h("p", { class: "font-medium text-ink break-all" }, r.filename),
          h("p", { class: "text-xs text-ink-3" }, `${type} · ${size < 1024 ? size + " bytes" : (size / 1024).toFixed(1) + " KB"}`)),
        h("button", { type: "button", class: "btn btn-primary", onclick: download }, icon("download", "w-4 h-4"), "Download")),
      h("details", { class: "group" },
        h("summary", { class: "list-none cursor-pointer select-none inline-flex items-center gap-1 text-xs font-medium text-ink-2 hover:text-ink" },
          icon("chevronRight", "w-3.5 h-3.5 transition-transform group-open:rotate-90"), "Preview the content"),
        h("pre", { class: "mt-2 text-xs font-mono bg-subtle rounded-lg p-3 max-h-[50vh] overflow-auto scroll-thin whitespace-pre-wrap break-all" }, prettyContent(r.content, type)))),
    actions: [
      { label: "Copy content", onClick: () => { navigator.clipboard?.writeText(r.content).then(() => toast("Content copied"), () => toast("Copy failed", { kind: "error" })); return false; } },
      { label: "Download", kind: "primary", onClick: download },
    ],
  });
}

function showResult(a, result) {
  if (isFileResult(result)) return showFileResult(a, result);
  modal({
    title: a.summary, size: "lg",
    body: h("pre", { class: "text-xs font-mono bg-subtle rounded-lg p-3 overflow-auto max-h-[60vh] scroll-thin whitespace-pre-wrap break-all" }, JSON.stringify(result, null, 2)),
    actions: [{ label: "Close", kind: "primary", onClick: () => true }],
  });
}
