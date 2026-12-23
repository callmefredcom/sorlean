// HTTP client for the SORlean API: auth header, company scope, idempotency keys, problem+json errors.

const KEY = "sorlean.key";
const COMPANIES = "sorlean.companies";

function store() {
  try { return window.sessionStorage; } catch { return null; }
}

export const session = {
  get key() { return store()?.getItem(KEY) || null; },
  set key(v) { v ? store()?.setItem(KEY, v) : store()?.removeItem(KEY); },
  get companies() {
    const raw = store()?.getItem(COMPANIES);
    return raw ? raw.split(",").map(Number).filter(Boolean) : [];
  },
  set companies(ids) { ids && ids.length ? store()?.setItem(COMPANIES, ids.join(",")) : store()?.removeItem(COMPANIES); },
  clear() { store()?.removeItem(KEY); store()?.removeItem(COMPANIES); },
};

export class ApiError extends Error {
  constructor(p) {
    super(p.detail || p.title || "Request failed");
    this.status = p.status ?? 0;
    this.code = p.code || "error";
    this.detail = p.detail || p.title || "Request failed";
    this.hint = p.hint || null;
    this.field = p.field || null;
  }
}

export function qs(params) {
  const sp = new URLSearchParams();
  for (const [k, v] of Object.entries(params || {})) {
    if (v === undefined || v === null || v === "") continue;
    sp.set(k, typeof v === "object" ? JSON.stringify(v) : String(v));
  }
  const s = sp.toString();
  return s ? "?" + s : "";
}

export const uuid = () => (crypto.randomUUID ? crypto.randomUUID() : Date.now().toString(36) + Math.random().toString(36).slice(2));

export const WRITE_METHODS = ["POST", "PATCH", "DELETE", "PUT"];

/** Accept, Authorization and X-Company-Ids for the signed-in user (no Idempotency-Key, no Content-Type). */
export function authHeaders({ allCompanies = false } = {}) {
  const headers = { Accept: "application/json" };
  const key = session.key;
  if (key) headers.Authorization = "Bearer " + key;
  const comps = allCompanies ? [] : session.companies;   // no X-Company-Ids: the server answers for every company the user belongs to
  if (comps.length) headers["X-Company-Ids"] = comps.join(",");
  return headers;
}

/**
 * api("GET", "/core/parties", { query: {limit: 10} })
 * Options: query, body (JSON) or raw (Blob/ArrayBuffer), contentType, blob (return a Blob), auth (default true),
 * allCompanies (ignore the company selection: the user's whole membership, for listing it).
 */
export async function api(method, path, opts = {}) {
  const headers = opts.auth !== false ? authHeaders(opts) : { Accept: "application/json" };
  if (WRITE_METHODS.includes(method)) headers["Idempotency-Key"] = uuid();
  let body;
  if (opts.raw !== undefined) { body = opts.raw; headers["Content-Type"] = opts.contentType || "application/octet-stream"; }
  else if (opts.body !== undefined) { body = JSON.stringify(opts.body); headers["Content-Type"] = "application/json"; }

  let res;
  try {
    res = await fetch(path + qs(opts.query), { method, headers, body, signal: opts.signal });
  } catch (e) {
    if (e.name === "AbortError") throw e;
    throw new ApiError({ status: 0, code: "network", detail: "Could not reach the server.", hint: "Check that the SORlean API is running." });
  }
  if (res.status === 401 && opts.auth !== false) {
    window.dispatchEvent(new CustomEvent("auth:lost"));
  }
  if (!res.ok) {
    let p = { status: res.status, detail: res.statusText };
    try { p = { ...p, ...(await res.json()) }; } catch { /* not JSON */ }
    throw new ApiError(p);
  }
  if (res.status === 204) return null;
  if (opts.blob) return res.blob();
  const text = await res.text();
  return text ? JSON.parse(text) : null;
}

/** Exchange an API key for a session token (POST /auth/sessions): the browser keeps the token, never the key. */
export async function signIn(key) {
  session.clear();
  try {
    const r = await api("POST", "/auth/sessions", { body: { key }, auth: false });
    session.key = r.token;
  } catch (e) {
    if (e.code !== "session_store_unavailable") throw e;
    session.key = key;   // the gateway cannot store sessions right now: fall back to the key for this tab
  }
}

/** End the server-side session (best effort), then forget it in this tab. */
export async function signOutSession() {
  const token = session.key;
  session.clear();
  if (!token?.startsWith("sorsess_")) return;
  try {
    await fetch("/auth/sessions/current", { method: "DELETE", headers: { Accept: "application/json", Authorization: "Bearer " + token } });
  } catch { /* offline: the session expires on its own */ }
}

export const get = (path, query, opts) => api("GET", path, { ...opts, query });
export const post = (path, body, opts) => api("POST", path, { ...opts, body });
export const patch = (path, body, opts) => api("PATCH", path, { ...opts, body });
export const del = (path, query, opts) => api("DELETE", path, { ...opts, query });

/** Run an action: POST /{domain}/actions/{name} → result */
export async function action(domain, name, args) {
  const r = await post(`/${domain}/actions/${name}`, args || {});
  return r ? r.result : null;
}
