// Generic list view for any resource: columns, sort, search, filters, keyset paging, trash, create.
import { get, post, del, session } from "../api.js";
import { spec, humanize, isBaseField, recordHref, singularTitle } from "../spec.js";
import { state, hiddenFields, canRead, canWrite, prefs } from "../state.js";
import { fieldKind, renderValue, createInput, isStatusField, fieldLabel } from "../fields.js";
import { openCreateModal } from "../forms.js";
import { h, icon, clear, popover, closePopovers, toast, reportError, confirmDialog, emptyState, forbiddenState, debounce, humanizeValue } from "../ui.js";
import { navigate, setQuery } from "../router.js";
import { VIEWS, workspaceTitle } from "./shell.js";
import { bespokeFor, switchableView, viewSwitcher } from "./entity/index.js";
import { imageSlotOf, slotThumbs, openLightbox } from "../gallery.js";

const PRIORITY = ["state", "status", "payment_status", "type", "kind", "party_id", "email", "phone", "city", "project_id", "order_id", "owner_id", "expected_revenue", "gross_total", "balance_due", "sales_price", "gross_amount", "quantity", "date", "invoiced_on", "due_on", "ordered_at", "deadline_on", "deadline_at", "job_title", "department_id", "work_email", "code", "ref"];
const SKIP_DEFAULT = new Set(["extra", "company_id", "currency_rate", "sequence", "color", "active", "search_vector", "description", "note", "terms_note", "body"]);

export function defaultColumns(res) {
  const hidden = hiddenFields(res.entity);
  const props = res.props;
  const cols = [];
  if (res.labelField !== "id") cols.push(res.labelField);
  for (const n of PRIORITY) if (n in props && !hidden.has(n) && !cols.includes(n)) cols.push(n);
  for (const p of Object.values(props)) {
    if (cols.length >= 7) break;
    if (cols.includes(p.name) || hidden.has(p.name) || SKIP_DEFAULT.has(p.name) || isBaseField(p.name) || ["json", "array", "longtext"].includes(fieldKind(p))) continue;
    cols.push(p.name);
  }
  if (!cols.length) cols.push("id");
  const out = cols.slice(0, 7);
  // A user of several companies looking at all of them sees which company each row belongs to.
  if (state.companies.length > 1 && !session.companies.length && "company_id" in props && !hidden.has("company_id")) out.push("company_id");
  return out;
}

/** Operators a filter chip may use on a property: [[op, label]] (shared with the workflow designer's conditions). */
export function opsFor(p) {
  if (!p) return [["eq", "is"]];   // a filter from the URL on a column this resource doesn't have
  const kind = fieldKind(p);
  const nullOps = p.nullable ? [["is_null", "is empty"], ["not_null", "is not empty"]] : [];
  switch (kind) {
    case "text": case "longtext": return [["ilike", "contains"], ["eq", "is"], ["ne", "is not"], ...nullOps];
    case "enum": return [["eq", "is"], ["ne", "is not"], ...nullOps];
    case "bool": return [["eq", "is"]];
    case "fk": return [["eq", "is"], ["ne", "is not"], ...nullOps];
    case "date": case "datetime": return [["gte", "on or after"], ["lt", "before"], ...nullOps];
    case "int": case "number": case "money": return [["eq", "="], ["ne", "≠"], ["gt", ">"], ["gte", "≥"], ["lt", "<"], ["lte", "≤"], ...nullOps];
    case "array": return [["contains", "contains"]];
    default: return [["eq", "is"], ...nullOps];
  }
}

/** A chip {field, op, value} in the API's filter grammar. */
export function filterJson(f) {
  if (f.op === "is_null") return { [f.field]: { is_null: true } };
  if (f.op === "not_null") return { [f.field]: { is_null: false } };
  if (f.op === "ilike") return { [f.field]: { ilike: `%${f.value}%` } };
  if (f.op === "contains") return { [f.field]: { contains: [f.value] } };
  return { [f.field]: { [f.op]: f.value } };
}

