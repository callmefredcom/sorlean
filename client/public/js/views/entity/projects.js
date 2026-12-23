// Projects as a work-breakdown outline: Project ▸ Milestone ▸ Task ▸ Subtask in one indented tree, with
// client-side rollups (done/total tasks, allocated vs logged hours). Expanded rows persist per tab.
import { get } from "../../api.js";
import { spec, recordHref } from "../../spec.js";
import { canWrite } from "../../state.js";
import { h, icon, clear, badge, avatar, emptyState, fmtDate, fmtNumber } from "../../ui.js";
import { navigate } from "../../router.js";
import { openCreateModal } from "../../forms.js";
import { workspaceTitle } from "../shell.js";
import { fetchRows, countText, viewPage, errorBlock, companyLine, reloadOnCompanyChange } from "./common.js";
import { viewSwitcher } from "./index.js";

const EXP_KEY = "sorlean.outline.projects";   // sessionStorage: survives navigating away and back, not the tab
const loadExpanded = () => { try { const raw = sessionStorage.getItem(EXP_KEY); return raw === null ? null : new Set(JSON.parse(raw)); } catch { return null; } };
const saveExpanded = (set) => { try { sessionStorage.setItem(EXP_KEY, JSON.stringify([...set])); } catch { /* storage blocked */ } };

