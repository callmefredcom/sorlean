// Record page: header with status + actions, editable fields, custom fields, related rows, timeline.
import { get, post, patch, del, api } from "../api.js";
import { spec, humanize, isBaseField, recordHref, listHref, labelOf, actionsFor, childrenOf, expandKey, singularTitle } from "../spec.js";
import { state, hiddenFields, readonlyFields, canWrite, isShowroom } from "../state.js";
import { fieldKind, renderValue, createInput, fieldRow, isStatusField, fieldLabel, customFieldInput, jsonView, helpText } from "../fields.js";
import { openCreateModal, runAction, rankFields, shortActionLabel } from "../forms.js";
import { defaultColumns } from "./list.js";
import { h, icon, clear, fill, badge, toast, reportError, confirmDialog, emptyState, forbiddenState, popover, menuItem, avatar, fmtDate, fmtRelative, fmtDateTime, fmtBytes, humanizeValue, sanitizeHtml } from "../ui.js";
import { navigate } from "../router.js";
import { workspaceTitle, openAssistant } from "./shell.js";
import { stageImage } from "./assistant.js";
import { workflowPanel, startWorkflowControl, taskDialog } from "./workflow_panel.js";
import { openScanner, feedback, cameraAvailable } from "../scanner.js";
import { openLabels } from "../labels.js";
import { galleries } from "../gallery.js";
import { action as callAction } from "../api.js";

const PRIMARY_ACTION = /(confirm|post|won|validate|done|approve|convert|send|hire|start|register_payment|create_invoice)/;
// Entities the server renders as a PDF (GET .../{id}/pdf): invoice/bill, order, PO, delivery slip.
const PDF_ENTITIES = new Set(["accounting.journal_entry", "sales.sales_order", "purchasing.purchase_order", "inventory.transfer"]);

