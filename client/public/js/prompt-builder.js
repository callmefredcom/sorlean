// The prompt builder (/prompt-builder): a few answers about a business become a prompt for a coding agent (Claude Code
// or Codex) that clones SORlean into the visitor's own repository and builds their system on it, schema first, with a
// first Flask app for their team and a checklist to put it online. The prompt is assembled here, from a fixed template
// and the answers: no language model writes it, so it holds no invented instruction. The optional "Suggest" step reuses
// the setup wizard's proposal (POST /demo/setup). Nothing typed here leaves the browser except to that proposal; the
// server only hears which modules, country, agent and options a prompt covered (POST /prompt-builder/built).
import { applyTheme, currentTheme } from "./state.js";
import { h, icon, clear, fill, toast, stepper } from "./ui.js";

const main = document.getElementById("main");
const STEPS = ["Your business", "What it runs", "What's yours", "Your prompt"];
const SAVED = "sorlean.prompt";          // answers in this tab, so a reload keeps them (sessionStorage)
const FROM_WIZARD = "sorlean.blueprint"; // the setup wizard's last blueprint, when the visitor came from there
const REPO = "https://github.com/callmefredcom/sorlean";
const ROLES = [
  ["admin", "Administrators"], ["sales", "Sales"], ["accounting", "Accounting"], ["purchasing", "Purchasing"],
  ["warehouse", "Warehouse"], ["hr", "HR"], ["field", "Field or project staff"], ["portal", "Customers (a portal)"],
];
// short names for the schema's modules (demo.modules() codes); the database's description goes under each
const MODULE_NAMES = { contacts: "Contacts", catalog: "Catalogue", people: "People", inventory: "Inventory", crm: "CRM", sales: "Sales",
  purchasing: "Purchasing", accounting: "Accounting", hr_ops: "HR operations", project: "Projects", mfg: "Manufacturing", pos: "Point of sale",
  web: "Website and shop", marketing: "Marketing", workflows: "Workflows", assets: "Assets and budgets", collections: "Collections and e-invoicing",
  tax_extras: "Tax extras", bank: "Bank reconciliation" };
const moduleName = (code) => MODULE_NAMES[code] || code.replace(/_/g, " ").replace(/^./, (c) => c.toUpperCase());
const OPTIONS = [
  ["shop", "An online shop", "The storefront on its own domain, with cart and checkout"],
  ["pos", "A point of sale", "The till, with a barcode scanner or the phone camera"],
  ["email", "Sign-in links by e-mail", "Resend or Brevo sends magic links and invitations"],
  ["r2", "Files in Cloudflare R2", "Product images and attachments in R2 instead of the database"],
  ["bank", "Bank feeds", "Bank transactions arrive by themselves (PSD2, Enable Banking)"],
  ["ai", "The AI assistant", "Questions in plain language and receipts read by a model (Groq)"],
];

document.getElementById("theme")?.addEventListener("click", () => applyTheme(currentTheme() === "dark" ? "light" : "dark"));

