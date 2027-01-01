// Entry point: session check, spec load, routes.
import { session, signIn, signOutSession } from "./api.js";
import { loadSpec, resourceOf } from "./spec.js";
import { state, loadMe } from "./state.js";
import { h, clear, emptyState, forbiddenState, toast, logo, closePopovers } from "./ui.js";
import { route, startRouter, navigate } from "./router.js";
import { renderSignIn } from "./views/signin.js";
import { renderSetup } from "./views/setup.js";
import { renderShell, markActive } from "./views/shell.js";
import { renderDashboard } from "./views/dashboard.js";
import { renderList } from "./views/list.js";
import { renderRecord } from "./views/record.js";
import { installShortcuts } from "./views/palette.js";
import { renderPlayground } from "./views/playground.js";
import { renderHelp } from "./views/help.js";
import { renderFinance } from "./views/finance.js";
import { renderBank, renderBankCallback } from "./views/bank.js";
import { renderWebsite, renderPageEditor, renderPostEditor } from "./views/website.js";
import { renderSchema } from "./views/schema.js";
import { renderAssistant } from "./views/assistant.js";
import { renderAssistantUsage } from "./views/ai_usage.js";
import { renderInsights, renderInsightBoard, renderInsightQuestion } from "./views/insights.js";
import { renderUsers } from "./views/users.js";
import { renderWork } from "./views/work.js";
import { renderFloor } from "./views/floor.js";
import { renderPos } from "./views/pos.js";
import { renderTill } from "./views/till.js";
import { renderInventory } from "./views/inventory.js";
import { renderWorkflows, renderWorkflowRuns } from "./views/workflows.js";
import { renderExtensions } from "./views/extensions.js";
import { renderDomains } from "./views/domains.js";
import { renderWorkflowEditor } from "./views/workflow_editor.js";
import { renderActivity, stopNotifier } from "./views/activity.js";
import { renderAlive } from "./views/alive.js";
import { renderStart } from "./views/start.js";
import { renderStory } from "./views/story.js";
import { renderWebhooks } from "./views/webhooks.js";
import { TOURS, resolveTour, showTour, closeTour } from "./views/tour.js";

const root = document.getElementById("root");
let main = null;
let started = false;
let pendingPath = null;   // deep link to return to after signing in
let pendingTour = null;   // a landing-page scenario to open and explain after signing in

function leave() {
  main?.dispatchEvent(new CustomEvent("view:leave"));
}

async function guard(fn) {
  if (!session.key || !state.me) {
    if (location.pathname !== "/app/" && location.pathname !== "/app") pendingPath = location.pathname + location.search;
    return navigate("/app/signin", { replace: true });
  }
  if (!main || !document.body.contains(main)) main = renderShell(root, { onSignOut: signOut, onSwitchSeat: switchSeat });
  leave();
  closePopovers();   // menus and pickers live on <body>; don't let them outlive the view
  // A fresh element per view drops listeners of the previous view.
  const fresh = main.cloneNode(false);
  main.replaceWith(fresh);
  main = fresh;
  markActive();
  window.scrollTo(0, 0);
  try {
    await fn(main);
  } catch (e) {
    if (e?.status === 401 || e?.name === "AbortError") return;
    if (e?.status === 403) { clear(main).append(forbiddenState()); return; }
    console.warn(e);
    clear(main).append(emptyState({ icon: "alert", title: "Something went wrong", message: e?.hint ? `${e.detail} — ${e.hint}` : e?.detail || e?.message || String(e) }));
  }
}

function notFound(m, what) {
  clear(m).append(emptyState({ icon: "search", title: "Not found", message: what, action: h("a", { href: "/app/", class: "btn mt-4" }, "Go to dashboard") }));
}

