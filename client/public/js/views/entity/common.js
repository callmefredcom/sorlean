// Shared plumbing for the bespoke entity views: trimmed fetches, page scaffold, chip rows, kanban board.
import { get, patch, session } from "../../api.js";
import { spec, recordHref, labelOf, expandKey } from "../../spec.js";
import { state, hiddenFields } from "../../state.js";
import { h, icon, clear, fill, popover, menuItem, toast, reportError, emptyState, forbiddenState, fmtMoney } from "../../ui.js";
import { navigate } from "../../router.js";

/** Columns of `names` this user may read on this resource (restricted or unknown ones are dropped). */
export function visibleCols(res, names) {
  const hidden = hiddenFields(res.entity);
  return [...new Set(names)].filter((n) => n in res.props && !hidden.has(n));
}

/** A user of several companies looking at all of them sees which company each row belongs to (same rule as the table's default columns). */
export const showsCompany = (res) => state.companies.length > 1 && !session.companies.length && "company_id" in res.props;

/** The row's company as a muted card line, when showsCompany(res) had fetchRows expand it. */
export function companyLine(res, row) {
  const name = row[expandKey(res, "company_id")]?.name;
  return name ? h("p", { class: "text-xs text-ink-3 truncate" }, name) : null;
}

/** One `fields=`-trimmed page of up to 500 rows (demo scale); `more` means a next cursor exists. */
export async function fetchRows(res, { fields = [], expand = [], filter, order, q, limit = 500, signal } = {}) {
  if (showsCompany(res)) { fields = [...fields, "company_id"]; expand = [...expand, "company_id"]; }
  const cols = visibleCols(res, ["id", ...fields]);
  const exp = visibleCols(res, expand).filter((n) => res.props[n].ref && spec.byEntity.get(res.props[n].ref)?.props.id);
  const page = await get(res.path, {
    limit, order: order || undefined, q: q || undefined, filter: filter || undefined,
    fields: cols.join(","), expand: exp.join(",") || undefined, count: "true",
  }, { signal });
  return { rows: page.data, more: !!page.next_cursor, total: page.total ?? null };
}

export const countText = (d) => (d.total !== null ? d.total.toLocaleString() : d.more ? `${d.rows.length}+` : String(d.rows.length));

/** Header (title, count, description, switcher, create button) + toolbar + body, like the table page. */
export function viewPage(main, { title, description, switcher, create }) {
  document.title = `${title} — SORlean`;
  const countEl = h("span", { class: "text-sm text-ink-3 tabular-nums" });
  const toolbar = h("div", { class: "flex flex-wrap items-center gap-2 px-4 sm:px-6 pb-3 empty:pb-0" });
  const body = h("div", { class: "min-w-0" });
  clear(main).append(h("div", { class: "animate-fade-in" },
    h("div", { class: "flex flex-wrap items-start gap-3 px-4 sm:px-6 pt-5 pb-3" },
      h("div", { class: "flex-1 min-w-0" },
        h("div", { class: "flex items-baseline gap-2" }, h("h1", { class: "text-lg font-semibold tracking-tight truncate" }, title), countEl),
        description ? h("p", { class: "text-sm text-ink-3 truncate max-w-3xl", title: description }, description) : null),
      h("div", { class: "flex items-center gap-2" }, switcher || null, create || null)),
    toolbar, body));
  return { countEl, toolbar, body };
}

/** Row of filter chips; aria-pressed marks the active one, onPick(key) fires only on change. */
export function chipRow(options, current, onPick, label = "Filter") {
  return h("div", { class: "flex flex-wrap items-center gap-1.5", role: "group", "aria-label": label },
    options.map((o) => h("button", {
      type: "button", "aria-pressed": o.key === current ? "true" : "false",
      class: "btn btn-sm " + (o.key === current ? "border-accent/50 bg-accent-soft text-ink" : "text-ink-2"),
      onclick: () => { if (o.key !== current) onPick(o.key); },
    }, o.label, o.count !== undefined ? h("span", { class: "text-2xs text-ink-3 tabular-nums" }, String(o.count)) : null)));
}

