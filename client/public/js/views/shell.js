// App shell: sidebar navigation (curated workspace + every resource from the spec), top bar.
import { session, get } from "../api.js";
import { spec, listHref, humanize } from "../spec.js";
import { state, canRead, isStaff, isShowroom, permission, prefs, applyTheme, currentTheme, inSetup } from "../state.js";
import { h, icon, logo, avatar, popover, menuItem, clear, fill, closePopovers, toast } from "../ui.js";
import { openPalette } from "./palette.js";
import { createChat, BANNER } from "./assistant.js";
import { storedSeats, switchSeatDialog } from "./setup.js";
import { startNotifier } from "./activity.js";
import { openOffice } from "./alive_office.js";
import { openBuildYourself } from "./build_yourself.js";
import { myNotifications } from "./users.js";

// module: the wizard module an entry belongs to (a visitor's workspace shows only the modules of their setup);
// staff: internal users only (portal customers get neither an inbox nor the workflow pages); domain: needs read access there
export const WORKSPACE = [
  { label: "It Is Alive", icon: "pulse", href: "/app/alive", alive: true },
  { label: "Dashboard", icon: "home", href: "/app/" },
  { label: "My work", icon: "inbox", href: "/app/work", staff: true, domain: "comms" },
  { label: "Activity", icon: "history", href: "/app/activity", domain: "core" },
  { label: "Contacts", icon: "users", res: "core/parties", module: "contacts" },
  { label: "Leads", icon: "target", res: "crm/leads", module: "crm" },
  { label: "Quotations & Orders", icon: "cart", res: "sales/sales_orders", module: "sales" },
  { label: "Invoices", icon: "receipt", res: "accounting/journal_entries", view: "invoices", module: "accounting" },
  { label: "Finance", icon: "pulse", href: "/app/finance", domain: "accounting", module: "accounting" },
  { label: "Bank", icon: "bank", href: "/app/bank", domain: "accounting", module: "accounting" },
  { label: "Products", icon: "box", res: "catalog/products", module: "catalog" },
  { label: "Inventory", icon: "warehouse", href: "/app/inventory", staff: true, domain: "inventory", module: "inventory" },
  { label: "Point of sale", icon: "store", href: "/app/pos", staff: true, domain: "pos", module: "pos" },
  { label: "Plant floor", icon: "gauge", href: "/app/floor", staff: true, domain: "mfg", module: "mfg" },
  { label: "Website", icon: "globe", href: "/app/website", domain: "web", module: "web" },
  { label: "Employees", icon: "badge", res: "hr/employees", module: "people" },
  { label: "Projects", icon: "folder", res: "project/projects", module: "project" },
  { label: "Tasks", icon: "checkSquare", res: "project/tasks", module: "project" },
  { label: "Workflows", icon: "workflow", href: "/app/workflows", staff: true, domain: "core" },
  { label: "Custom", icon: "grid", href: "/app/extensions", extensions: true },
  { label: "Users & access", icon: "userCheck", href: "/app/users", admin: true },
  { label: "Domains", icon: "columns", href: "/app/domains", admin: true },
  { label: "Assistant", icon: "sparkles", href: "/app/assistant" },
  { label: "Insights", icon: "pulse", href: "/app/insights", staff: true, domain: "core" },
  { label: "AI usage", icon: "gauge", href: "/app/ai-usage" },
  { label: "Schema", icon: "database", href: "/app/schema" },
  { label: "API playground", icon: "code", href: "/app/api" },
  { label: "Help", icon: "info", href: "/app/help" },
];

/** Friendly name for a resource that has a curated workspace entry (core/parties -> Contacts). */
export function workspaceTitle(res) {
  return WORKSPACE.find((w) => w.res === res.key && !w.view)?.label || res.title;
}

/** Preset list views reachable from the workspace (?view=...). */
export const VIEWS = {
  invoices: { title: "Invoices", res: "accounting/journal_entries", filter: { type: { in: ["customer_invoice", "customer_credit_note"] } }, order: "-date",
    description: "Customer invoices and credit notes." },
};

