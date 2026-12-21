// It Is Alive (/app/alive): the living company. A virtual team runs one company through the API (server/alive.py), one
// business step every minute or so, and the company is reborn every day. This page says what that means in one screen,
// lets a visitor watch as any member of the team (a read-only seat: their roles, their notifications), and shows the
// company moving: today's counts, who did what, the team's log. Works signed out (GET /demo/alive is public).
import { get, post, action, signIn } from "../api.js";
import { state, applyTheme, currentTheme } from "../state.js";
import { h, icon, fill, avatar, emptyState, fmtRelative, fmtDateTime, fmtMoney, logo, toast, reportError } from "../ui.js";
import { openOffice } from "./alive_office.js";

const POLL_MS = 5000;
const COUNTS = [["Quotes sent", ["quote", "requote"], "cart"], ["Orders confirmed", ["confirm"], "check"], ["Shipped", ["ship"], "warehouse"],
  ["Invoices posted", ["post"], "receipt"], ["Payments in", ["collect"], "cash"], ["New people", ["hire", "customer"], "userCheck"]];
const WHAT = [
  ["bolt", "Business events", "Every confirmed order, posted invoice or hire is an event in core.event. Integrations poll it or receive it by webhook; workflows start on it.", "/docs/api#companies-idempotency-and-events"],
  ["inbox", "Notifications by role", "The toasts top right: each role hears about the events of its own work. Administrators choose which, in Users & access, Notifications.", "/docs/users-access#notifications"],
  ["history", "The Activity stream", "Every change to a record, written by the database itself (the audit trail), with the events, live. Full screen for a wall display.", "/docs/users-access#the-activity-stream"],
  ["code", "A team made of API calls", "The virtual team uses the same API, keys and role checks as your people, your integrations and your AI agents. Nothing here is faked.", "/docs/alive"],
];

