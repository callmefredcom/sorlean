// The landing page's scenarios (/#try): /app/signin?as=<login>&tour=<name>&next=<path>. After signing in, the tour
// opens the screen its card describes (resolved through the API with the person's rights, `next` when that fails)
// and pins a guide beside it: what the visitor is looking at, and what to try. On the read-only public showroom,
// scenarios that change data land on a screen that shows the result instead, and say so.
import { get } from "../api.js";
import { state, isShowroom } from "../state.js";
import { h, icon } from "../ui.js";
import { openPalette } from "./palette.js";
import { stageQuestion } from "./assistant.js";

const QUESTION = "Which customers owe us the most?";
const OWN_COMPANY = "Create your own company (the button at the top) to try it: it takes a few seconds and is yours for 24 hours.";

const total = async (path, filter) => (await get(path, { fields: "id", limit: 1, count: "true", filter })).total;
const first = async (path, query) => (await get(path, { limit: 1, ...query })).data?.[0] || null;
const mine = () => ({ owner_id: { eq: state.me.user.id } });
const globex = () => first("/core/parties", { q: "Globex Corporation", fields: "id,name", filter: { kind: { eq: "company" } } });

/** The tour's own link: sign in as that person and open that scenario. */
export const tourHref = (name) => `/app/signin?as=${TOURS[name].as}&tour=${name}&next=${encodeURIComponent(TOURS[name].next)}`;

/**
 * name -> {as, next, kicker, title, see(facts), steps(facts), links, resolve(): {path, ...facts}, before(), after()}.
 * `next` is the landing page's link target, kept as the fallback; resolve() may pick a more precise screen.
 */
