// Users & access (/app/users): who can sign in, with which roles, in which companies, and whether they still can.
// Administrators invite people here (POST /auth/invitations: person + user + roles + companies, then the first sign-in
// link by mail), change their roles (core.user_set_roles), send a fresh sign-in link and deactivate or reactivate them
// (core.user_set_active). Everyone else with read access sees the list. The database enforces all of it.
// Notifications: which business events pop up for the holders of each role (core.notification_rule), and, for anyone,
// the kinds they muted for themselves (core.notification_mute).
import { get, post, del, action, ApiError } from "../api.js";
import { state, canRead, permission, isShowroom } from "../state.js";
import { h, icon, clear, avatar, badge, popover, menuItem, toast, modal, confirmDialog, emptyState, forbiddenState, fmtRelative, reportError } from "../ui.js";
import { problemBox } from "../forms.js";
import { viewPage, chipRow, reloadOnCompanyChange } from "./entity/common.js";

const KIND = { internal: ["Staff", "badge-blue"], portal: ["Portal", "badge-amber"], agent: ["Agent", "badge-violet"] };
const FILTERS = [
  { key: "all", label: "Everyone" }, { key: "internal", label: "Staff" }, { key: "portal", label: "Portal" },
  { key: "agent", label: "Agents" }, { key: "inactive", label: "Inactive" },
];
// roles a portal contact may sensibly hold, and the ones staff start with
const PORTAL_ROLES = new Set(["portal"]);
const DEFAULT_ROLES = { internal: ["employee"], portal: ["portal"] };

const canManage = () => permission("core")?.level === "admin" && !isShowroom();

