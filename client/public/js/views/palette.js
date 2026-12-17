// Command palette (Cmd/Ctrl+K, "/"): jump to a resource or search records with core/actions/search.
import { action } from "../api.js";
import { spec, listHref, recordHref, humanize } from "../spec.js";
import { canRead } from "../state.js";
import { h, icon, modal, debounce } from "../ui.js";
import { navigate } from "../router.js";
import { openScanner, cameraAvailable } from "../scanner.js";

let open = null;

export function openPalette(initial = "") {
  if (open || !spec.loaded || !document.getElementById("sidebar")) return;
  const input = h("input", { class: "flex-1 h-12 bg-transparent text-base text-ink placeholder:text-ink-3 focus:outline-none focus-visible:ring-0 focus-visible:ring-offset-0", placeholder: "Search records or jump to…",
    "aria-label": "Search", role: "combobox", "aria-expanded": "true", "aria-controls": "palette-list", autocomplete: "off", value: initial });
  const list = h("div", { id: "palette-list", role: "listbox", class: "overflow-y-auto scroll-thin max-h-[56vh] p-1.5" });
  const status = h("span", { class: "text-2xs text-ink-3" });
  let items = [], active = 0, ctrl = null, seq = 0;

  const m = modal({
    bare: true, size: "lg", top: true,
    body: h("div", { class: "flex flex-col min-h-0" },
      h("div", { class: "flex items-center gap-2.5 px-4 border-b border-line" }, icon("search", "w-4 h-4 text-ink-3"), input,
        cameraAvailable() ? h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Scan a barcode to search", title: "Scan a barcode to search",
          onclick: () => openScanner({ title: "Scan to search", hint: "A product's barcode or SKU", onCode: (code) => { input.value = code; active = 0; search(); input.focus(); return { ok: true, message: code }; } }) },
          icon("camera", "w-4 h-4")) : null,
        h("kbd", { class: "kbd hidden sm:inline-flex" }, "Esc")),
      list,
      h("div", { class: "flex items-center gap-3 px-4 h-9 border-t border-line text-2xs text-ink-3" },
        h("span", { class: "flex items-center gap-1" }, h("kbd", { class: "kbd" }, "↑"), h("kbd", { class: "kbd" }, "↓"), "navigate"),
        h("span", { class: "flex items-center gap-1" }, h("kbd", { class: "kbd" }, "↵"), "open"),
        h("span", { class: "flex-1" }), status)),
    onClose: () => { open = null; ctrl?.abort(); },
  });
  open = m;

  function nav(q) {
    const ql = q.toLowerCase();
    const out = [];
    for (const r of spec.resources.values()) {
      if (!canRead(r.schema)) continue;
      if (!ql || r.title.toLowerCase().includes(ql) || r.entity.includes(ql)) out.push({ kind: "nav", label: r.title, sub: r.entity, href: listHref(r), icon: "grid" });
    }
    out.sort((a, b) => (a.label.toLowerCase().startsWith(ql) ? 0 : 1) - (b.label.toLowerCase().startsWith(ql) ? 0 : 1) || a.label.localeCompare(b.label));
    return q ? out.slice(0, 8) : out;
  }

  function draw(records, loading) {
    const q = input.value.trim();
    items = [...(records || []), ...nav(q)];
    list.replaceChildren();
    let section = null;
    items.forEach((it, i) => {
      const sec = it.kind === "nav" ? "Go to" : "Records";
      if (sec !== section) { section = sec; list.append(h("p", { class: "px-2.5 pt-2 pb-1 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, sec)); }
      list.append(h("a", { href: it.href, id: `pal-${i}`, role: "option", "aria-selected": i === active ? "true" : "false",
        class: "flex items-center gap-2.5 h-9 px-2.5 rounded-md text-sm text-ink aria-selected:bg-accent-soft aria-selected:text-ink hover:bg-subtle",
        onmousemove: () => { if (active !== i) { active = i; mark(); } },
        onclick: (e) => { e.preventDefault(); go(it); } },
      icon(it.icon, "w-4 h-4 text-ink-3"), h("span", { class: "flex-1 truncate" }, it.label), h("span", { class: "text-2xs text-ink-3 truncate max-w-[45%]" }, it.sub)));
    });
    if (!items.length) list.append(h("p", { class: "px-3 py-6 text-center text-sm text-ink-3" }, loading ? "Searching…" : "No results"));
    status.textContent = loading ? "Searching…" : q ? `${(records || []).length} record${(records || []).length === 1 ? "" : "s"}` : "";
    active = Math.min(active, Math.max(0, items.length - 1));
    mark();
  }
  function mark() {
    list.querySelectorAll("[role=option]").forEach((el) => el.setAttribute("aria-selected", el.id === `pal-${active}` ? "true" : "false"));
    input.setAttribute("aria-activedescendant", `pal-${active}`);
    document.getElementById(`pal-${active}`)?.scrollIntoView({ block: "nearest" });
  }
  function go(it) { m.close(); navigate(it.href); }

  const search = debounce(async () => {
    const q = input.value.trim();
    const my = ++seq;
    if (q.length < 2) return draw([], false);
    ctrl?.abort(); ctrl = new AbortController();
    draw([], true);
    try {
      const res = await action("core", "search", { query: q, limit: 12 });
      if (my !== seq) return;
      draw((res || []).map((r) => {
        const target = spec.byEntity.get(r.entity);
        return { kind: "record", label: r.label == null || r.label === "" ? "—" : String(r.label), sub: target?.title ? `${target.title}` : humanize(r.entity), href: recordHref(r.entity, r.id) || "#", icon: entityIcon(r.entity) };
      }).filter((x) => x.href !== "#"), false);
    } catch (e) {
      if (my !== seq || !open) return;
      draw([], false);
      status.textContent = e.status === 403 ? "Search not allowed for your roles" : "Search failed";
    }
  }, 220);

  input.addEventListener("input", () => { active = 0; search(); });
  input.addEventListener("keydown", (e) => {
    if (e.key === "ArrowDown") { e.preventDefault(); active = Math.min(items.length - 1, active + 1); mark(); }
    else if (e.key === "ArrowUp") { e.preventDefault(); active = Math.max(0, active - 1); mark(); }
    else if (e.key === "Enter") { e.preventDefault(); if (items[active]) go(items[active]); }
  });
  draw([], false);
  if (initial) search();
}

function entityIcon(entity) {
  return { "core.party": "users", "crm.lead": "target", "sales.sales_order": "cart", "accounting.journal_entry": "receipt", "catalog.product": "box", "hr.employee": "badge", "project.project": "folder", "project.task": "checkSquare", "purchasing.purchase_order": "cart" }[entity] || "grid";
}

export function installShortcuts() {
  document.addEventListener("keydown", (e) => {
    const typing = /^(INPUT|TEXTAREA|SELECT)$/.test(e.target.tagName) || e.target.isContentEditable;
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") { e.preventDefault(); openPalette(); }
    else if (e.key === "/" && !typing && !document.querySelector("[aria-modal]")) { e.preventDefault(); openPalette(); }
  });
}