const load = (k) => { try { return JSON.parse(sessionStorage.getItem(k) || "null"); } catch { return null; } };
const save = (k, v) => { try { sessionStorage.setItem(k, JSON.stringify(v)); } catch { /* storage blocked: this page only */ } };
const slugify = (s) => (s || "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 40);

let info = null;   // GET /demo/setup: modules (code, label, requires), countries (code, name, currency), configured
let step = 0;
const a = Object.assign({ description: "", company: "", country: "", currency: "", modules: [], roles: ["admin"], rolesOther: "",
  options: [], specifics: "", app: "", agent: "claude", folder: "", rationale: "" }, load(SAVED) || {});

// ------------------------------------------------------------------ start
(async function start() {
  try {
    const r = await fetch("/demo/setup", { headers: { Accept: "application/json" } });
    if (!r.ok) throw new Error(String(r.status));
    info = await r.json();
  } catch {
    fill(main, h("div", { class: "max-w-xl" },
      h("h1", { class: "text-2xl font-semibold tracking-tight" }, "Prompt builder"),
      h("p", { class: "mt-3 text-ink-2" }, "This page reads the list of modules and countries from a SORlean demo server, and this server does not run one. Use it on ",
        h("a", { href: "https://sorlean.com/prompt-builder", class: "text-accent hover:underline" }, "sorlean.com/prompt-builder"), ", or start yours with ./demo.sh.")));
    return;
  }
  const bp = load(FROM_WIZARD);   // came from the wizard: its answers are a good start
  if (bp && !a.description) {
    Object.assign(a, { description: bp.description || "", company: bp.blueprint?.company?.name || "", country: bp.blueprint?.company?.country || "",
      currency: bp.blueprint?.company?.currency || "", modules: bp.blueprint?.domains || [], rationale: bp.rationale || "" });
  }
  draw();
})();

function persist() { save(SAVED, a); }

function draw() {
  persist();
  const body = [describe, runs, yours, prompt][step]();
  fill(main,
    h("div", { class: "max-w-3xl" },
      h("p", { class: "text-xs font-medium uppercase tracking-wide text-accent" }, "Build your own"),
      h("h1", { class: "mt-1 text-2xl sm:text-3xl font-semibold tracking-tight" }, "Your SORlean, built by your coding agent"),
      h("p", { class: "mt-2 text-ink-2 leading-7" }, "Answer a few questions. You get a prompt for Claude Code or Codex that copies SORlean into your own repository, shapes the database around your business, builds a first app for your team, and ends with the steps to put it online."),
      h("div", { class: "mt-6 overflow-x-auto scroll-thin" }, stepper(STEPS.map((s, i) => ({ label: s, state: i < step ? "done" : i === step ? "current" : "pending" })), { size: "sm" })),
      h("div", { class: "mt-6 card p-5 sm:p-6" }, body)));
  main.querySelector("[data-first]")?.focus();
}

// ------------------------------------------------------------------ helpers
function field(label, input, hint, error) {
  const id = input.id || (input.id = "f-" + Math.random().toString(36).slice(2, 8));
  return h("div", { class: "space-y-1.5" },
    h("label", { for: id, class: "block text-sm font-medium" }, label),
    hint ? h("p", { class: "text-xs text-ink-3", id: id + "-hint" }, hint) : null,
    input,
    h("p", { class: "text-xs text-red-600 dark:text-red-400", id: id + "-err", role: "alert", hidden: !error }, error || ""));
}
function showError(input, msg) {
  const el = document.getElementById(input.id + "-err");
  if (el) { el.textContent = msg; el.hidden = !msg; }
  input.setAttribute("aria-invalid", msg ? "true" : "false");
  if (msg) input.focus();
}
function nav(onNext, nextLabel = "Next") {
  return h("div", { class: "flex items-center gap-2 pt-2" },
    step > 0 ? h("button", { type: "button", class: "btn", onclick: () => { step--; draw(); } }, icon("chevronLeft", "w-4 h-4"), "Back") : null,
    h("span", { class: "flex-1" }),
    onNext ? h("button", { type: "button", class: "btn btn-primary", onclick: onNext }, nextLabel, icon("chevronRight", "w-4 h-4")) : null);
}
const choice = (checked, label, desc, onchange) => {
  const box = h("input", { type: "checkbox", class: "mt-0.5 accent-[rgb(var(--accent))]", checked });
  box.addEventListener("change", () => onchange(box.checked));
  return h("label", { class: "flex items-start gap-2.5 p-2.5 rounded-md border border-line hover:bg-subtle cursor-pointer" }, box,
    h("span", { class: "min-w-0" }, h("span", { class: "block text-sm" }, label), desc ? h("span", { class: "block text-xs text-ink-3" }, desc) : null));
};

// ------------------------------------------------------------------ step 1: the business
function describe() {
  const text = h("textarea", { class: "input h-auto py-2 min-h-[120px]", maxlength: info.limits?.description || 1000, "data-first": "",
    placeholder: "We install and maintain heat pumps for homes and small offices around Ghent: quotes after a site visit, installation by two-person teams, yearly maintenance contracts…" });
  text.value = a.description;
  const name = h("input", { class: "input", value: a.company, placeholder: "Company name", autocomplete: "organization" });
  const country = h("select", { class: "input" }, h("option", { value: "" }, "Choose…"),
    ...info.countries.map((c) => h("option", { value: c.code, selected: a.country === c.code }, `${c.name} (${c.currency})`)),
    h("option", { value: "other", selected: a.country === "other" }, "Another country (the agent adds it)"));
  const suggestMsg = h("p", { class: "text-xs text-ink-3", role: "status" });
  const suggestBtn = info.configured ? h("button", { type: "button", class: "btn" }, icon("sparkles", "w-4 h-4"), "Suggest the modules") : null;
  const take = () => { a.description = text.value.trim(); a.company = name.value.trim(); a.country = country.value; };
  suggestBtn?.addEventListener("click", async () => {
    take();
    if (a.description.length < 20) return showError(text, "Describe the business in a sentence or two first.");
    suggestBtn.disabled = true; suggestMsg.textContent = "Reading your description…";
    try {
      const r = await fetch("/demo/setup", { method: "POST", headers: { "Content-Type": "application/json", Accept: "application/json" }, body: JSON.stringify({ description: a.description, naming: false }) });
      const p = await r.json();
      if (!r.ok) throw new Error(p.detail || "the suggestion failed");
      a.modules = p.blueprint.domains; a.rationale = p.rationale;
      if (!a.company) a.company = p.blueprint.company.name;
      if (!a.country) a.country = p.blueprint.company.country;
      a.currency = p.blueprint.company.currency;
      toast("Modules suggested: check them on the next step");
      step = 1; draw();
    } catch (e) {
      suggestMsg.textContent = `${e.message}. Choose the modules yourself on the next step.`;
      suggestBtn.disabled = false;
    }
  });
  return h("div", { class: "space-y-5" },
    field("What does your company do?", text, "Who you serve, what you sell or do, how the work flows. Two or three sentences are plenty."),
    h("div", { class: "grid sm:grid-cols-2 gap-4" }, field("Company name", name), field("Country", country, null)),
    suggestBtn ? h("div", { class: "flex flex-wrap items-center gap-3" }, suggestBtn, suggestMsg) : null,
    nav(() => {
      take();
      if (a.description.length < 20) return showError(text, "Describe the business in a sentence or two.");
      showError(text, "");
      if (!a.company) return showError(name, "Give the company a name (you can change it later).");
      showError(name, "");
      if (!a.country) return showError(country, "Choose the country your books are kept in.");
      a.currency = info.countries.find((c) => c.code === a.country)?.currency || a.currency;
      step = 1; draw();
    }));
}

// ------------------------------------------------------------------ step 2: modules, people, options
function runs() {
  const byCode = new Map(info.modules.map((m) => [m.code, m]));
  const set = new Set(a.modules.filter((m) => byCode.has(m)));
  const needs = (code, seen = new Set()) => { for (const r of byCode.get(code)?.requires || []) if (!seen.has(r)) { seen.add(r); needs(r, seen); } return seen; };
  const grid = h("div", { class: "grid sm:grid-cols-2 gap-2" });
  const drawModules = () => fill(grid, ...info.modules.map((m) => choice(set.has(m.code), moduleName(m.code),
    m.label + (m.requires?.length ? `. Needs ${m.requires.map(moduleName).join(", ")}` : ""), (on) => {
      if (on) { set.add(m.code); for (const r of needs(m.code)) set.add(r); }
      else { set.delete(m.code); for (const x of [...set]) if (needs(x).has(m.code)) set.delete(x); }   // what needs it goes too
      a.modules = [...set]; persist(); drawModules();
    })));
  drawModules();
  const roles = new Set(a.roles);
  const other = h("input", { class: "input", value: a.rolesOther, placeholder: "Anyone else? e.g. subcontractors, a franchise owner" });
  const opts = new Set(a.options);
  const err = h("p", { class: "text-xs text-red-600 dark:text-red-400", role: "alert", hidden: true });
  return h("div", { class: "space-y-6" },
    a.rationale ? h("p", { class: "text-sm text-ink-2 flex gap-2 p-3 rounded-lg bg-accent-soft/60" }, icon("sparkles", "w-4 h-4 mt-0.5 text-accent shrink-0"), a.rationale) : null,
    h("fieldset", { class: "space-y-2" }, h("legend", { class: "text-sm font-medium mb-2" }, "Modules"),
      h("p", { class: "text-xs text-ink-3 -mt-1 mb-2" }, "What the schema already covers. Ticking one ticks what it needs."), grid, err),
    h("fieldset", { class: "space-y-2" }, h("legend", { class: "text-sm font-medium mb-2" }, "Who uses it"),
      h("div", { class: "grid grid-cols-2 sm:grid-cols-4 gap-2" }, ROLES.map(([k, l]) => choice(roles.has(k), l, "", (on) => { on ? roles.add(k) : roles.delete(k); a.roles = [...roles]; persist(); }))),
      other),
    h("fieldset", { class: "space-y-2" }, h("legend", { class: "text-sm font-medium mb-2" }, "Options"),
      h("div", { class: "grid sm:grid-cols-2 gap-2" }, OPTIONS.map(([k, l, d]) => choice(opts.has(k), l, d, (on) => { on ? opts.add(k) : opts.delete(k); a.options = [...opts]; persist(); })))),
    nav(() => {
      a.rolesOther = other.value.trim();
      if (!a.modules.length) { err.textContent = "Choose at least one module."; err.hidden = false; return; }
      step = 2; draw();
    }));
}

// ------------------------------------------------------------------ step 3: what is theirs
function yours() {
  const spec = h("textarea", { class: "input h-auto py-2 min-h-[110px]", "data-first": "", maxlength: 1500,
    placeholder: "Site visits before a quote, with photos; installation jobs that need a certified technician; maintenance contracts renewed every year with a reminder a month before…" });
  spec.value = a.specifics;
  const app = h("textarea", { class: "input h-auto py-2 min-h-[90px]", maxlength: 800,
    placeholder: "Our technicians, on their phone: today's jobs, the address and the customer's history, then the parts used, photos and the customer's signature to close the job." });
  app.value = a.app;
  return h("div", { class: "space-y-5" },
    field("What is specific to your business?", spec, "The records, rules and steps a standard business system would not know about. The agent maps what it can onto the existing schema and adds the rest."),
    field("Your first app: who uses it, and for what?", app, "One focused app for one group of people. The agent builds it in Flask, beside the main client, on SORlean's API only."),
    nav(() => {
      a.specifics = spec.value.trim(); a.app = app.value.trim();
      if (a.app.length < 15) return showError(app, "Say who the first app is for and what they do with it.");
      if (!a.folder) a.folder = slugify(a.company) || "my-sorlean";
      step = 3; draw();
    }, "See my prompt"));
}

// ------------------------------------------------------------------ step 4: the prompt
let reported = null;   // the answers last reported, so one prompt counts once
function report() {
  const key = JSON.stringify([a.modules, a.country, a.agent, a.options]);
  if (key === reported) return;
  reported = key;
  fetch("/prompt-builder/built", { method: "POST", headers: { "Content-Type": "application/json" }, keepalive: true,
    body: JSON.stringify({ modules: a.modules, country: a.country === "other" ? "other" : a.country, agent: a.agent, options: a.options }) }).catch(() => {});
}

function prompt() {
  const folder = h("input", { class: "input font-mono", value: a.folder, "aria-label": "Folder and repository name", spellcheck: false });
  const seg = h("div", { class: "seg", role: "group", "aria-label": "Coding agent" });
  const pre = h("pre", { class: "text-xs leading-5 whitespace-pre-wrap font-mono p-4 max-h-[480px] overflow-y-auto scroll-thin bg-subtle rounded-md border border-line", tabindex: "0", "aria-label": "Your prompt" });
  const cmd = h("pre", { class: "text-xs font-mono p-3 bg-subtle rounded-md border border-line whitespace-pre-wrap" });
  const file = () => `${a.folder}-sorlean-prompt.md`;
  const refresh = () => {
    pre.textContent = buildPrompt(a, info);
    const tool = a.agent === "codex" ? "codex" : "claude";
    cmd.textContent = `mkdir -p ~/code && cd ~/code\n${tool} "$(cat ~/Downloads/${file()})"`;
    for (const b of seg.children) b.setAttribute("aria-pressed", String(b.dataset.agent === a.agent));
    persist();
  };
  for (const [k, l] of [["claude", "Claude Code"], ["codex", "Codex"]]) seg.append(h("button", { type: "button", "data-agent": k, onclick: () => { a.agent = k; refresh(); } }, l));
  folder.addEventListener("input", () => { a.folder = slugify(folder.value) || "my-sorlean"; refresh(); });
  const copy = h("button", { type: "button", class: "btn btn-primary", onclick: async () => {
    try { await navigator.clipboard.writeText(pre.textContent); toast("Prompt copied"); report(); }
    catch { toast("Copying is blocked here: select the text, or download the file", { kind: "error" }); }
  } }, icon("copy", "w-4 h-4"), "Copy the prompt");
  const download = h("button", { type: "button", class: "btn", onclick: () => {
    const url = URL.createObjectURL(new Blob([pre.textContent], { type: "text/markdown" }));
    const link = h("a", { href: url, download: file() }); document.body.append(link); link.click(); link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 2000); report();
  } }, icon("download", "w-4 h-4"), "Download .md");
  refresh();
  return h("div", { class: "space-y-5" },
    h("div", { class: "grid sm:grid-cols-[1fr_auto] gap-4 items-end" },
      field("Folder and repository name", folder, "Your copy of SORlean gets this name, on your machine and on GitHub."),
      h("div", { class: "space-y-1.5" }, h("p", { class: "text-sm font-medium" }, "Your agent"), seg)),
    h("div", { class: "flex flex-wrap gap-2" }, copy, download),
    pre,
    h("div", { class: "space-y-2" },
      h("h2", { class: "text-sm font-semibold" }, "Then"),
      h("ol", { class: "list-decimal pl-5 space-y-1.5 text-sm text-ink-2" },
        h("li", {}, "Download the prompt (or copy it into a file of that name in your Downloads)."),
        h("li", {}, `Have ${a.agent === "codex" ? "Codex" : "Claude Code"}, git, Python 3.10+, PostgreSQL 15+ and the GitHub CLI (gh) installed. The agent checks them first and tells you what is missing.`),
        h("li", {}, "Start the agent with it, in a terminal:")),
      cmd,
      h("p", { class: "text-xs text-ink-3" }, "The agent works in phases and stops after its plan, so you approve the design before it writes code. At the end it lists what only you can do: accounts, keys and domains.")),
    nav(null));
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
