// Dashboard: KPI tiles (count=true&limit=1), recent business events, recently updated records.
import { get } from "../api.js";
import { spec, listHref, recordHref, labelOf, humanize, singularTitle } from "../spec.js";
import { onboardingStatus } from "../docs.js";
import { state, canRead, isStaff, inSetup } from "../state.js";
import { h, icon, clear, badge, fmtMoney, fmtRelative, fmtDateTime, emptyState, humanizeValue } from "../ui.js";

// filter may be a function (evaluated at render: the signed-in user's id); href overrides the list link; staff = internal users only
const KPIS = [
  { label: "My work", res: "comms/activities", filter: () => ({ owner_id: state.me?.user?.id, state: "planned" }), icon: "inbox", href: "/app/work", staff: true },
  { label: "Open leads", res: "crm/leads", filter: { status: "open" }, icon: "target", module: "crm" },
  { label: "Quotations", res: "sales/sales_orders", filter: { state: { in: ["draft", "sent"] } }, icon: "cart", module: "sales" },
  { label: "Confirmed orders", res: "sales/sales_orders", filter: { state: "confirmed" }, icon: "check", module: "sales" },
  { label: "Unpaid invoices", res: "accounting/journal_entries", view: "invoices", filter: { and: [{ type: "customer_invoice" }, { state: "posted" }, { payment_status: { in: ["not_paid", "partial"] } }] }, icon: "receipt", sum: "balance_due", module: "accounting" },
  { label: "Open tasks", res: "project/tasks", filter: { state: { in: ["in_progress", "waiting", "changes_requested", "approved"] } }, icon: "checkSquare", module: "project", setupOnly: true },
  { label: "Employees", res: "hr/employees", filter: { active: true }, icon: "badge", module: "people", setupOnly: true },
  { label: "Needs attention", res: "core/workflow_runs", filter: { status: "attention" }, icon: "alert", href: "/app/workflows", staff: true, sub: "workflow runs with a failed step" },
];

// "New here?" prompt until the onboarding checklist is done or dismissed (both remembered per browser)
const DISMISSED = "sorlean.onboarding.dismissed";
function onboardingBanner() {
  const slot = h("div", { hidden: true });
  try { if (localStorage.getItem(DISMISSED)) return slot; } catch { /* storage blocked: show it */ }
  onboardingStatus().then(({ done, total }) => {
    if (!total || done >= total || !slot.isConnected) return;
    const close = h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm text-ink-3", "aria-label": "Hide the getting-started prompt" }, icon("x", "w-4 h-4"));
    close.addEventListener("click", () => { try { localStorage.setItem(DISMISSED, "1"); } catch { /* hidden for this visit */ } slot.remove(); });
    slot.replaceChildren(h("section", { class: "card px-4 py-3 flex flex-wrap items-center gap-3 border-accent/30 bg-accent-soft/40", "aria-label": "Getting started" },
      icon("sparkles", "w-5 h-5 text-accent shrink-0"),
      h("div", { class: "flex-1 min-w-[200px]" },
        h("p", { class: "text-sm font-medium text-ink" }, done ? "Keep going with the guided tour" : "New here? Take the guided tour"),
        h("p", { class: "text-xs text-ink-2" }, done ? `${done} of ${total} steps done.` : `${total} short steps, about 20 minutes, all in this demo.`)),
      h("a", { href: "/app/help/start", class: "btn btn-primary btn-sm" }, done ? "Continue" : "Start the tour"),
      close));
    slot.hidden = false;
  }).catch(() => {});
  return slot;
}