let els = {};

export function renderShell(root, { onSignOut, onSwitchSeat }) {
  const nav = h("nav", { class: "flex-1 overflow-y-auto scroll-thin px-2 pb-4", "aria-label": "Main" });
  const sidebar = h("aside", { id: "sidebar", class: "fixed inset-y-0 left-0 z-50 w-64 -translate-x-full lg:translate-x-0 lg:z-20 transition-transform bg-surface lg:bg-bg border-r border-line flex flex-col" },
    h("div", { class: "h-14 flex items-center px-4 gap-2" },
      h("a", { href: "/", "aria-label": "About SORlean (landing page)", class: "rounded-md" }, logo(26)),
      h("span", { class: "flex-1" }),
      h("button", { class: "btn btn-ghost btn-icon btn-sm lg:hidden", "aria-label": "Close menu", onclick: () => toggleSidebar(false) }, icon("x"))),
    nav);
  const scrim = h("div", { class: "fixed inset-0 z-40 bg-black/30 lg:hidden", hidden: true, onclick: () => toggleSidebar(false) });

  const companyBtn = companySwitcher();
  const themeBtn = h("button", { class: "btn btn-ghost btn-icon", "aria-label": "Toggle dark mode", title: "Toggle dark mode",
    onclick: () => { applyTheme(currentTheme() === "dark" ? "light" : "dark"); themeBtn.replaceChildren(icon(currentTheme() === "dark" ? "sun" : "moon")); } },
  icon(currentTheme() === "dark" ? "sun" : "moon"));
  const userBtn = h("button", { class: "btn btn-ghost h-8 px-1.5 gap-2", "aria-label": "Account menu", "aria-haspopup": "menu", onclick: () => userMenu(userBtn, onSignOut, onSwitchSeat) },
    avatar(state.displayName), h("span", { class: "hidden md:inline text-sm text-ink max-w-[140px] truncate" }, state.displayName),
    icon("chevronDown", "w-3.5 h-3.5 text-ink-3 hidden md:block"));
  const isMac = /Mac|iPhone|iPad/.test(navigator.platform);
  const searchBtn = h("button", { class: "flex items-center gap-2 h-8 w-full max-w-md px-2.5 rounded-md border border-line bg-surface text-sm text-ink-3 hover:border-line-strong transition-colors", onclick: () => openPalette(), "aria-label": "Search (Ctrl+K)" },
    icon("search", "w-4 h-4"), h("span", { class: "flex-1 text-left truncate" }, "Search or jump to…"),
    h("span", { class: "hidden sm:flex gap-0.5" }, h("kbd", { class: "kbd" }, isMac ? "⌘" : "Ctrl"), h("kbd", { class: "kbd" }, "K")));

  const topbar = h("header", { class: "sticky top-0 z-30 h-14 flex items-center gap-2 px-3 sm:px-4 bg-bg/85 backdrop-blur border-b border-line" },
    h("button", { class: "btn btn-ghost btn-icon lg:hidden", "aria-label": "Open menu", "aria-controls": "sidebar", onclick: () => toggleSidebar(true) }, icon("menu")),
    h("div", { class: "flex-1 min-w-0 flex" }, searchBtn),
    livePill(), setupChip(), buildBtn(), companyBtn, themeBtn, userBtn);

  const main = h("main", { id: "main", class: "min-w-0", tabindex: "-1" });
  const dock = assistantDock();
  clear(root).append(sidebar, scrim, h("div", { class: "lg:pl-64 min-h-screen flex flex-col" }, topbar, showroomNote(), main), dock.fab, dock.panel);
  els = { nav, sidebar, scrim, main, dock };
  renderNav();
  updateDock();
  if (dock.wasOpen()) dock.open(false);
  startNotifier();   // the events of this person's notification rules, top right, on every page
  // the living company's entry shows only on a server that runs one (GET /demo/alive is public)
  if (state.aliveRunning === undefined) {
    get("/demo/alive", null, { auth: false }).then((s) => { state.aliveRunning = !!s?.running; if (state.aliveRunning) renderNav(); }, () => { state.aliveRunning = false; });
  }
  return main;
}

