// Website (/app/website): the CMS for the public site — pages with their draft/live lifecycle and versions,
// blog posts, the navigation menu and the site settings. A thin head over web.* resources and the
// web.page_publish / page_unpublish / page_restore actions; no rule lives here.
import { get, post, patch, del, action } from "../api.js";
import { canRead, canWrite } from "../state.js";
import { h, icon, clear, fill, toast, modal, confirmDialog, emptyState, forbiddenState, fmtDateTime, fmtRelative, sanitizeHtml, reportError } from "../ui.js";
import { navigate, setQuery } from "../router.js";
import { problemBox } from "../forms.js";

const TABS = [["pages", "Pages", "file"], ["blog", "Blog", "edit"], ["navigation", "Navigation", "menu"], ["settings", "Settings", "settings"]];

// ------------------------------------------------------------------ shared
async function sites() {
  return (await get("/web/sites", { active: true, order: "id", fields: "id,name,domain,theme,settings,company_id" })).data;
}

function siteUrl(site, path) {
  return site?.domain && /^https?:\/\//.test(site.domain) ? site.domain.replace(/\/$/, "") + (path || "/") : null;
}

/** Page lifecycle as an editor reads it, from the draft, the published version and the schedule. */
export function pageStatus(p, version) {
  const changed = version && (version.content !== p.content || version.name !== p.name || JSON.stringify(version.seo || {}) !== JSON.stringify(p.seo || {}));
  if (!p.published_version_id) return { key: "draft", label: "Draft only", tone: "badge-gray", hint: "Never published" };
  if (!p.is_published) return { key: "offline", label: "Offline", tone: "badge-amber", hint: "Unpublished; its versions are kept" };
  if (p.publish_at && new Date(p.publish_at) > new Date()) return { key: "scheduled", label: "Scheduled", tone: "badge-blue", hint: `Goes live ${fmtDateTime(p.publish_at)}` };
  if (changed) return { key: "changed", label: "Live · unpublished changes", tone: "badge-violet", hint: "Visitors see the last published version" };
  return { key: "live", label: "Live", tone: "badge-green", hint: "Visitors see this version" };
}

function header(title, sub, ...right) {
  return h("div", { class: "flex flex-wrap items-start justify-between gap-3" },
    h("div", { class: "min-w-0" }, h("h1", { class: "text-xl font-semibold tracking-tight" }, title), sub ? h("p", { class: "text-sm text-ink-3 mt-0.5" }, sub) : null),
    h("div", { class: "flex flex-wrap items-center gap-2" }, ...right));
}

function card(title, ...body) {
  return h("section", { class: "card p-4 space-y-3" }, title ? h("h2", { class: "text-sm font-semibold" }, title) : null, ...body);
}

function field(label, input, hint) {
  const id = input.id || (input.id = "f" + Math.random().toString(36).slice(2));
  return h("div", { class: "space-y-1" }, h("label", { class: "label", for: id }, label), input, hint ? h("p", { class: "text-2xs text-ink-3" }, hint) : null);
}

// ------------------------------------------------------------------ the rich editor (Quill) with an HTML mode
let quillLoading = null;
function loadQuill() {
  if (window.Quill) return Promise.resolve(window.Quill);
  if (!quillLoading) {
    quillLoading = new Promise((resolve, reject) => {
      document.head.append(h("link", { rel: "stylesheet", href: "/app/vendor/quill/quill.snow.css" }));
      const s = h("script", { src: "/app/vendor/quill/quill.js" });
      s.addEventListener("load", () => resolve(window.Quill));
      s.addEventListener("error", () => { quillLoading = null; reject(new Error("The editor could not be loaded.")); });
      document.head.append(s);
    });
  }
  return quillLoading;
}

// What Quill can hold without losing anything: plain content markup, no classes, no layout blocks.
const QUILL_TAGS = new Set(["P", "H1", "H2", "H3", "STRONG", "EM", "B", "I", "U", "S", "A", "UL", "OL", "LI", "BLOCKQUOTE", "BR", "IMG", "PRE", "CODE", "SPAN"]);
function needsHtmlMode(html) {
  const doc = new DOMParser().parseFromString(html || "", "text/html");
  for (const el of doc.body.querySelectorAll("*")) {
    if (!QUILL_TAGS.has(el.tagName) || el.hasAttribute("class") || el.hasAttribute("style")) return el.tagName.toLowerCase() + (el.className ? "." + el.className.split(" ")[0] : "");
  }
  return null;
}

/** Quill 2's getSemanticHTML() writes every space as &nbsp;, which would stop text wrapping on the site:
 *  turn them back into ordinary spaces (HTML collapses runs of spaces either way). */
function quillHTML(q) {
  return q.getSemanticHTML().replace(/&nbsp;/g, " ").replace(/\u00a0/g, " ");
}