/** The three texts of a chip: field label, operator label, value text ("" for emptiness tests). */
export function describeFilter(res, f) {
  const p = res.props[f.field];
  const opLabel = (opsFor(p).find((o) => o[0] === f.op) || [f.op, f.op === "in" ? "is any of" : f.op])[1];
  const val = ["is_null", "not_null"].includes(f.op) ? "" : f.label ?? (Array.isArray(f.value) ? f.value.map((v) => (p?.enum ? humanizeValue(v) : String(v))).join(", ")
    : p?.enum ? humanizeValue(f.value) : typeof f.value === "boolean" ? (f.value ? "Yes" : "No") : String(f.value));
  return { field: fieldLabel(p || { name: f.field }), op: opLabel, value: val };
}

export async function renderList(main, res, query) {
  // Workspace resources get a bespoke default view (views/entity/); the table stays one toggle away.
  if (canRead(res.schema)) {
    const bespoke = bespokeFor(res, query);
    if (bespoke) return bespoke.render(main, res, query);
  }
  const view = query.view && VIEWS[query.view] && VIEWS[query.view].res === res.key ? VIEWS[query.view] : null;
  const hidden = hiddenFields(res.entity);
  const colKey = `cols.${res.entity}${view ? ":" + query.view : ""}`;
  const st = {
    order: query.order || view?.order || (res.labelField !== "id" && res.props[res.labelField]?.type === "string" ? "" : "-id"),
    q: query.q || "",
    filters: safeParse(query.f, []),
    trash: query.trash === "only" ? "only" : "exclude",
    cursors: [], cursor: null, limit: 50,
    columns: (prefs.get(colKey, null) || defaultColumns(res)).filter((c) => c in res.props && !hidden.has(c)),
    total: null, rows: [], next: null, loading: false,
  };
  if (!st.columns.length) st.columns = defaultColumns(res);
  const title = view ? view.title : workspaceTitle(res);
  document.title = `${title} — SORlean`;
  const writable = res.canCreate && canWrite(res.schema);
  if (!canRead(res.schema)) {
    clear(main).append(h("div", { class: "px-4 sm:px-6 pt-5" }, h("h1", { class: "text-lg font-semibold tracking-tight" }, title)), forbiddenState(title.toLowerCase()));
    return;
  }

  // --- header & toolbar
  const countEl = h("span", { class: "text-sm text-ink-3 tabular-nums" });
  const header = h("div", { class: "flex flex-wrap items-start gap-3 px-4 sm:px-6 pt-5 pb-3" },
    h("div", { class: "flex-1 min-w-0" },
      h("div", { class: "flex items-baseline gap-2" }, h("h1", { class: "text-lg font-semibold tracking-tight truncate" }, title), countEl),
      h("p", { class: "text-sm text-ink-3 truncate max-w-3xl", title: view?.description || res.description }, view?.description || res.description)),
    h("div", { class: "flex items-center gap-2" },
      switchableView(res, query) ? viewSwitcher(res, query, "table") : null,
      writable ? h("button", { class: "btn btn-primary", onclick: () => openCreateModal(res) }, icon("plus"), `New ${singularTitle(res).toLowerCase()}`) : null));

  const searchInput = res.search ? h("input", { type: "search", class: "input pl-8 w-full sm:w-64", placeholder: `Search ${title.toLowerCase()}…`, value: st.q, "aria-label": "Search this list" }) : null;
  const chips = h("div", { class: "flex flex-wrap items-center gap-1.5" });
  const filterBtn = h("button", { class: "btn", "aria-haspopup": "dialog" }, icon("filter", "w-3.5 h-3.5"), "Filter");
  const colBtn = h("button", { class: "btn", "aria-haspopup": "dialog", "aria-label": "Choose columns" }, icon("columns", "w-3.5 h-3.5"), h("span", { class: "hidden sm:inline" }, "Columns"));
  const trashSeg = res.soft ? h("div", { class: "seg", role: "group", "aria-label": "Active or trash" },
    h("button", { type: "button", "aria-pressed": st.trash === "exclude" ? "true" : "false", onclick: () => setTrash("exclude") }, "Active"),
    h("button", { type: "button", "aria-pressed": st.trash === "only" ? "true" : "false", onclick: () => setTrash("only") }, icon("trash", "w-3 h-3 inline -mt-0.5 mr-1"), "Trash")) : null;
  const toolbar = h("div", { class: "flex flex-wrap items-center gap-2 px-4 sm:px-6 pb-3" },
    searchInput ? h("div", { class: "relative w-full sm:w-auto" }, h("span", { class: "absolute left-2.5 top-2 text-ink-3 pointer-events-none" }, icon("search", "w-4 h-4")), searchInput) : null,
    filterBtn, chips, h("span", { class: "flex-1" }), trashSeg, colBtn);

  const tableWrap = h("div", { class: "overflow-auto scroll-thin border-y border-line bg-surface" });
  const footer = h("div", { class: "flex items-center gap-2 px-4 sm:px-6 py-3 text-sm text-ink-3" });
  clear(main).append(h("div", { class: "animate-fade-in" }, header, toolbar, tableWrap, footer));

  // --- behaviour
  function syncUrl() {
    setQuery({ view: query.view, q: st.q || undefined, order: st.order || undefined, f: st.filters.length ? JSON.stringify(st.filters) : undefined, trash: st.trash === "only" ? "only" : undefined });
  }
  function setTrash(v) {
    st.trash = v; st.cursors = []; st.cursor = null;
    trashSeg.querySelectorAll("button").forEach((b, i) => b.setAttribute("aria-pressed", (i === 0) === (v === "exclude") ? "true" : "false"));
    syncUrl(); load();
  }
  searchInput?.addEventListener("input", debounce(() => { st.q = searchInput.value.trim(); st.cursors = []; st.cursor = null; syncUrl(); load(); }, 250));
  filterBtn.addEventListener("click", () => openFilterBuilder(filterBtn, res, (f) => { st.filters.push(f); st.cursors = []; st.cursor = null; drawChips(); syncUrl(); load(); }));
  colBtn.addEventListener("click", () => openColumnChooser(colBtn, res, st.columns, (cols) => { st.columns = cols; prefs.set(colKey, cols); load(); }, () => { prefs.set(colKey, undefined); st.columns = defaultColumns(res); load(); }));

  function drawChips() {
    chips.replaceChildren(...st.filters.map((f, i) => {
      const d = describeFilter(res, f);
      return h("span", { class: "chip" }, h("span", { class: "font-medium" }, d.field), h("span", { class: "text-ink-3" }, d.op), d.value ? h("span", {}, d.value) : null,
        h("button", { class: "ml-0.5 p-0.5 rounded hover:bg-accent/15", "aria-label": `Remove filter ${d.field}`, onclick: () => { st.filters.splice(i, 1); st.cursors = []; st.cursor = null; drawChips(); syncUrl(); load(); } }, icon("x", "w-3 h-3")));
    }));
    if (st.filters.length > 1) chips.append(h("button", { class: "text-xs text-ink-3 hover:text-ink underline-offset-2 hover:underline", onclick: () => { st.filters = []; st.cursors = []; st.cursor = null; drawChips(); syncUrl(); load(); } }, "Clear all"));
  }
  drawChips();

  let ctrl = null;
  async function load() {
    ctrl?.abort();
    const mine = ctrl = new AbortController();
    st.loading = true;
    tableWrap.setAttribute("aria-busy", "true");
    if (!st.rows.length) tableWrap.replaceChildren(skeleton(st.columns.length));
    else tableWrap.classList.add("opacity-60");
    const filters = [...(view?.filter ? [view.filter] : []), ...st.filters.map(filterJson)];
    const fkCols = st.columns.filter((c) => res.props[c]?.ref && spec.byEntity.get(res.props[c].ref)?.props.id);
    const needsCurrency = st.columns.some((c) => fieldKind(res.props[c]) === "money") && res.props.currency_id && !hidden.has("currency_id");
    const expand = [...new Set([...fkCols, ...(needsCurrency ? ["currency_id"] : [])])].slice(0, 10);
    const fields = [...new Set(["id", ...st.columns, ...(needsCurrency ? ["currency_id"] : []), ...(res.soft ? ["deleted_at"] : [])])].filter((c) => c in res.props && !hidden.has(c));
    try {
      const page = await get(res.path, {
        limit: st.limit, cursor: st.cursor || undefined, order: st.order || undefined, q: st.q || undefined,
        filter: filters.length ? (filters.length === 1 ? filters[0] : { and: filters }) : undefined,
        fields: fields.join(","), expand: expand.join(",") || undefined, count: "true",
        trash: res.soft ? st.trash : undefined,
      }, { signal: mine.signal });
      if (mine !== ctrl) return;   // a newer search/filter/page request superseded this one
      st.rows = page.data; st.next = page.next_cursor; st.total = page.total ?? null;
      drawTable(); drawFooter();
    } catch (e) {
      if (e.name === "AbortError" || mine !== ctrl || e.status === 401) return;
      st.rows = [];
      countEl.textContent = "";
      // 403 permission_denied: the user has no read access to this domain (the server used to answer with an empty list).
      if (e.status === 403) tableWrap.replaceChildren(forbiddenState(title.toLowerCase()));
      else if (e.code === "bad_cursor" && st.cursor) { st.cursors = []; st.cursor = null; queueMicrotask(load); }
      else {
        tableWrap.replaceChildren(emptyState({ icon: "alert", title: "Couldn't load this list", message: e.hint ? `${e.detail} — ${e.hint}` : e.detail || e.message,
          action: st.filters.length ? h("button", { class: "btn mt-4", onclick: () => { st.filters = []; st.cursors = []; st.cursor = null; drawChips(); syncUrl(); load(); } }, "Clear filters") : null }));
        if (e.field) toast(`Filter on “${humanize(e.field)}” isn't allowed`, { kind: "error", hint: e.detail });
      }
      footer.replaceChildren();
    } finally {
      if (mine === ctrl) {
        st.loading = false;
        tableWrap.removeAttribute("aria-busy");
        tableWrap.classList.remove("opacity-60");
      }
    }
  }

  function sortState(col) {
    const parts = (st.order || "").split(",").filter(Boolean);
    if (parts[0] === col) return "ascending";
    if (parts[0] === "-" + col) return "descending";
    return "none";
  }
  function toggleSort(col) {
    const s = sortState(col);
    st.order = s === "none" ? col : s === "ascending" ? "-" + col : "";
    st.cursors = []; st.cursor = null; syncUrl(); load();
  }

  // records with an image slot (a product's images, an employee's photo) get a thumbnail beside their name; it opens
  // the record's images in a lightbox. The slot comes from core.attachment_slot: no entity is named here.
  let thumbSlot = null, thumbs = { dispose() {} };
  imageSlotOf(res.entity).then((s) => { thumbSlot = s; if (s && st.rows.length) drawTable(); });
  function thumbButton(row) {
    const label = String(row[res.labelField] ?? "#" + row.id);
    return h("button", { type: "button", "data-thumb": row.id, disabled: true, "aria-label": `Images of ${label}`,
      class: "w-8 h-8 rounded-md bg-subtle border border-line overflow-hidden grid place-items-center text-ink-3 shrink-0 enabled:hover:ring-2 enabled:hover:ring-accent/40",
      onclick: (e) => { e.stopPropagation(); openLightbox(res.entity, row.id, thumbSlot, label); },
      onkeydown: (e) => e.stopPropagation() }, icon("image", "w-3.5 h-3.5 opacity-50"));
  }
  async function fillThumbs(tbody) {
    thumbs.dispose();
    const mine = thumbs = await slotThumbs(res.entity, thumbSlot, st.rows.map((r) => r.id));
    if (mine !== thumbs || !tbody.isConnected) return;
    for (const b of tbody.querySelectorAll("[data-thumb]")) {
      const t = mine.map.get(Number(b.dataset.thumb));
      if (t) { b.replaceChildren(h("img", { src: t.src, alt: "", class: "w-full h-full object-cover" })); b.disabled = false; }
      else b.setAttribute("aria-label", "No image");
    }
  }

  function drawTable() {
    const cols = st.columns;
    const trashMode = res.soft && st.trash === "only";
    if (!st.rows.length) {
      const filtered = st.q || st.filters.length;
      tableWrap.replaceChildren(emptyState({
        icon: trashMode ? "trash" : filtered ? "search" : "grid",
        title: trashMode ? "Trash is empty" : filtered ? "No matching rows" : `No ${title.toLowerCase()} yet`,
        message: trashMode ? "Deleted rows land here and can be restored." : filtered ? "Try another search or remove a filter." : writable ? "Create the first one." : "Nothing here that your roles let you see.",
        action: !trashMode && !filtered && writable ? h("button", { class: "btn btn-primary mt-4", onclick: () => openCreateModal(res) }, icon("plus"), `New ${singularTitle(res).toLowerCase()}`) : null,
      }));
      return;
    }
    const thead = h("thead", {}, h("tr", {},
      cols.map((c) => {
        const p = res.props[c];
        const s = sortState(c);
        const right = ["money", "number", "int"].includes(fieldKind(p)) && c !== "id";
        return h("th", { scope: "col", "aria-sort": s, class: right ? "text-right" : "" },
          h("button", { class: "inline-flex items-center gap-1 uppercase hover:text-ink " + (s !== "none" ? "text-ink" : ""), onclick: () => toggleSort(c), title: p.description },
            fieldLabel(p), s === "ascending" ? icon("arrowUp", "w-3 h-3") : s === "descending" ? icon("arrowDown", "w-3 h-3") : null));
      }),
      trashMode ? h("th", { scope: "col", class: "text-right" }, h("span", { class: "sr-only" }, "Actions")) : null));
    const tbody = h("tbody", {}, st.rows.map((row) => {
      const href = recordHref(res, row.id);
      const tr = h("tr", { tabindex: "0", "data-id": row.id, "aria-label": `Open ${row[res.labelField] ?? "#" + row.id}`,
        onclick: () => href && navigate(href),
        onkeydown: (e) => { if (e.key === "Enter" && href) navigate(href); if (e.key === "ArrowDown") tr.nextElementSibling?.focus(); if (e.key === "ArrowUp") tr.previousElementSibling?.focus(); } },
      cols.map((c, i) => {
        const p = res.props[c];
        const right = ["money", "number", "int"].includes(fieldKind(p)) && c !== "id";
        const value = renderValue(res, p, row, { emptyText: "" });
        return h("td", { class: (right ? "text-right " : "") + (i === 0 ? "font-medium text-ink" : "text-ink-2") },
          i === 0 && thumbSlot ? h("div", { class: "flex items-center gap-2.5 min-w-0" }, thumbButton(row), h("span", { class: "truncate" }, value)) : value);
      }),
      trashMode ? h("td", { class: "text-right" },
        h("div", { class: "inline-flex gap-1" },
          h("button", { class: "btn btn-sm", onclick: (e) => { e.stopPropagation(); restore(row); } }, icon("restore", "w-3.5 h-3.5"), "Restore"),
          h("button", { class: "btn btn-sm btn-ghost text-rose-600 dark:text-rose-400", onclick: (e) => { e.stopPropagation(); purge(row); } }, "Delete forever"))) : null);
      return tr;
    }));
    tableWrap.replaceChildren(h("table", { class: "tbl" }, h("caption", { class: "sr-only" }, title), thead, tbody));
    if (thumbSlot) fillThumbs(tbody);
  }

  function drawFooter() {
    const page = st.cursors.length;
    const from = st.rows.length ? page * st.limit + 1 : 0;
    const to = page * st.limit + st.rows.length;
    countEl.textContent = st.total !== null ? st.total.toLocaleString() : "";
    if (!st.rows.length && !page) { footer.replaceChildren(); return; }
    footer.replaceChildren(
      h("span", { class: "tabular-nums" }, st.rows.length ? `${from.toLocaleString()}–${to.toLocaleString()}${st.total !== null ? ` of ${st.total.toLocaleString()}` : ""}` : ""),
      h("span", { class: "flex-1" }),
      h("button", { class: "btn btn-sm", disabled: !page, onclick: () => { if (st.loading) return; st.cursor = st.cursors.pop() ?? null; load(); }, "aria-label": "Previous page" }, icon("chevronLeft", "w-3.5 h-3.5"), "Previous"),
      h("button", { class: "btn btn-sm", disabled: !st.next, onclick: () => { if (st.loading || !st.next) return; st.cursors.push(st.cursor); st.cursor = st.next; load(); }, "aria-label": "Next page" }, "Next", icon("chevronRight", "w-3.5 h-3.5")));
  }

  async function restore(row) {
    try {
      await post(`${res.path}/${row.id}/restore`, {});
      toast(`${row[res.labelField] ?? "Row"} restored`, { action: { label: "Open", run: () => navigate(recordHref(res, row.id)) } });
      load();
    } catch (e) { reportError(e, "Could not restore"); }
  }
  async function purge(row) {
    const ok = await confirmDialog({ title: "Delete forever?", message: `“${row[res.labelField] ?? "#" + row.id}” will be permanently deleted. This can't be undone.`, confirmLabel: "Delete forever", danger: true });
    if (!ok) return;
    try {
      await del(`${res.path}/${row.id}`, { permanent: "true" });
      toast("Deleted permanently");
      load();
    } catch (e) { reportError(e, "Could not delete"); }
  }

  const onCompanies = () => { st.cursors = []; st.cursor = null; if (!prefs.get(colKey, null)) st.columns = defaultColumns(res); load(); };
  window.addEventListener("companies:changed", onCompanies);
  main.addEventListener("view:leave", () => window.removeEventListener("companies:changed", onCompanies), { once: true });
  main.addEventListener("view:leave", () => thumbs.dispose(), { once: true });
  await load();
}