export function boardSkeleton() {
  return h("div", { class: "flex gap-3 px-4 sm:px-6 pb-6 overflow-hidden" },
    Array.from({ length: 4 }, () => h("div", { class: "skeleton h-56 w-[280px] shrink-0" })));
}
export function gridSkeleton() {
  return h("div", { class: "px-4 sm:px-6 pb-6" }, h("div", { class: "cardgrid" }, Array.from({ length: 8 }, () => h("div", { class: "skeleton h-28" }))));
}

export function errorBlock(e, what) {
  if (e?.status === 403) return forbiddenState(what);
  return emptyState({ icon: "alert", title: "Couldn't load this view", message: e?.hint ? `${e.detail} — ${e.hint}` : e?.detail || e?.message || String(e) });
}

/** Total of a money column, with the currency code when every row shares one. */
export function moneyTotal(rows, field, codeOf = (r) => r.currency?.code) {
  const sum = rows.reduce((a, r) => a + Number(r[field] || 0), 0);
  const codes = new Set(rows.map(codeOf).filter(Boolean));
  return fmtMoney(sum, codes.size === 1 ? [...codes][0] : undefined);
}

/** A company-scope change re-renders the view the same way the table reloads. */
export function reloadOnCompanyChange(main) {
  const fn = () => navigate(location.pathname + location.search);
  window.addEventListener("companies:changed", fn);
  main.addEventListener("view:leave", () => window.removeEventListener("companies:changed", fn), { once: true });
}

/** Card that behaves like a table row: click or Enter opens the record; inner links/buttons stop propagation. */
export function recordCard(res, row, children, opts = {}) {
  const href = recordHref(res, row.id);
  const open = () => href && navigate(href);
  return h("div", {
    class: "kcard " + (opts.class || ""), tabindex: "0", role: "link",
    "aria-label": `Open ${labelOf(res, row)}`,
    onclick: open,
    onkeydown: (e) => { if (e.key === "Enter" && e.target === e.currentTarget) open(); },
  }, children);
}

const DROP_CLS = ["ring-2", "ring-accent/60", "ring-inset", "rounded-b-xl"];

/**
 * Kanban board: a column per stage, optional HTML5 drag plus a "Move to…" card menu as the keyboard
 * alternative. Moves are optimistic (PATCH {moveField}); a failure reverts the card and toasts.
 * opts: {stages, rows, stageIdOf, card(row)->nodes, summary(colRows)->nodes, cardClass(row), canMove,
 *        moveField="stage_id", menuItems(row)->nodes, noStageLabel, emptyText, onMoved(row)}
 */