export const TOURS = {
  rls: {
    as: "sam", next: "/app/r/sales/sales_orders", kicker: "Row-level security", title: "A salesperson sees their own business",
    resolve: async () => ({ n: await total("/sales/sales_orders") }),
    see: (f) => `You are Sam Claes, salesperson. This list holds ${f.n ?? "only the"} orders Sam may see: their own and the unassigned ones. The rest exist, but a PostgreSQL policy filters them out before they leave the database.`,
    steps: () => ["Look at the count next to the title.", "Compare as Maria: the same screen and the same query, a different answer."],
    links: [["Compare as Maria", "rls-maria"]],
  },
  "rls-maria": {
    as: "maria", next: "/app/r/sales/sales_orders", kicker: "Row-level security", title: "Same table, same query, more rows",
    resolve: async () => ({ n: await total("/sales/sales_orders") }),
    see: (f) => `You are Maria Janssens, sales manager. The same screen returns ${f.n ?? "every one of the"} orders: Northwind's and its French and UK subsidiaries'. Nothing in this client decides that; the policy in the database does.`,
    steps: () => ["Open any order: Maria may read and change every one of them."],
    links: [["Back to Sam", "rls"]],
  },
  confirm: {
    as: "sam", next: "/app/r/sales/sales_orders", kicker: "Actions and state machines", title: "One action, three domains",
    resolve: async () => {
      if (isShowroom()) {   // Confirm is switched off here: show a quotation Sam already confirmed, from quote to payment
        const o = await first("/sales/sales_orders", { fields: "id,name", order: "-id", filter: { state: { eq: "confirmed" }, ...mine() } });
        return o && { path: `/app/story/${o.id}`, name: o.name };
      }
      const o = await first("/sales/sales_orders", { fields: "id,name", order: "id", filter: { state: { in: ["draft", "sent"] }, ...mine() } });
      return o && { path: `/app/r/sales/sales_orders/${o.id}`, name: o.name };
    },
    see: (f) => isShowroom()
      ? `This showroom is read-only, so the Confirm button is switched off. Here is ${f.name || "an order"}, a quotation Sam confirmed: its story shows what that one action did: the order confirmed in sales, and its delivery created and reserved in the warehouse on Sam's behalf.`
      : `This is ${f.name || "one of Sam's quotations"}, a quotation of Sam Claes, salesperson.`,
    steps: () => isShowroom()
      ? ["Read its story: who did what, and how long each stage took.", OWN_COMPANY]
      : ["Press Confirm at the top. The order is confirmed and its delivery is created and reserved in the warehouse, though Sam has no right to create deliveries: the action checked Sam's right to the order, then acted on their behalf.",
        "Try to change the State field by hand: it is locked, and the database names the action to use."],
  },
  private: {
    as: "hana", next: "/app/r/hr/contracts", kicker: "Private records", title: "A note is as private as its record",
    resolve: async () => {
      const [n, note] = await Promise.all([total("/hr/contracts"), first("/comms/messages", { fields: "entity_id", order: "id", filter: { entity: { eq: "hr.contract" } } })]);
      return { n, path: note ? `/app/r/hr/contracts/${note.entity_id}` : undefined };
    },
    see: (f) => `You are Hana Wouters, HR officer. You may read all ${f.n ?? ""} employment contracts and the notes on them. This contract carries a salary-review note: it is in the Messages tab on the right.`,
    steps: () => ["Compare as Sam: every note lives in the same messages table, yet Sam reads only the notes on their own contracts."],
    links: [["Compare as Sam", "private-sam"]],
  },
  "private-sam": {
    as: "sam", next: "/app/r/hr/contracts", kicker: "Private records", title: "Only their own contract history",
    resolve: async () => ({ n: await total("/hr/contracts") }),
    see: (f) => `You are Sam Claes. The same Contracts screen holds ${f.n ?? "only Sam's"} contracts: Sam's own contract history. Notes, files, tags and history follow the visibility of the record they belong to.`,
    steps: () => ["Open a contract: its notes are there, and no one else's."],
    links: [["Back to Hana", "private"]],
  },
  portal: {
    as: "globex", next: "/app/r/sales/sales_orders", kicker: "Column privileges", title: "Customers see their documents, not your costs",
    resolve: async () => ({ n: await total("/sales/sales_orders") }),
    see: (f) => `You are Margaret Holt, a customer contact at Globex, signed in to the customer portal. You see Globex's ${f.n ?? ""} orders and nothing else of the business.`,
    steps: () => ["Open an order: no unit costs on its lines, no names of the staff behind it. Those columns are not granted to Margaret's database role, so not even a hand-written query could read them.",
      "Look at the menu: there are no Leads."],
  },
  agent: {
    as: "robo", next: "/app/r/sales/sales_orders", kicker: "AI agents", title: "An agent that can look but not touch",
    resolve: async () => {
      const n = await total("/sales/sales_orders");
      if (isShowroom()) return { n };
      const o = await first("/sales/sales_orders", { fields: "id,name", order: "id", filter: { state: { in: ["draft", "sent"] } } });
      return { n, path: o ? `/app/r/sales/sales_orders/${o.id}` : undefined, name: o?.name };
    },
    see: (f) => `You are Robo Assistant, a read-only AI agent. It reads every order, invoice and stock record across the three companies: ${f.n ?? "all the"} orders.` +
      (f.name ? ` This is ${f.name}, a quotation still waiting for confirmation.` : ""),
    steps: () => [isShowroom() ? "Nobody can press an action in this read-only showroom. In a company of your own, any action Robo attempts, such as Confirm or Post, is refused by the database."
      : "Press Confirm: the database refuses it. Robo may read, not act.",
      "Open Employment contracts below: the list is empty. Private records stay private even for a reader of everything."],
    links: [["Open Employment contracts", "/app/r/hr/contracts"]],
  },
  schema: {
    as: "robo", next: "/app/schema", kicker: "Introspection", title: "Read the schema itself",
    resolve: async () => ({ path: "/app/schema?t=sales.sales_order" }),
    see: () => "The schema explorer, open on sales orders: their columns, relations and the row-security predicates that decided what Sam and Maria saw. All of it comes from what the server already serves, the OpenAPI description and the readable core tables; the client ships no schema knowledge of its own.",
    steps: () => ["Pick another table on the left, or follow a relation.", "Read a policy: it is the SQL the database runs, not a description of it."],
  },
  assistant: {
    as: "maria", next: "/app/assistant", kicker: "AI assistant", title: "Ask the database",
    before: () => stageQuestion(QUESTION),
    see: () => `You are Maria Janssens, sales manager. The assistant is answering “${QUESTION}”: it writes the SQL, runs it read-only with Maria's permissions and charts the answer. The SQL stays visible on the card.`,
    steps: () => ["Ask the same question as Sam: row-level security holds for AI-written queries too, so the numbers shrink.",
      isShowroom() ? "In a company of your own, drop a receipt on the chat: it drafts the expense through the same REST API." : "Drop a receipt on the chat: it drafts the expense through the same REST API."],
    links: [["Ask as Sam", "assistant-sam"]],
  },
  "assistant-sam": {
    as: "sam", next: "/app/assistant", kicker: "AI assistant", title: "Same question, Sam's rows",
    before: () => stageQuestion(QUESTION),
    see: () => `You are Sam Claes, salesperson. The assistant is answering “${QUESTION}” again, with Sam's permissions: the query only reaches the rows Sam may see, so the answer is smaller than Maria's.`,
    steps: () => ["Open the SQL on the card: it is the same kind of query. The difference is the policy, not the prompt."],
    links: [["Back to Maria", "assistant"]],
  },
  companies: {
    as: "admin", next: "/app/r/accounting/journal_entries", kicker: "Multi-company, multi-currency", title: "Three companies, three sets of books",
    after: () => spotlight(() => document.querySelector('[aria-label="Switch company"]')),
    see: () => "You are Olivia Peeters, administrator, looking at the journal entries of all three companies at once: Northwind Trading in Belgium, Northwind France SAS and Northwind Trading UK Ltd.",
    steps: () => ["Open the company switcher in the top bar (highlighted) and keep only Northwind Trading UK Ltd: its books are kept in pounds.",
      "Open an entry: each company has its own national chart of accounts, VAT rates and tax regimes."],
  },
  search: {
    as: "maria", next: "/app/", kicker: "Full-text search", title: "Search the way people type",
    after: async () => { await waitFor(() => document.getElementById("sidebar")); openPalette("chloe"); },
    see: () => "Search is open with “chloe” typed, no accent: Chloé Petit comes up as a contact and as an employee.",
    steps: () => ["Search ignores accents, matches the start of words, and covers contacts, products, leads, orders, invoices, projects, tasks and employees, each filtered by what you may see.",
      "Press ⌘ K or Ctrl K anywhere to search again."],
  },
  trash: {
    as: "maria", next: "/app/r/core/parties", kicker: "Trash", title: "Delete without fear",
    resolve: async () => ({ path: "/app/r/core/parties?trash=only", n: (await get("/core/parties", { fields: "id", limit: 1, count: "true", trash: "only" })).total }),
    see: (f) => `This is the Trash view of contacts: ${f.n ?? "the"} deleted contacts, each with its messages and attachments kept until the trash is purged. A contact can only be deleted for good from here.`,
    steps: () => isShowroom()
      ? ["Restoring and deleting are switched off in this read-only showroom. In a company of your own, delete a contact and the toast offers Undo; Restore brings it back from here.", OWN_COMPANY]
      : ["Press Restore on one: it is back among the contacts.", "Delete a contact from Contacts: the toast offers Undo."],
  },
  history: {
    as: "maria", next: "/app/r/core/parties", kicker: "Audit and validation", title: "History you didn't have to write",
    resolve: async () => { const p = await globex(); return p && { path: `/app/r/core/parties/${p.id}` }; },
    after: async () => { const tab = await waitFor(() => document.getElementById("tab-history")); tab?.click(); spotlight(() => tab); },
    see: () => "This is Globex Corporation with its History tab open: who changed which field, from what to what, written by the database itself. Secrets such as PINs never enter it.",
    steps: () => isShowroom()
      ? ["Editing is switched off in this read-only showroom. In a company of your own, change the e-mail and save: the change appears here at once. Type an address without a domain and the database refuses it, naming the field.", OWN_COMPANY]
      : ["Change the e-mail and save: the change appears here at once.", "Type an address without a domain: the database refuses it and names the field."],
  },
  custom: {
    as: "maria", next: "/app/r/core/parties", kicker: "Extensibility", title: "Custom fields the database checks",
    resolve: async () => { const p = await globex(); return p && { path: `/app/r/core/parties/${p.id}` }; },
    after: () => spotlight(() => [...document.querySelectorAll("main h2")].find((x) => x.textContent.startsWith("Custom fields"))?.closest("section"), { scroll: true }),
    see: () => "These are Globex Corporation's custom fields (highlighted): Customer tier, LinkedIn and Onboarded on. They are rows in a table rather than code, show up as typed inputs and are type-checked by the database.",
    steps: () => ["Customer tier offers only its declared choices and Onboarded on takes only a date. The database holds the same rule, so a wrong value sent through the API is refused too.",
      "A custom field that becomes important can be promoted to a real column while the system keeps running."],
  },
};