export async function renderDashboard(main) {
  document.title = "Dashboard — SORlean";
  const hour = new Date().getHours();
  const greet = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening";
  const tiles = h("div", { class: "grid grid-cols-2 lg:grid-cols-4 gap-3" });
  const website = h("div", { class: "empty:hidden" });
  const feed = h("ol", { class: "divide-y divide-line" });
  const recent = h("div", { class: "divide-y divide-line" });
  clear(main).append(h("div", { class: "px-4 sm:px-6 py-6 space-y-6 animate-fade-in max-w-[1400px]" },
    h("div", {},
      h("h1", { class: "text-xl font-semibold tracking-tight" }, `${greet}, ${state.displayName.split(" ")[0]}`),
      h("p", { class: "text-sm text-ink-3 mt-0.5" }, state.setup ? `Here's where things stand at ${state.setup.name}.` : "Here's where things stand across your companies.")),
    onboardingBanner(),
    tiles,
    website,
    h("div", { class: "grid grid-cols-1 lg:grid-cols-5 gap-4" },
      h("section", { class: "card lg:col-span-3 overflow-hidden" },
        h("div", { class: "flex items-center justify-between px-4 h-11 border-b border-line" },
          h("h2", { class: "text-sm font-semibold" }, "Recently updated"),
          h("span", { class: "text-2xs text-ink-3" }, "Quotations, orders and leads")),
        recent),
      h("section", { class: "card lg:col-span-2 overflow-hidden" },
        h("div", { class: "flex items-center justify-between px-4 h-11 border-b border-line" },
          h("h2", { class: "text-sm font-semibold flex items-center gap-1.5" }, icon("pulse", "w-4 h-4 text-accent"), "Business events"),
          spec.resources.get("core/events") ? h("a", { href: listHref(spec.resources.get("core/events"), { order: "-id" }), class: "text-xs text-ink-3 hover:text-ink" }, "All events") : null),
        feed))));

  // the public website: a separate head (./site.sh), linked here once a site has a web address
  if (canRead("web") && inSetup("web")) websiteCard(website);

  // KPI tiles
  for (const k of KPIS) {
    const r = spec.resources.get(k.res);
    if (!r || !canRead(r.schema)) continue;
    if (k.staff && !isStaff()) continue;
    if (k.module && (state.setup ? !state.setup.domains.includes(k.module) : k.setupOnly)) continue;   // a visitor's tiles follow their setup
    const filter = typeof k.filter === "function" ? k.filter() : k.filter;
    const value = h("p", { class: "text-2xl font-semibold tracking-tight tabular-nums mt-1" }, h("span", { class: "skeleton inline-block h-7 w-12 align-middle" }));
    const sub = h("p", { class: "text-xs text-ink-3 mt-0.5 h-4 truncate" }, k.sub || "");
    const href = k.href || listHref(r, { ...(k.view ? { view: k.view } : {}), ...(rawFilterParam(filter) ? { f: rawFilterParam(filter) } : {}) });
    tiles.append(h("a", { href, class: "card p-4 hover:border-line-strong hover:shadow-sm transition group" },
      h("div", { class: "flex items-center justify-between" },
        h("p", { class: "text-xs font-medium text-ink-2" }, k.label),
        h("span", { class: "w-7 h-7 rounded-md bg-accent-soft text-accent grid place-items-center" }, icon(k.icon, "w-3.5 h-3.5"))),
      value, sub));
    (async () => {
      try {
        const page = await get(r.path, { filter, count: "true", limit: k.sum ? 200 : 1, fields: k.sum ? `id,${k.sum},currency_id` : "id", expand: k.sum ? "currency_id" : undefined });
        value.textContent = (page.total ?? page.data.length).toLocaleString();
        if (k.sum && page.data.length) {
          const byCur = new Map();
          for (const row of page.data) {
            const code = row.currency?.code || "";
            byCur.set(code, (byCur.get(code) || 0) + Number(row[k.sum] || 0));
          }
          sub.textContent = [...byCur].map(([c, v]) => fmtMoney(v, c)).join(" · ") + (page.next_cursor ? "+" : "") + " outstanding";
        } else if (k.sum) sub.textContent = "Nothing outstanding";
      } catch (e) {
        value.textContent = "—";
        // 403 permission_denied: no read access to this domain.
        sub.textContent = e.status === 403 ? "Not allowed for your roles" : "Unavailable";
        if (e.status !== 403 && e.status !== 401) sub.title = e.detail || e.message || "";
      }
    })();
  }
  if (!tiles.children.length) tiles.replaceWith(emptyState({ icon: "shield", title: "No dashboards for your roles", message: "Use search or the sidebar to find what you can access." }));

  // Events feed
  (async () => {
    const r = spec.resources.get("core/events");
    if (!r || !canRead(r.schema)) { feed.replaceChildren(h("li", { class: "px-4 py-8 text-center text-sm text-ink-3" }, "Your roles don't include the event stream.")); return; }
    feed.replaceChildren(...[1, 2, 3, 4].map(() => h("li", { class: "px-4 py-3" }, h("div", { class: "skeleton h-4 w-3/4" }))));
    try {
      const page = await get(r.path, { order: "-id", limit: 12 });
      if (!page.data.length) { feed.replaceChildren(h("li", { class: "px-4 py-8 text-center text-sm text-ink-3" }, "No events yet.")); return; }
      feed.replaceChildren(...page.data.map((ev) => {
        const target = spec.byEntity.get(ev.entity);
        const href = ev.entity_id ? recordHref(ev.entity, ev.entity_id) : null;
        const parts = String(ev.topic || "event").split(".");
        // "accounting.journal_entry.posted" on a journal entry -> "Posted"; "comms.message.posted" on an order -> "Message posted"
        const subject = parts.length > 2 && `${parts[0]}.${parts[1]}` !== ev.entity ? humanize(parts[parts.length - 2]) + " " : "";
        const verb = subject ? subject + parts[parts.length - 1].replace(/_/g, " ") : humanize(parts[parts.length - 1]);
        const what = target ? singularTitle(target) : humanize(ev.entity || "");
        const content = [h("span", { class: "w-7 h-7 rounded-full bg-subtle grid place-items-center text-ink-3 shrink-0" }, icon(topicIcon(ev.topic), "w-3.5 h-3.5")),
          h("div", { class: "min-w-0 flex-1" },
            h("p", { class: "text-sm truncate" }, h("span", { class: "font-medium" }, verb), h("span", { class: "text-ink-2" }, ` · ${what}${ev.entity_id ? " #" + ev.entity_id : ""}`)),
            h("p", { class: "text-2xs text-ink-3 font-mono truncate" }, ev.topic)),
          h("time", { class: "text-2xs text-ink-3 whitespace-nowrap", datetime: ev.occurred_at, title: fmtDateTime(ev.occurred_at) }, fmtRelative(ev.occurred_at))];
        return h("li", {}, href ? h("a", { href, class: "flex items-center gap-3 px-4 py-2.5 hover:bg-subtle" }, content) : h("div", { class: "flex items-center gap-3 px-4 py-2.5" }, content));
      }));
    } catch (e) {
      feed.replaceChildren(h("li", { class: "px-4 py-8 text-center text-sm text-ink-3" }, e.status === 403 ? "Your roles don't include the event stream." : "Events unavailable."));
    }
  })();

  // Recently updated records
  (async () => {
    const sources = ["sales/sales_orders", "crm/leads"].map((k) => spec.resources.get(k)).filter((r) => r && canRead(r.schema) && inSetup(r.schema));
    recent.replaceChildren(...[1, 2, 3, 4].map(() => h("div", { class: "px-4 py-3" }, h("div", { class: "skeleton h-4 w-2/3" }))));
    const rows = [];
    await Promise.all(sources.map(async (r) => {
      try {
        const extra = r.props.party_id ? "party_id" : undefined;
        const page = await get(r.path, { order: "-updated_at", limit: 6, expand: [extra, r.props.currency_id ? "currency_id" : null].filter(Boolean).join(",") || undefined });
        page.data.forEach((row) => rows.push({ r, row }));
      } catch { /* 403: not readable with these roles; the other source may still be */ }
    }));
    rows.sort((a, b) => String(b.row.updated_at).localeCompare(String(a.row.updated_at)));
    if (!rows.length) { recent.replaceChildren(h("p", { class: "px-4 py-8 text-center text-sm text-ink-3" }, "Nothing to show yet.")); return; }
    recent.replaceChildren(...rows.slice(0, 8).map(({ r, row }) => {
      const status = row.state || row.status;
      const amount = row.gross_total ?? row.expected_revenue;
      return h("a", { href: recordHref(r, row.id), class: "flex items-center gap-3 px-4 py-2.5 hover:bg-subtle" },
        h("span", { class: "w-7 h-7 rounded-md bg-subtle grid place-items-center text-ink-3 shrink-0" }, icon(r.entity === "crm.lead" ? "target" : "cart", "w-3.5 h-3.5")),
        h("div", { class: "min-w-0 flex-1" },
          h("p", { class: "text-sm font-medium truncate" }, labelOf(r, row)),
          h("p", { class: "text-xs text-ink-3 truncate" }, [row.party?.name, singularTitle(r)].filter(Boolean).join(" · "))),
        amount !== undefined && amount !== null ? h("span", { class: "hidden sm:block text-sm tabular-nums text-ink-2" }, fmtMoney(amount, row.currency?.code)) : null,
        status ? badge(status) : null,
        h("time", { class: "hidden md:block text-2xs text-ink-3 w-20 text-right", datetime: row.updated_at }, fmtRelative(row.updated_at)));
    }));
  })();
}