/** Placeholders such as {{contact_form}} are rendered by the site; the preview shows them as labelled chips. */
function withPlaceholderChips(frag) {
  const walker = document.createTreeWalker(frag, NodeFilter.SHOW_TEXT);
  const hits = [];
  while (walker.nextNode()) if (/\{\{\s*\w+\s*\}\}/.test(walker.currentNode.nodeValue)) hits.push(walker.currentNode);
  for (const node of hits) {
    const parts = node.nodeValue.split(/(\{\{\s*\w+\s*\}\})/);
    node.replaceWith(...parts.map((p) => {
      const m = /^\{\{\s*(\w+)\s*\}\}$/.exec(p);
      return m ? h("span", { class: "inline-flex items-center gap-1 px-2 py-0.5 mx-0.5 rounded-md bg-accent-soft text-accent text-xs font-medium align-middle" },
        icon("grid", "w-3 h-3"), m[1].replace(/_/g, " ") + " (rendered by the site)") : document.createTextNode(p);
    }));
  }
  return frag;
}

/**
 * contentEditor({html, readOnly, onChange}) -> {el, value(), setValue(html)}
 * Visual (Quill) | HTML | Preview. Content Quill cannot keep (layout sections, classes) opens in HTML mode,
 * and converting it to visual editing is an explicit, confirmed choice.
 */
function contentEditor({ html, readOnly, onChange }) {
  let mode = null, quill = null, current = html || "";
  const lossy = needsHtmlMode(current);
  const tabBtn = (key, label, ic) => h("button", { type: "button", role: "tab", class: "btn btn-ghost btn-sm gap-1.5", "data-mode": key, onclick: () => switchTo(key) }, icon(ic, "w-3.5 h-3.5"), label);
  const tabs = h("div", { class: "flex items-center gap-1 border-b border-line px-2 py-1.5", role: "tablist", "aria-label": "Editor mode" },
    tabBtn("visual", "Visual", "edit"), tabBtn("html", "HTML", "code"), tabBtn("preview", "Preview", "eye"));
  const notice = h("div", { class: "hidden" });
  const visualHost = h("div", { class: "quill-host" });
  const visualWrap = h("div", { class: "hidden" }, visualHost);
  const source = h("textarea", { class: "w-full min-h-[420px] p-3 font-mono text-xs leading-relaxed bg-transparent border-0 focus:outline-none resize-y", spellcheck: "false",
    "aria-label": "Page content (HTML)", readOnly: !!readOnly });
  const sourceWrap = h("div", { class: "hidden" }, source);
  const preview = h("div", { class: "site-preview hidden p-5" });
  const el = h("div", { class: "card overflow-hidden" }, tabs, notice, visualWrap, sourceWrap, preview);
  source.value = current;
  source.addEventListener("input", () => { current = source.value; onChange?.(current); });

  function showNotice(content) {
    notice.className = content ? "flex items-start gap-2 px-3 py-2 text-xs bg-amber-50 dark:bg-amber-400/10 text-amber-800 dark:text-amber-200 border-b border-line" : "hidden";
    fill(notice, content);
  }

  async function ensureQuill() {
    if (quill) return quill;
    const Quill = await loadQuill();
    quill = new Quill(visualHost, {
      theme: "snow", readOnly: !!readOnly, placeholder: "Write the page…",
      modules: { toolbar: { container: [[{ header: [1, 2, 3, false] }], ["bold", "italic", "underline"], ["link", "image", "blockquote"],
                                        [{ list: "ordered" }, { list: "bullet" }], ["clean"]],
                            handlers: { image: () => imageDialog(quill) } } },
    });
    quill.on("text-change", (_d, _o, source2) => {
      if (source2 !== "user") return;
      current = quillHTML(quill);
      onChange?.(current);
    });
    return quill;
  }

  async function switchTo(next) {
    if (next === mode) return;
    if (next === "visual" && needsHtmlMode(current)) {
      const what = needsHtmlMode(current);
      const ok = await confirmDialog({ title: "Switch to the visual editor?", danger: true, confirmLabel: "Convert and lose layout",
        message: `This content uses layout the visual editor cannot keep (for example <${what}>). Converting keeps the text, headings, lists and links, and drops the layout sections and their styling. You can still undo by not saving.` });
      if (!ok) return;
    }
    for (const b of tabs.querySelectorAll("[data-mode]")) {
      const on = b.dataset.mode === next;
      b.classList.toggle("bg-subtle", on); b.classList.toggle("text-ink", on); b.setAttribute("aria-selected", on ? "true" : "false");
    }
    visualWrap.classList.toggle("hidden", next !== "visual");
    sourceWrap.classList.toggle("hidden", next !== "html");
    preview.classList.toggle("hidden", next !== "preview");
    if (next === "visual") {
      try {
        const q = await ensureQuill();
        q.setContents(q.clipboard.convert({ html: current }), "silent");
        if (needsHtmlMode(current)) { current = quillHTML(q); onChange?.(current); }
      } catch (e) { reportError(e); return switchTo("html"); }
      showNotice(null);
    } else if (next === "html") {
      source.value = current;
      showNotice(lossy && mode === null ? [icon("info", "w-3.5 h-3.5 shrink-0 mt-px"), "This page uses layout markup (sections, classes), so it opens in HTML to keep it intact. The visual editor would simplify it."] : null);
    } else {
      fill(preview, withPlaceholderChips(sanitizeHtml(current)));
      showNotice([icon("eye", "w-3.5 h-3.5 shrink-0 mt-px"), "A reading preview with the workspace's styles. Scripts and unsafe markup are removed; the site applies its own theme and layout, so use View on the site for the final look."]);
    }
    mode = next;
  }

  switchTo(lossy ? "html" : "visual");
  return {
    el,
    value: () => (mode === "visual" && quill ? quillHTML(quill) : current),
    setValue(next) { current = next || ""; source.value = current; const m = mode; mode = null; switchTo(needsHtmlMode(current) ? "html" : (m === "preview" ? "preview" : m || "visual")); },
  };
}