export async function renderProjectsOutline(main, res, query) {
  const { countEl, body } = viewPage(main, {
    title: workspaceTitle(res), description: res.description,
    switcher: viewSwitcher(res, query, "bespoke"),
    create: res.canCreate && canWrite(res.schema) ? h("button", { class: "btn btn-primary", onclick: () => openCreateModal(res) }, icon("plus"), "New project") : null,
  });
  body.append(h("div", { class: "px-4 sm:px-6 pb-6 space-y-2" }, Array.from({ length: 3 }, () => h("div", { class: "skeleton h-9" }))));

  const taskRes = spec.resources.get("project/tasks");
  const msRes = spec.resources.get("project/milestones");
  let projects;
  try {
    projects = await fetchRows(res, { fields: ["name", "status", "owner_id"], expand: ["owner_id"], order: "name", limit: 50 });
  } catch (e) {
    clear(body).append(errorBlock(e, "projects"));
    return;
  }
  countEl.textContent = countText(projects);
  if (!projects.rows.length) {
    clear(body).append(emptyState({ icon: "folder", title: "No projects yet", message: "Nothing that your roles let you see." }));
    return;
  }

  // On the first visit of the tab the first project starts open; afterwards the stored set wins as-is.
  const expanded = loadExpanded() ?? new Set(["p" + projects.rows[0].id]);
  const detail = new Map();   // project id -> "loading" | {error} | {groups, childrenOf, rollups ...}

  const tree = h("div", { class: "px-2 sm:px-4 pb-6", role: "tree", "aria-label": "Projects outline" });
  tree.addEventListener("keydown", onTreeKey);
  clear(body).append(tree);
  draw();
  reloadOnCompanyChange(main);

  function toggle(key, open) {
    if (open === undefined) open = !expanded.has(key);
    open ? expanded.add(key) : expanded.delete(key);
    saveExpanded(expanded);
    draw();
  }

  async function loadDetail(p) {
    detail.set(p.id, "loading");
    try {
      const [milestones, tasks, sheets] = await Promise.all([
        msRes ? get(msRes.path, { project_id: p.id, order: "deadline", fields: "id,name,deadline,reached_at,billing_percent", limit: 100 }).then((r) => r.data).catch(() => []) : [],
        fetchRows(taskRes, {
          fields: ["name", "parent_id", "milestone_id", "state", "owner_id", "deadline_at", "allocated_hours"],
          expand: ["owner_id"], filter: { project_id: { eq: p.id } }, order: "sequence",
        }).then((d) => d.rows),
        // Hours only — never cost, it is restricted; without timesheet access the hours are simply omitted.
        get("/project/timesheets", { project_id: p.id, fields: "hours,task_id", limit: 500 }).then((r) => r.data).catch(() => null),
      ]);
      const byId = new Map(tasks.map((t) => [t.id, t]));
      const childrenOf = new Map();
      const roots = [];
      for (const t of tasks) {
        if (t.parent_id && byId.has(t.parent_id)) {
          if (!childrenOf.has(t.parent_id)) childrenOf.set(t.parent_id, []);
          childrenOf.get(t.parent_id).push(t);
        } else roots.push(t);   // parent missing or not visible: render at top level
      }
      const hoursByTask = new Map();
      for (const s of sheets || []) if (s.task_id != null) hoursByTask.set(s.task_id, (hoursByTask.get(s.task_id) || 0) + Number(s.hours || 0));
      // Tasks group under their milestone; without milestones they sit directly under the project.
      const groups = [];
      if (milestones.length) {
        for (const m of milestones) groups.push({ ms: m, roots: roots.filter((t) => t.milestone_id === m.id) });
        const loose = roots.filter((t) => !milestones.some((m) => m.id === t.milestone_id));
        if (loose.length) groups.push({ ms: null, roots: loose });
      } else {
        groups.push({ ms: null, roots, bare: true });
      }
      const d = { groups, childrenOf, hoursByTask, loggedAll: sheets ? sheets.reduce((a, s) => a + Number(s.hours || 0), 0) : null, hasSheets: !!sheets };
      d.project = rollup(roots, d);
      d.project.logged = d.loggedAll ?? d.project.logged;
      for (const g of groups) g.roll = rollup(g.roots, d);
      detail.set(p.id, d);
    } catch (e) {
      detail.set(p.id, { error: e });
    }
    draw();
  }

  /** done/total (cancelled tasks don't count), allocated and logged hours over a task list and its subtrees. */
  function rollup(list, d) {
    const r = { total: 0, done: 0, alloc: 0, logged: 0 };
    const walk = (t) => {
      if (t.state !== "cancelled") { r.total++; if (t.state === "done") r.done++; }
      r.alloc += Number(t.allocated_hours || 0);
      r.logged += d.hoursByTask.get(t.id) || 0;
      for (const c of d.childrenOf.get(t.id) || []) walk(c);
    };
    list.forEach(walk);
    return r;
  }

  // ------------------------------------------------------------------ rendering
  function draw() {
    const focusKey = document.activeElement?.closest?.('[role="treeitem"]')?.dataset?.key;
    const rows = [];
    for (const p of projects.rows) {
      const key = "p" + p.id;
      const open = expanded.has(key);
      const d = detail.get(p.id);
      if (open && d === undefined) loadDetail(p);
      rows.push(row({
        key, depth: 0, expandable: true, open,
        href: recordHref(res, p.id), label: p.name,
        meta: [
          companyLine(res, p),
          p.status ? badge(p.status) : null,
          d && d.groups ? progressBar(d.project) : null,
          d && d.groups ? hoursText(d.project, d.hasSheets) : null,
          p.owner ? h("span", { class: "hidden sm:inline-flex", title: `Owner: ${p.owner.login}` }, avatar(p.owner.login)) : null,
        ],
        cls: "font-medium",
      }));
      if (!open) continue;
      if (d === undefined || d === "loading") {
        rows.push(noteRow(1, "Loading…", true));
      } else if (d.error) {
        rows.push(noteRow(1, d.error.status === 403 ? "Your roles don't allow reading these tasks." : d.error.detail || d.error.message));
      } else {
        for (const g of d.groups) {
          if (g.bare) {
            if (!g.roots.length) rows.push(noteRow(1, "No tasks yet."));
            for (const t of g.roots) pushTask(rows, t, 1, d);
            continue;
          }
          const gkey = `m${p.id}:${g.ms ? g.ms.id : "none"}`;
          const gopen = expanded.has(gkey);
          rows.push(row({
            key: gkey, depth: 1, expandable: true, open: gopen,
            href: g.ms && msRes ? recordHref(msRes, g.ms.id) : null,
            label: g.ms ? g.ms.name : "No milestone",
            icon: "target",
            meta: [
              g.ms?.reached_at ? h("span", { class: "badge badge-green" }, icon("check", "w-3 h-3"), "Reached") : null,
              g.ms?.deadline ? h("span", { class: "text-2xs text-ink-3 tabular-nums", title: "Deadline" }, fmtDate(g.ms.deadline)) : null,
              g.ms?.billing_percent != null ? h("span", { class: "hidden sm:inline text-2xs text-ink-3 tabular-nums", title: "Billing share" }, `${fmtNumber(g.ms.billing_percent)} %`) : null,
              progressBar(g.roll),
              hoursText(g.roll, d.hasSheets),
            ],
          }));
          if (!gopen) continue;
          if (!g.roots.length) rows.push(noteRow(2, "No tasks yet."));
          for (const t of g.roots) pushTask(rows, t, 2, d);
        }
      }
    }
    tree.replaceChildren(...rows);
    rove(focusKey);
  }

  function pushTask(rows, t, depth, d) {
    const kids = d.childrenOf.get(t.id) || [];
    const key = "t" + t.id;
    const open = expanded.has(key);
    const late = t.deadline_at && new Date(t.deadline_at) < Date.now() && !["done", "cancelled"].includes(t.state);
    rows.push(row({
      key, depth, expandable: kids.length > 0, open,
      href: recordHref(taskRes, t.id), label: t.name,
      meta: [
        t.deadline_at ? h("span", { class: "text-2xs tabular-nums " + (late ? "text-rose-600 dark:text-rose-400 font-medium" : "text-ink-3"), title: "Deadline" }, fmtDate(t.deadline_at)) : null,
        Number(t.allocated_hours) ? h("span", { class: "hidden md:inline text-2xs text-ink-3 tabular-nums", title: "Allocated hours" }, `${fmtNumber(t.allocated_hours)}h`) : null,
        badge(t.state),
        t.owner ? h("span", { title: `Owner: ${t.owner.login}` }, avatar(t.owner.login)) : null,
      ],
    }));
    if (open) for (const c of kids) pushTask(rows, c, depth + 1, d);
  }

  function row({ key, depth, expandable, open, href, label, meta, cls, icon: ic }) {
    const el = h("div", {
      class: "group flex items-center gap-2 min-h-9 pr-2 rounded-md hover:bg-subtle/70 cursor-default",
      role: "treeitem", tabindex: "-1", dataset: { key },
      "aria-level": String(depth + 1),
      ...(expandable ? { "aria-expanded": open ? "true" : "false" } : {}),
      onclick: () => { if (expandable) toggle(key); },
    },
      Array.from({ length: depth }, () => h("span", { class: "self-stretch w-4 sm:w-5 shrink-0 border-r border-line/70", "aria-hidden": "true" })),
      expandable
        ? h("button", {
          class: "btn btn-ghost btn-icon btn-sm shrink-0", tabindex: "-1",
          "aria-label": `${open ? "Collapse" : "Expand"} ${label}`,
          onclick: (e) => { e.stopPropagation(); toggle(key); },
        }, icon("chevronRight", "w-3.5 h-3.5 transition-transform " + (open ? "rotate-90" : "")))
        : h("span", { class: "w-7 shrink-0" }),
      ic ? icon(ic, "w-3.5 h-3.5 text-ink-3 shrink-0") : null,
      href
        ? h("a", { href, class: ("text-sm text-ink truncate hover:text-accent hover:underline underline-offset-2 " + (cls || "")).trim(), onclick: (e) => e.stopPropagation() }, label)
        : h("span", { class: ("text-sm text-ink truncate " + (cls || "")).trim() }, label),
      h("span", { class: "flex-1 min-w-[8px]" }),
      h("span", { class: "flex items-center gap-2 shrink-0 min-w-0" }, meta));
    return el;
  }

  function noteRow(depth, text, busy) {
    return h("div", { class: "flex items-center gap-2 min-h-9 pr-2", role: "treeitem", tabindex: "-1", "aria-level": String(depth + 1), ...(busy ? { "aria-busy": "true" } : {}) },
      Array.from({ length: depth }, () => h("span", { class: "self-stretch w-4 sm:w-5 shrink-0 border-r border-line/70", "aria-hidden": "true" })),
      h("span", { class: "w-7 shrink-0" }),
      busy ? h("span", { class: "skeleton h-3.5 w-36" }) : h("span", { class: "text-xs text-ink-3" }, text));
  }

  function progressBar(r) {
    const pct = r.total ? Math.round((r.done / r.total) * 100) : 0;
    return h("span", { class: "inline-flex items-center gap-1.5", title: `${r.done} of ${r.total} tasks done` },
      h("span", { class: "w-14 sm:w-24 h-1.5 rounded-full bg-muted overflow-hidden" },
        h("span", { class: "block h-full rounded-full bg-accent", style: { width: pct + "%" } })),
      h("span", { class: "text-2xs text-ink-3 tabular-nums" }, `${r.done}/${r.total}`));
  }

  function hoursText(r, hasSheets) {
    const parts = [];
    if (r.alloc) parts.push(`${fmtNumber(r.alloc)}h allocated`);
    if (hasSheets && r.logged) parts.push(`${fmtNumber(r.logged)}h logged`);
    return parts.length ? h("span", { class: "hidden lg:inline text-2xs text-ink-3 tabular-nums whitespace-nowrap" }, parts.join(" · ")) : null;
  }

  // ------------------------------------------------------------------ keyboard (roving tabindex)
  function items() { return [...tree.querySelectorAll('[role="treeitem"]')]; }
  function rove(focusKey) {
    const all = items();
    if (!all.length) return;
    const target = (focusKey && all.find((x) => x.dataset.key === focusKey)) || all[0];
    all.forEach((x) => x.setAttribute("tabindex", x === target ? "0" : "-1"));
    if (focusKey && document.activeElement === document.body) target.focus();
  }
  function focusRow(el) {
    items().forEach((x) => x.setAttribute("tabindex", x === el ? "0" : "-1"));
    el.focus();
  }
  function onTreeKey(e) {
    const cur = e.target.closest?.('[role="treeitem"]');
    if (!cur) return;
    const all = items();
    const i = all.indexOf(cur);
    if (e.key === "ArrowDown" && all[i + 1]) { e.preventDefault(); focusRow(all[i + 1]); }
    else if (e.key === "ArrowUp" && all[i - 1]) { e.preventDefault(); focusRow(all[i - 1]); }
    else if (e.key === "ArrowRight") {
      e.preventDefault();
      if (cur.getAttribute("aria-expanded") === "false") toggle(cur.dataset.key, true);
      else if (cur.getAttribute("aria-expanded") === "true" && all[i + 1]) focusRow(all[i + 1]);
    } else if (e.key === "ArrowLeft") {
      e.preventDefault();
      if (cur.getAttribute("aria-expanded") === "true") toggle(cur.dataset.key, false);
      else {
        const lvl = Number(cur.getAttribute("aria-level"));
        for (let j = i - 1; j >= 0; j--) if (Number(all[j].getAttribute("aria-level")) < lvl) { focusRow(all[j]); break; }
      }
    } else if (e.key === "Enter" && e.target === cur) {
      const a = cur.querySelector("a[href]");
      if (a) { e.preventDefault(); navigate(a.getAttribute("href")); }
      else if (cur.hasAttribute("aria-expanded")) { e.preventDefault(); toggle(cur.dataset.key); }
    }
  }
}
