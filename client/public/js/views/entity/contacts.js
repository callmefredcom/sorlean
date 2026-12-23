// Contacts directory: card grid with section chips (companies, people, customers, suppliers) and search.
import { canWrite } from "../../state.js";
import { h, icon, clear, fill, badge, avatar, emptyState, debounce, humanizeValue } from "../../ui.js";
import { setQuery } from "../../router.js";
import { openCreateModal } from "../../forms.js";
import { workspaceTitle } from "../shell.js";
import { fetchRows, countText, viewPage, chipRow, gridSkeleton, errorBlock, recordCard, companyLine, reloadOnCompanyChange } from "./common.js";
import { viewSwitcher } from "./index.js";

const SECTIONS = [
  { key: "all", label: "All" },
  { key: "companies", label: "Companies", filter: { kind: { eq: "company" } } },
  { key: "people", label: "People", filter: { kind: { eq: "person" } } },
  { key: "customers", label: "Customers", filter: { is_customer: { eq: true } } },
  { key: "suppliers", label: "Suppliers", filter: { is_supplier: { eq: true } } },
];

export async function renderContactsDirectory(main, res, query) {
  const title = workspaceTitle(res);
  const { countEl, toolbar, body } = viewPage(main, {
    title, description: res.description,
    switcher: viewSwitcher(res, query, "bespoke"),
    create: res.canCreate && canWrite(res.schema) ? h("button", { class: "btn btn-primary", onclick: () => openCreateModal(res) }, icon("plus"), "New contact") : null,
  });
  let section = "all";
  let q = query.q || "";

  const searchInput = res.search ? h("input", { type: "search", class: "input pl-8 w-full sm:w-64", placeholder: `Search ${title.toLowerCase()}…`, value: q, "aria-label": "Search contacts" }) : null;
  searchInput?.addEventListener("input", debounce(() => {
    q = searchInput.value.trim();
    setQuery({ q: q || undefined });
    load();
  }, 250));

  function drawToolbar() {
    fill(toolbar,
      searchInput ? h("div", { class: "relative w-full sm:w-auto" }, h("span", { class: "absolute left-2.5 top-2 text-ink-3 pointer-events-none" }, icon("search", "w-4 h-4")), searchInput) : null,
      chipRow(SECTIONS, section, (k) => { section = k; drawToolbar(); load(); }, "Contact sections"));
  }
  drawToolbar();

  let ctrl = null;
  async function load() {
    ctrl?.abort();
    const mine = ctrl = new AbortController();
    if (!body.firstChild) body.append(gridSkeleton());
    body.firstChild.classList?.add("opacity-60");
    try {
      const data = await fetchRows(res, {
        fields: ["name", "kind", "city", "country_id", "email", "phone", "extra"],
        expand: ["country_id"],
        filter: SECTIONS.find((s) => s.key === section)?.filter,
        q, order: "name", signal: mine.signal,
      });
      if (mine !== ctrl) return;
      countEl.textContent = countText(data);
      draw(data.rows);
    } catch (e) {
      if (e.name === "AbortError" || mine !== ctrl || e.status === 401) return;
      countEl.textContent = "";
      clear(body).append(errorBlock(e, "contacts"));
    }
  }

  function draw(rows) {
    if (!rows.length) {
      clear(body).append(emptyState({ icon: "users", title: q ? "No matching contacts" : "No contacts here", message: q ? "Try another search or section." : "Nothing in this section that your roles let you see." }));
      return;
    }
    clear(body).append(h("div", { class: "px-4 sm:px-6 pb-6" }, h("div", { class: "cardgrid" }, rows.map((r) => {
      const tier = typeof r.extra?.customer_tier === "string" ? r.extra.customer_tier : null;
      return recordCard(res, r, [
        h("div", { class: "flex items-center gap-2.5" },
          avatar(r.name, "w-8 h-8 text-xs"),
          h("div", { class: "min-w-0 flex-1" },
            h("p", { class: "text-sm font-medium text-ink truncate" }, r.name),
            h("p", { class: "text-xs text-ink-3 truncate" }, [r.city, r.country?.name].filter(Boolean).join(", ") || "—"),
            companyLine(res, r)),
          badge(r.kind, r.kind === "company" ? "badge-blue" : "badge-gray")),
        r.email || r.phone || tier ? h("div", { class: "flex flex-wrap items-center gap-x-3 gap-y-1 pt-1 min-w-0" },
          r.email ? h("a", { href: "mailto:" + r.email, class: "text-xs text-ink-2 hover:text-accent hover:underline truncate max-w-full", onclick: (e) => e.stopPropagation() }, r.email) : null,
          r.phone ? h("a", { href: "tel:" + r.phone, class: "text-xs text-ink-2 hover:text-accent hover:underline whitespace-nowrap", onclick: (e) => e.stopPropagation() }, r.phone) : null,
          tier ? h("span", { class: "badge badge-violet", title: "Customer tier (custom field)" }, humanizeValue(tier)) : null) : null,
      ]);
    }))));
  }

  await load();
  reloadOnCompanyChange(main);
}
