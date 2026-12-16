// History-API router for /app/... paths. The gateway serves index.html for unknown paths under /app/.
const routes = [];
let onChange = null;

export function route(pattern, handler) {
  const keys = [];
  const re = new RegExp("^" + pattern.replace(/:(\w+)/g, (_, k) => { keys.push(k); return "([^/]+)"; }) + "/?$");
  routes.push({ re, keys, handler });
}

export function navigate(href, { replace = false } = {}) {
  if (!href) return;
  const url = new URL(href, location.origin);
  if (url.pathname + url.search === location.pathname + location.search && !replace) return dispatch();
  history[replace ? "replaceState" : "pushState"]({}, "", url.pathname + url.search + url.hash);
  dispatch();
}

export function currentQuery() {
  return Object.fromEntries(new URLSearchParams(location.search));
}

/** Update the query string without re-rendering (list state, tabs ...). */
export function setQuery(params) {
  const sp = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) if (v !== undefined && v !== null && v !== "") sp.set(k, v);
  const s = sp.toString();
  history.replaceState({}, "", location.pathname + (s ? "?" + s : ""));
}

export function dispatch() {
  const path = location.pathname;
  for (const r of routes) {
    const m = r.re.exec(path);
    if (m) {
      let params;
      try { params = Object.fromEntries(r.keys.map((k, i) => [k, decodeURIComponent(m[i + 1])])); } catch { break; }   // malformed %-escape
      onChange?.(path);
      return r.handler(params, currentQuery());
    }
  }
  navigate("/app/", { replace: true });
}

export function startRouter(changed) {
  onChange = changed;
  window.addEventListener("popstate", dispatch);
  // Intercept same-origin /app/ links so navigation stays client-side.
  document.addEventListener("click", (e) => {
    if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    const a = e.target.closest("a[href]");
    if (!a || a.target === "_blank" || a.hasAttribute("download")) return;
    const url = new URL(a.href, location.origin);
    if (url.origin !== location.origin || !url.pathname.startsWith("/app/")) return;
    e.preventDefault();
    navigate(url.pathname + url.search + url.hash);   // keep #section: help pages scroll to it
  });
  dispatch();
}
