// Finance (/app/finance): the accountant's reports in one place — statutory statements with comparatives, the VAT
// return, aged balances, the asset register, budget against actuals and the group consolidation. Every figure comes
// from a read-only accounting action, run with the signed-in person's rights.
import { get, action, session } from "../api.js";
import { state, canRead, permission } from "../state.js";
import { h, icon, clear, fill, toast, emptyState, forbiddenState, fmtNumber, fmtDate, confirmDialog, reportError } from "../ui.js";
import { setQuery } from "../router.js";
import { problemBox } from "../forms.js";

const TABS = [
  { key: "statements", label: "Statements", icon: "columns" },
  { key: "vat", label: "VAT return", icon: "receipt" },
  { key: "aging", label: "Aged balances", icon: "clock" },
  { key: "assets", label: "Asset register", icon: "box" },
  { key: "budget", label: "Budget vs actual", icon: "target" },
  { key: "group", label: "Consolidation", icon: "building" },
];
const iso = (d) => d.toISOString().slice(0, 10);
const yearBounds = (y) => [`${y}-01-01`, `${y}-12-31`];
const quarterBounds = (d) => { const q = Math.floor(d.getMonth() / 3); const s = new Date(Date.UTC(d.getFullYear(), q * 3, 1)); const e = new Date(Date.UTC(d.getFullYear(), q * 3 + 3, 0)); return [iso(s), iso(e)]; };
const money = (v) => (v === null || v === undefined || v === "" ? "" : Number(v).toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 }));
const neg = (v) => Number(v) < 0 ? " text-rose-600 dark:text-rose-400" : "";