function imageDialog(quill) {
  const url = h("input", { class: "input", type: "url", placeholder: "https://… or /images/…", required: true });
  const alt = h("input", { class: "input", placeholder: "What the image shows" });
  const err = h("p", { class: "field-error", hidden: true });
  const range = quill.getSelection(true);
  modal({ title: "Insert an image", size: "sm",
    body: h("div", { class: "space-y-3" }, field("Image address", url, "Images are linked, not uploaded. Use an absolute https:// address or a path on the site."), err,
      field("Description", alt, "Read aloud by screen readers.")),
    actions: [{ label: "Cancel", value: false }, { label: "Insert", kind: "primary", onClick: () => {
      const v = url.value.trim();
      if (!/^(https:\/\/|\/)/.test(v)) { err.hidden = false; err.textContent = "Use an https:// address or a path starting with /."; return false; }
      quill.insertEmbed(range ? range.index : 0, "image", v, "user");
      if (alt.value.trim()) setTimeout(() => quill.root.querySelectorAll(`img[src="${CSS.escape(v)}"]`).forEach((im) => im.setAttribute("alt", alt.value.trim())));
      return true;
    } }] });
  setTimeout(() => url.focus());
}

// ------------------------------------------------------------------ overview
export async function renderWebsite(main, q = {}) {
  document.title = "Website — Sorlean";
  if (!canRead("web")) return clear(main).append(forbiddenState("the website"));
  let list;
  try { list = await sites(); } catch (e) { return clear(main).append(h("div", { class: "p-6" }, problemBox(e))); }
  if (!list.length) return clear(main).append(emptyState({ icon: "globe", title: "No website yet", message: "Create a web.site record (or load the demo's web module) to manage pages here." }));
  const site = list.find((s) => String(s.id) === String(q.site)) || list[0];
  const tab = TABS.some(([k]) => k === q.tab) ? q.tab : "pages";
  const body = h("div", {});
  const live = siteUrl(site, "/");
  clear(main).append(h("div", { class: "px-4 sm:px-6 py-6 space-y-5 max-w-[1200px] animate-fade-in" },
    header("Website", `${site.name}${site.domain ? " · " + site.domain : ""}`,
      list.length > 1 ? h("select", { class: "input h-8 text-sm w-auto", "aria-label": "Site", onchange: (e) => setQuery({ site: e.target.value, tab }) },
        list.map((s) => h("option", { value: s.id, selected: s.id === site.id }, s.name))) : null,
      live ? h("a", { href: live, target: "_blank", rel: "noopener", class: "btn" }, "Visit site", icon("external", "w-3.5 h-3.5")) : null,
      h("a", { href: "/app/help/website-marketing#editing-the-website", class: "btn btn-ghost" }, icon("info", "w-4 h-4"), "How it works")),
    h("nav", { class: "flex gap-1 border-b border-line overflow-x-auto scroll-thin -mx-4 px-4 sm:mx-0 sm:px-0", "aria-label": "Website sections" },
      TABS.map(([k, label, ic]) => h("a", { href: `/app/website?tab=${k}${list.length > 1 ? "&site=" + site.id : ""}`,
        class: "px-3 h-9 shrink-0 whitespace-nowrap inline-flex items-center gap-1.5 text-sm border-b-2 -mb-px " + (k === tab ? "border-accent text-ink font-medium" : "border-transparent text-ink-3 hover:text-ink"),
        "aria-current": k === tab ? "page" : null }, icon(ic, "w-4 h-4"), label))),
    body));
  const render = { pages: pagesTab, blog: blogTab, navigation: navTab, settings: settingsTab }[tab];
  try { await render(body, site); } catch (e) { fill(body, problemBox(e)); }
}