route("/app/signin", () => {
  // /app/signin?as=<login>&next=/app/... (links from the landing page): sign in as that demo user, then open next
  const q = new URLSearchParams(location.search);
  const as = q.get("as"), next = q.get("next"), tour = q.get("tour");
  if (next && next.startsWith("/app/") && !next.startsWith("/app/signin") && !next.startsWith("/app/setup") && !next.startsWith("//")) pendingPath = next;
  pendingTour = Object.hasOwn(TOURS, tour || "") ? tour : null;
  closeTour();
  if (as) { session.clear(); state.me = null; }
  else if (session.key && state.me) return navigate("/app/", { replace: true });
  main = null;
  renderSignIn(root, { onSignedIn: afterSignIn, autoLogin: as, magicToken: q.get("token") });
});
// the setup wizard needs no sign-in: it provisions a company and hands out its seats (demo servers only)
route("/app/setup", () => { main = null; renderSetup(root, { onSignedIn: afterSignIn }); });
route("/app", () => guard(renderDashboard));
route("/app/activity", (p, q) => guard((m) => renderActivity(m, q)));
// the living company needs no sign-in: signed out, a page of its own that explains it and hands out the team's seats
route("/app/start", () => { main = null; renderStart(root); });
route("/app/alive/webhooks", () => (session.key && state.me ? guard((m) => renderWebhooks(m, { inApp: true })) : (main = null, renderWebhooks(root))));
route("/app/story/:id", (p) => guard((m) => (p.id === "latest" || /^\d+$/.test(p.id) ? renderStory(m, p.id) : notFound(m, "That order address isn't valid."))));
route("/app/alive", (p, q) => (session.key && state.me ? guard((m) => renderAlive(m, { inApp: true, q })) : (main = null, renderAlive(root, { q }))));
route("/app/api", (p, q) => guard((m) => renderPlayground(m, q)));
route("/app/finance", (p, q) => guard((m) => renderFinance(m, q)));
route("/app/bank", (p, q) => guard((m) => renderBank(m, q)));
route("/app/website", (p, q) => guard((m) => renderWebsite(m, q)));
route("/app/website/pages/:id", (p) => guard((m) => (/^\d+$/.test(p.id) ? renderPageEditor(m, Number(p.id)) : notFound(m, "That page address isn't valid."))));
route("/app/website/posts/:id", (p) => guard((m) => (/^\d+$/.test(p.id) ? renderPostEditor(m, Number(p.id)) : notFound(m, "That post address isn't valid."))));
route("/app/bank/callback", (p, q) => guard((m) => renderBankCallback(m, q)));
route("/app/help", () => guard((m) => renderHelp(m, "start")));
route("/app/help/:slug", (p) => guard((m) => renderHelp(m, /^[a-z0-9-]+$/.test(p.slug) ? p.slug : "start")));
route("/app/schema", (p, q) => guard((m) => renderSchema(m, q)));
route("/app/assistant", () => guard((m) => renderAssistant(m)));
route("/app/ai-usage", (p, q) => guard((m) => renderAssistantUsage(m, q)));
route("/app/insights", (p, q) => guard((m) => renderInsights(m, q)));
route("/app/insights/boards/:id", (p, q) => guard((m) => (/^\d+$/.test(p.id) ? renderInsightBoard(m, Number(p.id), q) : notFound(m, "That board address isn't valid."))));
route("/app/insights/questions/:id", (p, q) => guard((m) => (/^\d+$/.test(p.id) ? renderInsightQuestion(m, Number(p.id), q) : notFound(m, "That question address isn't valid."))));
route("/app/users", () => guard((m) => renderUsers(m)));
route("/app/work", () => guard((m) => renderWork(m)));
route("/app/floor", (p, q) => guard((m) => renderFloor(m, q)));
route("/app/pos", () => guard((m) => renderPos(m)));
route("/app/pos/till", (p, q) => guard((m) => renderTill(m, q)));
route("/app/inventory", (p, q) => guard((m) => renderInventory(m, q)));
route("/app/extensions", () => guard((m) => renderExtensions(m)));
route("/app/domains", () => guard((m) => renderDomains(m)));
route("/app/workflows", (p, q) => guard((m) => renderWorkflows(m, q)));
route("/app/workflows/new", (p, q) => guard((m) => renderWorkflowEditor(m, null, q)));
route("/app/workflows/:id", (p, q) => guard((m) => (/^\d+$/.test(p.id) ? renderWorkflowEditor(m, Number(p.id), q) : notFound(m, "That workflow address isn't valid."))));
route("/app/workflows/:id/runs", (p) => guard((m) => (/^\d+$/.test(p.id) ? renderWorkflowRuns(m, Number(p.id)) : notFound(m, "That workflow address isn't valid."))));
route("/app/r/:schema/:plural", (p, q) => guard((m) => {
  const res = resourceOf(p.schema, p.plural);
  return res ? renderList(m, res, q) : notFound(m, `There is no resource /${p.schema}/${p.plural}.`);
}));
route("/app/r/:schema/:plural/:id", (p) => guard((m) => {
  const res = resourceOf(p.schema, p.plural);
  if (!res || !/^\d+$/.test(p.id)) return notFound(m, "That record address isn't valid.");
  return renderRecord(m, res, Number(p.id));
}));

