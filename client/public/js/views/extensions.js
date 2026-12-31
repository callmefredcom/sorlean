// What this installation adds to SORlean (/app/extensions): the actions and tables its add-ons keep in schemas of
// their own, as GET /extensions lists them for the signed-in person. An action opens as a form built from its
// arguments and runs as that person; a table shows the rows they may see, and opens as a list to create and change
// them when SORlean's conventions secure it. Administrators say which roles read or write each such extension. The
// rules are in the add-on's SQL.
import { get, post, del } from "../api.js";
import { state, permission, isShowroom, canRead } from "../state.js";
import { spec, resourceOf, recordHref } from "../spec.js";
import { navigate } from "../router.js";
import { buildForm, problemBox } from "../forms.js";
import { jsonView } from "../fields.js";
import { h, icon, fill, modal, toast, words, emptyState, fmtDateTime, fmtDate, reportError } from "../ui.js";

/** A PostgreSQL type as the form's inputs know it. */
function inputType(name, type) {
  if (type.endsWith("[]")) return { name, type: "array", items: { type: "string" } };
  if (type === "boolean") return { name, type: "boolean" };
  if (["integer", "bigint", "smallint"].includes(type)) return { name, type: "integer" };
  if (type.startsWith("numeric") || ["real", "double precision"].includes(type)) return { name, type: "number" };
  if (type === "date") return { name, type: "string", format: "date" };
  if (type.startsWith("timestamp")) return { name, type: "string", format: "date-time" };
  if (type === "jsonb" || type === "json") return { name, type: "json" };
  return { name, type: "string" };
}

function cell(col, v) {
  if (v === null || v === undefined) return "";
  if (typeof v === "object") return jsonView(v);
  if (typeof v === "boolean") return v ? "Yes" : "No";
  if (col.type.startsWith("timestamp")) return fmtDateTime(v);
  if (col.type === "date") return fmtDate(v);
  return String(v);
}

/** An argument as the contract describes it, when it does: a reference to a readable table gets the record picker. */
function described(ext, a, arg) {
  const p = spec.actions.find((x) => x.domain === ext.name && x.name === a.name)?.params[arg.name];
  if (!p) return inputType(arg.name, arg.type);
  const target = p.ref ? spec.byEntity.get(p.ref) : null;
  return { ...p, ref: target?.props.id && canRead(target.schema) ? p.ref : null };
}

