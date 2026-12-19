// Start here (/app/start): one question for a first-time visitor, what did you come for, and one path each. The living
// company to see SORlean working, the setup wizard to try it on one's own business, the sample company for the guided
// scenarios, and the contract and the webhook inspector for developers. Public: nobody needs to sign in to choose.
import { get } from "../api.js";
import { applyTheme, currentTheme } from "../state.js";
import { h, icon, fill, logo } from "../ui.js";

const PATHS = [
  { key: "alive", icon: "pulse", tone: "emerald", eyebrow: "1 minute", title: "See it working",
    text: "A company runs itself while you watch: a virtual team quotes, ships, invoices and hires through SORlean. Watch as any of them, or lend a hand.",
    cta: "Watch the living company", href: "/app/alive", live: true },
  { key: "mine", icon: "sparkles", tone: "accent", eyebrow: "2 minutes", title: "Try it on my business",
    text: "Describe what your business does. You get your own company in seconds, set up for it, with colleagues who keep working in it. Yours for 24 hours.",
    cta: "Set up my company", href: "/app/setup" },
  { key: "sample", icon: "building", tone: "sky", eyebrow: "5 to 10 minutes", title: "Explore a sample company",
    text: "Northwind Trading: three companies, a year of data. Each guided scenario signs you in as the right person and opens the right screen.",
    cta: "Pick a scenario", href: "/#try" },
  { key: "dev", icon: "code", tone: "violet", eyebrow: "For developers", title: "I build on APIs",
    text: "The whole system is one REST contract generated from the database. Read it, call it from the playground, and watch a real webhook arrive, signed.",
    cta: "Open the API", href: "/api-spec", extra: [["Watch a webhook", "/app/alive/webhooks"], ["Using the API", "/docs/api"]] },
];
const TONE = { emerald: "bg-emerald-500/10 text-emerald-600 dark:text-emerald-300", accent: "bg-accent-soft text-accent", sky: "bg-sky-500/10 text-sky-600 dark:text-sky-300",
  violet: "bg-violet-500/10 text-violet-600 dark:text-violet-300" };

export function renderStart(root) {
  document.title = "Start here — SORlean";
  const cards = PATHS.map((p) => h("article", { class: "card p-5 sm:p-6 flex flex-col hover:border-accent/40 transition-colors" },
    h("div", { class: "flex items-center gap-3" },
      h("span", { class: `w-10 h-10 rounded-lg grid place-items-center ${TONE[p.tone]}` }, icon(p.icon, "w-5 h-5")),
      h("span", { class: "text-xs text-ink-3" }, p.eyebrow),
      p.live ? h("span", { class: "ml-auto inline-flex items-center gap-1.5 h-6 px-2 rounded-full bg-emerald-500/10 text-emerald-700 dark:text-emerald-300 text-2xs font-semibold", "data-live": "" },
        h("span", { class: "relative flex w-2 h-2" }, h("span", { class: "absolute inline-flex h-full w-full rounded-full bg-emerald-400 opacity-60 animate-ping" }), h("span", { class: "relative inline-flex w-2 h-2 rounded-full bg-emerald-500" })), "LIVE") : null),
    h("h2", { class: "mt-4 text-lg font-semibold text-ink" }, p.title),
    h("p", { class: "mt-2 text-sm text-ink-2 leading-6 flex-1" }, p.text),
    h("div", { class: "mt-5 flex flex-wrap items-center gap-2" },
      h("a", { href: p.href, class: "btn btn-primary", "data-path": p.key }, p.cta, icon("chevronRight", "w-4 h-4")),
      (p.extra || []).map(([label, href]) => h("a", { href, class: "btn btn-ghost btn-sm" }, label)))));
  const themeBtn = h("button", { type: "button", class: "btn btn-ghost btn-icon", "aria-label": "Toggle dark mode", onclick: () => applyTheme(currentTheme() === "dark" ? "light" : "dark") }, icon("moon"));
  fill(root, h("div", { class: "min-h-screen bg-bg" },
    h("header", { class: "border-b border-line" },
      h("div", { class: "max-w-5xl mx-auto px-4 sm:px-6 h-14 flex items-center gap-3" },
        h("a", { href: "/", "aria-label": "SORlean home" }, logo(28)),
        h("div", { class: "ml-auto flex items-center gap-2" }, h("a", { href: "/docs", class: "btn btn-ghost" }, "Help"), themeBtn))),
    h("main", { id: "main", class: "max-w-5xl mx-auto px-4 sm:px-6 py-10 sm:py-14" },
      h("p", { class: "text-xs font-medium uppercase tracking-wide text-accent" }, "Start here"),
      h("h1", { class: "mt-2 text-3xl sm:text-4xl font-semibold tracking-tight text-ink" }, "What did you come for?"),
      h("p", { class: "mt-3 text-ink-2 leading-7 max-w-2xl" }, "Four ways in, each a few minutes long. Nothing to install and no account: every path signs you in as the right person when it needs to."),
      h("div", { class: "mt-8 grid sm:grid-cols-2 gap-4" }, cards),
      h("p", { class: "mt-8 text-sm text-ink-3" }, "Not sure? ", h("a", { href: "/app/alive", class: "text-accent hover:underline" }, "Start with the living company"), ": it shows the most in the least time."))));
  // the living company runs only on servers that run it: say so instead of a dead end
  get("/demo/alive", null, { auth: false }).then((s) => { if (!s?.running) dim(); }, dim);
  function dim() {
    const a = root.querySelector('[data-path="alive"]');
    if (!a) return;
    root.querySelector("[data-live]")?.remove();
    a.closest("article").classList.add("opacity-60");
    a.replaceWith(h("span", { class: "text-sm text-ink-3" }, "Not running on this server: it runs on sorlean.com."));
  }
}