/** In the living company: a pulsing LIVE pill to its page, and the office one click away. */
function livePill() {
  if (!state.me?.alive) return null;
  return h("div", { class: "inline-flex items-center h-8 rounded-md border border-emerald-500/30 bg-emerald-500/10 text-xs text-ink whitespace-nowrap" },
    h("a", { href: "/app/alive", class: "inline-flex items-center gap-1.5 h-full pl-2.5 pr-2 font-semibold text-emerald-700 dark:text-emerald-300", title: "This company is alive: a virtual team is working in it right now" },
      h("span", { class: "relative flex w-2 h-2" }, h("span", { class: "absolute inline-flex h-full w-full rounded-full bg-emerald-400 opacity-60 animate-ping" }), h("span", { class: "relative inline-flex w-2 h-2 rounded-full bg-emerald-500" })),
      "LIVE"),
    h("button", { type: "button", class: "hidden sm:inline-flex items-center gap-1 h-full px-2 border-l border-emerald-500/30 text-ink-2 hover:text-ink", onclick: () => openOffice({}) },
      icon("users", "w-3.5 h-3.5"), "Office"));
}

/** Public demo: the shared demo company is a showroom. Say so once, with the way to a company of one's own. */
function showroomNote() {
  if (state.me?.guest) return h("div", { role: "note", class: "flex flex-wrap items-center gap-x-3 gap-y-2 px-4 py-2 border-b border-accent/20 bg-accent-soft/60 text-sm text-ink" },
    icon("userCheck", "w-4 h-4 text-accent shrink-0"),
    h("span", { class: "flex-1 min-w-[12rem]" }, h("span", { class: "font-medium" }, "You are lending a hand in a living company. "),
      "For half an hour you can confirm, ship and record payments; the virtual team works around you."),
    h("a", { href: "/app/alive", class: "btn btn-sm" }, "Your tasks"));
  if (!isShowroom()) return null;
  if (state.me?.alive) return h("div", { role: "note", class: "flex flex-wrap items-center gap-x-3 gap-y-2 px-4 py-2 border-b border-emerald-500/20 bg-emerald-500/5 text-sm text-ink" },
    icon("pulse", "w-4 h-4 text-emerald-600 shrink-0"),
    h("span", { class: "flex-1 min-w-[12rem]" }, h("span", { class: "font-medium" }, "You are watching a living company. "),
      "A virtual team is working in it right now, so lists and records change as you look. Your seat is read-only."),
    h("a", { href: "/app/alive", class: "btn btn-sm" }, "What is this?"));
  return h("div", { role: "note", class: "flex flex-wrap items-center gap-x-3 gap-y-2 px-4 py-2 border-b border-accent/20 bg-accent-soft/60 text-sm text-ink" },
    icon("eye", "w-4 h-4 text-accent shrink-0"),
    h("span", { class: "flex-1 min-w-[12rem]" }, h("span", { class: "font-medium" }, "Read-only showroom. "),
      "Look at everything here. To change things, create your own company: it takes a few seconds and is yours for 24 hours."),
    h("a", { href: "/app/setup", class: "btn btn-primary btn-sm" }, icon("sparkles", "w-3.5 h-3.5"), "Create my company"));
}

