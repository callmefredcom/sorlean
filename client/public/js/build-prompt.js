// The build prompt for a coding agent (Claude Code or Codex): it clones SORlean into the visitor's own repository and
// builds their system on it, schema first, with a first Flask app and a checklist to put it online. Assembled from a
// fixed template and the answers, never by a language model. Used by the prompt builder (/prompt-builder) and by
// "Build it yourself" in the app, which fills the answers from a company the setup wizard made.
export const REPO = "https://github.com/callmefredcom/sorlean";
export const ROLES = [
  ["admin", "Administrators"], ["sales", "Sales"], ["accounting", "Accounting"], ["purchasing", "Purchasing"],
  ["warehouse", "Warehouse"], ["hr", "HR"], ["field", "Field or project staff"], ["portal", "Customers (a portal)"],
];
// short names for the schema's modules (demo.modules() codes); the database's description goes under each
export const MODULE_NAMES = { contacts: "Contacts", catalog: "Catalogue", people: "People", inventory: "Inventory", crm: "CRM", sales: "Sales",
  purchasing: "Purchasing", accounting: "Accounting", hr_ops: "HR operations", project: "Projects", mfg: "Manufacturing", pos: "Point of sale",
  web: "Website and shop", marketing: "Marketing", workflows: "Workflows", assets: "Assets and budgets", collections: "Collections and e-invoicing",
  tax_extras: "Tax extras", bank: "Bank reconciliation" };
