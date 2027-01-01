// Domains (/app/domains): the business domains of the installation and which ones are switched on (core.domain).
// A platform administrator switches a domain off when the company has no use for it (core.domain_deactivate) and on
// again later (core.domain_activate, which brings the domains it needs). A domain that is off keeps its data and is
// closed to everyone: the database decides, and the sidebar follows what GET /me says.
import { get, action, ApiError } from "../api.js";
import { state, canRead, permission, isShowroom, loadMe } from "../state.js";
import { h, clear, badge, toast, confirmDialog, forbiddenState, reportError } from "../ui.js";
import { viewPage } from "./entity/common.js";

const canManage = () => permission("core")?.level === "admin" && !isShowroom();

export async function renderDomains(main) {
  const { countEl, body } = viewPage(main, {
    title: "Domains", description: "What this installation uses. A domain that is switched off keeps its data and is closed to everyone until it is switched on again.",
  });
  if (!canRead("core")) { clear(body).append(forbiddenState("domains")); return; }
  const list = h("div", { class: "px-4 sm:px-6 pb-8 grid gap-3 md:grid-cols-2" });
  clear(body).append(list);

  async function load() {
    list.replaceChildren(...[1, 2, 3, 4].map(() => h("div", { class: "skeleton h-24" })));
    try {
      const { data } = await get("/core/domains", { limit: 100, order: "id" });
      const names = new Map(data.map((d) => [d.code, d.name]));
      countEl.textContent = `${data.filter((d) => d.is_active).length} of ${data.length} on`;
      list.replaceChildren(...data.map((d) => card(d, names, data)));
    } catch (e) { list.replaceChildren(); reportError(e, "Loading the domains"); }
  }

  function card(d, names, all) {
    const neededBy = all.filter((o) => o.is_active && (o.requires || []).includes(d.code)).map((o) => o.name);
    const button = !canManage() || d.is_always_on ? null
      : h("button", { type: "button", class: "btn btn-sm shrink-0", "data-domain-switch": d.code, onclick: () => flip(d, button) }, d.is_active ? "Switch off" : "Switch on");
    return h("div", { class: "card p-4 flex flex-col gap-2" + (d.is_active ? "" : " opacity-70"), "data-domain": d.code, "data-active": String(d.is_active) },
      h("div", { class: "flex items-start gap-3" },
        h("div", { class: "flex-1 min-w-0" },
          h("div", { class: "flex flex-wrap items-center gap-2" }, h("h2", { class: "font-semibold" }, d.name),
            d.is_always_on ? badge("Always on", "badge-blue") : badge(d.is_active ? "On" : "Off", d.is_active ? "badge-green" : "")),
          h("p", { class: "text-sm text-ink-2 mt-1" }, d.description)),
        button),
      (d.requires || []).length ? h("p", { class: "text-xs text-ink-3" }, `Needs ${d.requires.map((c) => names.get(c) || c).join(", ")}.`) : null,
      neededBy.length && !d.is_always_on ? h("p", { class: "text-xs text-ink-3" }, `Needed by ${neededBy.join(", ")}.`) : null);
  }

  async function flip(d, button) {
    const off = d.is_active;
    if (off && !(await confirmDialog({ title: `Switch off ${d.name}?`, confirmLabel: "Switch off", danger: true,
      message: "Its screens, endpoints and actions close for everyone, administrators and agents included. Nothing is deleted: switching it on again brings everything back." }))) return;
    button.disabled = true;
    try {
      let result;
      try {
        result = await action("core", off ? "domain_deactivate" : "domain_activate", { domain_id: d.id });
      } catch (e) {
        if (!(e instanceof ApiError) || e.code !== "domain_holds_records") throw e;
        if (!(await confirmDialog({ title: `${d.name} holds records`, confirmLabel: "Hide them and switch off", danger: true,
          message: `${e.detail}. They stay in the database, hidden from everyone, until the domain is switched on again.` }))) return;
        result = await action("core", "domain_deactivate", { domain_id: d.id, hide_records: true });
      }
      const also = (result?.activated || []).filter((c) => c !== d.code);
      toast(off ? `${d.name} is switched off` : `${d.name} is switched on` + (also.length ? `, with ${also.join(", ")}` : ""));
      await loadMe();
      window.dispatchEvent(new CustomEvent("domains:changed"));
      await load();
    } catch (e) { reportError(e, off ? "Switching the domain off" : "Switching the domain on"); }
    finally { button.disabled = false; }
  }

  await load();
}