/** The screen a tour opens: its resolved path, or `fallback`, plus the facts its text quotes. Never throws. */
export async function resolveTour(name, fallback) {
  const t = TOURS[name];
  t.before?.();
  let facts = {};
  try { facts = (await t.resolve?.()) || {}; } catch { /* not visible to this person: the landing page's link, plain */ }
  return { path: facts.path || fallback || t.next, facts };
}

// ------------------------------------------------------------------ the guide
let current = null;

export function closeTour() {
  current?.remove();
  current = null;
}

/** Pin the guide for a tour, bottom left (toasts and the assistant stay bottom right), until dismissed. */
export function showTour(name, facts = {}) {
  closeTour();
  const t = TOURS[name];
  const steps = t.steps(facts);
  const full = h("div", { class: "p-4" },
    h("div", { class: "flex items-start gap-2" },
      h("div", { class: "flex-1 min-w-0" },
        h("p", { class: "text-2xs uppercase tracking-wide font-semibold text-accent" }, t.kicker),
        h("h2", { class: "mt-0.5 text-sm font-semibold text-ink" }, t.title)),
      h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Minimise the guide", title: "Minimise", onclick: () => fold(true) }, icon("minus", "w-3.5 h-3.5")),
      h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm -mr-1", "aria-label": "Close the guide", title: "Close", onclick: closeTour }, icon("x", "w-3.5 h-3.5"))),
    h("p", { class: "mt-2 text-sm text-ink-2 leading-6" }, t.see(facts)),
    steps.length ? h("div", { class: "mt-3" },
      h("p", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "Try this"),
      h("ol", { class: "mt-1 space-y-1.5 text-sm text-ink-2 leading-6 list-decimal pl-5" }, steps.map((s) => h("li", {}, s)))) : null,
    h("div", { class: "mt-3 flex flex-wrap items-center gap-2" },
      (t.links || []).map(([label, to]) => h("a", { class: "btn btn-sm btn-primary", href: to.startsWith("/") ? to : tourHref(to) }, label, " →")),
      h("a", { class: "btn btn-sm btn-ghost", href: "/#try" }, "All scenarios")));
  const pill = h("button", { type: "button", class: "btn btn-sm shadow-pop", hidden: true, onclick: () => fold(false), "aria-label": `Show the guide: ${t.title}` },
    icon("info", "w-3.5 h-3.5 text-accent"), h("span", { class: "max-w-[60vw] truncate" }, t.title));
  const card = h("div", { class: "card shadow-pop overflow-y-auto scroll-thin max-h-[60vh] animate-slide-in" }, full);
  const el = h("aside", { id: "tour-guide", class: "fixed z-[65] bottom-4 left-4 right-20 sm:right-auto sm:w-[400px] lg:left-[17rem] flex flex-col items-start", "aria-label": "Scenario guide" }, card, pill);
  function fold(on) {
    card.hidden = on;
    pill.hidden = !on;
    (on ? pill : full.querySelector("button")).focus();
  }
  document.body.append(el);
  current = el;
  Promise.resolve(t.after?.()).catch(() => {});
}

/** Resolve with the element find() returns once it is in the page (null after a few seconds). */
function waitFor(find, ms = 8000) {
  return new Promise((resolve) => {
    const t0 = Date.now();
    (function poll() {
      const el = find();
      if (el || Date.now() - t0 > ms) return resolve(el || null);
      setTimeout(poll, 100);
    })();
  });
}

/** Ring an element for a few seconds, so the guide can say "highlighted". */
async function spotlight(find, { scroll = false } = {}) {
  const el = await waitFor(find);
  if (!el) return;
  if (scroll) el.scrollIntoView({ behavior: "smooth", block: "center" });
  const prev = el.style.boxShadow;
  el.style.transition = "box-shadow .3s";
  el.style.boxShadow = "0 0 0 3px rgb(var(--accent) / .55)";
  setTimeout(() => { el.style.boxShadow = prev; }, 6000);
}
