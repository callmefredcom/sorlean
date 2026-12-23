// Public Help Docs (/docs, /docs/<slug>): the same pages as /app/help, readable without signing in.
import { h } from "./ui.js";
import { renderDocs, searchBox, slashToSearch } from "./docs.js";

const root = document.getElementById("docs");
const hrefFor = (slug, anchor) => (slug === "start" && !anchor ? "/docs" : `/docs/${slug}`) + (anchor ? `#${anchor}` : "");
const current = () => { const m = /^\/docs\/?([a-z0-9-]*)\/?$/.exec(location.pathname); return (m && m[1]) || "start"; };

function go(slug, anchor, push = true) {
  if (slug === current() && document.querySelector("#docs article")) {   // same page: move to the section
    history.replaceState(history.state, "", hrefFor(slug, anchor));
    const el = anchor ? document.getElementById(anchor) : null;
    if (el) el.scrollIntoView({ behavior: "smooth", block: "start" }); else window.scrollTo({ top: 0, behavior: "smooth" });
    return;
  }
  if (push) history.pushState({}, "", hrefFor(slug, anchor));
  draw(slug, anchor);
}

async function draw(slug, anchor) {
  const narrow = searchBox({ hrefFor, onPick: (s, a) => go(s, a) });
  narrow.el.classList.add("sm:hidden", "mb-5");
  try {
    await renderDocs(root, { slug, anchor, hrefFor, navigate: (s, a) => go(s, a), external: true, appHref: (x) => x, top: narrow.el });
    if (!anchor) window.scrollTo(0, 0);
  } catch {
    root.replaceChildren(h("div", { class: "py-10" }, h("h1", { class: "text-2xl font-semibold" }, "The help docs could not be loaded"),
      h("p", { class: "mt-2 text-ink-2" }, "Check your connection and reload the page.")));
  }
}

const top = searchBox({ hrefFor, onPick: (s, a) => go(s, a), placeholder: "Search the docs…" });
document.getElementById("search").append(top.el);
slashToSearch(top);
document.querySelector('header a[data-doc="start"]').addEventListener("click", (e) => { if (!e.metaKey && !e.ctrlKey) { e.preventDefault(); go("start", ""); } });
document.getElementById("theme").addEventListener("click", () => {
  const dark = document.documentElement.classList.toggle("dark");
  try { localStorage.setItem("sorlean.theme", dark ? "dark" : "light"); } catch { /* not remembered */ }
});
// /docs/schema and /docs/schema/<domain> are rendered by the server from the generated contract: the page stays as served,
// with the header's search and theme toggle; moving back onto one reloads it
const isSchema = (path) => /^\/docs\/schema(\/|$)/.test(path);
window.addEventListener("popstate", () => { if (isSchema(location.pathname)) location.reload(); else draw(current(), location.hash.slice(1)); });
if (!isSchema(location.pathname)) draw(current(), location.hash.slice(1));
