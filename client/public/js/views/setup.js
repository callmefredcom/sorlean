// Setup wizard (/app/setup, no sign-in): describe a business → a proposed setup → a real company is provisioned
// for the visitor (POST /demo/setup, /demo/provision; demo servers only) → pick a seat and sign in.
import { get, post, session, signIn, ApiError } from "../api.js";
import { h, icon, logo, avatar, clear, fill, toast, modal, stepper } from "../ui.js";
import { applyTheme, currentTheme } from "../state.js";

const SEATS_KEY = "sorlean.seats";   // the visitor's seats, kept for "switch seat" (sessionStorage, like the demo keys)
// [code, label, text]: the code is what a link may carry (/app/setup?preset=wholesaler, from the hub's pages)
const PRESETS = [
  ["agency", "Sales-led agency", "We're a sales-led agency: account managers prospect, quote and invoice B2B clients, no stock."],
  ["wholesaler", "Wholesaler / trader", "We're a wholesaler: we buy goods from suppliers, keep them in a warehouse and sell to retailers."],
  ["manufacturer", "Manufacturer", "We manufacture products from components in our own workshop, with stock, suppliers and B2B customers."],
  ["shop", "Shop with online store", "We run a shop with a till and an online store, selling the same catalogue to walk-in and web customers."],
  ["services", "Services & projects", "We're a services firm delivering projects and billing by the hour, with a small team and a few key clients."],
  ["full", "The full suite", "Everything: wholesale, manufacturing, a shop and web store, projects, HR, marketing and the full books."],
];
const CURRENCIES = ["EUR", "GBP", "USD", "CHF"];
const ROLE_TONE = { admin: "badge-violet", portal: "badge-amber", agent_readonly: "badge-blue", public: "badge-amber" };

/** The visitor's seats stored by the wizard, or null. */
export function storedSeats() {
  try { const raw = sessionStorage.getItem(SEATS_KEY); return raw ? JSON.parse(raw) : null; } catch { return null; }
}
function storeSeats(seats) {
  try { seats ? sessionStorage.setItem(SEATS_KEY, JSON.stringify(seats)) : sessionStorage.removeItem(SEATS_KEY); } catch { /* storage blocked */ }
}

/** A sign-in card for one seat: the /app/signin cards, the wizard's seat step and "Switch seat". The whole card is the
 * button. Signing in can take a moment (first request after a start), so the card answers at once: a spinner and
 * "Signing in…" on the chosen card, the others dimmed, and further clicks ignored until it is done. */
export function seatCard(u, onPick) {
  const arrow = icon("chevronRight", "w-4 h-4 text-ink-3 group-hover:text-accent shrink-0");
  const spinner = h("span", { class: "w-4 h-4 shrink-0 rounded-full border-2 border-accent/25 border-t-accent animate-spin", hidden: true, "aria-hidden": "true" });
  const desc = h("span", { class: "block text-xs text-ink-3 truncate mt-0.5", title: u.description || u.kind }, u.description || u.kind);
  const card = h("button", { type: "button", role: "listitem", "aria-busy": "false",
    class: "group w-full min-w-0 max-w-full overflow-hidden text-left card px-3 py-2.5 flex items-center gap-3 cursor-pointer select-none hover:border-accent/50 hover:bg-accent-soft/40 active:scale-[0.99] transition disabled:cursor-default aria-busy:border-accent aria-busy:bg-accent-soft/60",
    onclick: () => {
      const list = card.parentElement;
      if (list?.dataset.busy) return;   // one sign-in at a time
      const cards = list ? [...list.querySelectorAll("[role=listitem]")] : [card];
      if (list) list.dataset.busy = "1";
      cards.forEach((c) => { c.disabled = true; if (c !== card) c.classList.add("opacity-50"); });
      card.setAttribute("aria-busy", "true"); arrow.hidden = true; spinner.hidden = false;
      desc.textContent = `Signing in as ${u.name || u.login}…`;
      const reset = () => {
        if (list) delete list.dataset.busy;
        cards.forEach((c) => { c.disabled = false; c.classList.remove("opacity-50"); });
        card.setAttribute("aria-busy", "false"); arrow.hidden = false; spinner.hidden = true;
        desc.textContent = u.description || u.kind;
      };
      // Success replaces the view, so the card stays busy until then; a failed sign-in (false) gives the cards back.
      Promise.resolve(onPick(u)).then((ok) => { if (ok === false || card.isConnected) reset(); }, reset);
    } },
  avatar(u.name || u.login, "w-9 h-9 text-xs"),
  h("span", { class: "flex-1 min-w-0" },
    h("span", { class: "flex items-center gap-1.5 flex-wrap" },
      h("span", { class: "text-sm font-medium text-ink" }, u.name || u.login),
      h("span", { class: "text-2xs text-ink-3 font-mono" }, "@" + u.login),
      (u.roles || []).filter((r) => r !== "employee").map((r) => h("span", { class: "badge " + (ROLE_TONE[r] || "badge-gray") }, r.replace(/_/g, " ")))),
    desc),
  arrow, spinner);
  return card;
}

