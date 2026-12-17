// Field rendering driven by the OpenAPI property model: display cells, typed inputs, FK pickers.
import { get } from "./api.js";
import { spec, humanize, expandKey, labelOf, recordHref } from "./spec.js";
import { canRead } from "./state.js";
import { h, icon, badge, fmtMoney, fmtNumber, fmtDate, fmtRelative, fmtDateTime, popover, closePopovers, debounce, humanizeValue } from "./ui.js";

const MONEY = /(amount|price|revenue|cost|total|balance|subtotal|residual|wage|salary|budget|untaxed|debit|credit)/;
const LONG = /(description|note|terms_note|body|comment|terms|message|content_text|reason|summary|signature)$/;
const STATUS = /^(state|status|payment_status|stage|kind|type|priority_level)$/;

export function fieldKind(p) {
  if (!p) return "text";
  if (p.ref) return "fk";
  if (p.type === "array" && p.itemsRef && refsTarget(p)) return "refs";
  if (p.enum) return "enum";
  if (p.type === "boolean") return "bool";
  if (p.type === "integer") return "int";
  if (p.type === "number") return MONEY.test(p.name) ? "money" : "number";
  if (p.type === "array") return "array";
  if (p.type === "object" || p.type === "json") return "json";
  if (p.format === "date") return "date";
  if (p.format === "date-time") return "datetime";
  if (LONG.test(p.name)) return "longtext";
  return "text";
}

export const isStatusField = (p) => !!p?.enum && STATUS.test(p.name);
export const fieldLabel = (p) => p.label || humanize(p.name);
/** A description that only restates the name ("Vat label.", "True when pos available.", "Id of a ... row") is no help. */
export function helpText(p) {
  const d = p?.description || "";
  if (!d || /^Id of a /.test(d)) return null;
  const plain = String(p.name || "").replace(/_ids?$/, "").replace(/^is_/, "").replace(/_/g, " ").toLowerCase();
  const said = d.replace(/\.$/, "").replace(/^True when /, "").toLowerCase();
  if (said === plain || said === fieldLabel(p).toLowerCase() || said === String(p.name).replace(/_/g, " ").toLowerCase()) return null;
  return d.replace(/ Id of a [a-z_.]+ row\.$/, "");
}

/** The expanded row for an FK column, if the row was fetched with expand. */
export function expanded(res, row, col) {
  return row?.[expandKey(res, col)] || null;
}

/** The readable table an array of ids points to (pos_category_ids -> pos.category), or null. */
function refsTarget(p) {
  const t = spec.byEntity.get(p.itemsRef);
  return t?.props.id && canRead(t.schema) ? t : null;
}
// labels of referenced rows, fetched once per table and id
const refLabels = new Map();   // entity -> Map(id -> label | Promise)
/** Resolve the labels of ids in a table: one request for the ids not seen yet. Returns Map(id -> label). */
export async function labelsFor(target, ids) {
  if (!refLabels.has(target.entity)) refLabels.set(target.entity, new Map());
  const known = refLabels.get(target.entity);
  const missing = [...new Set(ids)].filter((i) => !known.has(i));
  if (missing.length) {
    const req = get(target.path, { filter: JSON.stringify({ id: { in: missing } }), limit: missing.length, fields: [...new Set(["id", target.labelField])].join(",") })
      .then((r) => { for (const row of r.data) known.set(row.id, labelOf(target, row) || `#${row.id}`); for (const i of missing) if (known.get(i) instanceof Promise) known.set(i, `#${i}`); })
      .catch(() => { for (const i of missing) known.set(i, `#${i}`); });
    for (const i of missing) known.set(i, req);
  }
  await Promise.all(ids.map((i) => known.get(i)).filter((x) => x instanceof Promise));
  return new Map(ids.map((i) => [i, known.get(i)]));
}