function topicIcon(topic) {
  if (/message/.test(topic)) return "message";
  if (/confirm|post|won|paid|done|validat/.test(topic)) return "check";
  if (/cancel|lost|delete/.test(topic)) return "x";
  if (/invoice|journal_entry|payment/.test(topic)) return "receipt";
  if (/order/.test(topic)) return "cart";
  return "bolt";
}

/** KPI filters link to the list with equivalent chips where they map cleanly; otherwise just the list. */
function rawFilterParam(filter) {
  const chips = [];
  const add = (f) => {
    for (const [k, v] of Object.entries(f)) {
      if (k === "and") { v.forEach(add); continue; }
      if (v && typeof v === "object" && "in" in v) chips.push({ field: k, op: "in", value: v.in, label: v.in.map(humanizeValue).join(", ") });
      else if (v && typeof v === "object") continue;
      else chips.push({ field: k, op: "eq", value: v });
    }
  };
  add(filter);
  return chips.length ? JSON.stringify(chips) : null;
}

/** A card linking to each live public website, with what came in through it: shop orders and web enquiries. */
async function websiteCard(slot) {
  let sites;
  try { sites = (await get("/web/sites", { active: true, fields: "id,name,domain", limit: 5 })).data.filter((x) => /^https?:\/\//.test(x.domain || "")); }
  catch { return; }
  for (const site of sites) {
    const count = async (path, query) => {
      try { return (await get(path, { ...query, count: true, limit: 1 })).total; } catch { return null; }
    };
    // each figure only for roles that may read it: an HR officer gets the link, not sales numbers
    const [orders, carts, leads] = await Promise.all([
      canRead("sales") ? count("/sales/sales_orders", { site_id: site.id, state: "confirmed" }) : null,
      canRead("sales") ? count("/sales/sales_orders", { site_id: site.id, state: "draft" }) : null,
      canRead("crm") ? count("/crm/leads", { site_id: site.id }) : null,
    ]);
    const stat = (n, label, href) => n == null ? null :
      h("a", { href, class: "px-3 py-2 rounded-md hover:bg-subtle" }, h("span", { class: "block text-lg font-semibold tabular-nums" }, String(n)), h("span", { class: "text-2xs text-ink-3" }, label));
    slot.append(h("section", { class: "card p-4 flex flex-wrap items-center gap-4 mb-3" },
      h("div", { class: "flex items-center gap-3 min-w-0 flex-1" },
        h("span", { class: "w-9 h-9 rounded-lg bg-accent-soft text-accent grid place-items-center shrink-0" }, icon("globe", "w-5 h-5")),
        h("div", { class: "min-w-0" },
          h("p", { class: "text-sm font-semibold truncate" }, site.name),
          h("p", { class: "text-xs text-ink-3 truncate" }, "Public website · a separate head on the same API"))),
      h("div", { class: "flex items-center gap-1" },
        stat(orders, "shop orders", `/app/r/sales/sales_orders?site_id=${site.id}`),
        stat(carts, "open carts", `/app/r/sales/sales_orders?site_id=${site.id}&state=draft`),
        stat(leads, "web enquiries", `/app/r/crm/leads?site_id=${site.id}`)),
      h("div", { class: "flex items-center gap-2" },
        h("a", { href: "/app/website", class: "btn" }, "Manage pages"),
        h("a", { href: site.domain, target: "_blank", rel: "noopener", class: "btn btn-primary" }, "Visit website", icon("external", "w-3.5 h-3.5")))));
  }
}