export function kanban(container, res, opts) {
  const stageIdOf = opts.stageIdOf || ((r) => r.stage_id);
  const stages = [...opts.stages];
  const known = new Set(stages.map((s) => s.id));
  if (opts.rows.some((r) => !known.has(stageIdOf(r)))) stages.push({ id: null, name: opts.noStageLabel || "No stage" });
  const byStage = new Map(stages.map((s) => [s.id, []]));
  for (const r of opts.rows) byStage.get(known.has(stageIdOf(r)) ? stageIdOf(r) : null).push(r);

  const cols = new Map();
  const board = h("div", { class: "kanban" });
  for (const s of stages) {
    const head = h("div", { class: "px-3 pt-2.5 pb-2 border-b border-line" });
    const bodyEl = h("div", { class: "kanban-body" });
    cols.set(s.id, { head, body: bodyEl, stage: s });
    if (opts.canMove && s.id !== null) wireDrop(bodyEl, s);
    board.append(h("section", { class: "kanban-col", "aria-label": s.name }, head, bodyEl));
  }
  container.replaceChildren(board);
  for (const s of stages) drawCol(s.id);

  function drawCol(stageId) {
    const { head, body, stage } = cols.get(stageId);
    const rows = byStage.get(stageId);
    fill(head,
      h("div", { class: "flex items-center gap-2" },
        h("h2", { class: "text-xs font-semibold text-ink truncate flex-1" }, stage.name),
        h("span", { class: "text-2xs text-ink-3 tabular-nums" }, String(rows.length))),
      opts.summary ? h("p", { class: "text-2xs text-ink-3 mt-0.5 truncate" }, opts.summary(rows)) : null);
    fill(body, rows.length ? rows.map((r) => card(r, stage)) : h("p", { class: "text-xs text-ink-3 text-center py-4" }, opts.emptyText || "Nothing here"));
  }

  function card(row, stage) {
    const el = recordCard(res, row, [
      opts.canMove || opts.menuItems ? cardMenu(row, stage) : null,
      ...opts.card(row),
    ], { class: "relative " + (opts.cardClass ? opts.cardClass(row) : "") });
    if (opts.canMove) {
      el.draggable = true;
      el.addEventListener("dragstart", (e) => {
        e.dataTransfer.setData("text/plain", String(row.id));
        e.dataTransfer.effectAllowed = "move";
        el.classList.add("opacity-50");
      });
      el.addEventListener("dragend", () => el.classList.remove("opacity-50"));
    }
    return el;
  }

  function cardMenu(row, stage) {
    const href = recordHref(res, row.id);
    const btn = h("button", {
      class: "btn btn-ghost btn-icon btn-sm absolute top-1.5 right-1.5", "aria-haspopup": "menu",
      "aria-label": `Actions for ${labelOf(res, row)}`,
      onclick: (e) => {
        e.stopPropagation();
        popover(btn, [
          href ? menuItem("Open", () => navigate(href), { icon: "external" }) : null,
          ...(opts.menuItems ? opts.menuItems(row) : []),
          opts.canMove ? h("p", { class: "px-2 pt-1.5 pb-1 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "Move to") : null,
          opts.canMove ? opts.stages.map((s) => (s.id === stage.id ? null : menuItem(s.name, () => move(row, s.id), { icon: "chevronRight" }))) : null,
        ], { align: "right" });
      },
    }, icon("more", "w-3.5 h-3.5"));
    return btn;
  }

  function wireDrop(body, stage) {
    body.addEventListener("dragover", (e) => { e.preventDefault(); e.dataTransfer.dropEffect = "move"; body.classList.add(...DROP_CLS); });
    body.addEventListener("dragleave", (e) => { if (!body.contains(e.relatedTarget)) body.classList.remove(...DROP_CLS); });
    body.addEventListener("drop", (e) => {
      e.preventDefault();
      body.classList.remove(...DROP_CLS);
      const row = opts.rows.find((r) => r.id === Number(e.dataTransfer.getData("text/plain")));
      if (row && stageIdOf(row) !== stage.id) move(row, stage.id);
    });
  }

  async function move(row, toId) {
    const field = opts.moveField || "stage_id";
    const from = known.has(stageIdOf(row)) ? stageIdOf(row) : null;
    const prev = row[field];
    byStage.get(from).splice(byStage.get(from).indexOf(row), 1);
    byStage.get(toId).push(row);
    row[field] = toId;
    drawCol(from); drawCol(toId);
    try {
      await patch(`${res.path}/${row.id}`, { [field]: toId });
      toast(`${labelOf(res, row)} moved to ${stages.find((s) => s.id === toId)?.name}`);
      opts.onMoved?.(row);
    } catch (e) {
      row[field] = prev;
      byStage.get(toId).splice(byStage.get(toId).indexOf(row), 1);
      byStage.get(from).push(row);
      drawCol(from); drawCol(toId);
      reportError(e, "Could not move");
    }
  }
}