export async function renderUsers(main) {
  const inviteBtn = canManage() ? h("button", { class: "btn btn-primary", onclick: () => openInvite() }, icon("plus"), "Invite user") : null;
  const notifyBtn = canRead("core") ? h("button", { class: "btn", onclick: () => notificationRules() }, icon("inbox"), "Notifications") : null;
  const { countEl, toolbar, body } = viewPage(main, {
    title: "Users & access", description: "Who can sign in, what their roles let them see and do, and the companies they work in.",
    create: h("div", { class: "flex gap-2" }, notifyBtn, inviteBtn),
  });
  if (!canRead("core")) { clear(body).append(forbiddenState("users")); return; }

  let filter = "all", q = "", data = null;
  const search = h("input", { class: "input h-8 w-full sm:w-64", type: "search", placeholder: "Search name, e-mail or login…", "aria-label": "Search users",
    oninput: () => { q = search.value.trim().toLowerCase(); draw(); } });
  const chips = h("div");
  toolbar.append(search, chips);
  const list = h("div", { class: "px-4 sm:px-6 pb-8" });
  clear(body).append(list);

  async function load() {
    list.replaceChildren(h("div", { class: "space-y-2" }, [1, 2, 3, 4].map(() => h("div", { class: "skeleton h-14" }))));
    try {
      const [users, links, roles, memberships, companies] = await Promise.all([
        get("/core/app_users", { expand: "party_id", limit: 500, order: "login" }),
        get("/core/user_roles", { limit: 5000 }),
        get("/core/roles", { limit: 200, order: "name" }),
        get("/core/user_companies", { limit: 5000 }),
        get("/core/companies", { fields: "id,name", limit: 200 }),
      ]);
      const roleById = new Map(roles.data.map((r) => [r.id, r]));
      const rolesOf = new Map(), companiesOf = new Map();
      for (const l of links.data) { if (!rolesOf.has(l.user_id)) rolesOf.set(l.user_id, []); const r = roleById.get(l.role_id); if (r) rolesOf.get(l.user_id).push(r); }
      for (const m of memberships.data) { if (!companiesOf.has(m.user_id)) companiesOf.set(m.user_id, []); companiesOf.get(m.user_id).push(m.company_id); }
      data = {
        roles: roles.data.filter((r) => r.code !== "public"),
        companies: companies.data,
        users: users.data.filter((u) => KIND[u.kind]).map((u) => ({
          ...u, name: u.party?.name || u.login, email: u.party?.email || "",
          roles: (rolesOf.get(u.id) || []).sort((a, b) => a.name.localeCompare(b.name)),
          companyIds: [u.company_id, ...(companiesOf.get(u.id) || []).filter((c) => c !== u.company_id)],
        })),
      };
      draw();
    } catch (e) {
      if (e.status === 401) return;
      list.replaceChildren(e.status === 403 ? forbiddenState("users") : problemBox(e));
    }
  }

  function visible() {
    return data.users.filter((u) =>
      (filter === "all" ? true : filter === "inactive" ? !u.active : u.kind === filter && u.active) &&
      (!q || u.name.toLowerCase().includes(q) || u.email.toLowerCase().includes(q) || u.login.toLowerCase().includes(q)));
  }

  function draw() {
    if (!data) return;
    const count = (k) => data.users.filter((u) => (k === "all" ? true : k === "inactive" ? !u.active : u.kind === k && u.active)).length;
    chips.replaceChildren(chipRow(FILTERS.map((f) => ({ ...f, count: count(f.key) })), filter, (k) => { filter = k; draw(); }, "Show"));
    const rows = visible();
    countEl.textContent = String(rows.length);
    if (!rows.length) {
      list.replaceChildren(emptyState({ icon: "users", title: q || filter !== "all" ? "No one matches" : "No users yet",
        message: canManage() ? "Invite the people who should work here: they get a sign-in link by e-mail." : "Ask an administrator to invite people.",
        action: canManage() && !q ? h("button", { class: "btn btn-primary", onclick: () => openInvite() }, icon("plus"), "Invite user") : null }));
      return;
    }
    const companyName = (id) => data.companies.find((c) => c.id === id)?.name || `Company ${id}`;
    list.replaceChildren(h("div", { class: "card divide-y divide-line overflow-hidden", role: "list" }, rows.map((u) => {
      const me = u.id === state.me?.user?.id;
      const [kindLabel, kindTone] = KIND[u.kind];
      const more = canManage() ? h("button", { class: "btn btn-ghost btn-icon btn-sm", "aria-label": `Actions for ${u.name}`, "aria-haspopup": "menu",
        onclick: (e) => popover(e.currentTarget, h("div", { class: "w-60 py-1" },
          menuItem("Edit roles", () => openRoles(u), { icon: "shield" }),
          u.active && u.email && u.kind !== "agent" ? menuItem("Send sign-in link", () => sendLink(u), { icon: "send" }) : null,
          me ? null : u.active
            ? menuItem("Deactivate", () => setActive(u, false), { icon: "x", danger: true })
            : menuItem("Reactivate", () => setActive(u, true), { icon: "userCheck" })), { align: "right" }) }, icon("more")) : null;
      return h("div", { role: "listitem", class: "flex flex-wrap sm:flex-nowrap items-center gap-x-4 gap-y-2 px-4 py-3 " + (u.active ? "" : "opacity-60") },
        h("div", { class: "flex items-center gap-3 min-w-0 flex-1 basis-60" },
          avatar(u.name, "w-9 h-9 text-xs shrink-0"),
          h("div", { class: "min-w-0" },
            h("div", { class: "flex items-center gap-1.5 flex-wrap" },
              h("span", { class: "text-sm font-medium text-ink truncate" }, u.name),
              me ? h("span", { class: "badge badge-gray" }, "you") : null,
              h("span", { class: `badge ${kindTone}` }, kindLabel),
              u.active ? null : h("span", { class: "badge badge-red" }, "Inactive")),
            h("p", { class: "text-xs text-ink-3 truncate" }, [u.email, "@" + u.login].filter(Boolean).join(" · ")))),
        h("div", { class: "flex flex-wrap gap-1 min-w-0 flex-1 basis-56" },
          u.roles.length ? u.roles.map((r) => h("span", { class: "badge " + (r.code === "admin" ? "badge-violet" : "badge-gray"), title: r.description || "" }, r.name))
            : h("span", { class: "text-xs text-amber-700 dark:text-amber-300" }, "No role: sees nothing")),
        h("div", { class: "text-xs text-ink-3 w-full sm:w-40 truncate", title: u.companyIds.map(companyName).join(", ") }, u.companyIds.map(companyName).join(", ")),
        h("div", { class: "text-xs text-ink-3 w-28 tabular-nums" }, u.last_login_at ? `Signed in ${fmtRelative(u.last_login_at)}` : "Never signed in"),
        more);
    })));
  }

  // ------------------------------------------------------------------ invite
  function openInvite() {
    let kind = "internal";
    const err = {};
    const field = (key, label, input, help) => {
      err[key] = h("p", { class: "field-error", hidden: true, role: "alert" });
      input.addEventListener("input", () => (err[key].hidden = true));   // a corrected field drops its message at once
      return h("div", { class: "space-y-1" }, h("label", { class: "label", for: input.id }, label), input, help ? h("p", { class: "text-2xs text-ink-3" }, help) : null, err[key]);
    };
    const name = h("input", { id: "inv-name", class: "input", autocomplete: "off", required: true });
    const email = h("input", { id: "inv-email", class: "input", type: "email", autocomplete: "off", required: true });
    const kindSeg = h("div", { class: "seg", role: "group", "aria-label": "Kind of user" });
    const roleBox = h("div", { class: "grid sm:grid-cols-2 gap-1.5" });
    const companyBox = h("div", { class: "grid gap-1.5" });
    const general = h("div");
    const drawKind = () => kindSeg.replaceChildren(
      ...[["internal", "Staff"], ["portal", "Customer or supplier (portal)"]].map(([k, label]) =>
        h("button", { type: "button", "aria-pressed": kind === k ? "true" : "false", onclick: () => { kind = k; drawKind(); drawRoles(); } }, label)));
    // portal contacts get the portal role; staff any other role except the AI agents' one
    const drawRoles = () => roleBox.replaceChildren(...data.roles
      .filter((r) => kind === "portal" ? PORTAL_ROLES.has(r.code) : !PORTAL_ROLES.has(r.code) && r.code !== "agent_readonly")
      .map((r) => h("label", { class: "flex items-start gap-2 p-2 rounded-md border border-line hover:bg-subtle cursor-pointer" },
        h("input", { type: "checkbox", value: r.code, class: "mt-0.5", checked: DEFAULT_ROLES[kind].includes(r.code) }),
        h("span", { class: "min-w-0" }, h("span", { class: "block text-sm text-ink" }, r.name), h("span", { class: "block text-2xs text-ink-3" }, r.description || "")))));
    const mine = data.companies.filter((c) => (state.me?.company_ids || []).includes(c.id));
    const home = state.me?.company_ids?.[0];
    companyBox.replaceChildren(...mine.map((c) => h("label", { class: "flex items-center gap-2 text-sm" },
      h("input", { type: "checkbox", value: String(c.id), checked: c.id === home }), c.name)));
    drawKind(); drawRoles();

    const m = modal({
      title: "Invite user", size: "lg",
      description: "They get an e-mail with a link that signs them in — no password. You can change their roles at any time.",
      body: h("div", { class: "space-y-4" }, general,
        h("div", { class: "grid sm:grid-cols-2 gap-3" },
          field("name", "Full name", name), field("email", "Work e-mail", email, "The sign-in link goes to this address.")),
        h("div", { class: "space-y-1" }, h("p", { class: "label" }, "Kind"), kindSeg, err.kind = h("p", { class: "field-error", hidden: true, role: "alert" })),
        h("div", { class: "space-y-1" }, h("p", { class: "label" }, "Roles"),
          h("p", { class: "text-2xs text-ink-3" }, "Roles add up. Without one they see nothing; Administrator gives everything, including this screen."),
          roleBox, err.role_codes = h("p", { class: "field-error", hidden: true, role: "alert" })),
        mine.length > 1 ? h("div", { class: "space-y-1" }, h("p", { class: "label" }, "Companies"),
          h("p", { class: "text-2xs text-ink-3" }, "The first one ticked is their home company."), companyBox,
          err.company_ids = h("p", { class: "field-error", hidden: true, role: "alert" })) : null),
      actions: [
        { label: "Cancel", value: false },
        { label: "Send invitation", kind: "primary", onClick: async () => {
          Object.values(err).forEach((e) => (e.hidden = true)); general.replaceChildren();
          const roles = [...roleBox.querySelectorAll("input:checked")].map((i) => i.value);
          const company_ids = mine.length > 1 ? [...companyBox.querySelectorAll("input:checked")].map((i) => Number(i.value)) : undefined;
          const show = (key, msg) => { const el = err[key]; if (!el) return false; el.hidden = false; el.replaceChildren(icon("alert", "w-3.5 h-3.5 mt-px"), msg); return true; };
          let bad = false;
          if (!name.value.trim()) bad = show("name", "Give their name.") || bad;
          if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email.value.trim())) bad = show("email", "Enter a valid e-mail address.") || bad;
          if (!roles.length) bad = show("role_codes", "Pick at least one role.") || bad;
          if (company_ids && !company_ids.length) bad = show("company_ids", "Pick at least one company.") || bad;
          if (bad) return false;
          try {
            const r = await post("/auth/invitations", { name: name.value.trim(), email: email.value.trim(), kind, roles, ...(company_ids ? { company_ids } : {}) });
            if (r.link_sent) toast(`Invitation sent to ${r.user.email}${r.note ? " · " + r.note : ""}`);
            else modal({ title: `${r.user.name} can now sign in`, size: "sm",
              body: h("div", { class: "space-y-2 text-sm text-ink-2" }, h("p", {}, `Their user @${r.user.login} is ready, but no e-mail went out.`), h("p", { class: "text-ink-3" }, r.note || "")),
              actions: [{ label: "OK", value: true, kind: "primary", onClick: () => true }] });
            await load();
            return true;
          } catch (e) {
            if (e instanceof ApiError && e.field && show(e.field === "role_codes" ? "role_codes" : e.field, e.detail)) return false;
            general.replaceChildren(problemBox(e));
            return false;
          }
        } },
      ],
    });
    return m;
  }

  // ------------------------------------------------------------------ roles, link, active
  function openRoles(u) {
    const box = h("div", { class: "grid sm:grid-cols-2 gap-1.5" }, data.roles.map((r) =>
      h("label", { class: "flex items-start gap-2 p-2 rounded-md border border-line hover:bg-subtle cursor-pointer" },
        h("input", { type: "checkbox", value: r.code, class: "mt-0.5", checked: u.roles.some((x) => x.id === r.id) }),
        h("span", { class: "min-w-0" }, h("span", { class: "block text-sm text-ink" }, r.name), h("span", { class: "block text-2xs text-ink-3" }, r.description || "")))));
    const general = h("div");
    modal({
      title: `Roles of ${u.name}`, size: "lg", description: "Roles add up; the widest access wins. Changes apply to their next request.",
      body: h("div", { class: "space-y-3" }, general, box),
      actions: [
        { label: "Cancel", value: false },
        { label: "Save roles", kind: "primary", onClick: async () => {
          const codes = [...box.querySelectorAll("input:checked")].map((i) => i.value);
          if (!codes.length && !(await confirmDialog({ title: "Remove every role?", message: `${u.name} will still sign in but see nothing at all.`, confirmLabel: "Remove all", danger: true }))) return false;
          try {
            await action("core", "user_set_roles", { user_id: u.id, role_codes: codes });
            toast(`Roles of ${u.name} saved`); await load(); return true;
          } catch (e) { general.replaceChildren(problemBox(e)); return false; }
        } },
      ],
    });
  }

  async function sendLink(u) {
    try {
      await post("/auth/signin", { email: u.email }, { auth: false });
      toast(`Sign-in link sent to ${u.email}`);
    } catch (e) { reportError(e, "Could not send the link"); }
  }

  async function setActive(u, on) {
    if (!on && !(await confirmDialog({ title: `Deactivate ${u.name}?`,
      message: "Their API keys stop working at once and their open sessions end on their next click. Their records and history stay; you can reactivate them later.",
      confirmLabel: "Deactivate", danger: true }))) return;
    try {
      await action("core", "user_set_active", { user_id: u.id, active: on });
      toast(on ? `${u.name} can sign in again` : `${u.name} is deactivated`); await load();
    } catch (e) { reportError(e, on ? "Could not reactivate" : "Could not deactivate"); }
  }

  reloadOnCompanyChange(main);
  await load();
}