/** Read-only rendering of a value (table cells, locked fields). */
export function renderValue(res, p, row, opts = {}) {
  const v = row?.[p.name];
  const kind = fieldKind(p);
  const empty = () => h("span", { class: "text-ink-3" }, opts.emptyText ?? "—");
  if (kind === "refs") {
    if (!Array.isArray(v) || !v.length) return empty();
    const target = refsTarget(p);
    const chips = v.slice(0, 6).map((x) => h("span", { class: "badge badge-gray", "data-ref": x }, "…"));
    const wrap = h("span", { class: "flex flex-wrap gap-1" }, chips, v.length > 6 ? h("span", { class: "text-2xs text-ink-3" }, `+${v.length - 6}`) : null);
    labelsFor(target, v.slice(0, 6)).then((m) => chips.forEach((c, i) => { c.textContent = m.get(v[i]) || `#${v[i]}`; }));
    return wrap;
  }
  if (kind === "fk") {
    if (v === null || v === undefined) return empty();
    const target = spec.byEntity.get(p.ref);
    const ex = expanded(res, row, p.name);
    // A reference the user can't resolve (target not readable, staff user hidden from portal users) shows as
    // "—", never as a raw "#123" or a link into a record they can't open.
    if (!ex) return h("span", { class: "text-ink-3", title: "Not visible with your roles" }, "—");
    const label = labelOf(target, ex) || "—";
    const href = recordHref(p.ref, v);
    if (href && opts.link !== false) {
      return h("a", { href, class: "text-ink hover:text-accent hover:underline underline-offset-2 decoration-accent/40", "data-link": "", onclick: (e) => e.stopPropagation() }, label);
    }
    return h("span", {}, label);
  }
  if (v === null || v === undefined || v === "") return empty();
  switch (kind) {
    case "enum": return isStatusField(p) ? badge(v) : h("span", {}, humanizeValue(v));
    case "bool": return v ? h("span", { class: "inline-flex items-center gap-1 text-ink" }, icon("check", "w-3.5 h-3.5 text-emerald-500"), "Yes") : h("span", { class: "text-ink-3" }, "No");
    case "money": {
      const cur = row.currency || row.currency_id_expanded || null;
      return h("span", { class: "tabular-nums" }, fmtMoney(v, cur?.code));
    }
    case "number": case "int": return h("span", { class: "tabular-nums" }, p.name === "id" ? String(v) : fmtNumber(v));
    case "date": return h("span", { title: v }, fmtDate(v));
    case "datetime": return h("time", { datetime: v, title: fmtDateTime(v) }, opts.relative === false ? fmtDateTime(v) : fmtRelative(v));
    case "array": return Array.isArray(v) && v.length ? h("span", { class: "flex flex-wrap gap-1" }, v.slice(0, 6).map((x) => h("span", { class: "badge badge-gray" }, String(x)))) : empty();
    case "json": {
      if (typeof v === "object" && v && "from" in v && "to" in v) return h("span", {}, `${fmtDateTime(v.from) || "…"} → ${fmtDateTime(v.to) || "…"}`);
      const s = JSON.stringify(v);
      if (s === "{}" || s === "[]") return empty();
      if (opts.full) return jsonView(v);
      return h("code", { class: "text-xs font-mono text-ink-2 truncate block max-w-full" }, s.length > 80 ? s.slice(0, 80) + "…" : s);
    }
    default: {
      if (/email/.test(p.name) && opts.link !== false) return h("a", { href: "mailto:" + v, class: "hover:text-accent hover:underline", onclick: (e) => e.stopPropagation() }, String(v));
      if (/website|url/.test(p.name) && /^https?:/.test(v) && opts.link !== false) return h("a", { href: v, target: "_blank", rel: "noopener", class: "hover:text-accent hover:underline", onclick: (e) => e.stopPropagation() }, String(v).replace(/^https?:\/\//, ""));
      return h("span", { class: opts.full ? "whitespace-pre-wrap break-words" : "" }, String(v));
    }
  }
}

// A JSON value laid out for reading: flat objects as key/value chips, lists of objects as a small table, anything
// deeper as wrapped text. Never wider than its container.
const isScalar = (x) => x === null || ["string", "number", "boolean"].includes(typeof x);
function scalarText(x) {
  if (x === null) return h("span", { class: "text-ink-3" }, "—");
  if (typeof x === "boolean") return x ? icon("check", "w-3.5 h-3.5 text-emerald-500") : icon("x", "w-3.5 h-3.5 text-rose-500");
  if (typeof x === "number") return h("span", { class: "tabular-nums" }, fmtNumber(x));
  return String(x);
}
export function jsonView(v) {
  if (Array.isArray(v) && v.length && v.every(isScalar)) return h("span", { class: "flex flex-wrap gap-1" }, v.map((x) => h("span", { class: "badge badge-gray" }, String(x))));
  if (v && typeof v === "object" && !Array.isArray(v) && Object.values(v).every(isScalar)) {
    return h("dl", { class: "flex flex-wrap gap-1.5 w-full min-w-0 py-0.5" }, Object.entries(v).map(([k, x]) =>
      h("div", { class: "inline-flex items-baseline gap-1.5 rounded border border-line bg-surface px-2 py-0.5 text-xs max-w-full" },
        h("dt", { class: "font-mono text-ink-3 break-all" }, k), h("dd", { class: "text-ink break-words min-w-0" }, scalarText(x)))));
  }
  if (Array.isArray(v) && v.length && v.every((x) => x && typeof x === "object" && !Array.isArray(x) && Object.values(x).every(isScalar))) {
    const cols = [...new Set(v.flatMap((x) => Object.keys(x)))].slice(0, 8);
    return h("div", { class: "w-full min-w-0 overflow-x-auto scroll-thin max-h-80 overflow-y-auto" }, h("table", { class: "w-full text-xs" },
      h("thead", {}, h("tr", {}, cols.map((c) => h("th", { class: "text-left font-medium text-ink-3 px-2 py-1 whitespace-nowrap" }, humanize(c))))),
      h("tbody", { class: "divide-y divide-line" }, v.map((x) => h("tr", {}, cols.map((c) => h("td", { class: "px-2 py-1 align-top text-ink-2 break-words" }, scalarText(x[c] ?? null))))))));
  }
  return h("pre", { class: "w-full min-w-0 text-xs font-mono text-ink-2 whitespace-pre-wrap break-all max-h-80 overflow-y-auto scroll-thin" }, JSON.stringify(v, null, 2));
}

// ---------------------------------------------------------------- inputs
function toLocalInput(iso) {
  if (!iso) return "";
  const d = new Date(iso);
  if (isNaN(d)) return "";
  const pad = (n) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

/**
 * A typed control for a property. Returns {el, input, get(), set(v), focus(), setError(msg)}.
 * get() returns the JSON value to send (null for empty nullable fields, undefined when unparseable -> setError).
 */
export function createInput(p, value, opts = {}) {
  const kind = fieldKind(p);
  const id = opts.id || "f-" + p.name + "-" + Math.random().toString(36).slice(2, 7);
  const disabled = !!opts.disabled;
  let input, getv, setv;

  if (kind === "refs") return fkMultiPicker({ ...p, ref: p.itemsRef }, value, { ...opts, id });
  if (kind === "fk") return p.type === "array" ? fkMultiPicker(p, value, { ...opts, id }) : fkPicker(p, value, { ...opts, id });

  if (kind === "enum") {
    input = h("select", { class: "input", id, disabled },
      p.nullable || !p.required ? h("option", { value: "" }, "—") : null,
      p.enum.map((e) => h("option", { value: e }, humanizeValue(e))));
    getv = () => (input.value === "" ? null : input.value);
    setv = (v) => { input.value = v ?? ""; };
  } else if (kind === "bool") {
    input = h("input", { type: "checkbox", id, disabled, class: "w-4 h-4 rounded border-line-strong text-accent accent-[rgb(var(--accent))]" });
    const wrap = h("label", { class: "inline-flex items-center gap-2 h-8 text-sm text-ink-2 cursor-pointer" }, input, h("span", {}, opts.inlineLabel || "Yes"));
    getv = () => input.checked;
    setv = (v) => { input.checked = !!v; };
    setv(value);
    return finish(wrap);
  } else if (kind === "int" || kind === "number" || kind === "money") {
    input = h("input", { type: "number", id, disabled, class: "input tabular-nums text-right", step: kind === "int" ? "1" : "any", inputmode: kind === "int" ? "numeric" : "decimal" });
    getv = () => (input.value === "" ? null : Number(input.value));
    setv = (v) => { input.value = v ?? ""; };
  } else if (kind === "date") {
    input = h("input", { type: "date", id, disabled, class: "input" });
    getv = () => input.value || null;
    setv = (v) => { input.value = v ? String(v).slice(0, 10) : ""; };
  } else if (kind === "datetime") {
    input = h("input", { type: "datetime-local", id, disabled, class: "input" });
    getv = () => (input.value ? new Date(input.value).toISOString() : null);
    setv = (v) => { input.value = toLocalInput(v); };
  } else if (kind === "longtext") {
    input = h("textarea", { id, disabled, class: "input", rows: 3 });
    getv = () => (input.value === "" ? null : input.value);
    setv = (v) => { input.value = v ?? ""; };
  } else if (kind === "array") {
    input = h("input", { type: "text", id, disabled, class: "input", placeholder: "Comma-separated" });
    const num = ["integer", "number"].includes(p.items?.type);
    getv = () => {
      const parts = input.value.split(",").map((s) => s.trim()).filter(Boolean);
      return num ? parts.map(Number) : parts;
    };
    setv = (v) => { input.value = Array.isArray(v) ? v.join(", ") : ""; };
  } else if (kind === "json") {
    input = h("textarea", { id, disabled, class: "input font-mono text-xs", rows: 3, spellcheck: "false" });
    getv = () => {
      if (!input.value.trim()) return null;
      try { return JSON.parse(input.value); } catch { ctl.setError("Not valid JSON"); return undefined; }
    };
    setv = (v) => { input.value = v === null || v === undefined ? "" : JSON.stringify(v, null, 2); };
  } else {
    const type = /email/.test(p.name) ? "email" : /phone|mobile/.test(p.name) ? "tel" : /website|url/.test(p.name) ? "url" : "text";
    input = h("input", { type, id, disabled, class: "input", autocomplete: "off" });
    getv = () => (input.value === "" ? (p.nullable || !p.required ? null : "") : input.value);
    setv = (v) => { input.value = v ?? ""; };
  }
  setv(value);
  const ctl = finish(input);
  return ctl;

  function finish(el) {
    const c = {
      el, input, id,
      get: getv, set: setv,
      focus: () => input.focus(),
      setError(msg) {
        input.classList.toggle("input-error", !!msg);
        input.setAttribute("aria-invalid", msg ? "true" : "false");
        c.onError?.(msg);
      },
    };
    input.addEventListener("input", () => { c.setError(null); opts.onChange?.(); });
    input.addEventListener("change", () => opts.onChange?.());
    return c;
  }
}

/** Searchable picker for a foreign key; queries the target resource with q (or loads the first page). */
export function fkPicker(p, value, opts = {}) {
  const target = spec.byEntity.get(p.ref);
  let current = value ?? null;
  let currentLabel = opts.label || (current ? "—" : "");
  const id = opts.id;
  const text = h("span", { class: "flex-1 truncate text-left" });
  const clearBtn = h("span", { role: "button", tabindex: "-1", class: "p-0.5 rounded hover:bg-muted text-ink-3", "aria-label": "Clear" }, icon("x", "w-3.5 h-3.5"));
  const btn = h("button", { type: "button", id, class: "input flex items-center gap-1.5 text-left", disabled: !!opts.disabled, "aria-haspopup": "listbox" },
    text, clearBtn, icon("chevronDown", "w-3.5 h-3.5 text-ink-3"));
  const render = () => {
    text.textContent = current ? currentLabel : "";
    if (!current) text.append(h("span", { class: "text-ink-3" }, target ? `Choose ${fieldLabel(p).toLowerCase()}…` : "Id"));
    clearBtn.hidden = !current || opts.disabled || (p.required && !p.nullable);
  };
  clearBtn.addEventListener("click", (e) => { e.stopPropagation(); current = null; currentLabel = ""; render(); ctl.setError(null); opts.onChange?.(); });

  btn.addEventListener("click", () => {
    if (!target) return;
    searchPopover(btn, target, opts, {
      isSelected: (rid) => rid === current,
      onPick: (row, label) => { current = row.id; currentLabel = label; render(); closePopovers(); btn.focus(); ctl.setError(null); opts.onChange?.(); },
    });
  });

  const ctl = {
    el: btn, input: btn, id,
    get: () => current,
    set: (v, label) => { current = v ?? null; currentLabel = label || (v ? "—" : ""); render(); },
    focus: () => btn.focus(),
    setError(msg) { btn.classList.toggle("input-error", !!msg); btn.setAttribute("aria-invalid", msg ? "true" : "false"); ctl.onError?.(msg); },
  };
  render();
  return ctl;
}

/** The picker's search popover: queries the target resource with q (or loads the first page). */
function searchPopover(anchor, target, opts, { isSelected, onPick }) {
  const search = h("input", { class: "input", placeholder: `Search ${target.title.toLowerCase()}…`, "aria-label": "Search", autocomplete: "off" });
  const list = h("div", { class: "max-h-64 overflow-y-auto scroll-thin mt-1", role: "listbox" });
  let ctrl;
  const load = async (q) => {
    ctrl?.abort(); ctrl = new AbortController();
    list.replaceChildren(h("div", { class: "px-2 py-2 text-xs text-ink-3" }, "Loading…"));
    try {
      const query = { limit: 20, order: target.labelField !== "id" ? target.labelField : undefined };
      if (q) {
        if (target.search) query.q = q;
        else query.filter = { [target.labelField]: { ilike: `%${q}%` } };
      }
      if (opts.filter) query.filter = query.filter ? { and: [query.filter, opts.filter] } : opts.filter;
      const res = await get(target.path, query, { signal: ctrl.signal });
      list.replaceChildren();
      if (!res.data.length) list.append(h("div", { class: "px-2 py-2 text-xs text-ink-3" }, "No matches"));
      for (const row of res.data) {
        const label = labelOf(target, row);
        const sub = row.email || row.code || row.ref || "";
        const option = h("button", { type: "button", class: "menu-item", role: "option", "aria-selected": isSelected(row.id) ? "true" : "false",
          onclick: () => onPick(row, label, option) },
        h("span", { class: "flex-1 truncate" }, label),
        sub && sub !== label ? h("span", { class: "text-2xs text-ink-3 truncate max-w-[40%]" }, String(sub)) : null,
        isSelected(row.id) ? icon("check", "w-3.5 h-3.5 text-accent") : null);
        list.append(option);
      }
    } catch (e) {
      if (e.name === "AbortError") return;
      list.replaceChildren(h("div", { class: "px-2 py-2 text-xs text-rose-600" }, e.status === 403 ? "Your roles don't allow reading this list." : e.detail || e.message));
    }
  };
  search.addEventListener("input", debounce(() => load(search.value.trim()), 180));
  search.addEventListener("keydown", (e) => {
    if (e.key === "ArrowDown") { e.preventDefault(); list.querySelector(".menu-item")?.focus(); }
    if (e.key === "Enter") { e.preventDefault(); list.querySelector(".menu-item")?.click(); }
  });
  popover(anchor, h("div", { class: "w-[min(360px,90vw)] p-1" }, search, list), { role: "dialog" });
  load("");
}

/** Multi-select picker for an array of ids (action arguments like journal_entry_ids): chips + the same search popover. */
export function fkMultiPicker(p, value, opts = {}) {
  const target = spec.byEntity.get(p.ref);
  const labels = new Map();   // id -> label, learned from picks and set()
  let current = Array.isArray(value) ? [...value] : [];
  const id = opts.id;
  const label = (v) => labels.get(v) || `#${v}`;
  const addBtn = h("button", { type: "button", id, class: "inline-flex items-center gap-1 h-6 px-1.5 rounded-md text-xs text-ink-3 hover:text-ink hover:bg-muted", disabled: !!opts.disabled, "aria-haspopup": "listbox" },
    icon("plus", "w-3.5 h-3.5"), h("span", {}));
  const box = h("div", { class: "input h-auto min-h-8 py-1 flex flex-wrap items-center gap-1 cursor-pointer", onclick: (e) => { if (e.target === box && !opts.disabled) addBtn.click(); } }, addBtn);
  const render = () => {
    box.replaceChildren(...current.map((v) => h("span", { class: "badge badge-gray max-w-full" },
      h("span", { class: "truncate" }, label(v)),
      opts.disabled ? null : h("button", { type: "button", class: "p-0.5 -mr-1 rounded hover:bg-muted", "aria-label": `Remove ${label(v)}`,
        onclick: () => { current = current.filter((x) => x !== v); render(); ctl.setError(null); opts.onChange?.(); } }, icon("x", "w-3 h-3")))),
    addBtn);
    addBtn.lastChild.textContent = current.length ? "Add" : (target ? `Choose ${fieldLabel(p).toLowerCase()}…` : "Ids");
  };
  addBtn.addEventListener("click", () => {
    if (!target) return;
    searchPopover(addBtn, target, opts, {
      isSelected: (rid) => current.includes(rid),
      onPick: (row, lbl, option) => {   // toggle and keep the popover open for more picks
        labels.set(row.id, lbl);
        const on = !current.includes(row.id);
        current = on ? [...current, row.id] : current.filter((x) => x !== row.id);
        option.setAttribute("aria-selected", on ? "true" : "false");
        option.querySelector("svg:last-of-type")?.remove();
        if (on) option.append(icon("check", "w-3.5 h-3.5 text-accent"));
        render(); ctl.setError(null); opts.onChange?.();
      },
    });
  });
  // ids already set show their names, not "#12"
  const learn = () => {
    const unknown = current.filter((x) => !labels.has(x));
    if (target && unknown.length && canRead(target.schema)) labelsFor(target, unknown).then((m) => { for (const [k, l] of m) labels.set(k, l); render(); });
  };
  const ctl = {
    el: box, input: addBtn, id,
    get: () => current,
    set: (v, lbls) => { current = Array.isArray(v) ? [...v] : []; for (const [k, l] of Object.entries(lbls || {})) labels.set(Number(k), l); render(); learn(); },
    focus: () => addBtn.focus(),
    setError(msg) { box.classList.toggle("input-error", !!msg); addBtn.setAttribute("aria-invalid", msg ? "true" : "false"); ctl.onError?.(msg); },
  };
  render();
  learn();
  return ctl;
}

/** Label + control + help + inline error. Returns {el, ctl}. */
export function fieldRow(p, ctl, opts = {}) {
  const err = h("p", { class: "field-error", hidden: true, role: "alert" });
  ctl.onError = (msg) => { err.hidden = !msg; err.replaceChildren(msg ? icon("alert", "w-3.5 h-3.5 mt-px") : "", msg || ""); };
  const lockNote = opts.lockReason ? h("span", { class: "inline-flex items-center gap-1 text-2xs text-ink-3 font-normal", title: opts.lockReason }, icon("lock", "w-3 h-3"), opts.lockShort || "Read-only") : null;
  const el = h("div", { class: "min-w-0 " + (opts.class || ""), dataset: { field: p.name } },
    h("label", { class: "label flex items-center gap-1.5", for: ctl.id },
      h("span", {}, opts.label || fieldLabel(p)),
      opts.required ? h("span", { class: "text-rose-500", "aria-hidden": "true" }, "*") : null,
      opts.help ? h("span", { class: "text-ink-3 hover:text-ink cursor-help", tabindex: "0", role: "img", "aria-label": opts.help, title: opts.help }, icon("info", "w-3 h-3")) : null,
      h("span", { class: "flex-1" }), lockNote),
    ctl.el,
    err);
  return { el, ctl, err };
}

/** Typed input for a custom field definition from /core/custom_fields. */
export function customFieldInput(def, value, opts = {}) {
  const p = { name: def.key, nullable: !def.required, required: def.required, description: def.help || "" };
  switch (def.data_type) {
    case "number": p.type = "number"; break;
    case "boolean": p.type = "boolean"; break;
    case "date": p.type = "string"; p.format = "date"; break;
    case "datetime": p.type = "string"; p.format = "date-time"; break;
    case "select": p.type = "string"; p.enum = optionValues(def.options); break;
    case "multiselect": p.type = "array"; p.items = { type: "string" }; break;
    case "reference": p.type = "integer"; if (def.options?.entity) p.ref = def.options.entity; break;
    case "json": p.type = "json"; break;
    default: p.type = "string";
  }
  return { p, ctl: createInput(p, value, opts) };
}

function optionValues(options) {
  if (!options) return [];
  if (Array.isArray(options)) return options.map((o) => (typeof o === "object" ? o.value ?? o.key ?? o.code : o));
  if (typeof options === "object") return Object.keys(options);
  return [];
}