export async function renderFinance(main, query = {}) {
  document.title = "Finance — Sorlean";
  if (!canRead("accounting")) { clear(main).append(forbiddenState("the finance reports (read access to accounting is needed)")); return; }
  let tab = TABS.some((t) => t.key === query.tab) ? query.tab : "statements";
  const companies = state.companies || [];
  let companyId = Number(query.company) || session.companies?.[0] || state.me?.user?.company_id || companies[0]?.id;
  let currency = "";

  const companySel = h("select", { class: "input h-8 text-sm w-auto", "aria-label": "Company" },
    companies.map((c) => h("option", { value: c.id, selected: c.id === companyId }, c.name)));
  companySel.addEventListener("change", () => { companyId = Number(companySel.value); setQuery({ tab, company: companyId }); loadCurrency().then(draw); });
  const tabsEl = h("nav", { class: "flex flex-wrap gap-1.5", "aria-label": "Finance reports" });
  const body = h("div", { class: "min-h-[300px]" });
  clear(main).append(h("div", { class: "px-4 sm:px-6 py-5 space-y-4 animate-fade-in max-w-[1400px]" },
    h("div", { class: "flex flex-wrap items-center gap-3" },
      h("div", { class: "flex-1 min-w-0" },
        h("h1", { class: "text-lg font-semibold tracking-tight flex items-center gap-2" }, icon("pulse", "w-5 h-5 text-accent"), "Finance"),
        h("p", { class: "text-sm text-ink-3 mt-0.5" }, "Statements, VAT, aging, assets, budgets and the group view — computed live from the ledger. ",
          h("a", { href: "/app/help/accounting", class: "text-accent hover:underline" }, "How it works"))),
      companies.length > 1 ? companySel : null),
    tabsEl, body));

  async function loadCurrency() {
    try { const c = await get(`/core/companies/${companyId}`, { fields: "id,currency_id", expand: "currency_id" }); currency = c.currency?.code || ""; }
    catch { currency = ""; }
  }
  function drawTabs() {
    fill(tabsEl, TABS.map((t) => h("button", {
      type: "button", class: "btn btn-sm " + (t.key === tab ? "border-accent/50 bg-accent-soft text-ink" : "text-ink-2"), "aria-pressed": String(t.key === tab),
      onclick: () => { if (t.key === tab) return; tab = t.key; setQuery({ tab, company: companyId }); drawTabs(); draw(); },
    }, icon(t.icon, "w-3.5 h-3.5"), t.label)));
  }
  function draw() {
    clear(body);
    ({ statements, vat, aging, assets, budget, group })[tab](body);
  }

  // ---- shared bits
  const field = (label, ctl) => h("label", { class: "flex flex-col gap-1 text-2xs font-medium text-ink-3" }, label, ctl);
  const dateInput = (v) => h("input", { type: "date", class: "input h-8 text-sm", value: v });
  const runBtn = (label, fn) => h("button", { type: "button", class: "btn btn-primary btn-sm", onclick: fn }, icon("play", "w-3.5 h-3.5"), label);
  const toolbar = (...kids) => h("div", { class: "card p-3 flex flex-wrap items-end gap-3" }, ...kids);
  const loading = () => h("div", { class: "space-y-2 mt-4" }, [1, 2, 3, 4].map(() => h("div", { class: "skeleton h-8" })));
  async function run(out, fn) {
    fill(out, loading());
    try { await fn(); }
    catch (e) { fill(out, h("div", { class: "mt-4" }, problemBox(e))); }
  }
  const table = (head, rows, opts = {}) => h("div", { class: "card overflow-x-auto scroll-thin mt-4" }, h("table", { class: "tbl w-full" },
    opts.caption ? h("caption", { class: "sr-only" }, opts.caption) : null,
    h("thead", {}, h("tr", {}, head.map((c, i) => h("th", { scope: "col", class: i >= (opts.numFrom ?? 1) ? "text-right" : "" }, c)))),
    h("tbody", {}, rows)));
  const num = (v, extra = "") => h("td", { class: "text-right tabular-nums whitespace-nowrap" + neg(v) + extra }, money(v));

  // ---- statements
  function statements(out) {
    const y = new Date().getFullYear();
    const report = h("select", { class: "input h-8 text-sm" }, h("option", { value: "balance_sheet" }, "Balance sheet"), h("option", { value: "profit_loss" }, "Profit and loss"));
    const [f0, t0] = yearBounds(y), [cf, ct] = yearBounds(y - 1);
    const from = dateInput(f0), to = dateInput(t0);
    const cmp = h("input", { type: "checkbox", class: "rounded border-line-strong", checked: true });
    const res = h("div");
    const go = () => run(res, async () => {
      const rows = await action("accounting", "statement", { company_id: companyId, report: report.value, from: from.value, to: to.value,
        ...(cmp.checked ? { compare_from: shiftYear(from.value), compare_to: shiftYear(to.value) } : {}) });
      const lines = (rows || []).filter((r) => r.kind !== "check"), check = (rows || []).find((r) => r.kind === "check");
      fill(res,
        check ? h("p", { class: "mt-4 text-sm flex items-center gap-2 " + (Number(check.amount) === 0 ? "text-emerald-700 dark:text-emerald-300" : "text-rose-700 dark:text-rose-300") },
          icon(Number(check.amount) === 0 ? "check" : "alert", "w-4 h-4"),
          Number(check.amount) === 0 ? (report.value === "balance_sheet" ? "Balanced: assets equal equity and liabilities." : "Every income and expense account is on a line.")
            : `${check.name}: ${money(check.amount)} ${currency} — some accounts are not on this layout.`) : null,
        table(["", `${fmtDate(from.value)} – ${fmtDate(to.value)}`, ...(cmp.checked ? ["Comparative"] : [])],
          lines.map((r) => h("tr", { class: r.kind === "total" ? "bg-subtle/60" : "" },
            h("td", { class: (r.kind === "total" ? "font-semibold text-ink " : "text-ink-2 ") + "whitespace-nowrap", style: `padding-left:${0.75 + (r.level || 0) * 1.1}rem` },
              h("span", { class: "font-mono text-2xs text-ink-3 mr-2" }, r.code), r.name),
            num(r.amount, r.kind === "total" ? " font-semibold" : ""),
            cmp.checked ? num(r.comparative_amount, " text-ink-3") : null)),
          { caption: "Statement", numFrom: 1 }),
        h("p", { class: "text-2xs text-ink-3 mt-2" }, `Amounts in ${currency || "the company currency"}. The balance sheet is cumulative to the end date; the profit and loss covers the period.`));
    });
    out.append(toolbar(field("Statement", report), field("From", from), field("To", to),
      h("label", { class: "flex items-center gap-2 text-sm text-ink-2 h-8" }, cmp, "Compare with the year before"), runBtn("Show", go)), res);
    go();
  }
  const shiftYear = (d) => `${Number(d.slice(0, 4)) - 1}${d.slice(4)}`;

  // ---- VAT return
  function vat(out) {
    const now = new Date(); now.setMonth(now.getMonth() - 3);
    const [qf, qt] = quarterBounds(now);
    const from = dateInput(qf), to = dateInput(qt);
    const res = h("div");
    const canWrite = ["write", "admin"].includes(permission("accounting")?.level);
    const go = () => run(res, async () => {
      const r = await action("accounting", "vat_return", { company_id: companyId, from: from.value, to: to.value });
      const failed = (r.checks || []).filter((c) => !c.passed);
      const prepare = canWrite ? h("button", { type: "button", class: "btn btn-sm", onclick: async () => {
        try { const id = await action("accounting", "vat_filing_prepare", { company_id: companyId, from: from.value, to: to.value }); toast(`Filing #${id} prepared as a draft`, { action: { label: "Open", run: () => { location.href = `/app/r/accounting/vat_filings/${id}`; } } }); }
        catch (e) { fill(res.querySelector("[data-err]") || res, problemBox(e)); }
      } }, icon("checkSquare", "w-3.5 h-3.5"), "Prepare the filing") : null;
      let section = null;
      const rows = [];
      for (const b of r.boxes || []) {
        if (b.section && b.section !== section) { section = b.section; rows.push(h("tr", {}, h("td", { colspan: "3", class: "pt-4 pb-1 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, section))); }
        rows.push(h("tr", { class: b.kind === "total" || b.source === "formula" ? "bg-subtle/60" : "" },
          h("td", { class: "font-mono text-xs text-ink w-16" }, b.code),
          h("td", { class: "text-ink-2" }, b.label, b.source === "manual" ? h("span", { class: "badge badge-gray ml-2" }, "manual") : null),
          num(b.amount, b.source === "formula" ? " font-semibold" : "")));
      }
      fill(res,
        h("div", { class: "mt-4 flex flex-wrap items-center gap-3" },
          h("div", { class: "card px-4 py-3" }, h("p", { class: "text-2xs text-ink-3" }, Number(r.net_due) >= 0 ? "Net VAT due" : "VAT credit"),
            h("p", { class: "text-xl font-semibold tabular-nums" }, `${money(Math.abs(Number(r.net_due || 0)))} ${currency}`)),
          h("span", { class: "badge " + (failed.length ? "badge-amber" : "badge-green") }, failed.length ? `${failed.length} check${failed.length > 1 ? "s" : ""} to review` : "All checks pass"),
          r.period ? h("span", { class: "text-sm text-ink-3" }, r.period) : null,
          h("span", { class: "flex-1" }), prepare,
          h("a", { href: "/app/r/accounting/vat_filings", class: "btn btn-sm" }, "Filings")),
        h("div", { "data-err": "" }),
        failed.length ? h("ul", { class: "mt-3 space-y-1 text-sm text-amber-800 dark:text-amber-200" }, failed.map((c) => h("li", { class: "flex gap-2" }, icon("alert", "w-4 h-4 mt-0.5 shrink-0"), c.message || c.label || c.code))) : null,
        table(["Box", "Description", "Amount"], rows, { caption: "VAT return boxes", numFrom: 2 }));
    });
    out.append(toolbar(field("From", from), field("To", to), runBtn("Compute", go),
      h("p", { class: "text-2xs text-ink-3 basis-full" }, "The return of the company's country, box by box. Preparing the filing freezes these amounts; submitting it locks the period's VAT.")), res);
    go();
  }

  // ---- aged balances
  function aging(out) {
    const kind = h("select", { class: "input h-8 text-sm" }, h("option", { value: "receivable" }, "Receivables (customers)"), h("option", { value: "payable" }, "Payables (vendors)"));
    const asOf = dateInput(iso(new Date()));
    const res = h("div");
    const go = () => run(res, async () => {
      const rows = (await action("accounting", "aged_balance", { company_id: companyId, kind: kind.value, as_of: asOf.value })) || [];
      const tot = (k) => rows.reduce((s, r) => s + Number(r[k] || 0), 0);
      const cols = ["not_due", "days_1_30", "days_31_60", "days_61_90", "older", "total"];
      fill(res, rows.length ? table(["Party", "Not due", "1–30 days", "31–60", "61–90", "Older", "Total"],
        [...rows.map((r) => h("tr", {},
          h("td", {}, h("a", { href: `/app/r/core/parties/${r.party_id}`, class: "hover:underline text-ink" }, r.company_name || `#${r.party_id}`)),
          ...cols.map((k) => num(r[k], k === "total" ? " font-semibold" : k === "older" && Number(r[k]) ? " text-rose-600" : "")))),
          h("tr", { class: "bg-subtle/60 font-semibold" }, h("td", {}, "Total"), ...cols.map((k) => num(tot(k), " font-semibold")))], { caption: "Aged balance" })
        : h("div", { class: "card mt-4" }, emptyState({ icon: "check", title: "Nothing open", message: "No open items on this date." })));
    });
    out.append(toolbar(field("Ledger", kind), field("As of", asOf), runBtn("Show", go)), res);
    go();
  }

  // ---- asset register
  function assets(out) {
    const asOf = dateInput(iso(new Date()));
    const res = h("div");
    const go = () => run(res, async () => {
      const rows = (await action("accounting", "asset_register", { company_id: companyId, as_of: asOf.value })) || [];
      fill(res, rows.length ? table(["Asset", "State", "Acquired", "Gross value", "Accumulated depreciation", "Net book value"],
        rows.map((r) => h("tr", { class: r.level !== "asset" ? "bg-subtle/60 font-semibold" : "" },
          h("td", { class: r.level === "asset" ? "pl-6" : "" }, r.level === "asset" ? h("a", { href: `/app/r/accounting/assets/${r.asset_id}`, class: "hover:underline text-ink" }, r.asset_name) : (r.level === "total" ? "Total" : r.category_name)),
          h("td", { class: "text-ink-3 text-xs" }, r.state || ""), h("td", { class: "text-ink-3 text-xs whitespace-nowrap" }, r.acquired_on ? fmtDate(r.acquired_on) : ""),
          num(r.gross_value), num(r.accumulated_depreciation), num(r.book_value, " font-semibold"))), { caption: "Asset register", numFrom: 3 })
        : h("div", { class: "card mt-4" }, emptyState({ icon: "box", title: "No fixed assets", message: "Create one from a vendor bill line (accounting.asset_from_bill_line) or in Assets." })));
    });
    const canPost = ["write", "admin"].includes(permission("accounting")?.level);
    const postBtn = canPost ? h("button", { type: "button", class: "btn btn-sm", onclick: async () => {
      const ok = await confirmDialog({ title: "Post depreciation now?",
        message: `Every depreciation line due on or before ${fmtDate(asOf.value)} is posted as a journal entry. Lines already posted are skipped, and a line in a locked period is posted on the first open day.`,
        confirmLabel: "Post depreciation" });
      if (!ok) return;
      postBtn.disabled = true;
      try {
        const n = await action("accounting", "asset_post_depreciation", { company_id: companyId, up_to: asOf.value });
        toast(n ? `${n} depreciation line${n === 1 ? "" : "s"} posted` : "Nothing was due: depreciation is up to date");
        go();
      } catch (e) { reportError(e, "Could not post depreciation"); }
      finally { postBtn.disabled = false; }
    } }, icon("bolt", "w-3.5 h-3.5"), "Post depreciation now") : null;
    out.append(toolbar(field("As of", asOf), runBtn("Show", go), postBtn, h("a", { href: "/app/r/accounting/assets", class: "btn btn-sm" }, "All assets"),
      h("p", { class: "text-2xs text-ink-3 basis-full" }, "Depreciation also posts by itself every month. Posting now catches up to the date above.")), res);
    go();
  }

  // ---- budget vs actual
  function budget(out) {
    const sel = h("select", { class: "input h-8 text-sm min-w-[220px]" });
    const asOf = dateInput(iso(new Date()));
    const res = h("div");
    const go = () => run(res, async () => {
      if (!sel.value) { fill(res, h("div", { class: "card mt-4" }, emptyState({ icon: "target", title: "No budget yet", message: "Create one under Budgets, add monthly lines and approve it." }))); return; }
      const rows = (await action("accounting", "budget_vs_actual", { budget_id: Number(sel.value), as_of: asOf.value })) || [];
      const byLabel = new Map();
      for (const r of rows) { const k = r.label; const a = byLabel.get(k) || { label: k, budget: 0, actual: 0, committed: 0 }; a.budget += Number(r.budget || 0); a.actual += Number(r.actual || 0); a.committed += Number(r.committed || 0); byLabel.set(k, a); }
      const lines = [...byLabel.values()];
      fill(res, table(["Line", "Budget", "Actual", "Variance", "Used", "Committed"], lines.map((l) => {
        const used = l.budget ? Math.round((100 * l.actual) / l.budget) : null;
        return h("tr", {}, h("td", { class: "text-ink" }, l.label), num(l.budget), num(l.actual), h("td", { class: "text-right tabular-nums whitespace-nowrap text-ink-2" }, (l.actual - l.budget > 0 ? "+" : "") + money(l.actual - l.budget)),
          h("td", { class: "text-right w-40" }, used === null ? "" : h("div", { class: "flex items-center gap-2 justify-end" },
            h("div", { class: "w-20 h-1.5 rounded-full bg-subtle overflow-hidden" }, h("div", { class: "h-full rounded-full " + (used > 100 ? "bg-rose-500" : "bg-accent"), style: `width:${Math.min(100, used)}%` })),
            h("span", { class: "tabular-nums text-xs text-ink-2 w-10" }, `${used}%`))),
          num(l.committed, " text-ink-3"));
      }), { caption: "Budget against actuals" }), h("p", { class: "text-2xs text-ink-3 mt-2" }, "Year to date, summed over months. Committed = confirmed purchase orders not billed yet."));
    });
    out.append(toolbar(field("Budget", sel), field("As of", asOf), runBtn("Compare", go), h("a", { href: "/app/r/accounting/budgets", class: "btn btn-sm" }, "Budgets")), res);
    get("/accounting/budgets", { company_id: companyId, fields: "id,name,state", order: "-id", limit: 50 }).then((r) => {
      fill(sel, (r.data || []).map((b) => h("option", { value: b.id }, `${b.name}${b.state === "draft" ? " (draft)" : ""}`)));
      go();
    }).catch((e) => fill(res, h("div", { class: "mt-4" }, problemBox(e))));
  }

  // ---- consolidation
  function group(out) {
    const y = new Date().getFullYear();
    const [f0, t0] = yearBounds(y);
    const from = dateInput(f0), to = dateInput(t0);
    const elim = h("input", { type: "checkbox", class: "rounded border-line-strong", checked: true });
    const res = h("div");
    const go = () => run(res, async () => {
      const rows = (await action("accounting", "consolidated_trial_balance", { parent_company_id: companyId, from: from.value, to: to.value, eliminate: elim.checked })) || [];
      fill(res, rows.length ? h("div", {}, table(["Account", "Type", "Companies", "Balance", "Eliminated", "Consolidated"],
        rows.map((r) => h("tr", { class: ["CTA", "RETAINED", "IC-DIFF"].includes(r.code) ? "bg-subtle/60" : "" },
          h("td", {}, h("span", { class: "font-mono text-xs text-ink-3 mr-2" }, r.code), r.name),
          h("td", { class: "text-xs text-ink-3" }, r.type || ""), h("td", { class: "text-right tabular-nums text-ink-3" }, fmtNumber(r.companies)),
          num(r.balance), num(r.eliminated, " text-ink-3"), num(r.consolidated, " font-semibold"))), { caption: "Consolidated trial balance", numFrom: 2 }),
        h("p", { class: "text-2xs text-ink-3 mt-2" }, `In ${currency || "the parent's currency"}: assets and liabilities at the closing rate, the period's results at the average rate; CTA is the translation difference.`))
        : h("div", { class: "card mt-4" }, emptyState({ icon: "building", title: "Nothing to consolidate", message: "Pick the parent company of a group." })));
    });
    out.append(toolbar(field("From", from), field("To", to), h("label", { class: "flex items-center gap-2 text-sm text-ink-2 h-8" }, elim, "Eliminate intercompany balances"), runBtn("Consolidate", go),
      h("p", { class: "text-2xs text-ink-3 basis-full" }, "The selected company and every subsidiary below it, translated into its currency, accounts matched by code.")), res);
    go();
  }

  await loadCurrency();
  drawTabs();
  draw();
}