function skeleton(n) {
  return h("div", { class: "p-3 space-y-2" }, Array.from({ length: 8 }, () => h("div", { class: "flex gap-4" }, Array.from({ length: Math.min(n, 5) }, (_, i) => h("div", { class: "skeleton h-4 " + (i ? "flex-1" : "w-1/4") })))));
}

function safeParse(s, fallback) {
  try { const v = JSON.parse(s); return Array.isArray(v) ? v : fallback; } catch { return fallback; }
}

function filterableProps(res) {
  const hidden = hiddenFields(res.entity);
  return Object.values(res.props).filter((p) => !hidden.has(p.name) && p.name !== "extra" && fieldKind(p) !== "json")
    .sort((a, b) => (a.name === res.labelField ? -1 : b.name === res.labelField ? 1 : 0) || (isStatusField(b) - isStatusField(a)) || fieldLabel(a).localeCompare(fieldLabel(b)));
}

/** "Add filter" popover: field, operator, typed value → onAdd({field, op, value, label?}). Reused by the workflow designer. */
export function openFilterBuilder(anchor, res, onAdd) {
  const props = filterableProps(res);
  const fieldSel = h("select", { class: "input", "aria-label": "Field" }, props.map((p) => h("option", { value: p.name }, fieldLabel(p))));
  const opSel = h("select", { class: "input", "aria-label": "Operator" });
  const valueBox = h("div", {});
  const err = h("p", { class: "field-error", hidden: true });
  let ctl = null;
  const prop = () => res.props[fieldSel.value];
  function drawOps() {
    opSel.replaceChildren(...opsFor(prop()).map(([v, l]) => h("option", { value: v }, l)));
    drawValue();
  }
  function drawValue() {
    const p = prop();
    err.hidden = true;
    if (["is_null", "not_null"].includes(opSel.value)) { ctl = null; valueBox.replaceChildren(); return; }
    let vp = { ...p, nullable: false, required: true };
    const kind = fieldKind(p);
    if (kind === "array") vp = { name: p.name, type: p.items?.type === "integer" ? "integer" : "string" };
    if (kind === "longtext") vp = { ...vp, name: "value" };
    if (kind === "bool") {
      const sel = h("select", { class: "input", "aria-label": "Value" }, h("option", { value: "true" }, "Yes"), h("option", { value: "false" }, "No"));
      ctl = { el: sel, get: () => sel.value === "true", focus: () => sel.focus() };
    } else ctl = createInput(vp, null, {});
    valueBox.replaceChildren(ctl.el);
  }
  fieldSel.addEventListener("change", drawOps);
  opSel.addEventListener("change", drawValue);
  drawOps();
  const add = () => {
    const f = { field: fieldSel.value, op: opSel.value };
    if (ctl) {
      const v = ctl.get();
      if (v === null || v === undefined || v === "") { err.hidden = false; err.replaceChildren(icon("alert", "w-3.5 h-3.5 mt-px"), "Enter a value"); ctl.focus?.(); return; }
      f.value = v;
      if (fieldKind(prop()) === "fk") f.label = ctl.el.textContent.trim();
    }
    closePopovers();
    onAdd(f);
  };
  popover(anchor, h("form", { class: "w-[min(320px,90vw)] p-2 space-y-2", onsubmit: (e) => { e.preventDefault(); add(); } },
    h("p", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "Add filter"),
    fieldSel, opSel, valueBox, err,
    h("div", { class: "flex justify-end gap-2 pt-1" },
      h("button", { type: "button", class: "btn btn-sm btn-ghost", onclick: () => closePopovers() }, "Cancel"),
      h("button", { type: "submit", class: "btn btn-sm btn-primary" }, "Apply"))), { role: "dialog" });
}

