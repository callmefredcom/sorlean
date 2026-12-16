// Registry of bespoke per-entity views. views/list.js consults it and keeps the table one toggle away;
// resources without an entry keep today's table. Keys are "schema/plural" (":view" for preset views).
import { prefs } from "../../state.js";
import { h } from "../../ui.js";
import { navigate } from "../../router.js";
import { renderLeadsBoard } from "./leads.js";
import { renderOrdersRail } from "./orders.js";
import { renderInvoicesMoney } from "./invoices.js";
import { renderContactsDirectory } from "./contacts.js";
import { renderProductsCatalog } from "./products.js";
import { renderEmployeesDirectory } from "./employees.js";
import { renderProjectsOutline } from "./projects.js";
import { renderTasksKanban } from "./tasks.js";

// `q: true` means the view keeps ?q= search wired; other deep-linked queries fall back to the table.
export const ENTITY_VIEWS = {
  "crm/leads": { label: "Board", render: renderLeadsBoard },
  "sales/sales_orders": { label: "Rail", render: renderOrdersRail },
  "accounting/journal_entries:invoices": { label: "Money", render: renderInvoicesMoney },
  "core/parties": { label: "Directory", render: renderContactsDirectory, q: true },
  "catalog/products": { label: "Catalog", render: renderProductsCatalog, q: true },
  "hr/employees": { label: "Directory", render: renderEmployeesDirectory, q: true },
  "project/projects": { label: "Outline", render: renderProjectsOutline },
  "project/tasks": { label: "Board", render: renderTasksKanban },
};

const modeKey = (res, query) => `view.${res.key}${query.view ? ":" + query.view : ""}`;

export function entityViewFor(res, query) {
  return ENTITY_VIEWS[`${res.key}${query.view ? ":" + query.view : ""}`] || ENTITY_VIEWS[res.key] || null;
}

/** The bespoke view this URL can toggle to; deep links that encode table state (filters, sort, trash) stay on the table. */
export function switchableView(res, query) {
  const v = entityViewFor(res, query);
  if (!v) return null;
  if (query.trash === "only" || query.f || query.order) return null;
  if (query.q && !v.q) return null;
  return v;
}

/** The bespoke view to render now, or null for the generic table (choice kept per resource in localStorage). */
export function bespokeFor(res, query) {
  const v = switchableView(res, query);
  return v && prefs.get(modeKey(res, query), "bespoke") !== "table" ? v : null;
}

/** Segmented control (e.g. "Board | Table") that swaps the list rendering and remembers the choice. */
export function viewSwitcher(res, query, current) {
  const v = entityViewFor(res, query);
  if (!v) return null;
  const pick = (m) => {
    if (m === current) return;
    prefs.set(modeKey(res, query), m === "table" ? "table" : undefined);
    navigate(location.pathname + location.search);
  };
  return h("div", { class: "seg", role: "group", "aria-label": "Switch view" },
    h("button", { type: "button", "aria-pressed": current !== "table" ? "true" : "false", onclick: () => pick("bespoke") }, v.label),
    h("button", { type: "button", "aria-pressed": current === "table" ? "true" : "false", onclick: () => pick("table") }, "Table"));
}