/** "Switch seat" from the user menu: the visitor's other seats in a dialog. */
export function switchSeatDialog(onPick) {
  const seats = storedSeats();
  if (!seats?.users?.length) return;
  const m = modal({ title: "Switch seat", description: `${seats.company} — the same data through another person's roles.`, size: "sm",
    body: h("div", { class: "grid gap-2", role: "list" }, seats.users.map((u) => seatCard(u, async (x) => { m.close(); await onPick(x); }))),
    actions: [{ label: "Cancel", value: false }] });
}

async function signInAs(u, onSignedIn) {
  try {
    await signIn(u.key);
    await get("/me");
    await onSignedIn();
    return true;
  } catch (e) {
    session.clear();
    toast(e instanceof ApiError && e.status === 401 ? "That seat's key no longer works (the company may have expired)." : e.detail || e.message, { kind: "error" });
    return false;
  }
}

export async function renderSetup(root, { onSignedIn }) {
  document.title = "Set up your company — SORlean";
  const themeBtn = h("button", { class: "btn btn-ghost btn-icon", "aria-label": "Toggle dark mode", onclick: () => { applyTheme(currentTheme() === "dark" ? "light" : "dark"); themeBtn.replaceChildren(icon(currentTheme() === "dark" ? "sun" : "moon")); } },
    icon(currentTheme() === "dark" ? "sun" : "moon"));
  const progress = h("div", { class: "mb-5" });
  const panel = h("div", { class: "animate-slide-in" });
  clear(root).append(
    h("div", { class: "min-h-screen flex flex-col" },
      h("header", { class: "flex items-center justify-between px-5 h-14" },
        h("a", { href: "/", "aria-label": "About SORlean (landing page)", class: "rounded-md" }, logo(28)),
        h("div", { class: "flex items-center gap-1" }, h("a", { href: "/app/signin", class: "btn btn-ghost btn-sm" }, "Sign in"), themeBtn)),
      h("main", { id: "main", class: "flex-1 px-4 pb-16" },
        h("div", { class: "w-full max-w-[640px] mx-auto pt-2 sm:pt-6" }, progress, panel))));

  const STEPS = ["Describe", "Proposal", "Provision", "Seat"];
  function setStep(n) {
    document.getElementById("toasts")?.replaceChildren();   // a toast from the previous step must not linger into the next
    fill(progress, stepper(STEPS.map((s, i) => ({ label: s, state: i < n ? "done" : i === n ? "current" : "pending" })), { size: "sm" }));
  }

  let info = null;
  try { info = await get("/demo/setup", null, { auth: false }); } catch { /* not a demo server */ }
  if (!info) {
    setStep(0);
    fill(panel, h("div", { class: "card p-5 space-y-2" },
      h("h1", { class: "text-lg font-semibold" }, "The setup wizard needs a demo server"),
      h("p", { class: "text-sm text-ink-3" }, "Start the server with ./demo.sh (the --demo flag) to provision visitor companies. You can still sign in with an API key."),
      h("a", { href: "/app/signin", class: "btn btn-primary mt-2" }, "Sign in")));
    return;
  }
  const modules = info.modules;
  const byCode = new Map(modules.map((m) => [m.code, m]));
  let proposal = null;   // {blueprint, rationale, added_for_dependencies, naming_applied}

  // ---------------------------------------------------------------- step 1: describe
  function describe(prefill) {
    setStep(0);
    const ta = h("textarea", { id: "biz", class: "input h-28 py-2 resize-y", maxlength: String(info.limits.description), placeholder: "What does your business do, how big is it, where is it, what do you sell and to whom?",
      "aria-describedby": "biz-count biz-err", autofocus: true }, prefill || "");
    const count = h("span", { id: "biz-count", class: "text-2xs text-ink-3 tabular-nums" });
    const err = h("p", { id: "biz-err", class: "field-error", hidden: true, role: "alert" });
    const naming = h("input", { type: "checkbox", id: "naming", class: "w-4 h-4 accent-[rgb(var(--accent))]", checked: true });
    const go = h("button", { type: "submit", class: "btn btn-primary" }, icon("sparkles", "w-4 h-4"), "Propose a setup");
    const updateCount = () => { count.textContent = `${ta.value.length.toLocaleString()} / ${info.limits.description.toLocaleString()}`; };
    ta.addEventListener("input", updateCount); updateCount();
    const pills = h("div", { class: "flex flex-wrap gap-1.5", role: "group", "aria-label": "Presets" }, PRESETS.map(([, label, text]) =>
      h("button", { type: "button", class: "btn btn-sm", onclick: () => {
        const v = ta.value.trim();
        ta.value = v ? v + (/[.!?]$/.test(v) ? " " : ". ") + text : text;
        ta.value = ta.value.slice(0, info.limits.description);
        updateCount(); ta.focus(); ta.setSelectionRange(ta.value.length, ta.value.length);
      } }, label)));
    const form = h("form", { class: "space-y-4", onsubmit: async (e) => {
      e.preventDefault();
      err.hidden = true; ta.classList.remove("input-error"); ta.removeAttribute("aria-invalid");
      const text = ta.value.trim();
      if (text.length < 8) { err.hidden = false; err.replaceChildren(icon("alert", "w-3.5 h-3.5 mt-px"), "Tell us a little more: a sentence or two."); ta.classList.add("input-error"); ta.setAttribute("aria-invalid", "true"); ta.focus(); return; }
      go.disabled = true; go.replaceChildren(h("span", { class: "animate-pulse" }, "Thinking…"));
      try {
        proposal = await post("/demo/setup", { description: text, naming: naming.checked }, { auth: false });
        proposal.description = text;
        propose();
      } catch (ex) {
        err.hidden = false; err.replaceChildren(icon("alert", "w-3.5 h-3.5 mt-px"), (ex.detail || ex.message) + (ex.hint ? " — " + ex.hint : ""));
      } finally { go.disabled = false; go.replaceChildren(icon("sparkles", "w-4 h-4"), "Propose a setup"); }
    } },
      h("div", {},
        h("h1", { class: "text-xl font-semibold tracking-tight" }, "Describe your business"),
        h("p", { class: "text-sm text-ink-3 mt-1" }, "We propose a setup, then provision a real company for you — your own data, isolated by the same row-level policies as everyone else's. It lives for ", String(info.expires_hours), " hours.")),
      h("div", {},
        h("div", { class: "flex items-center justify-between mb-1" }, h("label", { class: "label mb-0", for: "biz" }, "Your business"), count),
        ta, err),
      pills,
      h("label", { class: "flex items-start gap-2 text-sm cursor-pointer", for: "naming" }, naming,
        h("span", {}, "Name products, customers and staff for my sector", h("span", { class: "block text-xs text-ink-3" }, "Off: the generic Northwind catalogue and contacts are used."))),
      h("div", { class: "flex flex-wrap items-center gap-3 pt-1" }, go,
        h("a", { href: "/app/signin", class: "text-sm text-ink-3 hover:text-ink hover:underline" }, "Skip — explore the standard Northwind demo")),
      info.configured ? null : h("p", { class: "text-xs text-amber-700 dark:text-amber-300" }, "The language model is not configured on this server (GROQ_API_KEY); the proposal step will fail."));
    fill(panel, form);
    ta.focus();
  }

  // ---------------------------------------------------------------- step 2: the proposal, editable
  function propose() {
    setStep(1);
    const bp = proposal.blueprint;
    const chosen = new Set(bp.domains);
    const added = new Set(proposal.added_for_dependencies || []);
    const name = h("input", { id: "co-name", class: "input", value: bp.company.name, maxlength: "80", required: true });
    const country = h("select", { id: "co-country", class: "input" }, info.countries.map((c) => h("option", { value: c.code, selected: c.code === bp.company.country }, `${c.name} (${c.code})`)));
    const currency = h("select", { id: "co-currency", class: "input" }, CURRENCIES.map((c) => h("option", { value: c, selected: c === bp.company.currency }, c)));
    country.addEventListener("change", () => { currency.value = info.countries.find((c) => c.code === country.value)?.currency || "EUR"; });
    const chips = h("div", { class: "flex flex-wrap gap-1.5", role: "group", "aria-label": "Domains" });
    const requiredBy = (code) => [...chosen].filter((c) => c !== code && (byCode.get(c)?.requires || []).includes(code));
    const deps = (code, acc = new Set()) => { for (const r of byCode.get(code)?.requires || []) if (!acc.has(r)) { acc.add(r); deps(r, acc); } return acc; };
    function drawChips() {
      fill(chips, modules.map((m) => {
        const on = chosen.has(m.code), by = on ? requiredBy(m.code) : [];
        const locked = by.length > 0;
        const label = m.code === "hr_ops" ? "HR operations" : m.code === "mfg" ? "Manufacturing" : m.code === "crm" ? "CRM" : m.code === "pos" ? "Point of sale" : m.code.charAt(0).toUpperCase() + m.code.slice(1);
        const title = locked ? `${label} — required by ${by.map((c) => byCode.get(c) ? c.charAt(0).toUpperCase() + c.slice(1) : c).join(", ")}` : m.label;
        const b = h("button", { type: "button", role: "switch", "aria-checked": on ? "true" : "false", title, "aria-label": title, "data-code": m.code,
          class: "inline-flex items-center gap-1.5 h-8 px-3 rounded-full text-sm border transition-colors " + (on ? "bg-accent-soft border-accent/40 text-ink" : "border-line text-ink-3 hover:text-ink hover:border-line-strong") + (locked ? " opacity-80" : ""),
          onclick: () => {
            if (on) {
              if (locked) { toast(`${label} is required by ${by.join(", ")}. Turn those off first.`, { kind: "info" }); return; }
              chosen.delete(m.code);
            } else { chosen.add(m.code); for (const d of deps(m.code)) chosen.add(d); }
            drawChips();
          } },
        on ? icon(locked ? "lock" : "check", "w-3.5 h-3.5 " + (locked ? "text-ink-3" : "text-accent")) : icon("plus", "w-3.5 h-3.5"),
        label, locked ? h("span", { class: "text-2xs text-ink-3" }, `· for ${by[0].charAt(0).toUpperCase() + by[0].slice(1)}`) : null);
        return b;
      }));
    }
    drawChips();
    const lists = [["products", "Products"], ["customers", "Customers"], ["employees", "Staff"]].filter(([k]) => Array.isArray(bp[k]) && bp[k].length);
    let generic = !proposal.naming_applied || !lists.length;
    const namesBox = h("div", { class: "card p-3 space-y-2" });
    function drawNames() {
      if (!lists.length) { namesBox.hidden = true; return; }
      fill(namesBox,
        h("div", { class: "flex items-center justify-between gap-2" },
          h("p", { class: "text-xs font-medium text-ink-2" }, generic ? "Generic Northwind names will be used" : "Names generated for your sector"),
          h("button", { type: "button", class: "btn btn-ghost btn-sm", onclick: () => { generic = !generic; drawNames(); } }, generic ? "Use the generated names" : "Use generic names instead")),
        generic ? null : lists.map(([k, title]) => h("div", {}, h("p", { class: "text-2xs uppercase tracking-wide text-ink-3 mb-1" }, title),
          h("div", { class: "flex flex-wrap gap-1" }, bp[k].map((x) => h("span", { class: "chip pr-2" }, x.name, k === "products" ? h("span", { class: "text-ink-3" }, ` ${x.price}`) : k === "employees" ? h("span", { class: "text-ink-3" }, ` · ${x.job}`) : null))))));
    }
    drawNames();
    const goBtn = h("button", { type: "submit", class: "btn btn-primary" }, icon("bolt", "w-4 h-4"), "Create my company");
    const form = h("form", { class: "space-y-4", onsubmit: (e) => {
      e.preventDefault();
      const final = { company: { name: name.value.trim() || bp.company.name, country: country.value, currency: currency.value }, sector: bp.sector, domains: [...chosen], scale: bp.scale };
      if (!generic) for (const [k] of lists) final[k] = bp[k];
      provision(final);
    } },
      h("div", {},
        h("h1", { class: "text-xl font-semibold tracking-tight" }, "Your proposed setup"),
        h("p", { class: "text-sm text-ink-3 mt-1" }, "Nothing is provisioned yet — adjust anything, then create the company.")),
      h("p", { class: "text-sm text-ink-2 flex gap-2 p-3 rounded-lg bg-accent-soft/60" }, icon("sparkles", "w-4 h-4 mt-0.5 text-accent shrink-0"), proposal.rationale),
      h("div", { class: "grid grid-cols-1 sm:grid-cols-[1fr_auto_auto] gap-3" },
        h("div", {}, h("label", { class: "label", for: "co-name" }, "Company name"), name),
        h("div", {}, h("label", { class: "label", for: "co-country" }, "Country"), country),
        h("div", {}, h("label", { class: "label", for: "co-currency" }, "Currency"), currency)),
      h("div", {}, h("p", { class: "label" }, "Domains", added.size ? h("span", { class: "font-normal text-ink-3" }, ` — ${[...added].join(", ")} added as prerequisites`) : null), chips),
      namesBox,
      h("div", { class: "flex flex-wrap items-center gap-3 pt-1" }, goBtn,
        h("button", { type: "button", class: "btn btn-ghost", onclick: () => describe(proposal.description) }, "Back")));
    fill(panel, form);
    name.focus();
  }

  // ---------------------------------------------------------------- step 3: provisioning, live
  async function provision(bp) {
    setStep(2);
    const list = h("ol", { class: "space-y-1.5", "aria-live": "polite" });
    const elapsed = h("span", { class: "tabular-nums text-ink-3" }, "0.0 s");
    const finish = h("p", { class: "text-sm font-medium text-ink flex gap-2 p-3 rounded-lg bg-emerald-50 dark:bg-emerald-400/10 text-emerald-800 dark:text-emerald-200", hidden: true });
    const errBox = h("div", { class: "space-y-3", hidden: true });
    const next = h("button", { type: "button", class: "btn btn-primary", hidden: true }, "Choose your seat", icon("chevronRight", "w-4 h-4"));
    fill(panel,
      h("div", { class: "space-y-4" },
        h("div", {},
          h("h1", { class: "text-xl font-semibold tracking-tight" }, `Setting up ${bp.company.name}`),
          h("p", { class: "text-sm text-ink-3 mt-1 flex items-center gap-2" }, "Each line is a committed transaction on the real database. ", elapsed)),
        list, finish, errBox, next));
    const t0 = performance.now();
    const tick = setInterval(() => { elapsed.textContent = `${((performance.now() - t0) / 1000).toFixed(1)} s`; }, 100);
    let shown = 0;
    const row = (s) => h("li", { class: "flex items-center gap-2.5 text-sm animate-slide-in" },
      h("span", { class: "w-5 h-5 rounded-full bg-emerald-100 dark:bg-emerald-400/20 text-emerald-700 dark:text-emerald-300 grid place-items-center shrink-0" }, icon("check", "w-3 h-3")),
      h("span", { class: "flex-1 min-w-0 text-ink-2" }, s.label),
      h("span", { class: "text-2xs text-ink-3 tabular-nums whitespace-nowrap" }, `${s.ms} ms`));
    try {
      const { job_id } = await post("/demo/provision", { blueprint: bp, description: proposal.description, rationale: proposal.rationale }, { auth: false });
      // the prompt builder (/prompt-builder) starts from these answers when the visitor wants their own build
      try { sessionStorage.setItem("sorlean.blueprint", JSON.stringify({ description: proposal.description, rationale: proposal.rationale, blueprint: bp })); } catch { /* storage blocked */ }
      for (;;) {
        await new Promise((r) => setTimeout(r, 500));
        const st = await get(`/demo/provision/${job_id}`, null, { auth: false });
        for (; shown < st.steps.length; shown++) list.append(row(st.steps[shown]));
        if (st.status === "running") continue;
        clearInterval(tick);
        if (st.status === "error") throw new ApiError({ status: 500, ...st.error });
        const r = st.result;
        elapsed.textContent = `${(r.took_ms / 1000).toFixed(1)} s`;
        storeSeats({ company: r.name, company_id: r.company_id, domains: r.domains, country: r.country, users: r.users });
        finish.hidden = false;
        finish.append(icon("shield", "w-4 h-4 mt-0.5 shrink-0"), `One company, ${r.tables} tables filled, protected by the same policies as everyone else's — in ${(r.took_ms / 1000).toFixed(1)} s.`);
        next.hidden = false; next.onclick = () => seats(r); next.focus();
        return;
      }
    } catch (e) {
      clearInterval(tick);
      errBox.hidden = false;
      fill(errBox,
        h("div", { class: "flex gap-2.5 p-3 rounded-lg bg-rose-50 dark:bg-rose-500/10 text-rose-700 dark:text-rose-300 text-sm" }, icon("alert", "w-4 h-4 mt-0.5 shrink-0"),
          h("p", {}, e.detail || e.message, e.hint ? h("span", { class: "block text-xs mt-0.5 opacity-80" }, e.hint) : null)),
        h("div", { class: "flex gap-2" }, h("button", { type: "button", class: "btn", onclick: () => propose() }, "Back to the proposal"),
          h("a", { href: "/app/signin", class: "btn btn-ghost" }, "Explore Northwind instead")));
    }
  }

  // ---------------------------------------------------------------- step 4: choose a seat
  function seats(r) {
    setStep(3);
    fill(panel,
      h("div", { class: "space-y-4" },
        h("div", {},
          h("h1", { class: "text-xl font-semibold tracking-tight" }, "Choose your seat"),
          h("p", { class: "text-sm text-ink-3 mt-1" }, `${r.name} has ${r.users.length} people. Pick one: you see the same data through their roles, and can switch seats from the account menu.`)),
        h("div", { class: "grid gap-2", role: "list" }, r.users.map((u) => seatCard(u, (x) => signInAs(x, onSignedIn)))),
        h("p", { class: "text-sm text-ink-2 flex gap-2 items-start rounded-lg bg-emerald-500/5 border border-emerald-500/20 px-3 py-2" }, icon("pulse", "w-4 h-4 text-emerald-600 mt-0.5 shrink-0"),
          h("span", {}, "Your company is alive: your colleagues keep working in it while you look around, a step every few minutes, so you will see orders move, notifications arrive and the Activity stream fill. The administrator's seat is yours alone.")),
        h("p", { class: "text-2xs text-ink-3" }, `Keys are kept in this browser tab only and expire with the company in ${r.expires_hours} hours.`),
        h("a", { href: "/prompt-builder", class: "card p-4 flex items-center gap-3 hover:border-accent/50 transition-colors" },
          h("span", { class: "grid place-items-center w-9 h-9 rounded-lg bg-accent-soft text-accent shrink-0" }, icon("code", "w-5 h-5")),
          h("span", { class: "min-w-0 flex-1" }, h("span", { class: "block text-sm font-medium text-ink" }, "Like it? Build your own"),
            h("span", { class: "block text-xs text-ink-3" }, "Turn this company into a prompt for Claude Code or Codex: your own repository, your schema, a first app for your team.")),
          icon("chevronRight", "w-4 h-4 text-ink-3"))));
    panel.querySelector("button")?.focus();
  }

  const stored = storedSeats();
  const q = new URLSearchParams(location.search);
  if (stored?.users?.length && q.get("seats") === "1") {
    seats({ name: stored.company, users: stored.users, expires_hours: info.expires_hours });
  } else {
    // a link from the hub's pages prefills the description: ?preset=<code>&description=<the visitor's own words>
    const preset = PRESETS.find(([code]) => code === q.get("preset"));
    const extra = (q.get("description") || "").replace(/[\u0000-\u001f]/g, " ").trim();
    describe([preset?.[2], extra].filter(Boolean).join(" ").slice(0, info.limits.description));
  }
}
