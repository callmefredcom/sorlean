// Help (/app/help, /app/help/:slug): the Help Docs inside the workspace, same pages as the public /docs site.
import { h, icon, clear } from "../ui.js";
import { navigate } from "../router.js";
import { renderDocs, searchBox, slashToSearch } from "../docs.js";

const hrefFor = (slug, anchor) => `/app/help/${slug}${anchor ? `#${anchor}` : ""}`;
let unbindSlash = null;

export async function renderHelp(main, slug = "start") {
  const anchor = location.hash.slice(1);
  // another page: route; same page: just move to the section (the router ignores hash-only changes)
  const goTo = (s, a) => {
    if (s !== slug) return navigate(hrefFor(s, a));
    history.replaceState(history.state, "", hrefFor(s, a));
    const el = a ? document.getElementById(a) : null;
    if (el) el.scrollIntoView({ behavior: "smooth", block: "start" }); else main.scrollTo?.({ top: 0, behavior: "smooth" });
  };
  const box = searchBox({ hrefFor, onPick: goTo, placeholder: "Search the help docs…" });
  unbindSlash?.(); unbindSlash = slashToSearch(box);
  const body = h("div", {}, h("div", { class: "skeleton h-8 w-64 mb-4" }), h("div", { class: "skeleton h-4 w-full max-w-xl" }));
  clear(main).append(h("div", { class: "px-4 sm:px-6 py-6 animate-fade-in max-w-[1400px]" },
    h("div", { class: "flex flex-col sm:flex-row sm:items-center gap-3 mb-7" },
      h("div", { class: "flex-1 min-w-0" },
        h("h1", { class: "text-xl font-semibold tracking-tight flex items-center gap-2" }, icon("info", "w-5 h-5 text-accent"), "Help"),
        h("p", { class: "text-sm text-ink-3 mt-0.5" }, "Guides, the API, the thinking behind Sorlean. ",
          h("a", { href: `/docs/${slug === "start" ? "" : slug}`, target: "_blank", rel: "noopener", class: "text-accent hover:underline" }, "Public version", icon("external", "inline w-3 h-3 ml-0.5 -mt-0.5")))),
      h("div", { class: "sm:w-[380px]" }, box.el)),
    body));
  try {
    await renderDocs(body, { slug, anchor, hrefFor, navigate: goTo, appHref: (x) => x, schemaHref: (entity) => `/app/schema?t=${encodeURIComponent(entity)}` });
    if (!anchor) main.scrollTo?.(0, 0);
  } catch {
    clear(body).append(h("p", { class: "text-ink-2" }, "The help docs could not be loaded. Check your connection and try again."));
  }
}