// ------------------------------------------------------------------ notifications
const DOMAIN_ORDER = ["sales", "crm", "accounting", "inventory", "purchasing", "mfg", "hr", "project", "pos", "marketing", "web", "comms", "core"];
const topicLabel = (t) => t.split(".").slice(1).join(" ").replace(/_/g, " ");

/** Roles x domains: which business events pop up for whom. Administrators change it; a cell opens the domain's topics. */
export async function notificationRules() {
  const grid = h("div", { class: "overflow-x-auto scroll-thin" }, h("div", { class: "skeleton h-40" }));
  const editable = canManage();
  modal({ title: "Notifications by role", size: "2xl",
    description: "Each role hears about the business events of its own work: they pop up top right for everyone holding it, on records they may see. A person can mute a kind for themselves.",
    body: h("div", { class: "space-y-3" }, grid, editable ? null : h("p", { class: "text-xs text-ink-3" }, "Only administrators change these rules.")) });
  let roles, rules, topics;
  async function load() {
    try {
      [roles, rules, topics] = await Promise.all([get("/core/roles", { order: "name", limit: 200 }).then((p) => p.data),
        get("/core/notification_rules", { limit: 1000 }).then((p) => p.data), action("core", "event_topics").then((t) => t || [])]);
    } catch (e) { grid.replaceChildren(problemBox(e)); return; }
    draw();
  }
  function draw() {
    roles = roles.filter((r) => !["public"].includes(r.code));
    const domains = DOMAIN_ORDER.filter((d) => topics.some((t) => t.startsWith(d + ".")));
    const ruleOf = (roleId, pattern) => rules.find((x) => x.role_id === roleId && x.topic_pattern === pattern && x.active);
    const cell = (role, d) => {
      const all = ruleOf(role.id, `${d}.%`);
      const some = rules.filter((x) => x.role_id === role.id && x.active && x.topic_pattern.startsWith(d + ".") && x.topic_pattern !== `${d}.%`);
      const label = all ? "All" : some.length ? String(some.length) : "–";
      const tone = all ? "bg-accent text-accent-ink" : some.length ? "bg-accent-soft text-ink" : "text-ink-3";
      const title = all ? `${role.name}: every ${d} event` : some.length ? `${role.name}: ${some.map((x) => topicLabel(x.topic_pattern)).join(", ")}` : `${role.name}: no ${d} events`;
      return h("td", { class: "px-1 py-1 text-center" }, h("button", { type: "button", class: `w-12 h-7 rounded-md text-xs font-medium ${tone} ${editable ? "hover:ring-2 hover:ring-accent/40" : "cursor-default"}`,
        title, "aria-label": title, disabled: !editable, onclick: (e) => editable && pick(e.currentTarget, role, d) }, label));
    };
    grid.replaceChildren(h("table", { class: "text-sm" },
      h("thead", {}, h("tr", {}, h("th", { class: "text-left px-2 py-1 font-medium text-ink-3 sticky left-0 bg-surface" }, "Role"),
        domains.map((d) => h("th", { class: "px-1 py-1 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, d)))),
      h("tbody", { class: "divide-y divide-line" }, roles.map((r) => h("tr", {},
        h("th", { class: "text-left px-2 py-1 font-medium text-ink whitespace-nowrap sticky left-0 bg-surface", title: r.description || "" }, r.name),
        domains.map((d) => cell(r, d)))))));
  }
  function pick(anchor, role, d) {
    const list = topics.filter((t) => t.startsWith(d + "."));
    const has = (p) => rules.find((x) => x.role_id === role.id && x.topic_pattern === p && x.active);
    const toggle = async (pattern, on) => {
      try {
        if (on) rules.push(await post("/core/notification_rules", { role_id: role.id, topic_pattern: pattern }));
        else { const r = has(pattern); if (r) { await del(`/core/notification_rules/${r.id}`); rules = rules.filter((x) => x !== r); } }
        draw();
      } catch (e) { reportError(e, "Saving the rule"); }
    };
    const box = (pattern, label, extra) => {
      const cb = h("input", { type: "checkbox", class: "w-4 h-4 accent-[rgb(var(--accent))]", checked: !!has(pattern), onchange: () => toggle(pattern, cb.checked) });
      return h("label", { class: "menu-item cursor-pointer" + (extra || "") }, cb, h("span", { class: "flex-1 truncate" }, label));
    };
    popover(anchor, h("div", { class: "w-72 max-h-[60vh] overflow-y-auto scroll-thin" },
      h("p", { class: "px-2 pt-1 pb-1.5 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, `${role.name} · ${d}`),
      box(`${d}.%`, `Every ${d} event`, " font-medium"),
      h("div", { class: "border-t border-line my-1" }),
      list.map((t) => box(t, topicLabel(t)))), { align: "right", role: "dialog" });
  }
  load();
}

/** What I am notified of (my roles' rules), and the kinds I muted, each one click to switch. */
export async function myNotifications() {
  const body = h("div", { class: "space-y-2" }, h("div", { class: "skeleton h-24" }));
  modal({ title: "My notifications", size: "md", description: "The business events your roles are told about pop up top right. Mute a kind you don't need; your colleagues keep theirs.", body });
  let info;
  try { info = await action("core", "notifications_since"); } catch (e) { body.replaceChildren(problemBox(e)); return; }
  const draw = () => {
    const muted = new Set(info.muted || []);
    const patterns = [...new Set([...(info.patterns || []), ...muted])].sort();
    if (!patterns.length) { body.replaceChildren(emptyState({ icon: "inbox", title: "No notifications for your roles", message: "An administrator chooses them in Users & access, Notifications." })); return; }
    body.replaceChildren(h("ul", { class: "divide-y divide-line card overflow-hidden" }, patterns.map((p) => {
      const off = muted.has(p);
      return h("li", { class: "flex items-center gap-3 px-3 py-2" },
        h("div", { class: "flex-1 min-w-0" }, h("p", { class: "text-sm " + (off ? "text-ink-3 line-through" : "text-ink") }, p.endsWith(".%") ? `Every ${p.split(".")[0]} event` : topicLabel(p)),
          h("p", { class: "text-2xs text-ink-3 font-mono truncate" }, p)),
        isShowroom() ? h("span", { class: "text-2xs text-ink-3" }, off ? "Muted" : "On") : h("button", { type: "button", class: "btn btn-sm", onclick: async () => {
          try { const r = await action("core", "notification_mute", { topic: p, muted: !off }); info.muted = r.muted; draw(); toast(off ? "Notifications back on" : "Muted", { kind: "info" }); }
          catch (e) { reportError(e, "Changing your notifications"); }
        } }, off ? "Turn back on" : "Mute"));
    })), isShowroom() ? h("p", { class: "text-xs text-ink-3" }, "This demo seat is read-only: muting is switched off here.") : null);
  };
  draw();
}
