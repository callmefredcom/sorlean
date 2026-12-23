// Employees org directory: grouped by department with headcounts. hourly_cost is restricted for most
// roles and is never requested or rendered here.
import { canWrite } from "../../state.js";
import { h, icon, clear, avatar, emptyState } from "../../ui.js";
import { openCreateModal } from "../../forms.js";
import { workspaceTitle } from "../shell.js";
import { fetchRows, countText, viewPage, errorBlock, recordCard, companyLine, reloadOnCompanyChange } from "./common.js";
import { viewSwitcher } from "./index.js";
import { slotPhotos } from "../../gallery.js";

export async function renderEmployeesDirectory(main, res, query) {
  const { countEl, body } = viewPage(main, {
    title: workspaceTitle(res), description: res.description,
    switcher: viewSwitcher(res, query, "bespoke"),
    create: res.canCreate && canWrite(res.schema) ? h("button", { class: "btn btn-primary", onclick: () => openCreateModal(res) }, icon("plus"), "New employee") : null,
  });
  body.append(h("div", { class: "px-4 sm:px-6 pb-6 space-y-3" }, h("div", { class: "skeleton h-5 w-40" }), h("div", { class: "cardgrid" }, Array.from({ length: 6 }, () => h("div", { class: "skeleton h-24" })))));

  let data;
  try {
    data = await fetchRows(res, {
      fields: ["name", "job_title", "work_email", "department_id", "manager_id"],
      expand: ["department_id", "manager_id"],
      q: query.q || undefined, order: "name",
    });
  } catch (e) {
    clear(body).append(errorBlock(e, "employees"));
    return;
  }
  countEl.textContent = countText(data);
  if (!data.rows.length) {
    clear(body).append(emptyState({ icon: "badge", title: "No employees here", message: "Nothing that your roles let you see." }));
    return;
  }

  // Group by department, alphabetically; employees without one go last.
  const groups = new Map();
  for (const r of data.rows) {
    const key = r.department?.name || "";
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(r);
  }
  const ordered = [...groups.entries()].sort(([a], [b]) => (a === "") - (b === "") || a.localeCompare(b));

  clear(body).append(h("div", { class: "px-4 sm:px-6 pb-6 space-y-5" }, ordered.map(([dept, rows]) =>
    h("section", { "aria-label": dept || "No department" },
      h("div", { class: "flex items-baseline gap-2 mb-2" },
        h("h2", { class: "text-sm font-semibold text-ink" }, dept || "No department"),
        h("span", { class: "text-xs text-ink-3 tabular-nums" }, `${rows.length} ${rows.length === 1 ? "person" : "people"}`)),
      h("div", { class: "cardgrid" }, rows.map((r) => recordCard(res, r, [
        h("div", { class: "flex items-center gap-2.5" },
          h("span", { "data-photo": r.id, class: "shrink-0" }, avatar(r.name, "w-9 h-9 text-xs")),
          h("div", { class: "min-w-0 flex-1" },
            h("p", { class: "text-sm font-medium text-ink truncate" }, r.name),
            r.job_title ? h("p", { class: "text-xs text-ink-3 truncate" }, r.job_title) : null,
            companyLine(res, r))),
        r.work_email || r.manager ? h("div", { class: "pt-1 space-y-0.5 min-w-0" },
          r.work_email ? h("a", { href: "mailto:" + r.work_email, class: "block text-xs text-ink-2 hover:text-accent hover:underline truncate", onclick: (e) => e.stopPropagation() }, r.work_email) : null,
          r.manager ? h("p", { class: "text-2xs text-ink-3 truncate" }, `Reports to ${r.manager.name}`) : null) : null,
      ])))))));
  // their photos (a private slot: fetched with the session); initials stay for people without one
  const all = ordered.flatMap(([, rows]) => rows.map((r) => r.id));
  slotPhotos("hr.employee", "photo", all).then(({ map, dispose }) => {
    if (!main.isConnected) return dispose();
    main.addEventListener("view:leave", dispose, { once: true });
    for (const el of body.querySelectorAll("[data-photo]")) {
      const url = map.get(Number(el.dataset.photo));
      if (url) el.replaceChildren(h("img", { src: url, alt: "", class: "w-9 h-9 rounded-full object-cover" }));
    }
  });
  reloadOnCompanyChange(main);
}
