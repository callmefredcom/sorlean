// Bank reconciliation (/app/bank): statement lines on the left, ranked match suggestions on the right. Every step is a
// schema action — import (accounting.bank_statement_import), suggestions (accounting.bank_match_suggestions), reconcile
// (accounting.statement_line_reconcile / matching_rule_apply), undo (accounting.bank_line_unreconcile), auto-reconcile
// (accounting.bank_auto_reconcile), feeds (/accounting/bank_feeds/{id}/sync). The screen only shows and asks.
import { get, post, action } from "../api.js";
import { state, canRead, permission } from "../state.js";
import { spec, labelOf } from "../spec.js";
import { h, icon, clear, fill, toast, emptyState, forbiddenState, fmtDate, confirmDialog, reportError, modal, copyButton } from "../ui.js";
import { setQuery, navigate } from "../router.js";
import { problemBox } from "../forms.js";
import { fkPicker, jsonView } from "../fields.js";

const FEED_KEY = "sorlean.bankfeed.pending";
const SETUP_GUIDE = "/app/help/accounting-bank#set-up-bank-feeds";
/** 12 bare digits are a Belgian structured communication: show it the way it is printed on the invoice. */
const refText = (r) => (/^\d{12}$/.test(r || "") ? `+++${r.slice(0, 3)}/${r.slice(3, 7)}/${r.slice(7)}+++` : r || "");
const money = (v) => (v === null || v === undefined ? "" : Number(v).toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 }));
const amountCls = (v) => "tabular-nums font-medium " + (Number(v) < 0 ? "text-rose-600 dark:text-rose-400" : "text-emerald-700 dark:text-emerald-400");

/** Decode an uploaded statement: UTF-8 when valid, else Windows-1252 (CODA and many CSV exports are not UTF-8). */
async function readText(file) {
  const buf = await file.arrayBuffer();
  try { return new TextDecoder("utf-8", { fatal: true }).decode(buf); }
  catch { return new TextDecoder("windows-1252").decode(buf); }
}