function openColumnChooser(anchor, res, current, onChange, onReset) {
  const hidden = hiddenFields(res.entity);
  const props = Object.values(res.props).filter((p) => !hidden.has(p.name) && p.name !== "extra");
  const chosen = [...current];
  const list = h("div", { class: "max-h-72 overflow-y-auto scroll-thin" });
  const search = h("input", { class: "input h-7 text-xs mb-1", placeholder: "Find a column…", "aria-label": "Find a column" });
  function draw() {
    const q = search.value.toLowerCase();
    const ordered = [...chosen.map((c) => res.props[c]).filter(Boolean), ...props.filter((p) => !chosen.includes(p.name)).sort((a, b) => fieldLabel(a).localeCompare(fieldLabel(b)))];
    list.replaceChildren(...ordered.filter((p) => !q || fieldLabel(p).toLowerCase().includes(q)).map((p) => {
      const cb = h("input", { type: "checkbox", class: "w-4 h-4 accent-[rgb(var(--accent))]", checked: chosen.includes(p.name) });
      cb.addEventListener("change", () => {
        if (cb.checked) chosen.push(p.name); else if (chosen.length > 1) chosen.splice(chosen.indexOf(p.name), 1); else cb.checked = true;
        onChange([...chosen]); draw();
      });
      return h("label", { class: "menu-item cursor-pointer" }, cb, h("span", { class: "flex-1 truncate" }, fieldLabel(p)), h("span", { class: "text-2xs text-ink-3" }, fieldKind(p)));
    }));
  }
  search.addEventListener("input", draw);
  draw();
  popover(anchor, h("div", { class: "w-64 p-1" }, search, list,
    h("div", { class: "border-t border-line mt-1 pt-1 flex justify-between" },
      h("span", { class: "text-2xs text-ink-3 px-2 self-center" }, "Saved for this browser"),
      h("button", { class: "btn btn-ghost btn-sm", onclick: () => { closePopovers(); onReset(); } }, "Reset"))), { align: "right", role: "dialog" });
}