async function pagesTab(body, site) {
  const writable = canWrite("web");
  const pages = (await get("/web/pages", { site_id: site.id, kind: "page", order: "url", limit: 200, expand: "published_version_id" })).data;
  pages.sort((a, b) => (b.is_homepage - a.is_homepage) || String(a.url).localeCompare(String(b.url)));
  const rows = pages.map((p) => {
    const st = pageStatus(p, p.published_version);
    const live = st.key === "live" || st.key === "changed" ? siteUrl(site, p.url) : null;
    return h("tr", { class: "border-t border-line hover:bg-subtle/50" },
      h("td", { class: "px-3 py-2.5" }, h("a", { href: `/app/website/pages/${p.id}`, class: "font-medium hover:text-accent" }, p.name),
        p.is_homepage ? h("span", { class: "ml-2 badge badge-blue" }, "Home") : null,
        h("div", { class: "text-2xs text-ink-3 font-mono" }, p.url || "—")),
      h("td", { class: "px-3 py-2.5" }, h("span", { class: "badge " + st.tone, title: st.hint }, st.label)),
      h("td", { class: "px-3 py-2.5 text-sm text-ink-2 tabular-nums hidden sm:table-cell" }, p.published_version ? `v${p.published_version.number}` : "—"),
      h("td", { class: "px-3 py-2.5 text-sm text-ink-3 hidden md:table-cell" }, p.published_version ? fmtRelative(p.published_version.created_at) : "—"),
      h("td", { class: "px-3 py-2.5 text-right whitespace-nowrap" },
        live ? h("a", { href: live, target: "_blank", rel: "noopener", class: "btn btn-ghost btn-sm", "aria-label": `View ${p.name} on the site` }, icon("external", "w-3.5 h-3.5")) : null,
        h("a", { href: `/app/website/pages/${p.id}`, class: "btn btn-sm" }, writable ? "Edit" : "Open")));
  });
  fill(body, h("div", { class: "space-y-3" },
    h("div", { class: "flex items-center justify-between gap-2" },
      h("p", { class: "text-sm text-ink-3" }, `${pages.length} pages · editors change a draft; visitors see the last published version.`),
      writable ? h("button", { class: "btn btn-primary", onclick: () => newPageDialog(site) }, icon("plus", "w-4 h-4"), "New page") : null),
    pages.length ? h("div", { class: "card overflow-x-auto" }, h("table", { class: "w-full text-sm" },
      h("thead", {}, h("tr", { class: "text-left text-2xs uppercase tracking-wide text-ink-3" },
        h("th", { class: "px-3 py-2 font-semibold" }, "Page"), h("th", { class: "px-3 py-2 font-semibold" }, "Status"),
        h("th", { class: "px-3 py-2 font-semibold hidden sm:table-cell" }, "Live version"), h("th", { class: "px-3 py-2 font-semibold hidden md:table-cell" }, "Published"),
        h("th", { class: "px-3 py-2" }))),
      h("tbody", {}, rows))) : emptyState({ icon: "file", title: "No pages yet", message: "Create the first page of the site." })));
}