function runExtensionAction(ext, a, onDone) {
  const form = buildForm(a.arguments.map((arg) => ({ p: described(ext, a, arg), value: null, required: arg.required })), { primaryCount: 8 });
  const alertBox = h("div", { role: "alert", hidden: true });
  const resultBox = h("div", { hidden: true, class: "rounded-lg border border-line bg-subtle px-3 py-2 text-sm text-ink break-words", "data-extension-result": "" });
  modal({
    title: words(a.name),
    size: a.arguments.length ? "lg" : "sm",
    body: h("div", { class: "space-y-4" },
      a.summary ? h("p", { class: "text-sm text-ink-2" }, a.summary) : null,
      a.arguments.length ? form.el : null, alertBox, resultBox,
      h("p", { class: "text-2xs text-ink-3 flex items-center gap-1" }, icon(a.read_only ? "info" : "bolt", "w-3 h-3"),
        a.read_only ? "Read-only: changes nothing." : "Runs in one transaction, as you.")),
    actions: [
      { label: "Close" },
      { label: "Run", kind: "primary", onClick: async () => {
        const args = form.collect(false);
        if (!args) return false;
        try {
          const r = await post(`/extensions/${ext.name}/actions/${a.name}`, args);
          const result = r ? r.result : null;
          alertBox.hidden = true;
          resultBox.hidden = false;
          fill(resultBox, h("p", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 mb-1" }, "Result"),
            result === null || result === undefined ? "Done." : typeof result === "object" ? jsonView(result) : String(result));
          toast(`${words(a.name)} — done`);
          onDone?.();
        } catch (e) {
          if (form.showErrors(e)) return false;
          if (e.status === 401) return true;
          resultBox.hidden = true;
          alertBox.hidden = false;
          alertBox.replaceChildren(problemBox(e));
        }
        return false;   // the dialog stays open on the result, or on the problem to adjust and retry
      } },
    ],
  });
}

function tableCard(ext, t) {
  const list = listHref(t);
  const body = h("div", { class: "overflow-x-auto scroll-thin" });
  const more = h("button", { type: "button", class: "btn btn-ghost btn-sm mt-2", hidden: true }, "Load more");
  let offset = 0;
  const tbody = h("tbody", {});
  const table = h("table", { class: "tbl" },
    h("thead", {}, h("tr", {}, t.columns.map((c) => h("th", { title: c.description || "" }, words(c.name, { field: true }))))), tbody);
  async function load(reset) {
    if (reset) { offset = 0; tbody.replaceChildren(); }
    try {
      const page = await get(`/extensions/${ext.name}/tables/${t.name}`, { limit: 50, offset });
      for (const row of page.data) {
        const href = list && row.id != null && recordHref(`${ext.name}.${t.name}`, row.id);
        tbody.append(h("tr", href ? {
          tabindex: "0", "data-id": row.id, "aria-label": `Open ${words(t.name)} #${row.id}`,
          onclick: () => navigate(href),
          onkeydown: (e) => { if (e.key === "Enter") navigate(href); },
        } : { style: { cursor: "default" } },
        t.columns.map((c) => h("td", { class: "align-top" }, cell(c, row[c.name])))));
      }
      offset = page.next_offset ?? offset;
      more.hidden = page.next_offset === null;
      fill(body, tbody.children.length ? table : h("p", { class: "text-sm text-ink-3 py-3" }, "No rows yet."));
    } catch (e) {
      fill(body, problemBox(e));
    }
  }
  more.addEventListener("click", () => load(false));
  load(true);
  return { reload: () => load(true),
    el: h("section", { class: "card p-4", "data-extension-table": `${ext.name}.${t.name}` },
      h("div", { class: "flex items-center justify-between gap-3" },
        h("h3", { class: "font-medium text-ink" }, words(t.name)),
        list ? h("a", { class: "btn btn-sm", href: list, "data-extension-open": `${ext.name}.${t.name}` }, icon("external", "w-3.5 h-3.5"), "Open") : null),
      t.summary ? h("p", { class: "text-sm text-ink-3 mt-0.5 mb-3" }, t.summary) : h("div", { class: "mb-3" }),
      body, more) };
}

/** The list screen of a table the contract describes (/app/r/<schema>/<plural>): filters, create, change, delete. */
function listHref(t) {
  const [schema, plural] = (t.path || "").split("/").filter(Boolean);
  return schema && resourceOf(schema, plural) ? `/app/r/${schema}/${plural}` : null;
}

const ACCESS = [["", "No access"], ["read", "Read"], ["write", "Read and write"]];

/** Roles x one extension: who reads and who writes its rows (core.role_grant on the extension's name as a domain). */
function accessCard(ext) {
  const body = h("div", {}, h("div", { class: "skeleton h-24" }));
  async function load() {
    let roles, grants;
    try {
      [roles, grants] = await Promise.all([get("/core/roles", { order: "name", limit: 200 }).then((p) => p.data),
        get("/core/role_grants", { limit: 5000 }).then((p) => p.data)]);
    } catch (e) { return fill(body, problemBox(e)); }
    const rank = { read: 1, write: 2, admin: 3 };
    const best = (roleId, domain) => grants.filter((g) => g.role_id === roleId && g.domain === domain).sort((a, b) => rank[b.level] - rank[a.level])[0];
    const row = (role) => {
      const every = best(role.id, "*"), own = best(role.id, ext.name);
      const sel = h("select", { class: "input h-8 py-0 text-sm w-44", "aria-label": `${role.name}: access to ${words(ext.name)}`, "data-extension-access": `${ext.name}.${role.code}` },
        ACCESS.map(([v, label]) => h("option", { value: v, selected: (own ? (own.level === "read" ? "read" : "write") : "") === v }, label)));
      sel.addEventListener("change", async () => {
        sel.disabled = true;
        try {
          for (const g of grants.filter((x) => x.role_id === role.id && x.domain === ext.name)) await del("/core/role_grants", { role_id: g.role_id, domain: g.domain, level: g.level });
          if (sel.value) await post("/core/role_grants", { role_id: role.id, domain: ext.name, level: sel.value, scope: "all" });
          toast(`${role.name}: ${ACCESS.find(([v]) => v === sel.value)[1].toLowerCase()}`);
        } catch (e) { reportError(e, "Saving the access"); }
        load();
      });
      return h("tr", {},
        h("th", { class: "text-left px-2 py-1.5 font-medium text-ink whitespace-nowrap", title: role.description || "" }, role.name),
        h("td", { class: "px-2 py-1.5" }, every ? h("span", { class: "text-sm text-ink-3" }, `${every.level === "read" ? "Reads" : "Reads and writes"} every domain`) : sel));
    };
    fill(body, h("table", { class: "text-sm" }, h("tbody", { class: "divide-y divide-line" }, roles.filter((r) => r.code !== "public").map(row))));
  }
  load();
  return h("section", { class: "card p-4", "data-extension-access-card": ext.name },
    h("h3", { class: "font-medium text-ink" }, "Who may use it"),
    h("p", { class: "text-sm text-ink-3 mt-0.5 mb-3" }, "A role without access sees none of these rows. People see the rows of their own companies."),
    h("div", { class: "overflow-x-auto scroll-thin" }, body));
}

export async function renderExtensions(main) {
  document.title = "Custom — SORlean";
  const list = h("div", { class: "mt-6 space-y-10" });
  fill(main, h("div", { class: "max-w-5xl mx-auto px-4 sm:px-6 py-8" },
    h("h1", { class: "text-2xl font-semibold tracking-tight" }, "Custom"),
    h("p", { class: "mt-2 text-ink-2 leading-7 max-w-3xl" }, "What this installation adds to SORlean: its own actions and tables, each enforced by the database like the rest. ",
      h("a", { class: "text-accent hover:underline underline-offset-2", href: "/docs/extending#what-the-gateway-serves-for-it" }, "How extensions work")),
    list));
  let extensions = [];
  try {
    extensions = (await get("/extensions")).data.filter((e) => e.actions.length || e.tables.length);
  } catch (e) {
    return fill(list, problemBox(e));
  }
  state.extensions = extensions;
  if (!extensions.length) {
    return fill(list, emptyState({ icon: "grid", title: "Nothing custom here yet",
      message: "This installation runs SORlean as it ships. Rules of your own arrive as an add-on: a schema with its tables and actions." }));
  }
  fill(list, extensions.map((ext) => {
    const tables = ext.tables.map((t) => tableCard(ext, t));
    const reload = () => tables.forEach((t) => t.reload());
    return h("section", { "data-extension": ext.name },
      h("h2", { class: "text-xs uppercase tracking-wide font-semibold text-ink-3" }, words(ext.name)),
      ext.actions.length ? h("div", { class: "mt-3 grid sm:grid-cols-2 gap-3" }, ext.actions.map((a) =>
        h("div", { class: "card p-4 flex flex-col gap-3" },
          h("div", { class: "flex-1 min-w-0" }, h("p", { class: "font-medium text-ink" }, words(a.name)),
            a.summary ? h("p", { class: "text-sm text-ink-3 mt-0.5" }, a.summary) : null),
          h("div", {}, h("button", { type: "button", class: "btn btn-sm", "data-extension-action": `${ext.name}.${a.name}`,
            onclick: () => runExtensionAction(ext, a, reload) }, icon(a.read_only ? "info" : "bolt", "w-3.5 h-3.5"), a.read_only ? "Look up" : "Run"))))) : null,
      tables.length ? h("div", { class: "mt-4 space-y-4" }, tables.map((t) => t.el)) : null,
      ext.managed && permission("core")?.level === "admin" && !isShowroom() ? h("div", { class: "mt-4" }, accessCard(ext)) : null);
  }));
}
