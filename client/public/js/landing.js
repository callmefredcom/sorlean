// Landing page: theme toggle (shared with the app) and the "Try as ..." links, which need demo sign-in.
import { applyTheme, currentTheme } from "./state.js";
import { mountHeroTour } from "./landing-hero.js";

const tour = document.getElementById("hero-tour");
if (tour) mountHeroTour(tour);

document.getElementById("theme")?.addEventListener("click", () => applyTheme(currentTheme() === "dark" ? "light" : "dark"));

// the Extensions menu (its items are written into the page by the server, from the docs manifest)
const extBtn = document.getElementById("ext-menu-btn"), extMenu = document.getElementById("ext-menu");
if (extBtn && extMenu) {
  const setOpen = (on, focusBack) => {
    extMenu.hidden = !on;
    extBtn.setAttribute("aria-expanded", String(on));
    if (!on && focusBack) extBtn.focus();
  };
  extBtn.addEventListener("click", () => setOpen(extMenu.hidden));
  document.addEventListener("keydown", (e) => { if (e.key === "Escape" && !extMenu.hidden) setOpen(false, true); });
  document.addEventListener("click", (e) => { if (!extMenu.hidden && !document.getElementById("ext-menu-wrap").contains(e.target)) setOpen(false); });
  extMenu.addEventListener("focusout", (e) => { if (e.relatedTarget && !document.getElementById("ext-menu-wrap").contains(e.relatedTarget)) setOpen(false); });
}

// GET /demo/users exists only when the server runs with --demo (./demo.sh). Without it, the scenario links
// still open the right screen after a normal sign-in.
fetch("/demo/users", { headers: { Accept: "application/json" } })
  .then((r) => (r.ok ? r.json() : Promise.reject(r.status)))
  .then((users) => {
    const logins = new Set((users || []).map((u) => u.login));
    for (const a of document.querySelectorAll("a[data-as]")) {
      if (!logins.has(a.dataset.as)) dropDemoUser(a);
    }
  })
  .catch(() => {
    document.getElementById("demo-off").hidden = false;
    for (const a of document.querySelectorAll("a[data-as]")) dropDemoUser(a);
  });

function dropDemoUser(a) {
  const url = new URL(a.href, location.origin);
  url.searchParams.delete("as");
  a.href = url.pathname + url.search;
}