/** "Your setup" in the top bar: the visitor's domains and country, and the way back to the wizard. */
function setupChip() {
  const s = state.setup;
  if (!s) return null;
  const names = s.domains.map((d) => d.replace("_ops", " ops").toUpperCase() === d.toUpperCase() && d.length <= 3 ? d.toUpperCase() : d.replace(/_/g, " "));
  return h("a", { href: "/app/setup", id: "setup-chip", class: "inline-flex items-center gap-1.5 h-8 px-2.5 rounded-md border border-accent/30 bg-accent-soft/60 text-xs text-ink hover:border-accent transition-colors whitespace-nowrap",
    title: `Your setup: ${names.join(", ")} · ${s.country}. Change setup`, "aria-label": `Your setup: ${names.join(", ")}, ${s.country}. Change setup` },
  icon("sparkles", "w-3.5 h-3.5 text-accent"), h("span", { class: "font-medium" }, "Your setup"),
  h("span", { class: "hidden md:inline text-ink-3" }, `${s.domains.length} domains · ${s.country}`),
  h("span", { class: "hidden sm:inline text-accent" }, "change"));
}

/** "Build it yourself" beside it: the prompt that has a coding agent rebuild this company in the visitor's own repository. */
function buildBtn() {
  if (!state.setup) return null;
  return h("button", { type: "button", id: "build-yourself", class: "btn btn-sm btn-primary whitespace-nowrap", title: "Build this company yourself, with your coding agent",
    "aria-label": "Build this company yourself, with your coding agent", onclick: () => openBuildYourself() },
  icon("code", "w-3.5 h-3.5"), h("span", { class: "hidden sm:inline" }, "Build it yourself"));
}

/** The record the user is looking at, if any — sent as context so "this order" means something. */
function recordContext() {
  const m = /^\/app\/r\/([^/]+)\/([^/]+)\/(\d+)$/.exec(location.pathname);
  if (!m) return null;
  const res = spec.resources.get(`${m[1]}/${m[2]}`);
  return res ? { entity: res.entity, id: Number(m[3]) } : null;
}

const PANEL_OPEN = "sorlean.assistant.panel";

/** Open (or re-mount) the assistant slide-over from another view — a record's Attachments tab hands
 *  an image over with stageImage() first; the fresh chat mount picks it up as a staged attachment. */
export function openAssistant() {
  els.dock?.open();
}

/** Floating assistant button + slide-over panel, on every signed-in view except /app/assistant itself. */
function assistantDock() {
  let chat = null;
  const body = h("div", { class: "flex-1 min-h-0 flex flex-col" });
  const fab = h("button", {
    type: "button", id: "assistant-fab", "aria-label": "Open assistant", "aria-expanded": "false",
    class: "fixed bottom-4 right-4 z-[60] w-12 h-12 rounded-full bg-accent text-accent-ink shadow-pop grid place-items-center hover:bg-accent/90 transition-colors",
    onclick: () => (panel.hidden ? open() : close()),
  }, icon("sparkles", "w-5 h-5"));
  const panel = h("aside", {
    id: "assistant-panel", hidden: true, "aria-label": "Assistant panel",
    class: "fixed inset-y-0 right-0 z-[70] w-full sm:w-[420px] sm:max-w-[90vw] bg-surface border-l border-line shadow-modal flex flex-col animate-slide-in",
  },
  h("div", { class: "h-12 shrink-0 flex items-center gap-2 px-3 border-b border-line" },
    icon("sparkles", "w-4 h-4 text-accent"),
    h("h2", { class: "text-sm font-semibold flex-1 min-w-0 truncate" }, "Assistant"),
    h("a", { href: "/app/assistant", class: "btn btn-ghost btn-sm", onclick: () => close(false) }, "Open full view"),
    h("button", { type: "button", class: "btn btn-ghost btn-sm", onclick: () => chat?.clearThread() }, "Clear"),
    h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Close assistant", onclick: () => close() }, icon("x"))),
  h("p", { class: "shrink-0 px-3 py-1.5 text-2xs text-ink-3 border-b border-line bg-subtle/60" }, BANNER),
  body);

  function open(focus = true) {
    panel.hidden = false;
    fab.setAttribute("aria-expanded", "true");
    chat = createChat({ compact: true, getContext: recordContext });   // fresh mount: picks up the shared thread
    fill(body, chat.el);
    try { sessionStorage.setItem(PANEL_OPEN, "1"); } catch { /* storage blocked */ }
    if (focus) chat.focus();
  }
  function close(focusBack = true) {
    if (panel.hidden) return;
    panel.hidden = true;
    fab.setAttribute("aria-expanded", "false");
    clear(body); chat = null;
    try { sessionStorage.removeItem(PANEL_OPEN); } catch { /* storage blocked */ }
    if (focusBack) fab.focus();
  }
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && !panel.hidden && document.body.contains(panel)
        && !document.querySelector("#modals > *") && !document.querySelector("[data-popover]")) { e.stopPropagation(); close(); }
  }, true);
  const wasOpen = () => { try { return sessionStorage.getItem(PANEL_OPEN) === "1"; } catch { return false; } };
  return { fab, panel, open, close, wasOpen };
}