export async function renderRecord(main, res, id) {
  clear(main).append(h("div", { class: "px-4 sm:px-6 py-6 space-y-4" }, h("div", { class: "skeleton h-6 w-64" }), h("div", { class: "skeleton h-4 w-96 max-w-full" }), h("div", { class: "skeleton h-64 w-full" })));
  const hidden = hiddenFields(res.entity);
  const roFields = readonlyFields(res.entity);
  const fkCols = Object.values(res.props).filter((p) => p.ref && !hidden.has(p.name) && !isBaseField(p.name) && spec.byEntity.get(p.ref)?.props.id)
    .sort((a, b) => rankFields([a.name, b.name]).indexOf(a.name) - rankFields([a.name, b.name]).indexOf(b.name)).map((p) => p.name).slice(0, 10);

  let row, customDefs = [];
  async function fetchRow() {
    row = await get(`${res.path}/${id}`, { expand: fkCols.join(",") || undefined });
    await resolveRefs(res, row, hidden);
  }
  try {
    await Promise.all([
      fetchRow(),
      get("/core/custom_fields", { entity: res.entity, limit: 100 }).then((r) => (customDefs = r.data || [])).catch(() => (customDefs = [])),
    ]);
  } catch (e) {
    if (e.status === 403) return clear(main).append(forbiddenState(`this ${singularTitle(res).toLowerCase()}`));
    if (e.status === 404) return clear(main).append(emptyState({ icon: "search", title: "Not found", message: `${singularTitle(res)} #${id} doesn't exist or isn't visible to you.`, action: h("a", { href: listHref(res), class: "btn mt-4" }, `Back to ${res.title.toLowerCase()}`) }));
    throw e;
  }

  if (!main.isConnected) return;   // the user navigated away while this record was loading
  const editable = res.canPatch && canWrite(res.schema);
  const label = () => labelOf(res, row);
  document.title = `${label()} — ${res.title} — SORlean`;

  // ------------------------------------------------------------ header
  const statusProps = Object.values(res.props).filter((p) => isStatusField(p) && !hidden.has(p.name) && ["state", "status", "payment_status"].includes(p.name));
  const allActions = actionsFor(res);
  // an action taking this record and a `code` is used through a scan box (below), not the menu
  const scanActions = allActions.filter((a) => "code" in a.params && !a.many && !a.readOnly && canWrite(a.domain));
  const actions = allActions.filter((a) => !scanActions.includes(a));
  const header = h("div", { class: "px-4 sm:px-6 pt-4 pb-4 border-b border-line bg-surface" });
  // "Start workflow" appears once the entity turns out to have workflows a person may start (writers only: starting needs write access)
  const startCtl = canWrite(res.schema) && !row.deleted_at ? startWorkflowControl(res, row, () => refresh()) : null;
  function drawHeader() {
    const primary = actions.filter((a) => !a.readOnly && PRIMARY_ACTION.test(a.name) && fitsState(a, row)).slice(0, 2);
    const rest = actions.filter((a) => !primary.includes(a) && fitsState(a, row));
    const moreBtn = h("button", { class: "btn btn-icon", "aria-label": "More actions", "aria-haspopup": "menu" }, icon("more"));
    moreBtn.addEventListener("click", () => popover(moreBtn, h("div", { class: "w-80 max-w-[calc(100vw-2rem)] max-h-[70vh] overflow-y-auto scroll-thin" },
      rest.length ? h("p", { class: "px-2 pt-1 pb-1 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "Actions") : null,
      rest.map((a) => a.labels ? menuItem("Print labels", () => openLabels(a, [row.id]), { icon: "printer", sub: "Barcode labels to stick on the goods or the shelf" })
        : menuItem(shortActionLabel(a), () => doAction(a), { icon: a.readOnly ? "info" : "bolt", sub: a.summary })),
      startCtl?.available ? menuItem("Start workflow…", () => startCtl.openChooser(moreBtn), { icon: "play" }) : null,
      rest.length || startCtl?.available ? h("div", { class: "border-t border-line my-1" }) : null,
      menuItem("Copy link", () => { navigator.clipboard?.writeText(location.href).then(() => toast("Link copied")); }, { icon: "copy" }),
      res.canDelete && canWrite(res.schema) && !row.deleted_at ? menuItem(res.soft ? "Move to trash" : "Delete", remove, { icon: "trash", danger: true }) : null), { align: "right" }));
    fill(header,
      h("nav", { class: "flex items-center gap-1 text-xs text-ink-3 mb-2", "aria-label": "Breadcrumb" },
        h("a", { href: listHref(res), class: "hover:text-ink hover:underline underline-offset-2" }, workspaceTitle(res)),
        icon("chevronRight", "w-3 h-3"), h("span", { class: "truncate text-ink-2" }, label())),
      h("div", { class: "flex flex-wrap items-center gap-x-3 gap-y-2" },
        h("h1", { class: "text-xl font-semibold tracking-tight break-words min-w-0" }, label()),
        statusProps.map((p) => row[p.name] ? h("span", { title: fieldLabel(p) }, badge(row[p.name])) : null),
        row.deleted_at ? h("span", { class: "badge badge-red" }, icon("trash", "w-3 h-3"), "In trash") : null,
        h("span", { class: "flex-1" }),
        h("div", { class: "flex items-center gap-2" },
          primary.map((a) => h("button", { class: "btn btn-primary", onclick: () => doAction(a), title: a.description.split("\n")[0] }, icon("bolt", "w-3.5 h-3.5"), shortActionLabel(a))),
          startCtl?.el || null,
          PDF_ENTITIES.has(res.entity) ? h("button", { class: "btn btn-icon", "aria-label": "Download PDF", title: "Download PDF", onclick: downloadPdf }, icon("download")) : null,
          moreBtn)),
      res.description ? h("p", { class: "text-xs text-ink-3 mt-1 max-w-3xl" }, `${singularTitle(res)} · `, h("span", { class: "font-mono" }, res.entity), ` · #${row.id}`) : null,
      row.deleted_at ? h("div", { class: "mt-3 flex items-center gap-3 p-2.5 rounded-lg bg-rose-50 dark:bg-rose-500/10 text-sm text-rose-700 dark:text-rose-300" },
        icon("trash"), h("span", { class: "flex-1" }, `Moved to trash ${fmtRelative(row.deleted_at)}.`),
        h("button", { class: "btn btn-sm", onclick: restore }, icon("restore", "w-3.5 h-3.5"), "Restore")) : null);
  }
  function doAction(a) {
    runAction(a, row.id, { onDone: () => refresh() });
  }
  async function downloadPdf() {
    try {
      const blob = await api("GET", `${res.path}/${id}/pdf`, { blob: true });
      const url = URL.createObjectURL(new Blob([blob], { type: "application/pdf" }));
      const link = h("a", { href: url, download: `${label()}.pdf` });
      document.body.append(link); link.click(); link.remove();
      setTimeout(() => URL.revokeObjectURL(url), 2000);
    } catch (e) {
      reportError(e, "Could not render the PDF");
    }
  }

  // ------------------------------------------------------------ fields
  const form = h("div", { class: "space-y-6" });
  let controls = new Map(), extraControls = new Map();
  const saveBar = h("div", { class: "sticky bottom-0 z-20 -mx-4 sm:-mx-6 px-4 sm:px-6 py-2.5 bg-surface/95 backdrop-blur border-t border-line flex items-center gap-2 animate-slide-in", hidden: true, role: "region", "aria-label": "Unsaved changes" },
    h("span", { class: "dot text-amber-500" }), h("span", { class: "text-sm text-ink-2 flex-1" }, "Unsaved changes"),
    h("button", { class: "btn", onclick: () => drawFields() }, "Discard"),
    h("button", { class: "btn btn-primary", onclick: () => save() }, "Save", h("span", { class: "kbd ml-1 hidden sm:inline-flex bg-transparent border-accent-ink/30 text-accent-ink/80" }, /Mac/.test(navigator.platform) ? "⌘S" : "Ctrl+S")));

  function lockFor(p) {
    if (roFields.has(p.name)) return ["Your roles can't change this field.", "Restricted"];
    if (p.changedBy === "action") return [p.description || "Changed only by actions.", "Via actions"];
    if (p.readOnly || !(p.name in res.input)) return [p.description || "Maintained by the server.", "Computed"];
    if (!editable) return ["You can't edit this record.", "Read-only"];
    return null;
  }

  function drawFields() {
    saveBar.hidden = true;
    controls = new Map(); extraControls = new Map();
    // Columns absent from the row were withheld by the server (staff references for portal users): don't show them.
    const visible = Object.values(res.props).filter((p) => !hidden.has(p.name) && p.name !== "extra" && p.name !== "search_vector" && p.name in row);
    const main = visible.filter((p) => !isBaseField(p.name) && (p.name in res.input || p.changedBy === "action" || p.name === res.labelField));
    const computed = visible.filter((p) => !isBaseField(p.name) && !main.includes(p));
    const system = visible.filter((p) => isBaseField(p.name));
    const ordered = rankFields(main.map((p) => p.name), [res.labelField]).map((n) => res.props[n]);

    const grid = h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-x-5 gap-y-4" });
    const moreGrid = h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-x-5 gap-y-4 px-4 sm:px-5 pb-5" });
    // The first fields and every filled-in one stay visible; the remaining empty ones fold away.
    const isEmpty = (v) => v === null || v === undefined || v === "" || v === false || (Array.isArray(v) && !v.length);
    ordered.forEach((p, i) => placeField(p, i < 10 || !isEmpty(row[p.name]) || lockFor(p) ? grid : moreGrid));
    function placeField(p, grid) {
      const lock = lockFor(p);
      if (lock) {
        grid.append(readOnlyRow(p, lock));
        return;
      }
      const ex = row[expandKey(res, p.name)];
      const ctl = createInput({ ...p, required: res.createRequired.includes(p.name) }, row[p.name], { onChange: markDirty });
      if (p.ref && ex) ctl.set(row[p.name], labelOf(spec.byEntity.get(p.ref), ex));
      const wide = ["longtext", "json"].includes(fieldKind(p));
      const fr = fieldRow(p, ctl, { class: wide ? "sm:col-span-2" : "", help: helpFor(p) });
      // Quick-navigation cross link labeled with the referenced row's name; no resolved row means the
      // target isn't visible to this user, so no link at all rather than a dead one.
      if (p.ref && row[p.name] != null && ex) {
        const href = recordHref(p.ref, row[p.name]);
        const lbl = labelOf(spec.byEntity.get(p.ref), ex);
        if (href) fr.el.querySelector("label").append(h("a", { href, class: "text-2xs text-ink-3 hover:text-accent inline-flex items-center gap-0.5 min-w-0 max-w-[14rem]", "aria-label": `Open ${fieldLabel(p)}: ${lbl}` }, h("span", { class: "truncate" }, lbl), icon("external", "w-3 h-3 shrink-0")));
      }
      controls.set(p.name, { p, ctl, fr, initial: ctl.get() });
      grid.append(fr.el);
    }

    const sections = [section("Details", grid)];
    if (moreGrid.children.length) sections.push(h("details", { class: "card group" },
      h("summary", { class: "list-none cursor-pointer select-none px-4 sm:px-5 h-11 flex items-center gap-1.5 text-2xs uppercase tracking-wide font-semibold text-ink-3 hover:text-ink" },
        icon("chevronRight", "w-3 h-3 transition-transform group-open:rotate-90"), "More fields", h("span", { class: "font-normal" }, `(${moreGrid.children.length} empty)`)),
      moreGrid));
    // Custom fields (extra)
    if (!hidden.has("extra") && "extra" in res.props) {
      const extra = row.extra || {};
      const cgrid = h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-x-5 gap-y-4" });
      const canEditExtra = editable && !roFields.has("extra") && "extra" in res.input;
      for (const def of customDefs) {
        const { p, ctl } = customFieldInput(def, extra[def.key] ?? null, { disabled: !canEditExtra, onChange: markDirty });
        const fr = fieldRow(p, ctl, { label: def.label || humanize(def.key), help: def.help, required: def.required, lockReason: canEditExtra ? null : "You can't edit this record." });
        extraControls.set(def.key, { def, ctl, fr, initial: ctl.get() });
        cgrid.append(fr.el);
      }
      const undeclared = Object.keys(extra).filter((k) => !customDefs.some((d) => d.key === k));
      for (const k of undeclared) cgrid.append(readOnlyRow({ name: k, type: "json" }, ["Not declared in core.custom_fields.", "Undeclared"], extra[k]));
      if (customDefs.length || undeclared.length) sections.push(section("Custom fields", cgrid, h("span", { class: "text-2xs text-ink-3 font-normal normal-case tracking-normal" }, "stored in extra")));
    }
    if (computed.length) sections.push(collapsible("Computed & action-controlled", computed.map((p) => readOnlyRow(p, lockFor(p) || [p.description, "Read-only"])), true));
    sections.push(collapsible("System", system.map((p) => readOnlyRow(p, [p.description, "System"])), false));
    form.replaceChildren(...sections);
  }

  const helpFor = helpText;

  function readOnlyRow(p, lock, value) {
    const shown = value !== undefined ? jsonView(value) : renderValue(res, p, row, { full: true, relative: false });
    return h("div", { class: "min-w-0" + (["longtext", "json"].includes(fieldKind(p)) ? " sm:col-span-2" : ""), dataset: { field: p.name } },
      h("div", { class: "label flex items-center gap-1.5" }, h("span", {}, fieldLabel(p)), h("span", { class: "flex-1" }),
        lock ? h("span", { class: "inline-flex items-center gap-1 text-2xs text-ink-3 font-normal cursor-help", title: lock[0] || "" }, icon("lock", "w-3 h-3"), lock[1]) : null),
      h("div", { class: "min-h-8 flex items-center text-sm text-ink py-1 px-2.5 rounded-md bg-subtle/70 border border-transparent break-words min-w-0 overflow-hidden" }, shown),
      p.changedBy === "action" && p.description ? h("p", { class: "mt-1 text-2xs text-ink-3 flex items-start gap-1" }, icon("bolt", "w-3 h-3 mt-0.5"), p.description) : null);
  }

  function section(title, body, extraHead) {
    return h("section", { class: "card p-4 sm:p-5" },
      h("h2", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 mb-3 flex items-center gap-2" }, title, extraHead || null), body);
  }
  function collapsible(title, rows, open) {
    return h("details", { class: "card group", open },
      h("summary", { class: "list-none cursor-pointer select-none px-4 sm:px-5 h-11 flex items-center gap-1.5 text-2xs uppercase tracking-wide font-semibold text-ink-3 hover:text-ink" },
        icon("chevronRight", "w-3 h-3 transition-transform group-open:rotate-90"), title, h("span", { class: "text-ink-3 font-normal" }, `(${rows.length})`)),
      h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-x-5 gap-y-4 px-4 sm:px-5 pb-5" }, rows));
  }

  function markDirty() {
    const dirty = [...controls.values()].some((c) => JSON.stringify(c.ctl.get() ?? null) !== JSON.stringify(c.initial ?? null))
      || [...extraControls.values()].some((c) => JSON.stringify(c.ctl.get() ?? null) !== JSON.stringify(c.initial ?? null));
    saveBar.hidden = !dirty;
  }

  let saving = false;
  async function save() {
    if (saving) return;
    const body = {}; let bad = false;
    for (const [n, c] of controls) {
      const v = c.ctl.get();
      if (v === undefined) { bad = true; continue; }
      if (JSON.stringify(v ?? null) !== JSON.stringify(c.initial ?? null)) body[n] = v;
    }
    const extra = {};
    for (const [k, c] of extraControls) {
      const v = c.ctl.get();
      if (v === undefined) { bad = true; continue; }
      if (JSON.stringify(v ?? null) !== JSON.stringify(c.initial ?? null)) extra[k] = v === "" ? null : v;
    }
    if (bad) return;
    if (Object.keys(extra).length) body.extra = extra;
    if (!Object.keys(body).length) { saveBar.hidden = true; return; }
    saving = true;
    try {
      await patch(`${res.path}/${id}`, body);
      toast("Saved");
      await refresh();
    } catch (e) {
      const c = errorControl(e);
      if (c) {
        c.ctl.setError(e.hint ? `${e.detail} — ${e.hint}` : e.detail);
        c.fr.el.closest("details")?.setAttribute("open", "");
        c.ctl.focus();
      } else reportError(e, "Could not save");
    } finally { saving = false; }
  }
  /** The control a problem+json points at: `field` (column or extra.key), or the key named in a custom-field error. */
  function errorControl(e) {
    if (!e || e.name === "AbortError") return null;
    let f = e.field || "";
    if (!f && /custom_(value|field)/.test(e.code || "")) f = /\.extra\.([A-Za-z0-9_]+)/.exec(e.detail || "")?.[1] || "";
    f = f.replace(/^extra\./, "");
    return controls.get(f) || extraControls.get(f) || null;
  }

  async function remove() {
    if (res.soft) {
      try {
        await del(`${res.path}/${id}`);
        const name = label();
        navigate(listHref(res));
        toast(`“${name}” moved to trash`, { action: { label: "Undo", run: async () => {
          try { await post(`${res.path}/${id}/restore`, {}); toast(`“${name}” restored`); navigate(recordHref(res, id)); } catch (e) { reportError(e, "Could not restore"); }
        } } });
      } catch (e) { reportError(e, "Could not delete"); }
      return;
    }
    const ok = await confirmDialog({ title: `Delete this ${singularTitle(res).toLowerCase()}?`, message: `“${label()}” will be permanently deleted. This can't be undone.`, confirmLabel: "Delete", danger: true });
    if (!ok) return;
    try { await del(`${res.path}/${id}`); toast("Deleted"); navigate(listHref(res)); } catch (e) { reportError(e, "Could not delete"); }
  }
  async function restore() {
    try { await post(`${res.path}/${id}/restore`, {}); toast("Restored"); await refresh(); } catch (e) { reportError(e, "Could not restore"); }
  }

  async function refresh() {
    try { await fetchRow(); } catch (e) { return reportError(e, "Could not reload"); }
    drawHeader(); drawFields(); drawChildren(); timeline.reload(); workflow.reload(); scanBoxes.forEach((b) => b.update());
  }
  // after a scan: the record and its lines, without touching fields being edited or the scan box's focus
  async function refreshAfterScan() {
    try { await fetchRow(); } catch { return; }
    drawHeader(); if (saveBar.hidden) drawFields(); drawChildren(); timeline.reload(); scanBoxes.forEach((b) => b.update());
  }

  // ------------------------------------------------------------ scanning
  // Each scan action (inventory.transfer_scan, inventory.count_scan ...) gets a box: a USB or Bluetooth scanner types
  // into it and presses Enter, the camera button reads codes one after another, and every code goes to the action.
  // What a code means, and whether it belongs here, is the database's answer; the box shows it and beeps.
  function scanBox(a) {
    const qtyParam = "quantity" in a.params;
    const input = h("input", { class: "input h-11 flex-1 min-w-0 text-base sm:text-sm", placeholder: "Scan or type a code", autocomplete: "off", enterkeyhint: "go",
      "aria-label": `${shortActionLabel(a)}: code`, onkeydown: (e) => { if (e.key === "Enter") { e.preventDefault(); go(); } } });
    const qty = qtyParam ? h("input", { class: "input h-11 w-16 text-center tabular-nums", type: "number", value: 1, step: "any", inputmode: "decimal", "aria-label": "Quantity per scan", title: "Quantity per scan" }) : null;
    const log = h("ul", { class: "space-y-1", "aria-live": "polite" });
    const entries = [];
    const draw = () => log.replaceChildren(...entries.slice(0, 5).map((x, i) => h("li", { class: `flex items-start gap-2 text-sm rounded-lg px-3 py-2 ${x.ok ? "bg-emerald-50 dark:bg-emerald-500/10 text-emerald-800 dark:text-emerald-200" : "bg-rose-50 dark:bg-rose-500/10 text-rose-800 dark:text-rose-200"} ${i ? "opacity-70" : ""}` },
      icon(x.ok ? "check" : "alert", "w-4 h-4 mt-0.5 shrink-0"),
      h("div", { class: "min-w-0" }, h("div", { class: "font-medium break-words" }, x.message), x.hint ? h("div", { class: "text-xs opacity-80" }, x.hint) : null),
      h("span", { class: "ml-auto text-2xs opacity-60 font-mono shrink-0" }, x.code))));
    async function submit(code) {
      const args = { [a.idParam]: row.id, code };
      if (qty) args.quantity = Number(qty.value) || 1;
      try {
        const r = await callAction(a.domain, a.name, args);
        const entry = { ok: true, code, message: r?.message || "Scanned", quantity: r?.done ?? r?.counted ?? null };
        entries.unshift(entry); draw(); refreshAfterScan();
        // on the camera screen, − / + change the quantity of what was just scanned (the action takes a quantity)
        if (qtyParam) entry.adjust = async (d) => {
          try {
            const x = await callAction(a.domain, a.name, { [a.idParam]: row.id, code, quantity: d });
            entries.unshift({ ok: true, code, message: x?.message || "Changed" }); draw(); refreshAfterScan();
            return { ok: true, message: x?.message || "Changed", quantity: x?.done ?? x?.counted ?? null };
          } catch (e) { return { ok: false, message: e.detail || e.message }; }
        };
        return entry;
      } catch (e) {
        const entry = { ok: false, code, message: e.detail || e.message, hint: e.hint };
        entries.unshift(entry); draw();
        return entry;
      }
    }
    async function go() {
      const code = input.value.trim(); if (!code) return;
      input.value = "";
      const r = await submit(code); feedback(r.ok); input.focus();
    }
    const el = h("section", { class: "card p-4 space-y-3 border-accent/30" },
      h("div", { class: "flex items-start gap-3" },
        h("span", { class: "grid place-items-center w-9 h-9 rounded-lg bg-accent-soft text-accent shrink-0" }, icon("barcode", "w-5 h-5")),
        h("div", { class: "min-w-0" }, h("h2", { class: "text-sm font-semibold text-ink" }, a.summary), h("p", { class: "text-xs text-ink-3" }, "A barcode scanner types into the box; the camera reads codes one after another."))),
      h("div", { class: "flex gap-2" }, input, qty,
        cameraAvailable() ? h("button", { type: "button", class: "btn h-11 px-3", "aria-label": "Scan with the camera", title: "Scan with the camera",
          onclick: () => openScanner({ title: shortActionLabel(a), hint: label(), keepOpen: true, onCode: submit }) }, icon("camera", "w-5 h-5"), h("span", { class: "hidden sm:inline" }, "Camera")) : null,
        h("button", { type: "button", class: "btn btn-primary h-11", onclick: go }, "Add")),
      log);
    return { el, update() { el.hidden = !!row.deleted_at || !fitsState(a, row); } };
  }
  const scanBoxes = scanActions.map(scanBox);
  scanBoxes.forEach((b) => b.update());

  // ------------------------------------------------------------ related rows
  const related = h("div", { class: "space-y-4" });
  function drawChildren() {
    related.replaceChildren(...childrenOf(res).map(({ res: c, fk }) => relatedTable(c, fk, row, label())));
  }

  // ------------------------------------------------------------ layout
  // The workflow panel's actions may change the record (an approval creates the invoice): a change there reloads everything;
  // refresh() in turn reloads the panel, so the two stay in step without a second round trip.
  const workflow = workflowPanel(res, id, { onChange: () => refresh() });
  const timeline = timelinePanel(res, id, { onTaskDone: () => refresh() });
  const media = galleries(res, id);   // the entity's attachment slots (a product's images ...), from core.attachment_slot
  drawHeader(); drawFields(); drawChildren();
  const onKey = (e) => { if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "s" && !saveBar.hidden) { e.preventDefault(); save(); } };
  document.addEventListener("keydown", onKey);
  main.addEventListener("view:leave", () => { timeline.dispose(); workflow.dispose(); media.dispose(); }, { once: true });
  main.addEventListener("view:leave", () => document.removeEventListener("keydown", onKey), { once: true });

  clear(main).append(h("div", { class: "animate-fade-in" }, header,
    h("div", { class: "grid grid-cols-1 xl:grid-cols-[minmax(0,1fr)_400px] gap-5 px-4 sm:px-6 py-5" },
      h("div", { class: "min-w-0 space-y-4" }, ...scanBoxes.map((b) => b.el), form, media.el, related, saveBar),
      h("aside", { class: "min-w-0 xl:sticky xl:top-[72px] xl:self-start space-y-4" }, workflow.el, timeline.el))));
}

/** Label rows for ids of one target resource, fetched in one query: Map(id -> row). Unreadable target -> empty map. */
export async function labelRows(target, ids) {
  if (!target?.props.id || !ids.length) return new Map();
  const tHidden = hiddenFields(target.entity);
  const fields = [...new Set(["id", target.labelField, "code", "email"].filter((f) => f in target.props && !tHidden.has(f)))];
  try {
    const page = await get(target.path, { filter: { id: { in: ids } }, fields: fields.join(","), limit: ids.length });
    return new Map(page.data.map((r) => [r.id, r]));
  } catch { return new Map(); /* target not readable */ }
}

/** A cross link to a record labeled with its row, or plain text when the target can't be opened (never a dead link). */
function refLink(entity, id, labelRow, fallback = `#${id}`) {
  const target = spec.byEntity.get(entity);
  const label = labelRow ? labelOf(target, labelRow) : fallback;
  const href = labelRow ? recordHref(target, id) : null;
  return href ? h("a", { href, class: "hover:text-accent hover:underline underline-offset-2" }, label) : label;
}

/** expand= takes at most 10 columns: look up labels of the remaining references in one query per target. */
async function resolveRefs(res, row, hidden) {
  const byTarget = new Map();
  for (const p of Object.values(res.props)) {
    if (!p.ref || hidden.has(p.name) || row[p.name] == null || row[expandKey(res, p.name)]) continue;
    const target = spec.byEntity.get(p.ref);
    if (!target?.props.id) continue;
    if (!byTarget.has(target)) byTarget.set(target, []);
    byTarget.get(target).push(p.name);
  }
  await Promise.all([...byTarget].map(async ([target, cols]) => {
    const found = await labelRows(target, [...new Set(cols.map((c) => row[c]))]);
    for (const c of cols) if (found.has(row[c])) row[expandKey(res, c)] = found.get(row[c]);
  }));
}

// Light state hints so the header promotes the next sensible step; every action stays in the "More" menu.
const DONE_STATES = new Set(["confirmed", "posted", "done", "cancelled", "won", "lost", "paid", "validated"]);
function fitsState(a, row) {
  // the action declares the states it applies to (x-when, from its SQL comment): trust that over any guess
  if (a.when) return Object.entries(a.when).every(([col, vals]) => !(col in row) || row[col] === null || vals.includes(String(row[col])));
  const st = row.state ?? row.status;
  if (!st) return true;
  if (/(confirm|post|validate|won|done|send|convert)$/.test(a.name)) return !DONE_STATES.has(st);
  if (/create_invoice|create_bill|register_payment/.test(a.name)) return ["confirmed", "posted", "done"].includes(st) && row.payment_status !== "paid";
  return true;
}

function relatedTable(c, fk, parentRow, parentLabel) {
  const hidden = hiddenFields(c.entity);
  const cols = defaultColumns(c).filter((x) => x !== fk && !hidden.has(x)).slice(0, 5);
  const body = h("div", { class: "overflow-x-auto scroll-thin" }, h("div", { class: "p-4 space-y-2" }, h("div", { class: "skeleton h-4" }), h("div", { class: "skeleton h-4" })));
  const countEl = h("span", { class: "text-ink-3 font-normal tabular-nums" });
  const viewAll = h("a", { class: "btn btn-ghost btn-sm", href: listHref(c, { f: JSON.stringify([{ field: fk, op: "eq", value: parentRow.id, label: parentLabel }]) }) }, "View all");
  const canAdd = c.canCreate && canWrite(c.schema) && c.input[fk];
  const addBtn = canAdd ? h("button", { class: "btn btn-sm", onclick: () => openCreateModal(c, { presets: { [fk]: parentRow.id }, presetLabels: { [fk]: parentLabel }, navigateTo: false, onCreated: load }) }, icon("plus", "w-3.5 h-3.5"), "Add") : null;
  const el = h("section", { class: "card overflow-hidden" },
    h("div", { class: "flex items-center gap-2 px-4 sm:px-5 h-11 border-b border-line" },
      h("h2", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 flex-1 flex gap-1.5" }, c.title, countEl),
      viewAll, addBtn),
    body);
  async function load() {
    const fkCols = cols.filter((x) => c.props[x]?.ref && spec.byEntity.get(c.props[x].ref)?.props.id);
    const needsCurrency = cols.some((x) => fieldKind(c.props[x]) === "money") && c.props.currency_id && !hidden.has("currency_id");
    try {
      const page = await get(c.path, { [fk]: parentRow.id, limit: 10, count: "true", order: c.props.sequence ? "sequence" : "-id",
        fields: [...new Set(["id", ...cols, ...(needsCurrency ? ["currency_id"] : [])])].join(","), expand: [...new Set([...fkCols, ...(needsCurrency ? ["currency_id"] : [])])].join(",") || undefined });
      countEl.textContent = page.total ? `(${page.total})` : "";
      if (!page.data.length) { body.replaceChildren(h("p", { class: "px-5 py-6 text-sm text-ink-3 text-center" }, `No ${c.title.toLowerCase()} yet.`)); return; }
      body.replaceChildren(h("table", { class: "tbl" },
        h("thead", {}, h("tr", {}, cols.map((x) => h("th", { scope: "col", class: ["money", "number", "int"].includes(fieldKind(c.props[x])) ? "text-right" : "" }, fieldLabel(c.props[x]))))),
        h("tbody", {}, page.data.map((r) => {
          const href = recordHref(c, r.id);
          return h("tr", { tabindex: "0", onclick: () => href && navigate(href), onkeydown: (e) => { if (e.key === "Enter" && href) navigate(href); } },
            cols.map((x, i) => h("td", { class: (["money", "number", "int"].includes(fieldKind(c.props[x])) ? "text-right " : "") + (i === 0 ? "text-ink font-medium" : "text-ink-2") }, renderValue(c, c.props[x], r, { emptyText: "" }))));
        }))));
    } catch (e) {
      body.replaceChildren(h("p", { class: "px-5 py-6 text-sm text-ink-3 text-center" }, e.status === 403 ? "Your roles don't allow viewing these." : e.detail || e.message));
    }
  }
  load();
  return el;
}

// ---------------------------------------------------------------- timeline
function timelinePanel(res, id, { onTaskDone } = {}) {
  const tabs = [["messages", "Messages", "message"], ["activities", "Activities", "clock"], ["attachments", "Attachments", "paperclip"], ["history", "History", "history"]];
  let current = "messages";
  const panel = h("div", { class: "p-4", role: "tabpanel" });
  const tabBar = h("div", { class: "flex gap-1 px-3 border-b border-line min-w-0 overflow-hidden", role: "tablist", "aria-label": "Timeline" });
  function drawTabs() {
    tabBar.replaceChildren(...tabs.map(([k, l, ic]) => h("button", { class: "tab inline-flex items-center justify-center gap-1.5 shrink-0", role: "tab", "aria-selected": k === current ? "true" : "false", id: `tab-${k}`,
      // icons only, the active tab also shows its name: all four fit the side column without scrolling
      title: l, "aria-label": l,
      tabindex: k === current ? "0" : "-1",
      onclick: () => { current = k; drawTabs(); load(); },
      onkeydown: (e) => {
        const i = tabs.findIndex((t) => t[0] === current);
        if (e.key === "ArrowRight" || e.key === "ArrowLeft") { current = tabs[(i + (e.key === "ArrowRight" ? 1 : tabs.length - 1)) % tabs.length][0]; drawTabs(); load(); tabBar.querySelector('[aria-selected="true"]').focus(); }
      } }, icon(ic, "w-4 h-4"), k === current ? h("span", { "aria-hidden": "true" }, l) : null)));
    panel.setAttribute("aria-labelledby", `tab-${current}`);
  }
  drawTabs();
  const el = h("div", { class: "card overflow-hidden" }, tabBar, panel);
  // Each tab load gets a generation number: a slow response for a tab the user already left is dropped.
  let gen = 0, disposed = false, draft = "";
  const load = () => { gen++; return ({ messages, activities, attachments, history }[current])(); };
  const stale = (my) => disposed || my !== gen;

  /** Planned and past activities on the record; workflow tasks open their step, plain ones can be marked done. */
  async function activities() {
    const my = gen;
    panel.replaceChildren(h("div", { class: "skeleton h-12" }));
    try {
      const [page, tasks] = await Promise.all([
        get("/comms/activities", { entity: res.entity, entity_id: id, order: "-id", limit: 50, expand: "owner_id,type_id" }),
        get("/core/workflow_tasks", { entity: res.entity, entity_id: id, limit: 100 }).then((r) => r.data).catch(() => []),
      ]);
      if (stale(my)) return;
      const byActivity = new Map(tasks.map((t) => [t.activity_id, t]));
      const rows = [...page.data].sort((a, b) => (a.state === "planned" ? 0 : 1) - (b.state === "planned" ? 0 : 1) || String(a.due_on).localeCompare(String(b.due_on)));
      if (!rows.length) { panel.replaceChildren(h("p", { class: "text-sm text-ink-3 text-center py-6" }, "No activities on this record.")); return; }
      const todayIso = new Date().toISOString().slice(0, 10);
      const me = state.me?.user?.id;
      panel.replaceChildren(h("ul", { class: "divide-y divide-line -my-2" }, rows.map((a) => {
        const task = byActivity.get(a.id);
        const planned = a.state === "planned";
        const overdue = planned && a.due_on < todayIso;
        const who = a.owner ? labelOf(spec.byEntity.get("core.app_user"), a.owner) : null;
        const doneBtn = planned && !task && (a.owner_id === me || canWrite(res.schema)) ? h("button", { class: "btn btn-sm", onclick: async (e) => {
          e.currentTarget.disabled = true;
          try { await post("/comms/actions/activity_done", { activity_id: a.id }); toast("Activity done"); load(); }
          catch (err) { e.currentTarget.disabled = false; reportError(err, "Could not complete"); }
        } }, icon("check", "w-3.5 h-3.5"), "Done") : null;
        const openBtn = planned && task ? h("button", { class: "btn btn-sm btn-primary", onclick: () => taskDialog(task, { onDone: () => { load(); onTaskDone?.(); } }) }, "Open step") : null;
        return h("li", { class: "flex items-start gap-2.5 py-2.5 " + (planned ? "" : "opacity-70") },
          h("span", { class: "mt-0.5 w-7 h-7 rounded-md grid place-items-center shrink-0 " + (task ? "bg-accent-soft text-accent" : "bg-subtle text-ink-3") }, icon(task ? "workflow" : a.type?.category === "approval" ? "userCheck" : "clock", "w-3.5 h-3.5")),
          h("div", { class: "flex-1 min-w-0" },
            h("p", { class: "text-sm " + (planned ? "text-ink" : "text-ink-2 line-through decoration-ink-3/50") }, a.summary || a.type?.name || "Activity"),
            h("p", { class: "text-2xs text-ink-3 flex flex-wrap items-center gap-x-2 gap-y-0.5 mt-0.5" },
              task ? h("span", { class: "badge badge-blue" }, "Workflow") : a.type?.name ? h("span", {}, a.type.name) : null,
              who ? h("span", {}, a.owner_id === me ? "you" : who) : null,
              a.due_on ? h("span", { class: overdue ? "text-rose-600 dark:text-rose-400 font-medium" : "" }, `${overdue ? "overdue since" : planned ? "due" : "was due"} ${fmtDate(a.due_on)}`) : null,
              !planned ? badge(a.state) : null,
              a.feedback ? h("span", { class: "truncate max-w-[16rem]", title: a.feedback }, `“${a.feedback}”`) : null)),
          openBtn || doneBtn);
      })));
    } catch (e) {
      if (stale(my) || e.status === 401 || e.name === "AbortError") return;
      panel.replaceChildren(h("p", { class: "text-sm text-ink-3 text-center py-6" }, e.status === 403 ? "Your roles don't allow reading activities here." : problemText(e)));
    }
  }

  async function messages() {
    const text = h("textarea", { class: "input", rows: 3, placeholder: "Write a comment…", "aria-label": "Message", value: draft });
    let kind = "comment";
    const seg = h("div", { class: "seg", role: "group", "aria-label": "Message kind" });
    const drawSeg = () => seg.replaceChildren(
      h("button", { type: "button", "aria-pressed": kind === "comment" ? "true" : "false", onclick: () => { kind = "comment"; text.placeholder = "Write a comment… (visible to followers)"; drawSeg(); } }, "Comment"),
      h("button", { type: "button", "aria-pressed": kind === "note" ? "true" : "false", onclick: () => { kind = "note"; text.placeholder = "Log an internal note…"; drawSeg(); } }, "Note"));
    drawSeg();
    const err = h("p", { class: "field-error", hidden: true });
    const postBtn = h("button", { type: "submit", class: "btn btn-primary btn-sm" }, "Post");
    const list = h("ol", { class: "space-y-4 mt-4" }, h("li", { class: "skeleton h-12" }));
    panel.replaceChildren(isShowroom() ? h("p", { class: "text-xs text-ink-3 rounded-md bg-subtle px-3 py-2" },
      "Comments are off in the read-only showroom. ", h("a", { href: "/app/setup", class: "text-accent hover:underline" }, "Create your own company"), " to try them.") :
    h("form", { class: "space-y-2", onsubmit: async (e) => {
      e.preventDefault();
      const body = text.value.trim();
      if (!body) { err.hidden = false; err.replaceChildren(icon("alert", "w-3.5 h-3.5 mt-px"), "Write something first."); text.focus(); return; }
      postBtn.disabled = true;
      try {
        await post("/comms/actions/post_message", { entity: res.entity, entity_id: Number(id), body, kind });
        text.value = ""; draft = ""; err.hidden = true;
        toast(kind === "note" ? "Note logged" : "Comment posted");
        drawList();
      } catch (e2) {
        if (e2.status === 403) { err.hidden = false; err.replaceChildren(icon("alert", "w-3.5 h-3.5 mt-px"), "Your roles don't allow posting here."); }
        else reportError(e2, "Could not post");
      } finally { postBtn.disabled = false; }
    } }, text, err, h("div", { class: "flex items-center justify-between" }, seg, postBtn)), list);
    text.addEventListener("keydown", (e) => { if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) { e.preventDefault(); postBtn.click(); } });
    text.addEventListener("input", () => { err.hidden = true; draft = text.value; });

    async function drawList() {
      try {
        const page = await get("/comms/messages", { entity: res.entity, entity_id: id, order: "-sent_at", limit: 50, expand: "author_id" });
        if (!page.data.length) { list.replaceChildren(h("li", { class: "text-sm text-ink-3 text-center py-6" }, "No messages yet.")); return; }
        list.replaceChildren(...page.data.map((m) => {
          const who = m.author?.name || m.author_email || (m.kind === "system" || m.kind === "notification" ? "System" : "Someone");
          const note = m.kind === "note";
          const authorHref = m.author && m.author_id ? recordHref("core.party", m.author_id) : null;
          return h("li", { class: "flex gap-2.5" }, avatar(who, "w-7 h-7 text-2xs"),
            h("div", { class: "min-w-0 flex-1" },
              h("div", { class: "flex items-center gap-1.5 flex-wrap" },
                h("span", { class: "text-sm font-medium" }, authorHref ? h("a", { href: authorHref, class: "hover:text-accent hover:underline underline-offset-2" }, who) : who),
                note ? h("span", { class: "badge badge-amber" }, "Note") : m.kind !== "comment" ? h("span", { class: "badge badge-gray" }, humanizeValue(m.kind)) : null,
                h("time", { class: "text-2xs text-ink-3", datetime: m.sent_at, title: fmtDateTime(m.sent_at) }, fmtRelative(m.sent_at))),
              m.subject ? h("p", { class: "text-sm font-medium mt-0.5" }, m.subject) : null,
              messageBody(m, note)));
        }));
      } catch (e) {
        if (e.status === 401 || e.name === "AbortError") return;
        list.replaceChildren(h("li", { class: "text-sm text-ink-3 text-center py-6" }, e.status === 403 ? "Your roles don't allow reading messages here." : problemText(e)));
      }
    }
    drawList();
  }

  async function attachments() {
    const file = h("input", { type: "file", class: "sr-only", id: "att-file" });
    const list = h("ul", { class: "divide-y divide-line" }, h("li", { class: "skeleton h-10" }));
    const upload = h("label", { for: "att-file", class: "btn btn-sm cursor-pointer" }, icon("upload", "w-3.5 h-3.5"), "Upload file");
    panel.replaceChildren(h("div", { class: "flex items-center justify-between mb-3" }, h("p", { class: "text-xs text-ink-3" }, "Files attached to this record"), upload, file), list);
    file.addEventListener("change", async () => {
      const f = file.files[0];
      if (!f) return;
      if (f.size > 20 * 1024 * 1024) { toast("Files must be under 20 MB", { kind: "error" }); return; }
      upload.classList.add("opacity-50", "pointer-events-none"); file.disabled = true;
      let att = null;
      try {
        // content "" (empty bytes) satisfies the row's "content or storage_url" check until the PUT stores the real bytes.
        att = await post("/core/attachments", { name: f.name, mime_type: f.type || "application/octet-stream", entity: res.entity, entity_id: Number(id), content: "" });
        await api("PUT", `/core/attachments/${att.id}/content`, { raw: await f.arrayBuffer(), contentType: "application/octet-stream" });
        toast(`${f.name} uploaded`);
        drawList();
      } catch (e) {
        // Don't leave an attachment row without content behind.
        if (att?.id) del(`/core/attachments/${att.id}`, { permanent: "true" }).catch(() => {});
        reportError(e, "Upload failed");
      } finally {
        upload.classList.remove("opacity-50", "pointer-events-none"); file.disabled = false;
        file.value = "";
      }
    });
    async function drawList() {
      try {
        const page = await get("/core/attachments", { entity: res.entity, entity_id: id, order: "-created_at", limit: 50, fields: "id,name,mime_type,size_bytes,created_at,storage_url" });
        if (!page.data.length) { list.replaceChildren(h("li", { class: "text-sm text-ink-3 text-center py-6" }, "No attachments.")); return; }
        list.replaceChildren(...page.data.map((a) => h("li", { class: "flex items-center gap-2.5 py-2" },
          h("span", { class: "w-8 h-8 rounded-md bg-subtle grid place-items-center text-ink-3" }, icon("paperclip")),
          h("div", { class: "flex-1 min-w-0" }, h("p", { class: "text-sm truncate" }, a.name), h("p", { class: "text-2xs text-ink-3" }, [fmtBytes(a.size_bytes), a.mime_type, fmtRelative(a.created_at)].filter(Boolean).join(" · "))),
          scannable(a) ? h("button", { class: "btn btn-ghost btn-sm whitespace-nowrap", title: "Read this image into a draft record with the assistant",
            onclick: () => extractWithAI(a) }, icon("sparkles", "w-3.5 h-3.5"), "Extract with AI") : null,
          h("button", { class: "btn btn-ghost btn-icon btn-sm", "aria-label": `Download ${a.name}`, onclick: () => download(a) }, icon("download")))));
      } catch (e) {
        if (e.status === 401 || e.name === "AbortError") return;
        list.replaceChildren(h("li", { class: "text-sm text-ink-3 text-center py-6" }, e.status === 403 ? "Your roles don't allow reading attachments here." : problemText(e)));
      }
    }
    drawList();
  }

  /** Image attachments whose bytes live in the row (not in external storage) can go to the assistant. */
  const scannable = (a) => /^image\/(png|jpe?g|webp|gif)$/.test(a.mime_type || "") && !a.storage_url
    && a.size_bytes > 0 && a.size_bytes <= 6 * 1024 * 1024;

  /** Download the bytes and hand them to the assistant panel, staged exactly like a manual upload. */
  async function extractWithAI(a) {
    try {
      const blob = await api("GET", `/core/attachments/${a.id}/content`, { blob: true });
      const dataUrl = await new Promise((resolve, reject) => {
        const r = new FileReader();
        r.onload = () => resolve(r.result);
        r.onerror = () => reject(new Error("could not read the file"));
        r.readAsDataURL(new Blob([blob], { type: a.mime_type }));
      });
      stageImage({ dataUrl, name: a.name, size: a.size_bytes });
      openAssistant();
    } catch (e) {
      reportError(e, "Could not load the attachment");
    }
  }

  async function download(a) {
    try {
      const blob = await api("GET", `/core/attachments/${a.id}/content`, { blob: true });
      const url = URL.createObjectURL(new Blob([blob], { type: "application/octet-stream" }));
      const link = h("a", { href: url, download: a.name });
      document.body.append(link); link.click(); link.remove();
      setTimeout(() => URL.revokeObjectURL(url), 2000);
    } catch (e) {
      if (e.code === "stored_externally") toast("This file lives in external storage", { kind: "info", hint: e.hint });
      else reportError(e, "Download failed");
    }
  }

  async function history() {
    const my = gen;
    panel.replaceChildren(h("div", { class: "skeleton h-12" }));
    try {
      const page = await get("/core/audit_logs", { entity: res.entity, entity_id: id, order: "-at", limit: 50 });
      if (stale(my)) return;
      if (!page.data.length) { panel.replaceChildren(h("p", { class: "text-sm text-ink-3 text-center py-6" }, "No recorded changes.")); return; }
      const userIds = [...new Set(page.data.map((x) => x.user_id).filter(Boolean))];
      const hidden = hiddenFields(res.entity);
      // References inside change values, resolved to labels in one query per target entity.
      const refIds = new Map();   // entity -> Set(id)
      for (const log of page.data) for (const [k, v] of Object.entries(log.changes || {})) {
        const ref = res.props[k]?.ref;
        if (!ref || hidden.has(k)) continue;
        for (const x of Array.isArray(v) ? v : [v]) if (typeof x === "number") (refIds.get(ref) || refIds.set(ref, new Set()).get(ref)).add(x);
      }
      const [users, ...resolved] = await Promise.all([
        labelRows(spec.byEntity.get("core.app_user"), userIds),
        ...[...refIds].map(async ([e, ids]) => [e, await labelRows(spec.byEntity.get(e), [...ids])]),
      ]);
      if (stale(my)) return;
      const refRows = new Map(resolved);   // entity -> Map(id -> label row)
      panel.replaceChildren(h("ol", { class: "relative border-l border-line ml-2 space-y-4" }, page.data.map((log) => {
        const who = log.user_id ? refLink("core.app_user", log.user_id, users.get(log.user_id), "Someone") : "System";
        const changes = Object.entries(log.changes || {}).filter(([k]) => !hidden.has(k) && !["updated_at", "updated_by", "search_vector"].includes(k));
        const verb = { insert: "created this record", update: "changed", delete: "deleted this record" }[log.operation] || log.operation;
        return h("li", { class: "ml-4" },
          h("span", { class: "absolute -left-[5px] mt-1.5 w-2.5 h-2.5 rounded-full border-2 border-surface " + (log.operation === "insert" ? "bg-emerald-500" : log.operation === "delete" ? "bg-rose-500" : "bg-accent") }),
          h("p", { class: "text-sm" }, h("span", { class: "font-medium" }, who), " ", h("span", { class: "text-ink-2" }, verb),
            " ", h("time", { class: "text-2xs text-ink-3", datetime: log.at, title: fmtDateTime(log.at) }, fmtRelative(log.at))),
          changes.length && log.operation === "update" ? h("ul", { class: "mt-1.5 space-y-1" }, changes.map(([k, v]) => {
            const [o, n] = Array.isArray(v) ? v : [null, v];
            const p = res.props[k] || { name: k, type: "string" };
            const val = (x) => (p.ref && typeof x === "number" ? refLink(p.ref, x, refRows.get(p.ref)?.get(x)) : show(x));
            return h("li", { class: "text-xs flex flex-wrap items-center gap-1.5" },
              h("span", { class: "text-ink-3" }, fieldLabel(p)),
              h("span", { class: "px-1.5 py-0.5 rounded bg-rose-50 dark:bg-rose-500/10 text-rose-700 dark:text-rose-300 line-through decoration-rose-400/50 max-w-[150px] truncate" }, val(o)),
              icon("chevronRight", "w-3 h-3 text-ink-3"),
              h("span", { class: "px-1.5 py-0.5 rounded bg-emerald-50 dark:bg-emerald-500/10 text-emerald-700 dark:text-emerald-300 max-w-[150px] truncate" }, val(n)));
          })) : null);
      })));
    } catch (e) {
      if (stale(my) || e.status === 401 || e.name === "AbortError") return;
      panel.replaceChildren(h("p", { class: "text-sm text-ink-3 text-center py-6" }, e.status === 403 ? "Your roles don't allow reading the audit trail." : problemText(e)));
    }
  }
  load();
  return { el, reload: load, dispose: () => { disposed = true; gen++; } };
}

const problemText = (e) => (e.hint ? `${e.detail || e.message} — ${e.hint}` : e.detail || e.message);

function show(v) {
  if (v === null || v === undefined || v === "") return "empty";
  if (typeof v === "object") return JSON.stringify(v);
  return String(v);
}

/** Message body as DOM: plain text as a text node, HTML through the allowlist sanitizer (never innerHTML). */
function messageBody(m, note) {
  const tone = "mt-1 text-sm text-ink-2 break-words rounded-lg px-3 py-2 " + (note ? "bg-amber-50 dark:bg-amber-400/10" : "bg-subtle");
  if (m.body_format === "html") return h("div", { class: tone + " msg-html" }, sanitizeHtml(m.body));
  return h("div", { class: tone + " whitespace-pre-wrap" }, m.body ?? "");
}