export const moduleName = (code) => MODULE_NAMES[code] || code.replace(/_/g, " ").replace(/^./, (c) => c.toUpperCase());
export const OPTIONS = [
  ["shop", "An online shop", "The storefront on its own domain, with cart and checkout"],
  ["pos", "A point of sale", "The till, with a barcode scanner or the phone camera"],
  ["email", "Sign-in links by e-mail", "Resend or Brevo sends magic links and invitations"],
  ["r2", "Files in Cloudflare R2", "Product images and attachments in R2 instead of the database"],
  ["bank", "Bank feeds", "Bank transactions arrive by themselves (PSD2, Enable Banking)"],
  ["ai", "The AI assistant", "Questions in plain language and receipts read by a model (Groq)"],
];
export const slugify = (s) => (s || "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 40);

/** The prompt builder's answers for a company the setup wizard made (state.setup): its description, modules, country
 *  and what the wizard invented for it (sector, products, plant floor) as what is specific to it. */
export function fromSetup(s) {
  const bp = s.blueprint || {}, f = bp.floor;
  const company = (s.name || bp.company?.name || "My company").replace(/ \(\d+\)$/, "");   // the demo's "(2)" for a name already taken
  const has = (m) => s.domains.includes(m);
  const price = (v) => (typeof v === "number" ? `${v.toFixed(2)}${s.currency ? " " + s.currency : ""}` : null);
  const money = (v) => (price(v) ? ` (${price(v)})` : "");
  const specifics = [];
  if (bp.sector) specifics.push(`Sector: ${bp.sector}.`);
  if (bp.products?.length) specifics.push(`What it sells: ${bp.products.map((p) => { const x = [p.kind === "service" ? "a service" : null, price(p.price)].filter(Boolean); return x.length ? `${p.name} (${x.join(", ")})` : p.name; }).join("; ")}.`);
  if (f?.made?.name) specifics.push(`Made to order: ${f.made.name}${money(f.made.price)}, from a ${f.made.component}, in ${f.made.steps.length} steps: ${f.made.steps.join(", ")}. Made in batches: ${f.batch.name}.`);
  if (f?.lines?.length) specifics.push(`The plant: ${f.plant.name} in ${f.plant.city}, with ${f.lines.map((l) => `${l.name} (${l.stations.map((x) => x.name).join(", ")})`).join(" and ")}, and a ${f.workshop.name}.`);
  const roles = ["admin", has("sales") || has("crm") ? "sales" : null, has("accounting") ? "accounting" : null, has("purchasing") ? "purchasing" : null,
    has("inventory") ? "warehouse" : null, has("hr_ops") ? "hr" : null, has("project") ? "field" : null].filter(Boolean);
  return { description: s.description || `${company}: ${bp.sector || "a business"}${s.country ? `, in ${s.country}` : ""}.`, company, country: s.country || "", currency: s.currency || "",
    modules: [...s.domains], roles, rolesOther: "", options: [has("web") ? "shop" : null, has("pos") ? "pos" : null].filter(Boolean),
    specifics: specifics.join(" "), app: "The team that will use SORlean most each day: propose who that is for this business, and a focused app for them, in the plan, for me to approve.",
    agent: "claude", folder: slugify(company) || "my-sorlean", rationale: s.rationale || "", fromDemo: true };
}

/** Tell the server a prompt was made: what it covers, never what the visitor wrote (POST /prompt-builder/built). */
let reported = null;   // the answers last reported, so one prompt counts once
export function reportBuilt(a) {
  const key = JSON.stringify([a.modules, a.country, a.agent, a.options]);
  if (key === reported) return;
  reported = key;
  fetch("/prompt-builder/built", { method: "POST", headers: { "Content-Type": "application/json" }, keepalive: true,
    body: JSON.stringify({ modules: a.modules, country: a.country === "other" ? "other" : a.country, agent: a.agent, options: a.options }) }).catch(() => {});
}

// ------------------------------------------------------------------ the template
// One line per paragraph or list item: the preview wraps it, and the agent reads Markdown either way.
export function buildPrompt(a, info) {
  const country = info.countries.find((c) => c.code === a.country);
  const roles = [...ROLES.filter(([k]) => a.roles.includes(k)).map(([, l]) => l), ...(a.rolesOther ? [a.rolesOther] : [])];
  const on = (k) => a.options.includes(k);
  const optLabels = OPTIONS.filter(([k]) => on(k)).map(([, l]) => l);
  const instr = a.agent === "codex" ? "AGENTS.md" : "CLAUDE.md";
  const slug = a.folder || "my-sorlean";
  const app = `apps/${slug}-app`;
  const L = [];
  const p = (...lines) => L.push(...lines);
  p(`# Build ${a.company} on SORlean`, "",
    `You are setting up a custom business system for ${a.company} on SORlean (${REPO}), an open-source, schema-first, headless ERP. The PostgreSQL schema is the product: every business rule, permission and state change lives in SQL, and every app docks to the REST API generated from it. Work through the phases below in order. Where a phase says STOP, stop and wait for me.`, "",
    "## The business", "", a.description, "",
    `- Company: ${a.company}`,
    country ? `- Country: ${country.name}, books in ${country.currency} (SORlean has a localisation pack for it)`
      : "- Country: not among SORlean's localisation packs yet (BE, FR, GB, LU, NL). Ask me which country, then add its pack with the \"Add a country\" prompt in client/public/docs/agent-prompts.md.",
    `- Modules: ${a.modules.map((m) => `${moduleName(m)} (${m})`).join(", ")}`,
    `- People who use it: ${roles.join(", ") || "to be decided with me"}`,
    `- Options: ${optLabels.join(", ") || "none for now"}`);
  if (a.fromDemo) p("", `I tried this setup first on sorlean.com: the setup wizard built a demo company for it, which lives 24 hours. Rebuild it here as my own, with the same modules, and the products and plant described below as the starting data, then shape it further with me.`);
  if (a.specifics) p("", "What is specific to this business:", "", a.specifics);
  p("", "Their first app:", "", a.app, "",
    "## Phase 0: get the code", "",
    "1. Check that git, Python 3.10 or later, PostgreSQL 15 or later (with the contrib extensions citext, pg_trgm, btree_gist, pgcrypto and unaccent, and a role allowed to CREATEROLE) and the GitHub CLI, signed in (`gh auth status`), are installed. If one is missing, tell me how to install it on my system and wait.",
    `2. Run \`git clone ${REPO}.git ${slug}\` and work in that folder from now on.`,
    `3. Make it my own repository: \`git remote rename origin upstream\`, then \`gh repo create ${slug} --private --source . --remote origin --push\`.`,
    "4. Run `python3 -m venv .venv && .venv/bin/pip install -r requirements.txt`.",
    `5. Copy the text block under "## The base prompt" in client/public/docs/agent-prompts.md into ${instr} at the repository root and commit it. It holds the project's rules and its definition of done: follow it for everything below.`,
    "6. Baseline: `./test.sh <scratch_db>` (every assertion ok, no ERROR) and `python3 tests/e2e_api.py <scratch_db>`. Report the counts. If something fails before you changed anything, stop and tell me.", "",
    "## Phase 1: the plan, then STOP", "",
    "Read README.md, client/public/docs/architecture.md, extending.md, vocabulary.md, modules.md and files.md, and openapi/ACTIONS.md. Then write the plan in your reply:", "",
    "1. What the existing schema already covers: for each need above, the tables and @action functions that serve it.",
    "2. What is missing: the new tables, columns, constraints and @action functions, in one new sql/NN_<name>.sql file (numbered before 90_), with SORlean's vocabulary and naming. Prefer extending what exists over building parallel structures.",
    "3. Who can do what: the roles for the people above, and what each may read and change.",
    `4. Starting data: ${a.company} as the first company (SORLEAN_COMPANY_NAME${country ? `, SORLEAN_COUNTRY=${country.code}` : ""}) and a small, realistic sample (a few customers, products or services, people) in a SQL file I can load locally to try things.`,
    "5. The first app: its screens, the endpoints and actions each one calls, and the user and role it signs in with.",
    "6. The tests you will add, including refusals and a user who lacks the permission.", "",
    "STOP here and wait for my approval or my changes.", "",
    "## Phase 2: schema first", "",
    "Build the plan in SQL, following the base prompt: tables with comments, constraints and triggers, @action functions that check rights and refuse with core.fail codes, conventions applied by core.apply_conventions(). Add the SQL tests and run `./test.sh <scratch_db>` until it passes. Regenerate the contract (`python3 tools/gen_openapi.py <db> openapi/`) and add HTTP checks to tests/e2e_api.py. Update the Help Docs: a page in client/public/docs/ registered in manifest.json, and an entry in whats-new.md. Commit.", "",
    "## Phase 3: the first app, in Flask", "",
    `Build it in ${app}/, a separate Flask app that talks to SORlean only through its REST API, never to the database:`, "",
    "- Flask with one blueprint per concern, Jinja templates and vanilla JS. Tailwind compiled with its standalone CLI, pinned and checked like client/build.sh: never the CDN build.",
    "- Configuration from the environment: SORLEAN_API_URL, and SORLEAN_API_KEY for a dedicated user that holds only the role the app needs (create the user and the role in SQL; keys come from core.api_key_create). Never print or commit a key.",
    "- The database stays the judge: the app sends requests and shows what comes back. A problem+json answer that names a field becomes an inline error next to that field; other errors a styled toast or modal. Never alert(), confirm() or prompt().",
    "- Built for the people above: on a phone first (390 px wide), and on a desktop. Real page titles and meta tags.",
    "- CSRF protection on every form, session cookies marked Secure and HttpOnly, rate limits on anything that signs in.",
    "- Tests with Flask's test client against a running gateway on a scratch database: the main flow, and a refused action that shows the database's message.",
    "- A requirements.txt and a Procfile (gunicorn) in the app folder, so it deploys as its own service.", "",
    "Run the gateway (./demo.sh serves a database you loaded) and the app, go through the main flow as its user, and fix what you find. Commit.", "",
    "## Phase 4: verify", "",
    "Every suite green: ./test.sh, tests/e2e_api.py and the app's tests. Then push to my repository (origin).", "",
    "## Phase 5: hand over", "",
    "Finish with a report: what you built (tables, actions, screens), how to run it locally (the exact commands), the test results, and plainly what you did not verify.", "",
    "Then a checklist titled \"What you still need to do\", written for me, with concrete steps for this build only. Do not do these steps yourself: they need my accounts. Point to the docs in the repository (client/public/docs/deploy.md and files.md) for the details. It covers:", "",
    `- Railway, deployed from GitHub: a new project from my repository, PostgreSQL and Redis added, and the variables of .railway/railway.ts and docs/deploy.md: SORLEAN_GATEWAY_PASSWORD, SORLEAN_SECRET_KEY and SORLEAN_ADMIN_KEY generated with \`openssl rand -hex 32\`, SORLEAN_COMPANY_NAME${country ? ", SORLEAN_COUNTRY" : ""} and SORLEAN_BASE_URL; the build and start commands; the /health check.`,
    `- A second Railway service for ${app}: its root directory, its start command, SORLEAN_API_URL pointing at the gateway's private address, and the app user's key, created after the first deploy.`,
    "- The first sign-in with SORLEAN_ADMIN_KEY, and inviting the team.");
  if (on("r2")) p("- Cloudflare R2: two buckets (private files and public images), a custom domain on the public one, an API token with Object Read & Write on those two only, and the six R2_* variables (docs/files.md).");
  if (on("email")) p("- E-mail: a Resend or Brevo account with a verified sending domain, its API key, SORLEAN_EMAIL_PROVIDER and SORLEAN_MAIL_FROM.");
  if (on("shop")) p("- The online shop: SORLEAN_STOREFRONT_HOST, and the second domain pointed at the service (docs/deploy.md).");
  if (on("bank")) p("- Bank feeds: an Enable Banking application and the ENABLEBANKING_* variables (docs/accounting-bank.md).");
  if (on("ai")) p("- The AI assistant: GROQ_API_KEY and GROQ_TEXT_MODEL, with a spending limit on the key.");
  if (on("pos")) p("- The point of sale: a register for each shop, and a USB or Bluetooth barcode scanner or the phone camera (docs/point-of-sale.md).");
  p("- A domain: custom domains in Railway with their DNS records; behind Cloudflare's proxy, SSL set to Full and SORLEAN_TRUST_CLOUDFLARE=1.", "");
  return L.join("\n");
}
