// Who is signed in, what they may do, and small per-browser preferences.
import { get, session } from "./api.js";

export const state = {
  me: null,          // GET /me
  displayName: "",
  companies: [],     // [{id, name}] the user may switch between
  setup: null,       // {company_id, name, domains, country, currency, expires_at, blueprint, description, rationale} when the user's company came from the setup wizard
  aliveRunning: undefined,   // the server runs a living company (GET /demo/alive), once known
  extensions: [],    // GET /extensions: what the installation's add-ons add, as this user may use it
};

// which API domains each wizard module brings into the workspace (core and comms are always there)
export const MODULE_SCHEMAS = { contacts: ["core"], catalog: ["catalog"], people: ["hr"], hr_ops: ["hr"], inventory: ["inventory"], crm: ["crm"], sales: ["sales"],
  purchasing: ["purchasing"], accounting: ["accounting"], project: ["project"], mfg: ["mfg"], pos: ["pos"], web: ["web"], marketing: ["marketing"], workflows: ["core"] };

/** True when a domain belongs to the signed-in visitor's setup (always true for users without one, e.g. Northwind). */
export function inSetup(schema) {
  if (!state.setup) return true;
  if (schema === "core" || schema === "comms") return true;
  return state.setup.domains.some((m) => (MODULE_SCHEMAS[m] || []).includes(schema));
}

export async function loadMe() {
  // The per-user rows below (identity, party, companies, home company) go without X-Company-Ids: with a company
  // selected, /me and /core/companies would answer for that company only and the switcher would lose the others,
  // and the user's party or home company would be out of scope (404).
  state.me = await get("/me", null, { allCompanies: true });
  const u = state.me.user || {};
  state.displayName = u.login || "User";
  try {
    if (u.party_id) {
      const p = await get(`/core/parties/${u.party_id}`, { fields: "id,name" }, { allCompanies: true });
      if (p?.name) state.displayName = p.name;
    }
  } catch { /* party not visible: keep the login */ }
  try {
    const ids = state.me.company_ids || [];
    const res = await get("/core/companies", { fields: "id,name", limit: 100, filter: ids.length ? { id: { in: ids } } : undefined }, { allCompanies: true });
    state.companies = res.data;
  } catch {
    state.companies = (state.me.company_ids || []).map((id) => ({ id, name: `Company ${id}` }));
  }
  // Drop a stored company selection the user can no longer use.
  const allowed = new Set(state.me.company_ids || []);
  session.companies = session.companies.filter((c) => allowed.has(c));
  // A company provisioned by the setup wizard carries its blueprint in settings.demo: the workspace is scoped to it.
  state.setup = null;
  try {
    if (u.company_id) {
      const c = await get(`/core/companies/${u.company_id}`, { fields: "id,name,settings" }, { allCompanies: true });
      const d = c?.settings?.demo;
      if (d && Array.isArray(d.domains)) {
        state.setup = { company_id: c.id, name: c.name, domains: d.domains.filter((x) => typeof x === "string"), country: String(d.blueprint?.company?.country || ""),
          currency: String(d.blueprint?.company?.currency || ""), expires_at: d.expires_at || null,
          blueprint: d.blueprint || {}, description: d.description || "", rationale: d.rationale || "" };
      }
    }
  } catch { /* settings not visible: the full workspace */ }
  try {
    state.extensions = (await get("/extensions")).data.filter((e) => e.actions.length || e.tables.length);
  } catch { state.extensions = []; }
  return state.me;
}

const isSuper = () => state.me && (state.me.user?.kind === "system" || (state.me.roles || []).includes("admin"));
const LEVELS = { read: 1, write: 2, admin: 3 };

export function permission(domain) {
  if ((state.me?.inactive_domains || []).includes(domain)) return null;   // switched off for the installation (core.domain)
  if (isSuper()) return { level: "admin", scope: "all" };
  let best = null;
  for (const p of state.me?.permissions || []) {
    if (p.domain !== domain && p.domain !== "*") continue;   // "*" = every domain (e.g. the read-only agent)
    if (!best || LEVELS[p.level] > LEVELS[best.level]) best = p;
  }
  return best;
}
/** Public demo: the shared demo company is a read-only showroom — the gateway runs this seat's writes read-only. */
export const isShowroom = () => !!state.me?.showroom;
export const canRead = (domain) => !!permission(domain);
export const canWrite = (domain) => { if (isShowroom()) return false; const p = permission(domain); return !!p && LEVELS[p.level] >= 2; };
/** Workflow designer for a domain: admin level there (core administrators everywhere) — mirrors core.workflow_designer. */
export const isDesigner = (domain) => !isShowroom() && permission(domain)?.level === "admin";
/** Staff (internal or system users) get the work inbox and the workflow pages; portal and public users don't. */
export const isStaff = () => ["internal", "system"].includes(state.me?.user?.kind);

export function hiddenFields(entity) {
  return new Set(state.me?.field_restrictions?.[entity]?.hidden || []);
}
export function readonlyFields(entity) {
  return new Set(state.me?.field_restrictions?.[entity]?.readonly || []);
}

// ---------------------------------------------------------------- preferences (per browser)
export const prefs = {
  get(key, fallback) {
    try { const v = localStorage.getItem("sorlean." + key); return v === null ? fallback : JSON.parse(v); } catch { return fallback; }
  },
  set(key, value) {
    try { value === undefined ? localStorage.removeItem("sorlean." + key) : localStorage.setItem("sorlean." + key, JSON.stringify(value)); } catch { /* storage blocked */ }
  },
};

export function applyTheme(mode) {
  // mode: "light" | "dark" | null (follow the system)
  const dark = mode ? mode === "dark" : window.matchMedia("(prefers-color-scheme: dark)").matches;
  document.documentElement.classList.toggle("dark", dark);
  try { mode ? localStorage.setItem("sorlean.theme", mode) : localStorage.removeItem("sorlean.theme"); } catch { /* ignore */ }
}
export const currentTheme = () => (document.documentElement.classList.contains("dark") ? "dark" : "light");