async function afterSignIn() {
  try {
    await Promise.all([loadSpec(), loadMe()]);
  } catch (e) {
    session.clear();
    state.me = null;
    renderSignIn(root, { onSignedIn: afterSignIn, reason: e.status === 401 ? "Your session has expired. Sign in again." : `Could not start: ${e.detail || e.message}` });
    return;
  }
  main = null;
  let next = pendingPath || (location.pathname.startsWith("/app/signin") || location.pathname.startsWith("/app/setup") || location.pathname === "/" ? "/app/" : location.pathname + location.search);
  pendingPath = null;
  const tour = pendingTour;
  pendingTour = null;
  let facts = {};
  if (tour) ({ path: next, facts } = await resolveTour(tour, next));
  if (!started) { started = true; history.replaceState({}, "", next); startRouter(); }
  else navigate(next, { replace: true });
  if (tour) showTour(tour, facts);
}

/** "Switch seat": another of the visitor's users, on the same company. */
async function switchSeat(u) {
  stopNotifier();
  closeTour();
  await signOutSession();
  state.me = null;
  main = null;
  try {
    await signIn(u.key);
  } catch (e) {
    toast(e.detail || e.message, { kind: "error" });
    return navigate("/app/signin");
  }
  toast(`Now signed in as ${u.name || u.login}`, { kind: "info" });
  await afterSignIn();
}

function signOut() {
  stopNotifier();
  closeTour();
  signOutSession();
  state.me = null;
  main = null;
  toast("Signed out", { kind: "info" });
  navigate("/app/signin");
}

window.addEventListener("auth:lost", () => {
  if (!state.me) return;
  stopNotifier();
  if (state.me.alive) {   // a helper's half hour is over, or the living company was reborn and its seats went with it
    const guest = state.me.guest;
    session.clear(); state.me = null; main = null;
    return navigate(guest ? "/app/alive?ended=1" : "/app/alive?reborn=1");
  }
  session.clear();
  state.me = null;
  main = null;
  history.pushState({}, "", "/app/signin");
  renderSignIn(root, { onSignedIn: afterSignIn, reason: "Your session ended. Sign in again to continue." });
});

window.addEventListener("unhandledrejection", (e) => {
  const err = e.reason;
  if (err?.name === "AbortError" || err?.status === 401) { e.preventDefault(); return; }
});

installShortcuts();

(async function boot() {
  // a "sign in as" link from the landing page replaces whoever is signed in in this tab
  if (location.pathname.startsWith("/app/signin") && new URLSearchParams(location.search).has("as")) session.clear();
  if (session.key) {
    clear(root).append(h("div", { class: "min-h-screen grid place-items-center" }, h("div", { class: "animate-pulse" }, logo(40))));
    return afterSignIn();
  }
  started = true;
  startRouter();
})();
