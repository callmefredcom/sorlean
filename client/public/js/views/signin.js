// Sign-in: demo "sign in as" cards (GET /demo/users) and a manual API key form.
import { get, session, signIn, ApiError } from "../api.js";
import { h, icon, logo, wordmark, avatar, clear, toast } from "../ui.js";
import { applyTheme, currentTheme } from "../state.js";

const ROLE_TONE = { admin: "badge-violet", portal: "badge-amber", agent_readonly: "badge-blue", public: "badge-amber" };

export async function renderSignIn(root, { onSignedIn, reason, autoLogin }) {
  document.title = "Sign in — Sorlean";
  const cards = h("div", { class: "grid gap-2", role: "list" },
    [0, 1, 2].map(() => h("div", { class: "skeleton h-[68px] rounded-lg" })));
  const keyInput = h("input", { id: "api-key", type: "password", class: "input font-mono", placeholder: "Paste an API key", autocomplete: "off", spellcheck: "false" });
  const keyErr = h("p", { class: "field-error", hidden: true, role: "alert" });
  const submit = h("button", { type: "submit", class: "btn btn-primary w-full" }, "Sign in");

  async function tryKey(key, source) {
    keyErr.hidden = true; keyInput.classList.remove("input-error");
    try {
      await signIn(key);
      await get("/me");
      onSignedIn();
    } catch (e) {
      session.clear();
      const msg = e instanceof ApiError && e.status === 401 ? "That key is unknown, expired or disabled." : e.detail || e.message;
      if (source === "manual") {
        keyErr.hidden = false; keyErr.replaceChildren(icon("alert", "w-3.5 h-3.5 mt-px"), msg);
        keyInput.classList.add("input-error"); keyInput.setAttribute("aria-invalid", "true"); keyInput.focus();
      } else toast(msg, { kind: "error" });
    }
  }

  const form = h("form", { class: "space-y-2", onsubmit: (e) => {
    e.preventDefault();
    const k = keyInput.value.trim();
    if (!k) { keyErr.hidden = false; keyErr.replaceChildren(icon("alert", "w-3.5 h-3.5 mt-px"), "Enter an API key."); keyInput.classList.add("input-error"); keyInput.focus(); return; }
    submit.disabled = true;
    tryKey(k, "manual").finally(() => (submit.disabled = false));
  } },
    h("label", { class: "label", for: "api-key" }, "API key"),
    keyInput, keyErr, submit,
    h("p", { class: "text-2xs text-ink-3" }, "Exchanged for a session: this tab keeps a session token, never the key. Create a key with the ", h("code", { class: "font-mono" }, "core_api_key_create"), " action."));

  const themeBtn = h("button", { class: "btn btn-ghost btn-icon", "aria-label": "Toggle dark mode", onclick: () => { applyTheme(currentTheme() === "dark" ? "light" : "dark"); themeBtn.replaceChildren(icon(currentTheme() === "dark" ? "sun" : "moon")); } },
    icon(currentTheme() === "dark" ? "sun" : "moon"));

  clear(root).append(
    h("div", { class: "min-h-screen flex flex-col" },
      h("header", { class: "flex items-center justify-between px-5 h-14" },
        h("a", { href: "/", "aria-label": "About Sorlean (landing page)", class: "rounded-md" }, logo(28)), themeBtn),
      h("main", { id: "main", class: "flex-1 flex items-start sm:items-center justify-center px-4 pb-16" },
        h("div", { class: "w-full max-w-[440px] animate-slide-in" },
          h("div", { class: "mb-6" }, wordmark(40, "text-3xl")),
          h("h1", { class: "text-xl font-semibold tracking-tight" }, "Sign in to your workspace"),
          h("p", { class: "text-sm text-ink-3 mt-1 mb-5" }, reason || "Pick a demo user or paste an API key. ",
            reason ? null : h("a", { href: "/", class: "text-accent hover:underline" }, "What can I test?")),
          h("section", { "aria-labelledby": "demo-h", class: "mb-6", id: "demo-section" },
            h("h2", { id: "demo-h", class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 mb-2" }, "Sign in as"),
            cards),
          h("div", { class: "card p-4" }, form)))));

  try {
    const users = await get("/demo/users", null, { auth: false });
    cards.replaceChildren();
    if (!users?.length) throw new Error("none");
    for (const u of users) {
      const card = h("button", { type: "button", role: "listitem", class: "group w-full min-w-0 max-w-full overflow-hidden text-left card px-3 py-2.5 flex items-center gap-3 hover:border-accent/50 hover:bg-accent-soft/40 transition-colors",
        onclick: () => { card.disabled = true; tryKey(u.key, "demo").finally(() => (card.disabled = false)); } },
      avatar(u.name || u.login, "w-9 h-9 text-xs"),
      h("span", { class: "flex-1 min-w-0" },
        h("span", { class: "flex items-center gap-1.5 flex-wrap" },
          h("span", { class: "text-sm font-medium text-ink" }, u.name || u.login),
          h("span", { class: "text-2xs text-ink-3 font-mono" }, "@" + u.login),
          (u.roles || []).map((r) => h("span", { class: "badge " + (ROLE_TONE[r] || "badge-gray") }, r.replace(/_/g, " ")))),
        h("span", { class: "block text-xs text-ink-3 truncate mt-0.5" }, u.description || u.kind)),
      icon("chevronRight", "w-4 h-4 text-ink-3 group-hover:text-accent"));
      cards.append(card);
    }
    if (autoLogin) {
      const u = users.find((x) => x.login === autoLogin);
      if (u) tryKey(u.key, "demo");
      else toast(`There is no demo user “${autoLogin}”. Pick one below.`, { kind: "error" });
    }
  } catch {
    // /demo/users only exists when the server runs with --demo.
    document.getElementById("demo-section")?.remove();
    keyInput.focus();
  }
}