export async function renderBank(main, query = {}) {
  document.title = "Bank reconciliation — Sorlean";
  if (!canRead("accounting")) { clear(main).append(forbiddenState("bank reconciliation (read access to accounting is needed)")); return; }
  const canWrite = ["write", "admin"].includes(permission("accounting")?.level);
  const hasFeeds = !!spec.resources.get("accounting/bank_feeds");
  let journals = [], journalId = Number(query.journal) || null, scope = query.show === "all" ? "all" : "open";
  let lines = [], selected = null, currency = "";

  const journalSel = h("select", { class: "input h-8 text-sm w-auto min-w-[220px]", "aria-label": "Bank account" });
  const fileInput = h("input", { type: "file", accept: ".xml,.cod,.coda,.txt,.sta,.mt940,.ofx,.qfx,.csv,.json", hidden: true });
  const importBtn = h("button", { type: "button", class: "btn btn-sm", onclick: () => fileInput.click() }, icon("upload", "w-3.5 h-3.5"), "Import statement");
  const autoBtn = h("button", { type: "button", class: "btn btn-primary btn-sm", onclick: autoReconcile }, icon("sparkles", "w-3.5 h-3.5"), "Auto-reconcile");
  const feedSlot = h("div", { class: "flex items-center gap-2" });
  const statSlot = h("div", { class: "flex flex-wrap items-center gap-2 text-xs" });
  const chips = h("div", { class: "flex items-center gap-1.5" });
  const listEl = h("div", { class: "divide-y divide-line", role: "listbox", "aria-label": "Statement lines", tabindex: "0" });
  const detail = h("div", { class: "min-w-0" });

  clear(main).append(h("div", { class: "px-4 sm:px-6 py-5 space-y-4 animate-fade-in max-w-[1500px]" },
    h("div", { class: "flex flex-wrap items-center gap-3" },
      h("div", { class: "flex-1 min-w-0" },
        h("h1", { class: "text-lg font-semibold tracking-tight flex items-center gap-2" }, icon("bank", "w-5 h-5 text-accent"), "Bank reconciliation"),
        h("p", { class: "text-sm text-ink-3 mt-0.5" }, "Import statements, review the suggested matches, reconcile. ",
          h("a", { href: "/app/help/accounting-bank", class: "text-accent hover:underline" }, "How it works"))),
      journalSel, canWrite ? importBtn : null, canWrite ? autoBtn : null, fileInput),
    h("div", { class: "flex flex-wrap items-center gap-3" }, chips, h("span", { class: "flex-1" }), statSlot, hasFeeds ? feedSlot : null),
    h("div", { class: "grid grid-cols-1 lg:grid-cols-[minmax(0,5fr)_minmax(0,7fr)] gap-4 items-start" },
      h("section", { class: "card overflow-hidden" }, h("div", { class: "max-h-[calc(100vh-17rem)] overflow-y-auto scroll-thin" }, listEl)),
      detail)));

  journalSel.addEventListener("change", () => { journalId = Number(journalSel.value); selected = null; setQuery({ journal: journalId, show: scope === "all" ? "all" : undefined }); loadAll(); });
  fileInput.addEventListener("change", () => { const f = fileInput.files?.[0]; fileInput.value = ""; if (f) importFile(f); });
  listEl.addEventListener("keydown", (e) => {
    if (!["ArrowDown", "ArrowUp"].includes(e.key) || !lines.length) return;
    e.preventDefault();
    const i = Math.max(0, lines.findIndex((l) => l.id === selected));
    const n = lines[Math.min(lines.length - 1, Math.max(0, i + (e.key === "ArrowDown" ? 1 : -1)))];
    select(n.id, true);
  });

  // ---- data
  try {
    journals = (await get("/accounting/journals", { filter: { type: { in: ["bank", "cash"] } }, fields: "id,name,code,type,company_id,currency_id", expand: "currency_id", order: "company_id,code", limit: 100 })).data;
  } catch (e) { fill(detail, problemBox(e)); return; }
  if (!journals.length) { fill(detail, h("div", { class: "card" }, emptyState({ icon: "building", title: "No bank account", message: "Bank and cash journals appear here once a localisation pack is loaded." }))); return; }
  const many = new Set(journals.map((j) => j.company_id)).size > 1;
  const companyName = (id) => (state.companies || []).find((c) => c.id === id)?.name || "";
  fill(journalSel, journals.map((j) => h("option", { value: j.id }, `${j.name} (${j.code})${many ? " · " + companyName(j.company_id) : ""}`)));
  if (!journals.some((j) => j.id === journalId)) journalId = journals[0].id;
  journalSel.value = String(journalId);
  await loadAll();

  async function loadAll() {
    const j = journals.find((x) => x.id === journalId);
    currency = j?.currency?.code || "";
    drawChips();
    fill(listEl, [1, 2, 3, 4, 5].map(() => h("div", { class: "p-3" }, h("div", { class: "skeleton h-8" }))));
    await Promise.all([loadLines(), loadStatements(), hasFeeds ? loadFeeds() : null]);
  }
  async function loadLines() {
    try {
      lines = (await get("/accounting/bank_statement_lines", { journal_id: journalId, ...(scope === "open" ? { is_reconciled: false } : {}),
        order: "-date,-id", limit: 300, expand: "party_id" })).data;
    } catch (e) { fill(listEl, h("div", { class: "p-3" }, problemBox(e))); return; }
    drawList();
    if (!selected || !lines.some((l) => l.id === selected)) selected = lines[0]?.id || null;
    if (selected) select(selected); else fill(detail, h("div", { class: "card" }, emptyState({ icon: "check", title: scope === "open" ? "Everything is reconciled" : "No statement lines yet",
      message: scope === "open" ? "Import the next statement to continue." : "Import a statement (CAMT.053, CODA, MT940, OFX, CSV) to start." })));
  }
  async function loadStatements() {
    if (!spec.resources.get("accounting/bank_statements")) return;
    try {
      const st = (await get("/accounting/bank_statements", { journal_id: journalId, order: "-date,-id", limit: 1 })).data[0];
      fill(statSlot, st ? [
        h("span", { class: "text-ink-3" }, "Last statement"),
        h("a", { href: `/app/r/accounting/bank_statements/${st.id}`, class: "font-medium text-ink hover:underline" }, st.reference || `#${st.id}`),
        h("span", { class: "text-ink-3" }, st.date ? fmtDate(st.date) : ""),
        h("span", { class: "tabular-nums text-ink-2" }, `closing ${money(st.closing_balance)} ${currency}`),
        st.balance_ok === false ? h("span", { class: "badge badge-amber", title: "Opening balance plus the lines does not give the closing balance" }, "Balance mismatch")
          : st.balance_ok ? h("span", { class: "badge badge-green" }, "Balances") : null] : []);
    } catch { clear(statSlot); }
  }
  async function loadFeeds() {
    try {
      const feeds = (await get("/accounting/bank_feeds", { journal_id: journalId, order: "-id", limit: 5 })).data;
      const f = feeds[0];
      fill(feedSlot, f ? [
        h("span", { class: "badge " + (f.state === "active" ? "badge-green" : f.state === "pending" ? "badge-blue" : "badge-amber"), title: f.last_error || "" }, `Bank feed ${f.state}`),
        f.last_sync_at ? h("span", { class: "text-2xs text-ink-3" }, `synced ${fmtDate(f.last_sync_at)}`) : null,
        canWrite && f.state === "pending" ? h("button", { type: "button", class: "btn btn-sm", onclick: () => feedConnect(f) }, icon("external", "w-3.5 h-3.5"), "Give consent") : null,
        canWrite && ["active", "error"].includes(f.state) ? h("button", { type: "button", class: "btn btn-sm", onclick: () => feedSync(f) }, icon("restore", "w-3.5 h-3.5"), "Sync now") : null,
        canWrite && f.state === "expired" ? h("button", { type: "button", class: "btn btn-sm", onclick: () => feedConnect(f) }, icon("external", "w-3.5 h-3.5"), "Renew consent") : null,
        canWrite && f.state !== "revoked" ? h("button", { type: "button", class: "btn btn-ghost btn-sm text-ink-3", onclick: () => feedRevoke(f) }, "Revoke") : null]
        : canWrite ? [h("button", { type: "button", class: "btn btn-sm", onclick: connectDialog }, icon("bank", "w-3.5 h-3.5"), "Connect a bank feed"),
            h("a", { href: SETUP_GUIDE, class: "text-2xs text-ink-3 hover:text-ink hover:underline" }, "Setup guide")] : []);
    } catch { clear(feedSlot); }
  }

  // ---- list
  function drawChips() {
    fill(chips, [["open", "To reconcile"], ["all", "All lines"]].map(([k, l]) => h("button", {
      type: "button", class: "btn btn-sm " + (k === scope ? "border-accent/50 bg-accent-soft text-ink" : "text-ink-2"), "aria-pressed": String(k === scope),
      onclick: () => { if (k === scope) return; scope = k; setQuery({ journal: journalId, show: k === "all" ? "all" : undefined }); drawChips(); loadLines(); },
    }, l)));
  }
  function drawList() {
    fill(listEl, lines.length ? lines.map((l) => h("button", {
      type: "button", role: "option", "data-line": l.id, "aria-selected": String(l.id === selected),
      class: "w-full text-left px-3 py-2.5 flex items-start gap-3 hover:bg-subtle aria-selected:bg-accent-soft/60 focus:outline-none",
      onclick: () => select(l.id),
    },
      h("div", { class: "w-14 shrink-0 text-2xs text-ink-3 pt-0.5 tabular-nums" }, l.date ? fmtDate(l.date) : ""),
      h("div", { class: "flex-1 min-w-0" },
        h("p", { class: "text-sm text-ink truncate" }, l.label || "—"),
        h("p", { class: "text-2xs text-ink-3 truncate" }, l.party?.name || l.company_name || l.account_number || "", l.structured_reference && refText(l.structured_reference) !== l.label ? ` · ${refText(l.structured_reference)}` : "")),
      h("div", { class: "text-right shrink-0" },
        h("p", { class: "text-sm " + amountCls(l.amount) }, money(l.amount)),
        l.is_reconciled ? h("span", { class: "badge badge-green mt-0.5" }, "Reconciled") : null)))
      : h("div", { class: "p-6" }, emptyState({ icon: "check", title: scope === "open" ? "Nothing to reconcile" : "No lines", message: "" })));
  }

  // ---- detail of one line
  async function select(id, focusList = false) {
    selected = id;
    listEl.querySelectorAll("[data-line]").forEach((b) => b.setAttribute("aria-selected", String(Number(b.dataset.line) === id)));
    const btn = listEl.querySelector(`[data-line="${id}"]`);
    btn?.scrollIntoView({ block: "nearest" });
    if (focusList) btn?.focus();
    const l = lines.find((x) => x.id === id);
    if (!l) return;
    const head = h("section", { class: "card p-4" },
      h("div", { class: "flex items-start gap-3" },
        h("div", { class: "flex-1 min-w-0" },
          h("p", { class: "text-2xs text-ink-3" }, `${l.date ? fmtDate(l.date) : ""}${l.statement_ref ? " · statement " + l.statement_ref : ""}`),
          h("p", { class: "font-medium text-ink break-words mt-0.5" }, l.label || "—"),
          h("p", { class: "text-sm text-ink-2 mt-1 break-words" },
            l.party ? h("a", { href: `/app/r/core/parties/${l.party_id}`, class: "hover:underline" }, l.party.name) : (l.company_name || "Unknown counterparty"),
            l.account_number ? h("span", { class: "font-mono text-xs text-ink-3 ml-2" }, l.account_number) : null),
          l.structured_reference ? h("p", { class: "text-xs mt-1" }, h("span", { class: "text-ink-3" }, "Structured reference "), h("span", { class: "font-mono text-ink" }, refText(l.structured_reference))) : null,
          l.details && (typeof l.details === "string" ? l.details.trim() : Object.keys(l.details).length)
            ? h("details", { class: "mt-2 group" }, h("summary", { class: "list-none cursor-pointer text-2xs text-ink-3 hover:text-ink inline-flex items-center gap-1" },
                icon("chevronRight", "w-3 h-3 transition-transform group-open:rotate-90"), "Bank details"),
                h("div", { class: "mt-1.5" }, typeof l.details === "string" ? h("p", { class: "text-xs text-ink-2 break-words" }, l.details) : jsonView(l.details))) : null),
        h("div", { class: "text-right shrink-0" },
          h("p", { class: "text-xl " + amountCls(l.amount) }, money(l.amount)), h("p", { class: "text-2xs text-ink-3" }, currency))));
    if (l.is_reconciled) {
      fill(detail, h("div", { class: "space-y-3" }, head, h("section", { class: "card p-4 flex flex-wrap items-center gap-3" },
        icon("check", "w-4 h-4 text-emerald-500"), h("p", { class: "text-sm text-ink flex-1" }, "Reconciled",
          l.journal_entry_id ? [" with ", h("a", { href: `/app/r/accounting/journal_entries/${l.journal_entry_id}`, class: "text-accent hover:underline" }, `entry #${l.journal_entry_id}`)] : null),
        canWrite ? h("button", { type: "button", class: "btn btn-sm", onclick: () => undo(l) }, icon("restore", "w-3.5 h-3.5"), "Undo the reconciliation") : null)));
      return;
    }
    const suggSlot = h("div", { class: "space-y-2" }, [1, 2].map(() => h("div", { class: "skeleton h-20 rounded-xl" })));
    fill(detail, h("div", { class: "space-y-3" }, head,
      h("h2", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3 px-1" }, "Suggested matches"), suggSlot,
      canWrite ? manualPanel(l) : null));
    try {
      const rows = (await action("accounting", "bank_match_suggestions", { line_id: id, limit: 5 })) || [];
      if (selected !== id) return;
      fill(suggSlot, rows.length ? rows.map((s, i) => suggestionCard(l, s, i === 0))
        : h("div", { class: "card p-4 text-sm text-ink-3" }, "No match found. Pick the open items yourself or book the line to an account below."));
    } catch (e) { fill(suggSlot, problemBox(e)); }
  }

  function suggestionCard(l, s, best) {
    const score = Math.round(Number(s.score) || 0);
    const tone = score >= 90 ? "bg-emerald-500" : score >= 60 ? "bg-amber-500" : "bg-ink-3";
    const kindLabel = { payment: "Registered payment", open_items: s.journal_line_ids?.length > 1 ? `${s.journal_line_ids.length} open items` : "Open item", rule: "Matching rule" }[s.kind] || s.kind;
    const go = h("button", { type: "button", class: "btn btn-sm " + (best ? "btn-primary" : ""), disabled: !canWrite, onclick: () => apply(l, s, go) }, icon("check", "w-3.5 h-3.5"), "Reconcile");
    return h("article", { class: "card p-3.5 " + (best ? "border-accent/40" : "") },
      h("div", { class: "flex items-start gap-3" },
        h("div", { class: "w-12 shrink-0 text-center" },
          h("p", { class: "text-lg font-semibold tabular-nums text-ink" }, String(score)),
          h("div", { class: "h-1 rounded-full bg-subtle overflow-hidden mt-0.5" }, h("div", { class: `h-full ${tone}`, style: `width:${score}%` })),
          h("p", { class: "text-2xs text-ink-3 mt-0.5" }, "score")),
        h("div", { class: "flex-1 min-w-0" },
          h("p", { class: "text-2xs text-ink-3" }, kindLabel),
          h("p", { class: "text-sm font-medium text-ink break-words" },
            s.journal_entry_id ? h("a", { href: `/app/r/accounting/journal_entries/${s.journal_entry_id}`, class: "hover:underline" }, s.label || `Entry #${s.journal_entry_id}`) : (s.label || "—")),
          h("ul", { class: "mt-1 space-y-0.5" }, (s.reasons || []).map((r) => h("li", { class: "text-xs text-ink-2 flex gap-1.5" }, icon("check", "w-3 h-3 mt-0.5 text-emerald-500 shrink-0"), r)))),
        h("div", { class: "text-right shrink-0 space-y-2" },
          s.amount !== null && s.amount !== undefined ? h("p", { class: "text-sm " + amountCls(s.amount) }, money(s.amount)) : null, go)));
  }

  async function apply(l, s, btn) {
    btn.disabled = true;
    try {
      if (s.kind === "rule") await action("accounting", "matching_rule_apply", { line_id: l.id, rule_id: s.rule_id });
      else await action("accounting", "statement_line_reconcile", { line_id: l.id, journal_line_ids: s.journal_line_ids || [] });
      toast("Line reconciled");
      next(l.id);
    } catch (e) { reportError(e, "Could not reconcile"); btn.disabled = false; }
  }

  function next(doneId) {
    const i = lines.findIndex((x) => x.id === doneId);
    const after = lines[i + 1] || lines[i - 1];
    selected = scope === "open" ? (after ? after.id : null) : doneId;
    loadLines();
  }

  async function undo(l) {
    const ok = await confirmDialog({ title: "Undo this reconciliation?", message: "The line goes back to the lines to reconcile. Entries the reconciliation posted are reversed; invoices become open again.", confirmLabel: "Undo" });
    if (!ok) return;
    try { await action("accounting", "bank_line_unreconcile", { line_id: l.id }); toast("Reconciliation undone"); loadLines(); }
    catch (e) { reportError(e, "Could not undo"); }
  }

  // manual: pick open items of a party, or book to an account
  function manualPanel(l) {
    const partyRes = spec.byEntity.get("core.party");
    const partyPick = fkPicker({ name: "party_id", ref: "core.party", nullable: true }, l.party_id || null, { label: l.party ? labelOf(partyRes, l.party) : undefined, onChange: () => loadOpen() });
    const openList = h("div", { class: "mt-2 space-y-1" });
    const chosen = new Set();
    const total = h("span", { class: "text-sm tabular-nums" });
    const reconcileOpen = h("button", { type: "button", class: "btn btn-sm btn-primary", disabled: true, onclick: async () => {
      reconcileOpen.disabled = true;
      try { await action("accounting", "statement_line_reconcile", { line_id: l.id, journal_line_ids: [...chosen] }); toast("Line reconciled"); next(l.id); }
      catch (e) { reportError(e, "Could not reconcile"); reconcileOpen.disabled = false; }
    } }, icon("check", "w-3.5 h-3.5"), "Reconcile selected");
    let open = [];
    async function loadOpen() {
      chosen.clear(); updateTotal();
      const pid = partyPick.get();
      if (!pid) { fill(openList, h("p", { class: "text-xs text-ink-3" }, "Choose the customer or vendor to list their open items.")); return; }
      fill(openList, h("div", { class: "skeleton h-8" }));
      try {
        open = (await get("/accounting/journal_lines", { filter: { and: [{ party_id: { eq: pid } }, { kind: { eq: "payment_term" } }, { balance_due: { ne: 0 } }] },
          fields: "id,name,date,due_on,balance_due,journal_entry_id", expand: "journal_entry_id", order: "due_on,id", limit: 50 })).data;
      } catch (e) { fill(openList, problemBox(e)); return; }
      fill(openList, open.length ? open.map((o) => {
        const box = h("input", { type: "checkbox", class: "rounded border-line-strong", onchange: () => { box.checked ? chosen.add(o.id) : chosen.delete(o.id); updateTotal(); } });
        return h("label", { class: "flex items-center gap-2 px-2 py-1.5 rounded hover:bg-subtle text-sm cursor-pointer" }, box,
          h("span", { class: "flex-1 min-w-0 truncate" }, o.journal_entry?.name || o.name || `#${o.id}`, o.due_on ? h("span", { class: "text-2xs text-ink-3 ml-2" }, `due ${fmtDate(o.due_on)}`) : null),
          h("span", { class: amountCls(o.balance_due) }, money(o.balance_due)));
      }) : h("p", { class: "text-xs text-ink-3" }, "This party has no open items."));
    }
    function updateTotal() {
      const sum = open.filter((o) => chosen.has(o.id)).reduce((a, o) => a + Number(o.balance_due || 0), 0);
      total.textContent = chosen.size ? `Selected ${money(sum)} · line ${money(l.amount)}${Math.abs(sum - Number(l.amount)) > 0.004 ? ` · difference ${money(Number(l.amount) - sum)}` : ""}` : "";
      reconcileOpen.disabled = !chosen.size;
    }
    const accountPick = fkPicker({ name: "account_id", ref: "accounting.account", nullable: true }, null, {});
    const bookBtn = h("button", { type: "button", class: "btn btn-sm", onclick: async () => {
      if (!accountPick.get()) { accountPick.setError("Choose an account"); return; }
      bookBtn.disabled = true;
      try { await action("accounting", "statement_line_reconcile", { line_id: l.id, journal_line_ids: [], writeoff_account_id: accountPick.get() }); toast("Line booked"); next(l.id); }
      catch (e) { reportError(e, "Could not book the line"); bookBtn.disabled = false; }
    } }, "Book to this account");
    queueMicrotask(loadOpen);
    return h("details", { class: "card group" },
      h("summary", { class: "list-none cursor-pointer select-none px-4 py-3 flex items-center gap-2 text-sm font-medium text-ink" },
        icon("chevronRight", "w-4 h-4 transition-transform group-open:rotate-90"), "Match by hand"),
      h("div", { class: "px-4 pb-4 space-y-4" },
        h("div", {}, h("p", { class: "label" }, "Open items of"), partyPick.el, openList,
          h("div", { class: "flex flex-wrap items-center gap-3 mt-2" }, reconcileOpen, total)),
        h("div", { class: "pt-3 border-t border-line" }, h("p", { class: "label" }, "Or book the whole line to an account (bank fees, interest …)"),
          h("div", { class: "flex flex-wrap items-center gap-2" }, h("div", { class: "flex-1 min-w-[220px]" }, accountPick.el), bookBtn))));
  }

  // ---- import, auto, feeds
  async function importFile(file) {
    importBtn.disabled = true;
    try {
      const content = await readText(file);
      const r = await action("accounting", "bank_statement_import", { journal_id: journalId, content, filename: file.name });
      const msg = `${String(r.format || "").toUpperCase()}: ${r.imported} line${r.imported === 1 ? "" : "s"} imported${r.duplicates ? `, ${r.duplicates} already there` : ""}${r.skipped ? `, ${r.skipped} skipped` : ""}`;
      toast(msg);
      if ((r.warnings || []).length || (r.statements || []).some((s) => s.balance_ok === false)) {
        modal({ title: "Statement imported with remarks", body: h("ul", { class: "space-y-1.5 text-sm" },
          (r.statements || []).filter((s) => s.balance_ok === false).map((s) => h("li", { class: "flex gap-2 text-amber-800 dark:text-amber-200" }, icon("alert", "w-4 h-4 mt-0.5 shrink-0"),
            `Statement ${s.reference || s.id}: opening ${money(s.opening_balance)} plus its lines does not give the closing ${money(s.closing_balance)}.`)),
          (r.warnings || []).map((w) => h("li", { class: "flex gap-2 text-ink-2" }, icon("info", "w-4 h-4 mt-0.5 shrink-0"), typeof w === "string" ? w : JSON.stringify(w)))),
          actions: [{ label: "Close", kind: "primary", onClick: () => true }] });
      }
      scope = "open"; drawChips(); loadAll();
    } catch (e) { reportError(e, "Could not import the statement"); }
    finally { importBtn.disabled = false; }
  }

  async function autoReconcile() {
    autoBtn.disabled = true;
    try {
      const dry = await action("accounting", "bank_auto_reconcile", { journal_id: journalId, dry_run: true });
      const n = (dry.proposed || []).length;
      if (!n) { toast("No line has a sure match — review them one by one"); return; }
      const ok = await confirmDialog({ title: `Reconcile ${n} line${n === 1 ? "" : "s"} automatically?`,
        message: `These lines have one clear match scoring 90 or more (an exact structured reference or amount and counterparty). ${dry.remaining ?? ""} ${dry.remaining === 1 ? "line stays" : "lines stay"} for review. Every reconciliation can be undone.`,
        confirmLabel: "Reconcile" });
      if (!ok) return;
      const r = await action("accounting", "bank_auto_reconcile", { journal_id: journalId });
      toast(`${r.reconciled} line${r.reconciled === 1 ? "" : "s"} reconciled`);
      loadAll();
    } catch (e) { reportError(e, "Auto-reconcile failed"); }
    finally { autoBtn.disabled = false; }
  }

  // consent happens at the bank: remember which feed we are connecting, then go there; /app/bank/callback finishes it
  async function feedConnect(f) {
    try {
      const r = await post(`/accounting/bank_feeds/${f.id || f.feed_id}/connect`, {});
      if (!r?.consent_url) throw Object.assign(new Error("The provider returned no consent page."), { detail: "The provider returned no consent page." });
      try { sessionStorage.setItem(FEED_KEY, JSON.stringify({ feed_id: f.id || f.feed_id, journal_id: journalId })); } catch { /* the callback page then asks */ }
      location.href = r.consent_url;
    } catch (e) { reportError(e, "Could not start the bank consent"); }
  }
  async function feedRevoke(f) {
    const ok = await confirmDialog({ title: "Revoke this bank feed?", message: "Sorlean stops fetching transactions for this account and asks the provider to end the consent. Imported lines stay.", confirmLabel: "Revoke", danger: true });
    if (!ok) return;
    try {
      try { await post(`/accounting/bank_feeds/${f.id}/revoke`, {}); }
      catch (e) { if (e.status === 404 || e.status === 405) await action("accounting", "bank_feed_revoke", { feed_id: f.id }); else throw e; }
      toast("Bank feed revoked"); loadFeeds();
    } catch (e) { reportError(e, "Could not revoke the feed"); }
  }
  // choose the bank: country, then the provider's list of banks (free text when the list is unavailable)
  function connectDialog() {
    const COUNTRIES = [["BE", "Belgium"], ["FR", "France"], ["LU", "Luxembourg"], ["NL", "Netherlands"], ["DE", "Germany"], ["ES", "Spain"], ["IT", "Italy"], ["IE", "Ireland"], ["GB", "United Kingdom"]];
    const country = h("select", { class: "input" }, COUNTRIES.map(([c, n]) => h("option", { value: c }, n)));
    const bankSel = h("select", { class: "input" });
    const free = h("input", { class: "input", placeholder: "Bank name as the provider knows it, e.g. KBC", hidden: true });
    const note = h("p", { class: "text-xs text-ink-3" });
    const err = h("div");
    const loadBanks = async () => {
      fill(bankSel, h("option", { value: "" }, "Loading banks…"));
      try {
        const list = await get("/accounting/bank_feeds/institutions", { country: country.value });
        const banks = Array.isArray(list) ? list : (list?.data || []);
        fill(bankSel, banks.map((b) => h("option", { value: b.id, "data-name": b.name }, b.name)));
        bankSel.hidden = false; free.hidden = true; note.textContent = banks.length ? "" : "No bank found for this country.";
      } catch (e) {
        bankSel.hidden = true; free.hidden = false;
        note.textContent = e.code === "bank_feed_not_configured" ? "The bank list needs the provider credentials on the server — follow the setup guide below. You can still type the bank's name." : "The bank list is unavailable; type the bank's name.";
      }
    };
    country.addEventListener("change", loadBanks);
    loadBanks();
    modal({
      title: "Connect a bank feed",
      body: h("div", { class: "space-y-3" },
        h("p", { class: "text-sm text-ink-2" }, "Transactions then arrive from the bank by themselves. You give consent once on your bank's site; Sorlean only reads the account (PSD2 account information, through Enable Banking)."),
        h("label", { class: "block" }, h("span", { class: "label" }, "Country"), country),
        h("label", { class: "block" }, h("span", { class: "label" }, "Bank"), bankSel, free), note,
        h("div", { class: "rounded-lg border border-line bg-subtle/60 p-3 space-y-1.5" },
          h("p", { class: "text-xs font-medium text-ink" }, "First time? An administrator registers Sorlean with Enable Banking once."),
          h("p", { class: "text-xs text-ink-2" }, "Redirect URL to whitelist on the application:"),
          h("div", { class: "flex items-center gap-1.5 min-w-0" }, h("code", { class: "font-mono text-xs bg-surface border border-line rounded px-1.5 py-0.5 break-all min-w-0" }, `${location.origin}/app/bank/callback`),
            copyButton(`${location.origin}/app/bank/callback`, { title: "Copy the redirect URL" })),
          h("a", { href: SETUP_GUIDE, class: "inline-flex items-center gap-1 text-xs text-accent hover:underline", onclick: () => document.querySelector("[role=dialog] [aria-label=Close], [role=dialog] .btn-icon")?.click() },
            "Step-by-step setup guide", icon("chevronRight", "w-3 h-3"))),
        err),
      actions: [{ label: "Cancel", onClick: () => true }, { label: "Continue to the bank", kind: "primary", onClick: async () => {
        const id = free.hidden ? bankSel.value : (free.value.trim() ? `${country.value}:${free.value.trim()}` : "");
        if (!id) { fill(err, problemBox({ detail: "Choose a bank." })); return false; }
        const name = free.hidden ? bankSel.selectedOptions[0]?.dataset.name : free.value.trim();
        try {
          const created = await action("accounting", "bank_feed_create", { journal_id: journalId, provider: "enablebanking", institution_id: id, institution_name: name });
          await feedConnect({ feed_id: created.feed_id });
          return true;
        } catch (e) { fill(err, problemBox(e)); return false; }
      } }],
    });
  }
  async function feedSync(f) {
    try {
      const r = await post(`/accounting/bank_feeds/${f.id}/sync`, {});
      toast(`Bank feed synced${r?.imported !== undefined ? `: ${r.imported} new line${r.imported === 1 ? "" : "s"}` : ""}`);
      loadAll();
    } catch (e) { reportError(e, "Sync failed"); }
  }
}

/** /app/bank/callback: the bank sends the person back here with ?code=&state= (or ?error=); finish the consent. */
export async function renderBankCallback(main, query = {}) {
  document.title = "Connecting your bank — Sorlean";
  let pending = null;
  try { pending = JSON.parse(sessionStorage.getItem(FEED_KEY) || "null"); } catch { /* storage blocked */ }
  const box = h("div", { class: "card p-6 max-w-xl" }, h("div", { class: "skeleton h-6 w-48 mb-3" }), h("div", { class: "skeleton h-4 w-full" }));
  clear(main).append(h("div", { class: "px-4 sm:px-6 py-8" }, box));
  const back = (journal) => h("a", { href: `/app/bank${journal ? "?journal=" + journal : ""}`, class: "btn mt-4" }, icon("chevronLeft", "w-3.5 h-3.5"), "Back to bank reconciliation");
  if (query.error || !query.code) {
    fill(box, h("h1", { class: "text-lg font-semibold" }, "The bank did not give consent"),
      h("p", { class: "text-sm text-ink-2 mt-2" }, query.error_description || query.error || "No authorisation came back from the bank. You can start again from the bank reconciliation page."), back(pending?.journal_id));
    return;
  }
  if (!pending?.feed_id) {
    fill(box, h("h1", { class: "text-lg font-semibold" }, "Which feed was this?"),
      h("p", { class: "text-sm text-ink-2 mt-2" }, "This browser lost track of the feed being connected (a different tab or private window). Start the connection again from the bank reconciliation page."), back());
    return;
  }
  try {
    const r = await post(`/accounting/bank_feeds/${pending.feed_id}/connect`, { code: query.code, state: query.state });
    try { sessionStorage.removeItem(FEED_KEY); } catch { /* fine */ }
    if (r?.needs_account && Array.isArray(r.accounts) && r.accounts.length) {
      const sel = h("select", { class: "input" }, r.accounts.map((a) => h("option", { value: a.uid || a.id }, [a.name, a.iban || a.account_id?.iban, a.currency].filter(Boolean).join(" · "))));
      fill(box, h("h1", { class: "text-lg font-semibold" }, "Choose the account"),
        h("p", { class: "text-sm text-ink-2 mt-2 mb-3" }, "The consent covers several accounts. Which one belongs to this bank journal?"), sel,
        h("button", { type: "button", class: "btn btn-primary mt-4", onclick: async () => {
          try { await action("accounting", "bank_feed_select_account", { feed_id: pending.feed_id, account_external_id: sel.value }); toast("Bank feed connected"); navigate(`/app/bank?journal=${pending.journal_id}`); }
          catch (e) { reportError(e, "Could not select the account"); }
        } }, "Use this account"));
      return;
    }
    toast("Bank feed connected");
    navigate(`/app/bank?journal=${pending.journal_id}`);
  } catch (e) {
    fill(box, h("h1", { class: "text-lg font-semibold" }, "The connection could not be completed"), h("div", { class: "mt-3" }, problemBox(e)), back(pending.journal_id));
  }
}