function slugify(s) {
  return String(s || "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
}

function newPageDialog(site) {
  const name = h("input", { class: "input", placeholder: "e.g. Our showroom", required: true });
  const url = h("input", { class: "input font-mono", placeholder: "/our-showroom" });
  const err = h("div", {});
  let touched = false;
  url.addEventListener("input", () => (touched = true));
  name.addEventListener("input", () => { if (!touched) url.value = "/" + slugify(name.value); });
  modal({ title: "New page", size: "sm", body: h("div", { class: "space-y-3" }, field("Title", name), field("Address", url, "Starts with /. Visitors reach the page here once it is published."), err),
    actions: [{ label: "Cancel", value: false }, { label: "Create draft", kind: "primary", onClick: async () => {
      fill(err);
      const u = url.value.trim() || "/" + slugify(name.value);
      if (!name.value.trim()) { fill(err, h("p", { class: "field-error" }, "Give the page a title.")); name.focus(); return false; }
      if (!/^\/[a-z0-9\-/]*$/.test(u)) { fill(err, h("p", { class: "field-error" }, "Use lowercase letters, digits, - and /, starting with /.")); url.focus(); return false; }
      try {
        const p = await post("/web/pages", { site_id: site.id, kind: "page", name: name.value.trim(), url: u, content: `<h1>${name.value.trim().replace(/[<&>]/g, "")}</h1><p></p>` });
        navigate(`/app/website/pages/${p.id}`);
        return true;
      } catch (e) { fill(err, problemBox(e)); return false; }
    } }] });
  setTimeout(() => name.focus());
}

// ------------------------------------------------------------------ page editor
export async function renderPageEditor(main, id) {
  document.title = "Edit page — Sorlean";
  if (!canRead("web")) return clear(main).append(forbiddenState("the website"));
  let page, site, versions;
  const load = async () => {
    page = await get(`/web/pages/${id}`, { expand: "published_version_id,site_id" });
    site = page.site;
    versions = (await get("/web/page_versions", { page_id: id, order: "-number", limit: 50 })).data;
  };
  try { await load(); } catch (e) { return clear(main).append(h("div", { class: "p-6" }, problemBox(e))); }
  const writable = canWrite("web");
  let dirty = false;
  const dirtyBadge = h("span", { class: "badge badge-amber hidden" }, "Unsaved changes");
  const markDirty = () => { if (!dirty) { dirty = true; dirtyBadge.classList.remove("hidden"); drawStatus(); } };

  const name = h("input", { class: "input", value: page.name || "", readOnly: !writable, oninput: markDirty });
  const url = h("input", { class: "input font-mono", value: page.url || "", readOnly: !writable, oninput: markDirty });
  const visibility = h("select", { class: "input", disabled: !writable, onchange: markDirty },
    [["public", "Everyone"], ["signed_in", "Signed-in visitors"], ["restricted", "Restricted"]].map(([v, l]) => h("option", { value: v, selected: page.visibility === v }, l)));
  const seo = page.seo || {};
  const seoTitle = h("input", { class: "input", value: seo.title || "", maxlength: 70, readOnly: !writable, oninput: markDirty });
  const seoDesc = h("textarea", { class: "input min-h-[72px]", maxlength: 170, readOnly: !writable, oninput: markDirty }, seo.description || "");
  const seoImage = h("input", { class: "input", type: "url", value: seo.og_image || "", placeholder: "https://…", readOnly: !writable, oninput: markDirty });
  const editor = contentEditor({ html: page.content, readOnly: !writable, onChange: markDirty });
  const errorSlot = h("div", {});
  const statusCard = h("div", {});
  const versionsCard = h("div", {});

  function payload() {
    return { name: name.value.trim(), url: url.value.trim(), visibility: visibility.value, content: editor.value(),
             seo: { ...seo, title: seoTitle.value.trim() || undefined, description: seoDesc.value.trim() || undefined, og_image: seoImage.value.trim() || undefined } };
  }
  async function save(quiet) {
    fill(errorSlot);
    try {
      await patch(`/web/pages/${id}`, payload());
      dirty = false; dirtyBadge.classList.add("hidden");
      if (!quiet) { toast("Draft saved"); await refresh(); }
      return true;
    } catch (e) { fill(errorSlot, problemBox(e)); return false; }
  }
  async function refresh() { await load(); drawStatus(); drawVersions(); }
  async function publish(at, note) {
    if (dirty && !(await save(true))) return false;
    try {
      await action("web", "page_publish", { page_id: id, at: at || null, note: note || null });
      toast(at ? `Scheduled for ${fmtDateTime(at)}` : "Published — the site now shows this version");
      await refresh();
      return true;
    } catch (e) { fill(errorSlot, problemBox(e)); return false; }
  }

  function drawStatus() {
    const st = pageStatus(page, page.published_version);
    const live = (st.key === "live" || st.key === "changed") ? siteUrl(site, page.url) : null;
    fill(statusCard, card(null,
      h("div", { class: "flex items-center justify-between gap-2" }, h("span", { class: "badge " + st.tone }, st.label), dirtyBadge),
      h("p", { class: "text-xs text-ink-3" }, st.hint, page.published_version ? ` · live version ${page.published_version.number}, ${fmtRelative(page.published_version.created_at)}` : ""),
      writable ? h("div", { class: "grid gap-2" },
        st.key === "live" && !dirty
          ? h("button", { class: "btn w-full", disabled: true }, icon("check", "w-4 h-4"), "Live and up to date")
          : h("button", { class: "btn btn-primary w-full", onclick: () => publish() }, icon("upload", "w-4 h-4"),
              st.key === "changed" || (dirty && page.is_published) ? "Publish changes" : "Publish now"),
        h("div", { class: "grid grid-cols-2 gap-2" },
          h("button", { class: "btn", onclick: () => save() }, "Save draft"),
          h("button", { class: "btn", onclick: scheduleDialog }, icon("clock", "w-4 h-4"), "Schedule…")),
        page.is_published ? h("button", { class: "btn btn-ghost text-rose-600", onclick: async () => {
          if (!(await confirmDialog({ title: "Take this page offline?", message: "Visitors get a 'page not found'. The draft and every version are kept; publish again to bring it back.", confirmLabel: "Unpublish", danger: true }))) return;
          try { await action("web", "page_unpublish", { page_id: id }); toast("Page is offline"); await refresh(); } catch (e) { fill(errorSlot, problemBox(e)); }
        } }, "Unpublish") : null,
        !page.published_version_id ? h("button", { class: "btn btn-ghost text-rose-600", onclick: async () => {
          if (!(await confirmDialog({ title: "Delete this draft page?", message: "It was never published, so nothing on the site changes.", confirmLabel: "Delete", danger: true }))) return;
          try { await del(`/web/pages/${id}`); toast("Draft deleted"); navigate("/app/website?tab=pages"); } catch (e) { fill(errorSlot, problemBox(e)); }
        } }, "Delete draft") : null) : null,
      live ? h("a", { href: live, target: "_blank", rel: "noopener", class: "btn btn-ghost w-full" }, "View on the site", icon("external", "w-3.5 h-3.5")) : null));
  }

  function scheduleDialog() {
    const when = h("input", { class: "input", type: "datetime-local", required: true });
    const note = h("input", { class: "input", placeholder: "e.g. Spring campaign launch" });
    const err = h("p", { class: "field-error", hidden: true });
    modal({ title: "Schedule publishing", size: "sm",
      body: h("div", { class: "space-y-3" }, h("p", { class: "text-sm text-ink-3" }, "The current draft is frozen now and goes live at this time. Until then visitors keep seeing the live version."),
        field("Go live at", when), err, field("Note", note, "Optional; shown in the version history.")),
      actions: [{ label: "Cancel", value: false }, { label: "Schedule", kind: "primary", onClick: async () => {
        const d = when.value ? new Date(when.value) : null;
        if (!d || d <= new Date()) { err.hidden = false; err.textContent = "Pick a time in the future."; return false; }
        return publish(d.toISOString(), note.value.trim());
      } }] });
  }

  function drawVersions() {
    fill(versionsCard, card("Version history",
      versions.length ? h("ol", { class: "divide-y divide-line -mx-1" }, versions.map((v) => h("li", { class: "flex items-center gap-2 px-1 py-2" },
        h("div", { class: "flex-1 min-w-0" },
          h("p", { class: "text-sm" }, h("span", { class: "font-medium" }, `Version ${v.number}`),
            page.published_version_id === v.id ? h("span", { class: "ml-2 badge badge-green" }, "live") : null),
          h("p", { class: "text-2xs text-ink-3 truncate" }, fmtDateTime(v.created_at), v.note ? ` · ${v.note}` : "")),
        writable ? h("button", { class: "btn btn-ghost btn-sm", onclick: async () => {
          if (!(await confirmDialog({ title: `Restore version ${v.number}?`, message: "Its content replaces the current draft. The live page does not change until you publish.", confirmLabel: "Restore into draft" }))) return;
          try {
            await action("web", "page_restore", { version_id: v.id });
            await refresh(); editor.setValue(page.content); name.value = page.name; dirty = false; dirtyBadge.classList.add("hidden");
            toast(`Version ${v.number} restored into the draft`);
          } catch (e) { fill(errorSlot, problemBox(e)); }
        } }, "Restore") : null)))
        : h("p", { class: "text-sm text-ink-3" }, "Not published yet. Each publish freezes a version here.")));
  }

  clear(main).append(h("div", { class: "px-4 sm:px-6 py-6 max-w-[1200px] animate-fade-in" },
    h("nav", { class: "text-sm text-ink-3 mb-2", "aria-label": "Breadcrumb" }, h("a", { href: "/app/website?tab=pages", class: "hover:text-ink" }, "Website"), " / ", h("span", {}, "Pages")),
    header(page.name, page.url),
    h("div", { class: "grid grid-cols-1 lg:grid-cols-[minmax(0,1fr)_320px] gap-5 mt-5" },
      h("div", { class: "space-y-4 min-w-0" }, errorSlot,
        h("div", { class: "grid sm:grid-cols-2 gap-3" }, field("Title", name), field("Address", url, "The path on the site, e.g. /about.")),
        editor.el,
        card("Search and sharing", field("Title in search results", seoTitle, "Up to about 60 characters; the page title when empty."),
          field("Description", seoDesc, "One or two sentences, up to about 160 characters."), field("Share image", seoImage, "Shown when the page is shared on social networks."))),
      h("aside", { class: "space-y-4" }, statusCard,
        card("Who can see it", field("Visibility", visibility)),
        versionsCard))));
  drawStatus(); drawVersions();
}

// ------------------------------------------------------------------ blog
async function blogTab(body, site) {
  const writable = canWrite("web");
  const blogs = (await get("/web/blogs", { site_id: site.id, fields: "id,name", limit: 20 })).data;
  if (!blogs.length) return fill(body, emptyState({ icon: "edit", title: "No blog on this site", message: "Create a web.blog for the site to start writing posts." }));
  const posts = (await get("/web/blog_posts", { filter: { blog_id: { in: blogs.map((b) => b.id) } }, order: "-published_at,-id", limit: 200,
    fields: "id,title,blog_id,is_published,published_at,updated_at" })).data;
  const blogName = Object.fromEntries(blogs.map((b) => [b.id, b.name]));
  fill(body, h("div", { class: "space-y-3" },
    h("div", { class: "flex items-center justify-between gap-2" }, h("p", { class: "text-sm text-ink-3" }, `${posts.length} posts`),
      writable ? h("button", { class: "btn btn-primary", onclick: async () => {
        try { const p = await post("/web/blog_posts", { blog_id: blogs[0].id, title: "Untitled post", content: "<p></p>" }); navigate(`/app/website/posts/${p.id}`); }
        catch (e) { reportError(e); }
      } }, icon("plus", "w-4 h-4"), "New post") : null),
    h("div", { class: "card divide-y divide-line" }, posts.map((p) => h("a", { href: `/app/website/posts/${p.id}`, class: "flex items-center gap-3 px-4 py-3 hover:bg-subtle/50" },
      h("div", { class: "flex-1 min-w-0" }, h("p", { class: "font-medium truncate" }, p.title),
        h("p", { class: "text-2xs text-ink-3" }, blogs.length > 1 ? blogName[p.blog_id] + " · " : "", p.is_published && p.published_at ? fmtDateTime(p.published_at) : `edited ${fmtRelative(p.updated_at)}`)),
      h("span", { class: "badge " + (p.is_published ? (new Date(p.published_at) > new Date() ? "badge-blue" : "badge-green") : "badge-gray") },
        p.is_published ? (new Date(p.published_at) > new Date() ? "Scheduled" : "Published") : "Draft"))))));
}

export async function renderPostEditor(main, id) {
  document.title = "Edit post — Sorlean";
  if (!canRead("web")) return clear(main).append(forbiddenState("the website"));
  let p, site;
  try {
    p = await get(`/web/blog_posts/${id}`, { expand: "blog_id" });
    site = (await sites()).find((s) => s.id === p.blog?.site_id);
  } catch (e) { return clear(main).append(h("div", { class: "p-6" }, problemBox(e))); }
  const writable = canWrite("web");
  const title = h("input", { class: "input text-base font-medium", value: p.title || "", readOnly: !writable });
  const subtitle = h("input", { class: "input", value: p.subtitle || "", readOnly: !writable });
  const teaser = h("textarea", { class: "input min-h-[64px]", readOnly: !writable }, p.teaser || "");
  const editor = contentEditor({ html: p.content, readOnly: !writable });
  const errorSlot = h("div", {});
  const status = h("div", {});
  const save = async (extra = {}, msg = "Saved") => {
    fill(errorSlot);
    try {
      p = await patch(`/web/blog_posts/${id}`, { title: title.value.trim(), subtitle: subtitle.value.trim() || null, teaser: teaser.value.trim() || null, content: editor.value(), ...extra });
      toast(msg); draw(); return true;
    } catch (e) { fill(errorSlot, problemBox(e)); return false; }
  };
  function draw() {
    const live = p.is_published && siteUrl(site, `/blog/${p.id}`);
    fill(status, card(null,
      h("span", { class: "badge " + (p.is_published ? "badge-green" : "badge-gray") }, p.is_published ? "Published" : "Draft"),
      h("p", { class: "text-xs text-ink-3" }, p.is_published && p.published_at ? `Published ${fmtDateTime(p.published_at)}. Edits go live when you save.` : "Visitors cannot see it yet."),
      writable ? h("div", { class: "grid gap-2" },
        p.is_published ? h("button", { class: "btn btn-primary w-full", onclick: () => save() }, "Save and update") :
          h("button", { class: "btn btn-primary w-full", onclick: () => save({ is_published: true, published_at: p.published_at || new Date().toISOString() }, "Published") }, icon("upload", "w-4 h-4"), "Publish"),
        !p.is_published ? h("button", { class: "btn w-full", onclick: () => save() }, "Save draft") :
          h("button", { class: "btn btn-ghost text-rose-600 w-full", onclick: async () => {
            if (await confirmDialog({ title: "Unpublish this post?", message: "It disappears from the blog; nothing is deleted.", confirmLabel: "Unpublish", danger: true })) save({ is_published: false }, "Post unpublished");
          } }, "Unpublish")) : null,
      live ? h("a", { href: live, target: "_blank", rel: "noopener", class: "btn btn-ghost w-full" }, "View on the site", icon("external", "w-3.5 h-3.5")) : null));
  }
  clear(main).append(h("div", { class: "px-4 sm:px-6 py-6 max-w-[1200px] animate-fade-in" },
    h("nav", { class: "text-sm text-ink-3 mb-2", "aria-label": "Breadcrumb" }, h("a", { href: "/app/website?tab=blog", class: "hover:text-ink" }, "Website"), " / ", h("span", {}, "Blog")),
    header(p.title || "Untitled post", p.blog?.name),
    h("div", { class: "grid grid-cols-1 lg:grid-cols-[minmax(0,1fr)_300px] gap-5 mt-5" },
      h("div", { class: "space-y-4 min-w-0" }, errorSlot, field("Title", title), field("Subtitle", subtitle), field("Teaser", teaser, "Shown in the blog list."), editor.el),
      h("aside", { class: "space-y-4" }, status))));
  draw();
}

// ------------------------------------------------------------------ navigation
async function navTab(body, site) {
  const writable = canWrite("web");
  const [items, pages] = await Promise.all([
    get("/web/menus", { site_id: site.id, order: "sequence,id", limit: 100 }).then((r) => r.data.filter((m) => !m.parent_id)),
    get("/web/pages", { site_id: site.id, kind: "page", order: "url", limit: 200, fields: "id,name,url" }).then((r) => r.data)]);
  const draw = () => fill(body, h("div", { class: "space-y-3 max-w-3xl" },
    h("p", { class: "text-sm text-ink-3" }, "The site's main menu, in order. Changes are live at once."),
    h("div", { class: "card divide-y divide-line" }, items.length ? items.map((m, i) => row(m, i)) : h("p", { class: "p-4 text-sm text-ink-3" }, "The menu is empty.")),
    writable ? h("button", { class: "btn", onclick: async () => {
      try {
        const m = await post("/web/menus", { site_id: site.id, name: "New item", url: "/", sequence: (items.length + 1) * 10 });
        items.push(m); draw();
      } catch (e) { reportError(e); }
    } }, icon("plus", "w-4 h-4"), "Add a menu item") : null));
  const persist = async (m, values, msg) => {
    try { Object.assign(m, await patch(`/web/menus/${m.id}`, values)); if (msg) toast(msg); } catch (e) { reportError(e); }
  };
  async function move(i, dir) {
    const j = i + dir;
    [items[i], items[j]] = [items[j], items[i]];
    await Promise.all(items.map((m, k) => (m.sequence !== (k + 1) * 10 ? persist(m, { sequence: (k + 1) * 10 }) : null)));
    toast("Menu order saved"); draw();
  }
  function row(m, i) {
    const name = h("input", { class: "input h-8", value: m.name, readOnly: !writable, "aria-label": "Label",
      onchange: () => persist(m, { name: name.value.trim() || m.name }, "Saved") });
    const target = h("select", { class: "input h-8", disabled: !writable, "aria-label": "Links to",
      onchange: () => persist(m, target.value === "__url" ? { page_id: null } : { page_id: Number(target.value), url: null }, "Saved").then(draw) },
      pages.map((p) => h("option", { value: p.id, selected: m.page_id === p.id }, `${p.name} (${p.url})`)),
      h("option", { value: "__url", selected: !m.page_id }, "A custom address…"));
    const url = !m.page_id ? h("input", { class: "input h-8 font-mono", value: m.url || "", readOnly: !writable, "aria-label": "Address", placeholder: "/path or https://…",
      onchange: () => persist(m, { url: url.value.trim() }, "Saved") }) : null;
    return h("div", { class: "flex flex-wrap items-center gap-2 px-3 py-2.5" },
      h("span", { class: "text-2xs text-ink-3 tabular-nums w-4" }, String(i + 1)),
      h("div", { class: "flex-1 min-w-[140px]" }, name), h("div", { class: "flex-1 min-w-[180px]" }, target), url ? h("div", { class: "flex-1 min-w-[140px]" }, url) : null,
      writable ? h("div", { class: "flex items-center gap-1" },
        h("button", { class: "btn btn-ghost btn-icon btn-sm", "aria-label": `Move ${m.name} up`, disabled: i === 0, onclick: () => move(i, -1) }, icon("arrowUp", "w-4 h-4")),
        h("button", { class: "btn btn-ghost btn-icon btn-sm", "aria-label": `Move ${m.name} down`, disabled: i === items.length - 1, onclick: () => move(i, 1) }, icon("arrowDown", "w-4 h-4")),
        h("button", { class: "btn btn-ghost btn-icon btn-sm text-rose-600", "aria-label": `Remove ${m.name}`, onclick: async () => {
          if (!(await confirmDialog({ title: `Remove “${m.name}” from the menu?`, message: "The page itself stays; only the menu link goes.", confirmLabel: "Remove", danger: true }))) return;
          try { await del(`/web/menus/${m.id}`); items.splice(items.indexOf(m), 1); toast("Removed from the menu"); draw(); } catch (e) { reportError(e); }
        } }, icon("trash", "w-4 h-4"))) : null);
  }
  draw();
}

// ------------------------------------------------------------------ settings
async function settingsTab(body, site) {
  const writable = canWrite("web");
  const theme = site.theme || {}, st = site.settings || {}, social = st.social || {};
  const hex = (v, d) => (/^#[0-9a-fA-F]{6}$/.test(v || "") ? v : d);
  const name = h("input", { class: "input", value: site.name, readOnly: !writable });
  const domain = h("input", { class: "input font-mono", value: site.domain || "", readOnly: !writable, placeholder: "https://www.example.com" });
  const primary = h("input", { class: "h-9 w-14 rounded-md border border-line bg-surface p-1", type: "color", value: hex(theme.primary, "#1f4e79"), disabled: !writable });
  const accent = h("input", { class: "h-9 w-14 rounded-md border border-line bg-surface p-1", type: "color", value: hex(theme.accent, "#e8a33d"), disabled: !writable });
  const email = h("input", { class: "input", type: "email", value: st.contact_email || "", readOnly: !writable });
  const hours = h("textarea", { class: "input min-h-[84px]", readOnly: !writable }, (st.opening_hours || []).join("\n"));
  const nets = ["linkedin", "facebook", "instagram", "x", "youtube"];
  const socials = Object.fromEntries(nets.map((n) => [n, h("input", { class: "input", type: "url", value: social[n] || "", placeholder: "https://…", readOnly: !writable })]));
  const err = h("div", {});
  const label = { linkedin: "LinkedIn", facebook: "Facebook", instagram: "Instagram", x: "X", youtube: "YouTube" };
  fill(body, h("div", { class: "grid lg:grid-cols-2 gap-4 max-w-5xl" },
    card("Site", field("Name", name, "Shown in the header and the browser tab."), field("Public address", domain, "Where the site is served; the dashboard and 'View on the site' links use it."),
      h("div", { class: "flex gap-6" }, field("Main colour", primary), field("Accent colour", accent))),
    card("Contact page", field("Contact e-mail", email, "Shown on the contact page and in the footer."),
      field("Opening hours", hours, "One line per row, e.g. Monday to Friday · 9:00–17:30. The map uses the company's coordinates.")),
    card("Social links", ...nets.map((n) => field(label[n], socials[n]))),
    writable ? h("div", { class: "lg:col-span-2 flex items-center gap-3" }, h("button", { class: "btn btn-primary", onclick: async () => {
      fill(err);
      const d = domain.value.trim();
      if (d && !/^https?:\/\/[^\s/]+/.test(d)) { fill(err, h("p", { class: "field-error" }, "The address starts with https:// (or http:// for a local demo).")); return; }
      const socialOut = Object.fromEntries(nets.map((n) => [n, socials[n].value.trim()]).filter(([, v]) => v));
      try {
        await patch(`/web/sites/${site.id}`, { name: name.value.trim() || site.name, domain: d || null,
          theme: { ...theme, primary: primary.value, accent: accent.value },
          settings: { ...st, contact_email: email.value.trim() || undefined, social: socialOut,
                      opening_hours: hours.value.split("\n").map((x) => x.trim()).filter(Boolean) } });
        toast("Site settings saved — the site uses them on the next page view");
      } catch (e) { fill(err, problemBox(e)); }
    } }, "Save settings"), err) : null));
}