/** The FAB lives on every signed-in view except the full assistant page; toasts move up out of its way. */
function updateDock() {
  if (!els.dock) return;
  const onAssistant = location.pathname.startsWith("/app/assistant");
  els.dock.fab.hidden = onAssistant;
  if (onAssistant) els.dock.close(false);
  const toasts = document.getElementById("toasts");
  if (toasts) toasts.style.bottom = onAssistant ? "" : "5rem";
}

function toggleSidebar(open) {
  els.sidebar.classList.toggle("-translate-x-full", !open);
  els.scrim.hidden = !open;
  if (open) els.sidebar.querySelector("a,button")?.focus();
}

function hrefOf(item) {
  if (item.href) return item.href;
  const r = spec.resources.get(item.res);
  return r ? listHref(r, item.view ? { view: item.view } : null) : null;
}

window.addEventListener("domains:changed", () => { if (els.nav) renderNav(); });   // a domain switched on or off (views/domains.js)

function renderNav() {
  const { nav } = els;
  const items = WORKSPACE.filter((it) => (!it.alive || state.aliveRunning) && (!it.extensions || state.extensions.length) && (!it.staff || isStaff()) && (!it.domain || canRead(it.domain)) && (!it.admin || permission("core")?.level === "admin")
    && (!it.res || (spec.resources.get(it.res) && canRead(it.res.split("/")[0])))
    && (!state.setup || !it.module || state.setup.domains.includes(it.module)));   // a visitor's sidebar follows their setup
  const filter = h("input", { class: "input h-7 text-xs", placeholder: "Filter resources…", "aria-label": "Filter resources" });
  const groups = h("div", { class: "space-y-0.5" });
  const open = prefs.get("navAllOpen", false);
  // a visitor's list is collapsed to the domains of their setup unless they ask for everything
  const showAll = !state.setup || prefs.get("navShowAll", false);
  const showAllBtn = state.setup ? h("button", { type: "button", class: "btn btn-ghost btn-sm w-full justify-start text-xs text-ink-3", "aria-pressed": showAll ? "true" : "false",
    onclick: () => { prefs.set("navShowAll", !showAll); renderNav(); } }, icon(showAll ? "eyeOff" : "grid", "w-3.5 h-3.5"), showAll ? "Only my setup" : "Show everything") : null;
  const all = h("details", { class: "group/all mt-4", open },
    h("summary", { class: "list-none cursor-pointer select-none flex items-center gap-1 px-2 h-7 text-2xs uppercase tracking-wide font-semibold text-ink-3 hover:text-ink rounded-md" },
      icon("chevronRight", "w-3 h-3 transition-transform group-open/all:rotate-90"), showAll ? "All resources" : "Your resources"),
    h("div", { class: "px-1 pt-1 pb-2 space-y-1" }, filter, showAllBtn), groups);
  all.addEventListener("toggle", () => prefs.set("navAllOpen", all.open));

  const byDomain = new Map();
  for (const r of spec.resources.values()) {
    if (!canRead(r.schema) || (!showAll && !inSetup(r.schema))) continue;
    if (!byDomain.has(r.schema)) byDomain.set(r.schema, []);
    byDomain.get(r.schema).push(r);
  }
  const openDomains = new Set(prefs.get("navDomains", []));
  function drawGroups(q) {
    groups.replaceChildren();
    q = q.toLowerCase();
    for (const d of spec.domains) {
      const list = (byDomain.get(d.name) || []).filter((r) => !q || r.title.toLowerCase().includes(q) || r.entity.includes(q)).sort((a, b) => a.title.localeCompare(b.title));
      if (!list.length) continue;
      const det = h("details", { class: "group/d", open: !!q || openDomains.has(d.name) },
        h("summary", { class: "list-none cursor-pointer select-none nav-item", title: d.description },
          icon("chevronRight", "w-3 h-3 text-ink-3 transition-transform group-open/d:rotate-90"),
          h("span", { class: "flex-1 truncate" }, humanize(d.name)),
          h("span", { class: "text-2xs text-ink-3 tabular-nums" }, String(list.length))),
        h("div", { class: "pl-4 py-0.5 space-y-px" }, list.map((r) => h("a", { href: listHref(r), class: "nav-item h-6 text-xs", "data-nav": listHref(r), title: r.entity }, h("span", { class: "truncate" }, r.title)))));
      det.addEventListener("toggle", () => {
        if (q) return;
        det.open ? openDomains.add(d.name) : openDomains.delete(d.name);
        prefs.set("navDomains", [...openDomains]);
      });
      groups.append(det);
    }
    if (!groups.children.length) groups.append(h("p", { class: "px-2 py-1 text-xs text-ink-3" }, "No matching resource"));
    markActive();
  }
  filter.addEventListener("input", () => drawGroups(filter.value.trim()));
  drawGroups("");

  nav.replaceChildren(
    h("p", { class: "px-2 h-7 flex items-center text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "Workspace"),
    h("div", { class: "space-y-px" }, items.map((it) => h("a", { href: hrefOf(it), class: "nav-item", "data-nav": hrefOf(it) }, icon(it.icon, "w-4 h-4 text-ink-3"), h("span", { class: "truncate" }, it.label)))),
    all);
  markActive();
}

export function markActive() {
  if (!els.nav) return;
  updateDock();
  const here = location.pathname + location.search;
  const path = location.pathname;
  let best = null, bestLen = -1;
  for (const a of els.nav.querySelectorAll("[data-nav]")) {
    const target = a.dataset.nav;
    const [tPath, tQuery] = target.split("?");
    let len = -1;
    if (target === here) len = 10000;
    else if (tPath === "/app/" ? path === "/app/" || path === "/app" : (path === tPath || path.startsWith(tPath + "/")) && (!tQuery || here.includes(tQuery))) len = tPath.length + (tQuery ? 1 : 0);
    if (!tQuery && /[?&]view=/.test(location.search) && path === tPath) len = Math.min(len, 0);
    if (len > bestLen) { best = a; bestLen = len; }
  }
  els.nav.querySelectorAll("[aria-current]").forEach((a) => a.removeAttribute("aria-current"));
  if (best && bestLen >= 0) best.setAttribute("aria-current", "page");
  toggleSidebar(false);
}

function companySwitcher() {
  const comps = state.companies;
  if (comps.length <= 1) return h("span", { class: "hidden sm:flex items-center gap-1.5 text-xs text-ink-3 px-2", title: "Company" }, icon("building", "w-3.5 h-3.5"), comps[0]?.name || "");
  const label = () => {
    const sel = session.companies;
    if (!sel.length) return "All companies";
    if (sel.length === 1) return comps.find((c) => c.id === sel[0])?.name || `Company ${sel[0]}`;
    return `${sel.length} companies`;
  };
  const text = h("span", { class: "hidden sm:inline max-w-[160px] truncate" }, label());
  const btn = h("button", { class: "btn btn-ghost gap-1.5", "aria-haspopup": "dialog", "aria-label": "Switch company", title: "Companies in scope" },
    icon("building", "w-4 h-4 text-ink-3"), text, icon("chevronDown", "w-3.5 h-3.5 text-ink-3 hidden sm:block"));
  btn.addEventListener("click", () => {
    const chosen = new Set(session.companies);
    const boxes = comps.map((c) => {
      const cb = h("input", { type: "checkbox", class: "w-4 h-4 accent-[rgb(var(--accent))]", checked: !chosen.size || chosen.has(c.id), value: c.id });
      return { c, cb, el: h("label", { class: "menu-item cursor-pointer" }, cb, h("span", { class: "flex-1 truncate" }, c.name)) };
    });
    const apply = () => {
      const ids = boxes.filter((b) => b.cb.checked).map((b) => b.c.id);
      session.companies = ids.length === comps.length ? [] : ids;
      text.textContent = label();
      closePopovers();
      toast(ids.length && ids.length < comps.length ? `Showing ${label()}` : "Showing all your companies", { kind: "info" });
      window.dispatchEvent(new CustomEvent("companies:changed"));
    };
    popover(btn, h("div", { class: "w-64" },
      h("p", { class: "px-2 pt-1 pb-1.5 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "Companies in scope"),
      boxes.map((b) => b.el),
      h("div", { class: "flex justify-between gap-2 p-1 pt-2 border-t border-line mt-1" },
        h("button", { class: "btn btn-ghost btn-sm", onclick: () => boxes.forEach((b) => (b.cb.checked = true)) }, "Select all"),
        h("button", { class: "btn btn-primary btn-sm", onclick: apply }, "Apply"))), { align: "right", role: "dialog" });
  });
  return btn;
}

function userMenu(anchor, onSignOut, onSwitchSeat) {
  const me = state.me;
  const restrictions = Object.entries(me.field_restrictions || {});
  const seats = storedSeats();
  popover(anchor, h("div", { class: "w-72" },
    h("div", { class: "flex items-center gap-2.5 px-2 pt-2 pb-2.5" },
      avatar(state.displayName, "w-9 h-9 text-xs"),
      h("div", { class: "min-w-0" },
        h("p", { class: "text-sm font-medium truncate" }, state.displayName),
        h("p", { class: "text-xs text-ink-3 truncate" }, `@${me.user?.login} · ${me.user?.kind}`))),
    h("div", { class: "px-2 pb-2 flex flex-wrap gap-1" }, (me.roles?.length ? me.roles : [me.user?.kind === "system" ? "system (all access)" : "no roles"]).map((r) => h("span", { class: "badge badge-blue" }, r.replace(/_/g, " ")))),
    restrictions.length ? h("div", { class: "mx-1 mb-1 p-2 rounded-md bg-subtle text-xs" },
      h("p", { class: "font-medium text-ink-2 mb-1 flex items-center gap-1" }, icon("eyeOff", "w-3.5 h-3.5"), "Field restrictions"),
      h("ul", { class: "space-y-0.5 text-ink-3" }, restrictions.map(([ent, r]) => h("li", {},
        h("span", { class: "font-mono text-ink-2" }, ent), ": ",
        [r.hidden?.length ? `hidden ${r.hidden.join(", ")}` : null, r.readonly?.filter((x) => !(r.hidden || []).includes(x)).length ? `read-only ${r.readonly.filter((x) => !(r.hidden || []).includes(x)).join(", ")}` : null].filter(Boolean).join("; "))))) : null,
    h("div", { class: "border-t border-line mt-1 pt-1" },
      seats?.users?.length && onSwitchSeat ? menuItem("Switch seat", () => { closePopovers(); switchSeatDialog(onSwitchSeat); }, { icon: "users" }) : null,
      state.setup ? menuItem("Change setup", () => { closePopovers(); location.assign("/app/setup"); }, { icon: "sparkles" }) : null,
      menuItem("My notifications", () => { closePopovers(); myNotifications(); }, { icon: "inbox" }),
      menuItem("Sign out", onSignOut, { icon: "logout" }))), { align: "right" });
}