/** Public route: a page of its own when nobody is signed in; inside the app (main) otherwise. */
export function renderAlive(target, { inApp = false, q = {} } = {}) {
  document.title = "It Is Alive — SORlean";
  let status = null, timer = null, ticker = null, lastStep = 0, dead = false;
  const sigs = {};
  const mine = !!state.me?.alive;   // signed in through one of the team's seats
  const guest = !!state.me?.guest;   // lending a hand: a writable seat for half an hour
  const hero = h("section", {});
  const tasks = h("section", {});
  const tryIt = h("section", { class: "grid sm:grid-cols-3 gap-3" });
  const counts = h("section", { class: "grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-3" });
  const team = h("section", { class: "grid sm:grid-cols-2 lg:grid-cols-4 gap-3" });
  const log = h("ol", { class: "divide-y divide-line", "aria-live": "polite", "aria-relevant": "additions" });
  const what = h("section", { class: "grid sm:grid-cols-2 gap-3" }, WHAT.map(([ic, title, text, href]) => h("a", { href, class: "card p-4 hover:border-accent/50 transition-colors flex gap-3" },
    h("span", { class: "w-9 h-9 rounded-lg bg-accent-soft text-accent grid place-items-center shrink-0" }, icon(ic, "w-4 h-4")),
    h("div", { class: "min-w-0" }, h("p", { class: "font-medium text-ink" }, title), h("p", { class: "text-sm text-ink-2 mt-0.5 leading-6" }, text)))));

  const body = h("div", { class: "max-w-6xl mx-auto px-4 sm:px-6 py-6 sm:py-8 space-y-8" },
    q.reborn ? h("div", { role: "status", class: "rounded-lg border border-accent/30 bg-accent-soft/60 px-4 py-3 text-sm text-ink flex gap-2 items-start" },
      icon("sparkles", "w-4 h-4 text-accent mt-0.5"), h("span", {}, h("span", { class: "font-medium" }, "The company was reborn. "), "Every day it starts over, fresh, and the old one is deleted with its history. Pick a seat to keep watching.")) : null,
    q.ended ? h("div", { role: "status", class: "rounded-lg border border-line bg-subtle px-4 py-3 text-sm text-ink" },
      "Your half hour of helping is over: thank you. Everything you did stays in the company until it is reborn.") : null,
    hero,
    guest ? tasks : null,
    h("div", { class: "space-y-3" }, sectionTitle("Try it", "Three ways to see more than the log."), tryIt),
    h("div", { class: "space-y-3" }, sectionTitle("Today", "What the team has done since midnight."), counts),
    h("div", { class: "space-y-3" }, sectionTitle("The team", mine ? "Click someone to see their day in the office." : "Watch as one of them: you see what their roles allow, and get their notifications."), team),
    h("div", { class: "grid lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] gap-6 items-start" },
      h("div", { class: "space-y-3" }, sectionTitle("Live log", "Each step, as the team does it. A refused step is the database saying no: the rules hold for them too."),
        h("div", { class: "card overflow-hidden" }, log)),
      h("div", { class: "space-y-3" }, sectionTitle("What you are seeing, in your own SORlean", "The same features, for a real company."), what)));

  if (inApp) fill(target, body);
  else {
    const themeBtn = h("button", { type: "button", class: "btn btn-ghost btn-icon", "aria-label": "Toggle dark mode", onclick: () => applyTheme(currentTheme() === "dark" ? "light" : "dark") }, icon("moon"));
    fill(target, h("div", { class: "min-h-screen bg-bg" },
      h("header", { class: "sticky top-0 z-40 border-b border-line bg-bg/85 backdrop-blur" },
        h("div", { class: "max-w-6xl mx-auto px-4 sm:px-6 h-14 flex items-center gap-3" },
          h("a", { href: "/", "aria-label": "SORlean home" }, logo(28)),
          h("span", { class: "font-semibold text-ink text-sm" }, "It Is Alive"),
          h("div", { class: "ml-auto flex items-center gap-2" }, h("a", { href: "/docs/alive", class: "btn btn-ghost hidden sm:inline-flex" }, "How it works"),
            h("a", { href: "/3d-immersive", class: "btn btn-ghost", title: "The whole schema as a 3D world, live" }, icon("world3d", "w-4 h-4"), h("span", { class: "hidden sm:inline" }, "3D world")), themeBtn,
            h("a", { href: "/app/setup", class: "btn btn-primary" }, "Try the demo")))),
      h("main", { id: "main" }, body)));
  }

  function sectionTitle(title, sub) {
    return h("div", {}, h("h2", { class: "text-base font-semibold text-ink" }, title), sub ? h("p", { class: "text-sm text-ink-3" }, sub) : null);
  }

  function drawHero() {
    const s = status;
    const reborn = new Date(s.reborn_at), born = new Date(s.born_at);
    const left = Math.max(0, reborn - Date.now());
    const hrs = Math.floor(left / 3600000), mins = Math.floor((left % 3600000) / 60000);
    const pace = s.pace[0] === s.pace[1] ? `every ${s.pace[0]} s` : `every ${s.pace[0]} to ${s.pace[1]} s`;
    fill(hero, h("div", { class: "card p-5 sm:p-7 relative overflow-hidden" },
      h("div", { class: "flex flex-wrap items-center gap-2" },
        h("span", { class: "inline-flex items-center gap-1.5 h-6 px-2 rounded-full bg-emerald-500/10 text-emerald-700 dark:text-emerald-300 text-xs font-semibold tracking-wide" },
          h("span", { class: "relative flex w-2 h-2" }, h("span", { class: "absolute inline-flex h-full w-full rounded-full bg-emerald-400 opacity-60 animate-ping" }), h("span", { class: "relative inline-flex w-2 h-2 rounded-full bg-emerald-500" })),
          "LIVE"),
        h("span", { class: "text-xs font-medium uppercase tracking-wide text-accent" }, "It Is Alive")),
      h("h1", { class: "mt-3 text-2xl sm:text-3xl font-semibold tracking-tight text-ink" }, `${s.company.name} runs itself`),
      h("p", { class: "mt-3 text-ink-2 leading-7 max-w-3xl" },
        `A team of ${s.team.length} virtual employees is running this e-bike maker right now, through the same API and the same role checks as you. `,
        "Every minute or so someone quotes, ships, invoices, hires or pays, and you see it happen: in the data, in the notifications, in the activity stream and in the office."),
      h("p", { class: "mt-3 text-sm text-ink-3 flex flex-wrap gap-x-4 gap-y-1" },
        h("span", { title: fmtDateTime(s.born_at) }, `Born ${born.toLocaleDateString() === new Date().toLocaleDateString() ? "today" : born.toLocaleDateString()} at ${born.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}`),
        h("span", { title: fmtDateTime(s.reborn_at) }, `Reborn in ${hrs} h ${String(mins).padStart(2, "0")} min`),
        h("span", {}, `One step ${pace}`)),
      h("div", { class: "mt-5 flex flex-wrap gap-2" },
        h("button", { type: "button", class: "btn btn-primary", onclick: () => openOffice({ status }) }, icon("users", "w-4 h-4"), "See the office"),
        h("a", { href: "/3d-immersive#live", class: "btn", title: "Watch the team's steps light up the tables they touch, in the whole schema in 3D" }, icon("world3d", "w-4 h-4"), "See it in 3D"),
        mine ? h("a", { href: "/app/activity", class: "btn" }, icon("history", "w-4 h-4"), "Open the Activity stream") : null,
        !guest ? h("button", { type: "button", class: "btn", title: "A seat that can act, for half an hour: confirm a quotation, ship it, record a payment, and watch the team carry on",
          onclick: (e) => lendHand(e.currentTarget) }, icon("userCheck", "w-4 h-4"), "Lend a hand") : null,
        mine ? h("a", { href: "/app/", class: "btn btn-ghost" }, "Browse the company") : h("a", { href: seatHref(s.team.find((t) => t.base === "admin") || s.team[0]), class: "btn", title: "The managing director hears about the most: orders, payments, hires, finished bikes" },
          icon("eye", "w-4 h-4"), "Watch as the managing director"))));
  }

  const seatHref = (m) => `/app/signin?as=${encodeURIComponent(m.login)}&next=/app/alive`;
  const adminSeat = () => status?.team.find((t) => t.base === "admin") || status?.team[0];
  const asLena = (next) => (mine ? next : `/app/signin?as=${encodeURIComponent(adminSeat()?.login || "")}&next=${encodeURIComponent(next)}`);

  async function lendHand(btn) {
    btn.disabled = true;
    try {
      const seat = await post("/demo/alive/hand", {}, { auth: false });
      await signIn(seat.key);
      location.assign("/app/alive");   // a fresh start of the app, as the helper
    } catch (e) {
      btn.disabled = false;
      toast(e.status === 429 ? "You have lent a hand a few times already: come back in an hour." : e.detail || e.message, { kind: "error", hint: e.hint });
    }
  }

  function drawTry() {
    const ask = (q) => async () => {
      if (!mine) return location.assign(asLena("/app/assistant"));
      const { stageQuestion } = await import("./assistant.js");
      const { openAssistant } = await import("./shell.js");
      stageQuestion(q); openAssistant();
    };
    const card = (ic, title, text, cta) => h("div", { class: "card p-4 flex flex-col" },
      h("div", { class: "flex items-center gap-2" }, h("span", { class: "w-8 h-8 rounded-lg bg-accent-soft text-accent grid place-items-center" }, icon(ic, "w-4 h-4")), h("p", { class: "font-medium text-ink" }, title)),
      h("p", { class: "mt-2 text-sm text-ink-2 leading-6 flex-1" }, text), h("div", { class: "mt-3 flex flex-wrap gap-2" }, cta));
    fill(tryIt,
      card("cart", "Follow an order", "One order's whole life on one page: who quoted, confirmed, shipped, invoiced and was paid, and how long each step took.",
        h("a", { href: asLena("/app/story/latest"), class: "btn btn-sm btn-primary" }, "Follow the latest order")),
      card("sparkles", "Ask the assistant", "Questions in plain words, answered with SQL run with your seat's rights.",
        ["What did Jonas Vandamme do today?", "Which customer invoices are still unpaid?"].map((q) => h("button", { type: "button", class: "btn btn-sm text-left h-auto py-1", onclick: ask(q) }, q))),
      card("code", "Watch a webhook", "Register a real webhook on this company and see the signed deliveries arrive as the team works.",
        h("a", { href: "/app/alive/webhooks", class: "btn btn-sm" }, "Open the inspector")));
  }

  async function drawTasks() {
    // the helper's tasks: real records, real actions, with the helper's own rights; the team carries on from there
    const [quotes, ready, unpaid, banks] = await Promise.all([
      get("/sales/sales_orders", { state: "sent", order: "id", limit: 3, expand: "party_id" }).then((p) => p.data).catch(() => []),
      get("/inventory/transfers", { state: "ready", order: "id", limit: 3, expand: "party_id" }).then((p) => p.data.filter((t) => String(t.group_key || "").startsWith("sales.sales_order:"))).catch(() => []),
      get("/accounting/journal_entries", { filter: { type: "customer_invoice", state: "posted", payment_status: { in: ["not_paid", "partial"] } }, order: "id", limit: 3, expand: "party_id" }).then((p) => p.data).catch(() => []),
      get("/accounting/journals", { type: "bank", limit: 1 }).then((p) => p.data).catch(() => []),
    ]);
    const act = (label, run, done) => h("button", { type: "button", class: "btn btn-sm btn-primary", onclick: async (e) => {
      const b = e.currentTarget; b.disabled = true;
      try { await run(); toast(done, { hint: "The team carries on from there: watch the log, the office and the order's story." }); drawTasks(); }
      catch (err) {
        // the list was a few seconds old and the team got there first: the database said so; show the list as it is now
        if (err.status === 409 || err.status === 422) { toast("Someone on the team got there first.", { kind: "info", hint: err.detail }); drawTasks(); }
        else { b.disabled = false; reportError(err, label); }
      }
    } }, label);
    const row = (title, sub, button, follow) => h("li", { class: "flex flex-wrap items-center gap-3 px-4 py-2.5" },
      h("div", { class: "min-w-0 flex-1" }, h("p", { class: "text-sm font-medium text-ink truncate" }, title), h("p", { class: "text-xs text-ink-3 truncate" }, sub)),
      follow ? h("a", { href: follow, class: "btn btn-ghost btn-sm" }, "Follow") : null, button);
    const list = (title, rows, empty) => h("div", {}, h("p", { class: "px-4 pt-3 pb-1 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, title),
      rows.length ? h("ul", { class: "divide-y divide-line" }, rows) : h("p", { class: "px-4 pb-3 text-sm text-ink-3" }, empty));
    fill(tasks, h("div", { class: "card overflow-hidden border-accent/40" },
      h("div", { class: "px-4 py-3 bg-accent-soft/60 border-b border-accent/20" },
        h("p", { class: "font-medium text-ink flex items-center gap-2" }, icon("userCheck", "w-4 h-4 text-accent"), "You are lending a hand"),
        h("p", { class: "text-sm text-ink-2 mt-0.5" }, "For half an hour you can confirm quotations, ship orders and record payments, with your own rights. The team works around you: what you start, they finish.")),
      list("Quotations waiting for a yes", quotes.map((o) => row(`${o.name} · ${o.party?.name || ""}`, fmtMoney(o.gross_total),
        act("Confirm", () => action("sales", "order_confirm", { order_id: o.id }), `${o.name} confirmed. Jonas will ship it.`), `/app/story/${o.id}`)), "None right now: the team will send some soon."),
      list("Orders ready to ship", ready.map((t) => row(`${t.name} · ${t.party?.name || ""}`, "Ready in the warehouse",
        act("Ship", () => action("inventory", "transfer_validate", { transfer_id: t.id }), `${t.name} shipped. Inès will invoice it.`), `/app/story/${String(t.group_key).split(":")[1]}`)), "Nothing ready to ship right now."),
      list("Invoices waiting for payment", unpaid.map((m) => row(`${m.name} · ${m.party?.name || ""}`, `${fmtMoney(m.balance_due)} due`,
        banks[0] ? act("Record payment", () => action("accounting", "register_payment", { journal_entry_ids: [m.id], journal_id: banks[0].id }), `${m.name} paid.`) : null)), "Every invoice is paid.")));
  }

  function drawCounts() {
    const t = status.today || {};
    fill(counts, COUNTS.map(([label, kinds, ic]) => h("div", { class: "card px-4 py-3" },
      h("div", { class: "flex items-center gap-2 text-ink-3 text-xs" }, icon(ic, "w-3.5 h-3.5"), label),
      h("div", { class: "text-2xl font-semibold tabular-nums text-ink mt-1" }, String(kinds.reduce((n, k) => n + (t[k] || 0), 0))))));
  }

  function drawTeam() {
    fill(team, status.team.map((m) => {
      const recent = m.last && Date.now() - new Date(m.last.at) < 90000;
      const inner = [h("div", { class: "flex items-center gap-3" },
          h("span", { class: "relative" }, avatar(m.name, "w-9 h-9 text-xs"),
            recent ? h("span", { class: "absolute -right-0.5 -bottom-0.5 w-3 h-3 rounded-full bg-emerald-500 ring-2 ring-surface", title: "Working on something right now" }) : null),
          h("div", { class: "min-w-0" }, h("p", { class: "font-medium text-ink truncate" }, m.name), h("p", { class: "text-xs text-ink-3 truncate" }, m.job || m.note))),
        h("p", { class: "mt-2 text-sm text-ink-2 leading-6 line-clamp-2 min-h-[3rem]" }, m.last ? m.last.text : m.note),
        h("p", { class: "mt-1 text-2xs text-ink-3 flex items-center justify-between gap-2" },
          h("span", { "data-rel": m.last?.at || "" }, m.last ? fmtRelative(m.last.at) : "Not started yet"),
          mine ? h("span", { class: "text-accent" }, "See in the office") : h("span", { class: "text-accent font-medium" }, `Watch as ${m.name.split(" ")[0]}`))];
      return mine
        ? h("button", { type: "button", class: "card p-4 text-left hover:border-accent/50 transition-colors", onclick: () => openOffice({ status, focus: m.user_id }) }, inner)
        : h("a", { href: seatHref(m), class: "card p-4 hover:border-accent/50 transition-colors block" }, inner);
    }));
  }

  function drawLog(fresh) {
    const by = new Map(status.team.map((m) => [m.user_id, m]));
    fill(log, status.steps.length ? status.steps.map((s) => {
      const m = by.get(s.user_id);
      return h("li", { class: "flex items-start gap-3 px-4 py-2.5 " + (fresh.has(s.id) ? "animate-highlight" : "") },
        avatar(m?.name || "?", "w-7 h-7 text-2xs"),
        h("div", { class: "min-w-0 flex-1" },
          h("p", { class: "text-sm leading-6 " + (s.ok ? "text-ink" : "text-amber-700 dark:text-amber-300") }, h("span", { class: "font-medium" }, (m?.name || "Someone").split(" ")[0] + ": "), s.text)),
        h("time", { class: "text-2xs text-ink-3 whitespace-nowrap", datetime: s.at, "data-rel": s.at, title: fmtDateTime(s.at) }, fmtRelative(s.at)));
    }) : h("li", { class: "px-4 py-8 text-center text-sm text-ink-3" }, "The team is just getting started. The first step comes within a minute or so."));
  }

  async function load() {
    clearTimeout(timer);
    if (dead) return;
    try {
      status = await get("/demo/alive", null, { auth: false });
      if (dead) return;
      if (!status.running) {
        fill(hero, emptyState({ icon: "clock", title: "The company is being born", message: "The living company is starting on this server: it takes a few seconds. This page refreshes by itself." }));
      } else {
        const fresh = new Set(status.steps.filter((s) => lastStep && s.id > lastStep).map((s) => s.id));
        lastStep = Math.max(lastStep, ...status.steps.map((s) => s.id), 0);
        // redraw only what changed: a page that rebuilds itself every few seconds blinks
        const heroSig = JSON.stringify([status.company.id, status.reborn_at, Math.floor(Date.now() / 60000)]);
        if (heroSig !== sigs.hero) { sigs.hero = heroSig; drawHero(); }
        const dataSig = JSON.stringify([status.today, status.team.map((t) => t.last?.id), lastStep]);
        if (dataSig !== sigs.data) { sigs.data = dataSig; drawCounts(); drawTeam(); drawLog(fresh); }
        if (!tryIt.children.length) drawTry();
        if (guest && (!tasks.children.length || fresh.size)) drawTasks();   // the team moved: the helper's lists follow
      }
    } catch (e) {
      if (e.status === 404) { fill(hero, emptyState({ icon: "pulse", title: "No living company on this server", message: "It runs on the public demo at sorlean.com. Locally, start the demo with SORLEAN_ALIVE=1 ./demo.sh." })); return; }
    }
    if (!document.hidden) timer = setTimeout(load, POLL_MS);
  }
  const onVisible = () => { if (!document.hidden) load(); };
  document.addEventListener("visibilitychange", onVisible);
  ticker = setInterval(() => { for (const t of body.querySelectorAll("[data-rel]")) if (t.dataset.rel) t.textContent = fmtRelative(t.dataset.rel); }, 15000);
  const stop = () => { dead = true; clearTimeout(timer); clearInterval(ticker); document.removeEventListener("visibilitychange", onVisible); };
  if (inApp) target.addEventListener("view:leave", stop, { once: true });
  else window.addEventListener("popstate", stop, { once: true });
  load();
  return { stop };
}
