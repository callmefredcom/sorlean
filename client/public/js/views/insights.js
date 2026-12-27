// Insights (/app/insights): what the assistant answered, kept. Saved questions (SQL, chart, parameters; never rows),
// verified by the people who design the domains they read; boards of question cards with filters; e-mail, Slack, Discord and
// in-app digests; alerts on a number; public snapshot links and live embeds; the business definitions the assistant
// follows. Every card runs as whoever looks at it (GET /insights/boards/{id}/data), so one board shows each viewer the
// rows their own roles allow. The rules live in sql/35_insights.sql; this view only calls the API.
import { get, post, patch, del, action } from "../api.js";
import { state, canWrite, isDesigner } from "../state.js";
import { h, icon, clear, fill, toast, modal, confirmDialog, badge, fmtDateTime, fmtRelative, copyButton } from "../ui.js";
import { navigate, setQuery } from "../router.js";
import { chartBlock, dataTable, sqlDetails } from "./assistant.js";

const KINDS = [["date", "Date"], ["number", "Number"], ["id", "Record id"], ["text", "Text"]];
const CHARTS = [["table", "Table"], ["bar", "Bars"], ["line", "Line"], ["donut", "Donut"], ["value", "Single number"]];
const SCHEDULES = [["1 day", "Every day"], ["7 days", "Every week"], ["14 days", "Every two weeks"], ["30 days", "Every month"], ["1 hour", "Every hour"]];
const CHECKS = [["15 minutes", "Every 15 minutes"], ["1 hour", "Every hour"], ["1 day", "Every day"]];
const OPS = [[">", "goes above"], [">=", "reaches"], ["<", "goes below"], ["<=", "falls to"], ["!=", "differs from"], ["changed", "changes"]];
const CHANNELS = [["email", "E-mail"], ["in_app", "To-do in My work"], ["slack", "Slack channel"], ["discord", "Discord channel"]];
const DATE_HINT = "2026-01-31, today, start_of_month, start_of_year, -30d, -3m";

const me = () => state.me?.user?.id;
const isAdmin = () => isDesigner("core");
/** A curator designs at least one domain (admin level), as for workflows: they verify, write definitions, keep shared boards. */
const isCurator = () => isAdmin() || (state.me?.permissions || []).some((p) => p.level === "admin");
const DOMAINS = ["comms", "catalog", "crm", "sales", "accounting", "inventory", "purchasing", "mfg", "hr", "project", "pos", "web", "marketing"];
const domainsOf = (sql) => [...new Set([...String(sql || "").toLowerCase().matchAll(/\b([a-z]+)\.[a-z_]/g)].map((m) => m[1]).filter((d) => DOMAINS.includes(d)))];
/** Mirrors core.insight_may_verify, to show the button only to those the database will let verify. */
const mayVerify = (sql) => isAdmin() || (domainsOf(sql).length > 0 && domainsOf(sql).every((d) => isDesigner(d)));
const errText = (e) => e?.detail || e?.message || "Something went wrong.";

function verifiedBadge(q) {
  return q.verified_at ? h("span", { class: "inline-flex items-center gap-1 text-2xs font-medium text-emerald-600 dark:text-emerald-400",
    title: typeof q.verified_at === "string" ? `Verified ${fmtDateTime(q.verified_at)}` : "Verified by a person who designs its domains" },
    icon("check", "w-3 h-3"), "Verified") : null;
}
const sharedBadge = (x) => x.is_shared ? badge("Shared", "badge-blue") : badge("Private", "badge-gray");

/** A labelled field with an inline error slot (no native dialogs, errors next to the input). */
function field(label, input, hint) {
  const err = h("p", { class: "field-error", hidden: true, role: "alert" });
  const wrap = h("div", { class: "space-y-1" }, h("label", { class: "label" }, label, input), hint ? h("p", { class: "text-2xs text-ink-3" }, hint) : null, err);
  wrap.showError = (msg) => { err.hidden = !msg; err.textContent = msg || ""; input.classList.toggle("input-error", !!msg); };
  return wrap;
}
const select = (options, value, attrs = {}) => h("select", { class: "input", ...attrs }, options.map(([v, l]) => h("option", { value: v, selected: v === value }, l)));
/** The modal's error box: shown when a save is refused, the modal stays open. */
function formError() {
  const el = h("div", { class: "hidden rounded-md bg-rose-50 dark:bg-rose-500/10 text-rose-700 dark:text-rose-300 text-sm px-3 py-2", role: "alert" });
  el.show = (e) => { el.className = e ? "rounded-md bg-rose-50 dark:bg-rose-500/10 text-rose-700 dark:text-rose-300 text-sm px-3 py-2" : "hidden"; fill(el, e ? [errText(e), e.hint ? h("span", { class: "block text-xs opacity-80" }, e.hint) : null] : []); };
  return el;
}

// ------------------------------------------------------------------ dialogs (also used by the assistant)
/** Save an answer as a question. Returns the saved row, or null when cancelled. */
export async function saveQuestionDialog(data) {
  if (data.saved_id) { navigate(`/app/insights/questions/${data.saved_id}`); return null; }
  const title = h("input", { class: "input", value: data.title || "", maxlength: 200, autofocus: true });
  const shared = h("input", { type: "checkbox", class: "rounded border-line-strong mt-0.5" });
  const err = formError();
  const fTitle = field("Title", title, "What the question answers, as boards and digests will show it.");
  const m = modal({
    title: "Save this question", description: "SORlean keeps the SQL, not the rows: whoever opens it later gets the rows their own roles allow.",
    body: h("div", { class: "space-y-3" }, err, fTitle,
      h("label", { class: "flex items-start gap-2 text-sm" }, shared, h("span", {}, "Share with the company", h("span", { class: "block text-2xs text-ink-3" }, "Colleagues can open it, pin it to boards and subscribe to it.")))),
    actions: [{ label: "Cancel", value: null }, { label: "Save question", kind: "primary", onClick: async () => {
      if (!title.value.trim()) { fTitle.showError("Give it a title."); return false; }
      try {
        const q = await post("/core/insight_questions", { title: title.value.trim(), prompt: data.question || null, sql_text: data.sql,
          chart: data.chart || { type: "table" }, is_shared: shared.checked });
        toast("Question saved", { action: { label: "Open", run: () => navigate(`/app/insights/questions/${q.id}`) } });
        return q;
      } catch (e) { err.show(e); return false; }
    } }],
  });
  return m.result.then((v) => v || null);
}

/** Pin a question (saved, or an answer to save first) to a board, new or existing; parameters can follow the board's
 *  filters. Returns the question id, or null when cancelled. */
export async function pinDialog(data) {
  let boards = [];
  try { boards = (await get("/core/insight_boards", { fields: "id,title,is_shared,owner_id", order: "-updated_at", limit: 200 })).data; } catch { /* none yet */ }
  const mine = boards.filter((b) => b.owner_id === me() || (b.is_shared && isCurator()));
  const pick = select([["new", "A new board…"], ...mine.map((b) => [String(b.id), b.title + (b.is_shared ? " (shared)" : "")])], mine[0] ? String(mine[0].id) : "new");
  const newTitle = h("input", { class: "input", placeholder: "Monday review", maxlength: 200 });
  const fNew = field("New board's title", newTitle);
  const title = h("input", { class: "input", value: data.title || "", maxlength: 200 });
  const fTitle = field("Question title", title);
  const err = formError();
  const sync = () => { fNew.hidden = pick.value !== "new"; };
  pick.addEventListener("change", sync); sync();
  const m = modal({
    title: "Pin to a board", description: "The card runs again each time the board opens, with the viewer's permissions.",
    body: h("div", { class: "space-y-3" }, err, data.saved_id || data.id ? null : fTitle, field("Board", pick), fNew),
    actions: [{ label: "Cancel", value: null }, { label: "Pin", kind: "primary", onClick: async () => {
      try {
        let board = pick.value === "new" ? null : mine.find((b) => String(b.id) === pick.value);
        if (!board) {
          if (!newTitle.value.trim()) { fNew.showError("Name the board."); return false; }
          board = await post("/core/insight_boards", { title: newTitle.value.trim() });
        }
        let qid = data.saved_id || data.id;
        if (!qid) {
          if (!title.value.trim()) { fTitle.showError("Give the question a title."); return false; }
          qid = (await post("/core/insight_questions", { title: title.value.trim(), prompt: data.question || null, sql_text: data.sql,
            chart: data.chart || { type: "table" }, is_shared: !!board.is_shared })).id;
        }
        // a parameter named like one of the board's filters follows it
        const params = data.params || [];
        let paramMap = {};
        if (params.length) {
          const filters = (await get("/core/insight_board_filters", { filter: { board_id: board.id }, fields: "name,kind", limit: 100 })).data;
          for (const p of params) { const f = filters.find((x) => x.name === p.name && x.kind === p.kind); if (f) paramMap[p.name] = "filter:" + f.name; }
        }
        const n = (await get("/core/insight_board_cards", { filter: { board_id: board.id }, fields: "id", limit: 500 })).data.length;
        await post("/core/insight_board_cards", { board_id: board.id, question_id: qid, position: n + 1, param_map: paramMap });
        toast(`Pinned to ${board.title}`, { action: { label: "Open board", run: () => navigate(`/app/insights/boards/${board.id}`) } });
        return qid;
      } catch (e) { err.show(e); return false; }
    } }],
  });
  return m.result.then((v) => v || null);
}

async function chatChannels() {
  try { return (await get("/core/insight_chat_destinations", { fields: "id,name,kind", order: "name", limit: 100 })).data; } catch { return []; }
}

/** Who may receive: yourself, or (for a curator) any active colleague. */
async function recipientPicker() {
  if (!isCurator()) return null;
  try {
    const users = (await get("/core/app_users", { filter: { kind: "internal", active: true }, fields: "id,login", order: "login", limit: 500 })).data;
    return select(users.map((u) => [String(u.id), u.id === me() ? `${u.login} (you)` : u.login]), String(me()));
  } catch { return null; }
}

/** Channel picker: e-mail, My work, and Slack or Discord when the company has channels of that kind. Returns {el, value()}. */
function channelPicker(channels) {
  const ch = select(CHANNELS.filter(([v]) => !["slack", "discord"].includes(v) || channels.some((c) => c.kind === v)), "email");
  const dest = select([], "");
  const fDest = field("Channel", dest);
  const sync = () => {
    const chat = ["slack", "discord"].includes(ch.value);
    fDest.hidden = !chat;
    if (chat) fill(dest, channels.filter((c) => c.kind === ch.value).map((c) => h("option", { value: String(c.id) }, c.name)));
  };
  ch.addEventListener("change", sync); sync();
  return { el: h("div", { class: "space-y-3" }, field("Send to", ch, channels.length ? null : "An administrator adds Slack and Discord channels under Insights › Delivery."), fDest),
    value: () => ({ channel: ch.value, chat_destination_id: ["slack", "discord"].includes(ch.value) ? Number(dest.value) : null }) };
}

async function subscribeDialog(target) {
  const [channels, who] = await Promise.all([chatChannels(), recipientPicker()]);
  const sched = select(SCHEDULES, "7 days");
  const pickCh = channelPicker(channels);
  const err = formError();
  modal({
    title: `Send “${target.title}”`, description: "Each run uses the recipient's own permissions: they get the rows their roles allow. The first one goes out within minutes.",
    body: h("div", { class: "space-y-3" }, err, who ? field("Recipient", who) : null, field("How often", sched), pickCh.el),
    actions: [{ label: "Cancel" }, { label: "Subscribe", kind: "primary", onClick: async () => {
      try {
        await post("/core/insight_subscriptions", { [target.board ? "board_id" : "question_id"]: target.id, schedule: sched.value, ...pickCh.value(),
          ...(who ? { recipient_id: Number(who.value) } : {}) });
        toast("Subscribed", { hint: "Pause or remove it under Insights › Delivery." });
      } catch (e) { err.show(e); return false; }
    } }],
  });
}

async function alertDialog(q, columns) {
  const channels = await chatChannels();
  const col = select(columns.map((c) => [c, c]), columns[0]);
  const op = select(OPS, ">");
  const threshold = h("input", { class: "input", type: "number", step: "any", placeholder: "15000" });
  const fThreshold = field("Threshold", threshold);
  const every = select(CHECKS, "1 hour");
  const pickCh = channelPicker(channels);
  const err = formError();
  const sync = () => { fThreshold.hidden = op.value === "changed"; };
  op.addEventListener("change", sync); sync();
  modal({
    title: "Alert me", description: "SORlean checks the first row of this question as you, and tells you once when the number crosses the line, again only after it has come back.",
    body: h("div", { class: "space-y-3" }, err, field("Watch the column", col), h("div", { class: "grid grid-cols-2 gap-3" }, field("When it", op), fThreshold),
      field("Check", every), pickCh.el),
    actions: [{ label: "Cancel" }, { label: "Create alert", kind: "primary", onClick: async () => {
      if (op.value !== "changed" && threshold.value === "") { fThreshold.showError("Give the threshold."); return false; }
      try {
        await post("/core/insight_alerts", { question_id: q.id, column_name: col.value, op: op.value, threshold: op.value === "changed" ? null : Number(threshold.value),
          check_every: every.value, ...pickCh.value() });
        toast("Alert created");
      } catch (e) { err.show(e); return false; }
    } }],
  });
}

async function shareDialog(board, filters, reload) {
  const list = h("div", { class: "space-y-2" });
  const err = formError();
  const out = h("div", { class: "space-y-2" });
  const linkOf = (path) => location.origin + path;
  async function drawShares() {
    let shares = [];
    try { shares = (await get("/core/insight_shares", { filter: { board_id: board.id }, fields: "id,kind,snapshot_at,expires_at,revoked_at,allowed_origins,created_at", order: "-id", limit: 50 })).data; } catch { /* none */ }
    fill(list, shares.length ? shares.map((s) => h("div", { class: "flex flex-wrap items-center gap-2 text-sm border border-line rounded-md px-3 py-2" },
      badge(s.kind === "public" ? "Public link" : "Embed", s.revoked_at ? "badge-gray" : "badge-blue"),
      h("span", { class: "text-ink-3 text-xs flex-1 min-w-0" }, s.revoked_at ? `revoked ${fmtRelative(s.revoked_at)}` : s.kind === "public"
        ? (s.snapshot_at ? `snapshot of ${fmtDateTime(s.snapshot_at)}` : "no snapshot yet") : (s.allowed_origins || []).join(", ")),
      !s.revoked_at && s.kind === "public" ? h("button", { type: "button", class: "btn btn-sm", onclick: async () => {
        try { await post(`/insights/shares/${s.id}/snapshot`, {}); toast("Snapshot updated"); drawShares(); } catch (e) { err.show(e); } } }, "Update snapshot") : null,
      !s.revoked_at ? h("button", { type: "button", class: "btn btn-sm btn-danger", onclick: async () => {
        if (!(await confirmDialog({ title: "Revoke this link?", message: "It stops working at once, for everyone who has it.", confirmLabel: "Revoke", danger: true }))) return;
        try { await action("core", "insight_share_revoke", { share_id: s.id }); toast("Link revoked"); drawShares(); } catch (e) { err.show(e); } } }, "Revoke") : null))
      : h("p", { class: "text-sm text-ink-3" }, "Not shared outside SORlean yet."));
  }
  async function makePublic() {
    try {
      const r = await action("core", "insight_board_share", { board_id: board.id, kind: "public" });
      await post(`/insights/shares/${r.id}/snapshot`, {});
      fill(out, h("p", { class: "text-sm text-ink-2" }, "Anyone with this link sees the board as you see it now. Copy it now: it is not shown again."),
        h("div", { class: "flex gap-2" }, h("input", { class: "input font-mono text-xs", readonly: true, value: linkOf(r.path) }), copyButton(linkOf(r.path))));
      drawShares();
    } catch (e) { err.show(e); }
  }
  const embedForm = h("div", { class: "space-y-3" });
  if (isAdmin()) {
    let agents = [];
    try { agents = (await get("/core/app_users", { filter: { kind: "agent", active: true }, fields: "id,login", order: "login", limit: 200 })).data; } catch { /* none */ }
    const agent = select(agents.map((a) => [String(a.id), a.login]), agents[0] ? String(agents[0].id) : "");
    const origins = h("input", { class: "input", placeholder: "https://portal.example.com" });
    const locks = filters.map((f) => ({ f, input: h("input", { class: "input", placeholder: f.kind === "date" ? DATE_HINT : "leave empty: the viewer chooses" }) }));
    fill(embedForm,
      h("p", { class: "text-sm text-ink-2" }, "Show the board live inside another site, run as a read-only agent. Locked filters are how each customer sees only their own rows."),
      agents.length ? field("Runs as", agent, "An agent user with the read-only agent role and nothing else.") : h("p", { class: "text-sm text-rose-600" }, "Create an agent user with the read-only agent role first (Users & access)."),
      field("Sites allowed to show it", origins, "Comma-separated https origins, without a path."),
      locks.length ? h("div", { class: "space-y-2" }, h("p", { class: "label" }, "Locked filters"), locks.map(({ f, input }) => field(f.label, input))) : null,
      h("button", { type: "button", class: "btn", disabled: !agents.length, onclick: async () => {
        try {
          const locked = Object.fromEntries(locks.filter((l) => l.input.value.trim()).map((l) => [l.f.name, l.input.value.trim()]));
          const r = await action("core", "insight_board_share", { board_id: board.id, kind: "embed", locked_params: locked, principal_id: Number(agent.value),
            allowed_origins: origins.value.split(",").map((o) => o.trim().replace(/\/$/, "")).filter(Boolean) });
          const snippet = `<iframe src="${linkOf(r.path)}" width="100%" height="720" style="border:0" loading="lazy" title="${board.title.replace(/"/g, "&quot;")}"></iframe>`;
          fill(out, h("p", { class: "text-sm text-ink-2" }, "Paste this into the page. Copy it now: the address is not shown again."),
            h("div", { class: "flex gap-2" }, h("textarea", { class: "input font-mono text-xs", rows: 3, readonly: true }, snippet), copyButton(snippet)));
          drawShares();
        } catch (e) { err.show(e); }
      } }, icon("code", "w-3.5 h-3.5"), "Create embed"));
  }
  modal({
    title: "Share outside SORlean", description: "Every card must be verified first. A public link shows a frozen snapshot; an embed runs live.", size: "lg",
    body: h("div", { class: "space-y-4" }, err, out,
      h("div", { class: "card p-4 space-y-2" }, h("p", { class: "font-medium" }, "Public link"),
        h("p", { class: "text-sm text-ink-3" }, "A read-only page of the board as you see it now. No sign-in, not indexed by search engines."),
        h("button", { type: "button", class: "btn", onclick: makePublic }, icon("external", "w-3.5 h-3.5"), "Create a public link")),
      isAdmin() ? h("div", { class: "card p-4 space-y-2" }, h("p", { class: "font-medium" }, "Embed in another site"), embedForm) : null,
      h("div", { class: "space-y-2" }, h("p", { class: "label" }, "Existing shares"), list)),
    actions: [{ label: "Done", value: true }],
    onClose: () => reload?.(),
  });
  drawShares();
}

async function boardSettingsDialog(board, reload) {
  const title = h("input", { class: "input", value: board.title, maxlength: 200 });
  const desc = h("textarea", { class: "input", rows: 2, maxlength: 2000 }, board.description || "");
  const shared = h("input", { type: "checkbox", class: "rounded border-line-strong mt-0.5", checked: board.is_shared });
  const err = formError();
  modal({
    title: "Board settings",
    body: h("div", { class: "space-y-3" }, err, field("Title", title), field("Description", desc),
      h("label", { class: "flex items-start gap-2 text-sm" }, shared, h("span", {}, "Share with the company", h("span", { class: "block text-2xs text-ink-3" }, "Every card's question must be shared too.")))),
    actions: [
      { label: "Delete board", kind: "danger", onClick: async (close) => {
        if (!(await confirmDialog({ title: "Delete this board?", message: "It moves to the trash with its cards and filters; its questions stay.", confirmLabel: "Delete", danger: true }))) return false;
        try { await del(`/core/insight_boards/${board.id}`); close(); toast("Board deleted"); navigate("/app/insights"); } catch (e) { err.show(e); return false; }
      } },
      { label: "Cancel" },
      { label: "Save", kind: "primary", onClick: async () => {
        try { await patch(`/core/insight_boards/${board.id}`, { title: title.value.trim(), description: desc.value.trim() || null, is_shared: shared.checked }); toast("Board saved"); reload(); }
        catch (e) { err.show(e); return false; }
      } }],
  });
}

function filterDialog(board, reload) {
  const label = h("input", { class: "input", placeholder: "Period from", maxlength: 100 });
  const kind = select(KINDS, "date");
  const def = h("input", { class: "input", placeholder: "start_of_year" });
  const err = formError();
  const fLabel = field("Label", label);
  modal({
    title: "Add a filter", description: "A filter feeds the card parameters mapped to it; viewers change it once for every card.",
    body: h("div", { class: "space-y-3" }, err, fLabel, field("Kind", kind), field("Default value", def, `For dates: ${DATE_HINT}.`)),
    actions: [{ label: "Cancel" }, { label: "Add filter", kind: "primary", onClick: async () => {
      const name = label.value.trim().toLowerCase().normalize("NFD").replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, "").replace(/^(\d)/, "f_$1");
      if (!name) { fLabel.showError("Give the filter a label."); return false; }
      try { await post("/core/insight_board_filters", { board_id: board.id, name, label: label.value.trim(), kind: kind.value, default_value: def.value.trim() || null }); reload(); }
      catch (e) { err.show(e); return false; }
    } }],
  });
}

/** Map a card's question parameters to board filters or fixed values. */
async function mapDialog(card, filters, reload) {
  const q = (await get(`/core/insight_questions/${card.question_id}`, { fields: "id,params" }));
  const current = (await get(`/core/insight_board_cards/${card.card_id}`, { fields: "param_map" })).param_map || {};
  const rows = (q.params || []).map((p) => {
    const opts = [["", `Its default (${p.default ?? "none"})`], ...filters.filter((f) => f.kind === p.kind).map((f) => ["filter:" + f.name, `Filter: ${f.label}`]), ["fixed", "A fixed value…"]];
    const cur = current[p.name];
    const sel = select(opts, cur ? (cur.startsWith("filter:") ? cur : "fixed") : "");
    const fixed = h("input", { class: "input", value: cur && !cur.startsWith("filter:") ? cur : "", placeholder: p.kind === "date" ? DATE_HINT : "" });
    const sync = () => { fixed.hidden = sel.value !== "fixed"; };
    sel.addEventListener("change", sync); sync();
    return { p, sel, fixed, el: field(p.label || p.name, h("div", { class: "space-y-2" }, sel, fixed)) };
  });
  const err = formError();
  modal({
    title: `Parameters of “${card.title}”`, body: h("div", { class: "space-y-3" }, err, rows.length ? rows.map((r) => r.el) : h("p", { class: "text-sm text-ink-3" }, "This question has no parameters.")),
    actions: [{ label: "Cancel" }, { label: "Save", kind: "primary", onClick: async () => {
      const map = {};
      for (const r of rows) { if (r.sel.value === "fixed" && r.fixed.value.trim()) map[r.p.name] = r.fixed.value.trim(); else if (r.sel.value.startsWith("filter:")) map[r.p.name] = r.sel.value; }
      try { await patch(`/core/insight_board_cards/${card.card_id}`, { param_map: map }); reload(); } catch (e) { err.show(e); return false; }
    } }],
  });
}

async function questionEditDialog(q, reload) {
  const title = h("input", { class: "input", value: q.title, maxlength: 200 });
  const sql = h("textarea", { class: "input font-mono text-xs", rows: 10, spellcheck: "false" }, q.sql_text);
  const chartType = select(CHARTS, q.chart?.type || "table");
  const x = h("input", { class: "input", value: q.chart?.x || "", placeholder: "category column" });
  const y = h("input", { class: "input", value: q.chart?.y || "", placeholder: "value column" });
  const params = h("div", { class: "space-y-2" });
  const rows = [];
  const addParam = (p = { name: "", kind: "date", label: "", default: "" }) => {
    const r = { name: h("input", { class: "input font-mono text-xs", value: p.name, placeholder: "from_on" }), kind: select(KINDS, p.kind),
      label: h("input", { class: "input", value: p.label || "", placeholder: "From" }), def: h("input", { class: "input", value: p.default ?? "", placeholder: "start_of_year" }) };
    r.el = h("div", { class: "grid grid-cols-2 sm:grid-cols-[1fr_7rem_1fr_1fr_auto] gap-2 items-center" }, r.name, r.kind, r.label, r.def,
      h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Remove parameter", onclick: () => { rows.splice(rows.indexOf(r), 1); r.el.remove(); } }, icon("x", "w-3.5 h-3.5")));
    rows.push(r); params.append(r.el);
  };
  (q.params || []).forEach(addParam);
  const err = formError();
  modal({
    title: "Edit question", size: "lg",
    description: "Changing the SQL or its parameters clears the verification: someone who designs those domains checks it again.",
    body: h("div", { class: "space-y-3" }, err, field("Title", title),
      field("SQL", sql, "One SELECT. Write :name for a parameter and declare it below; it is bound, never pasted into the text."),
      h("div", { class: "space-y-2" }, h("div", { class: "flex items-center" }, h("p", { class: "label flex-1" }, "Parameters"),
        h("button", { type: "button", class: "btn btn-sm", onclick: () => addParam() }, icon("plus", "w-3.5 h-3.5"), "Add")), params,
        h("p", { class: "text-2xs text-ink-3" }, `Name, kind, label, default. Dates accept ${DATE_HINT}.`)),
      h("div", { class: "grid grid-cols-1 sm:grid-cols-3 gap-3" }, field("Chart", chartType), field("Category (x)", x), field("Value (y)", y))),
    actions: [{ label: "Cancel" }, { label: "Save", kind: "primary", onClick: async () => {
      try {
        await patch(`/core/insight_questions/${q.id}`, { title: title.value.trim(), sql_text: sql.value.trim(),
          chart: { type: chartType.value, ...(x.value.trim() ? { x: x.value.trim() } : {}), ...(y.value.trim() ? { y: y.value.trim() } : {}) },
          params: rows.filter((r) => r.name.value.trim()).map((r) => ({ name: r.name.value.trim(), kind: r.kind.value, ...(r.label.value.trim() ? { label: r.label.value.trim() } : {}),
            ...(r.def.value.trim() ? { default: r.def.value.trim() } : {}) })) });
        toast("Question saved"); reload();
      } catch (e) { err.show(e); return false; }
    } }],
  });
}

// ------------------------------------------------------------------ cards
function resultBlock(r, { compact = false } = {}) {
  if (r.error) {
    return h("div", { class: "rounded-md bg-rose-50 dark:bg-rose-500/10 text-rose-700 dark:text-rose-300 text-sm px-3 py-2 space-y-0.5", role: "alert" },
      h("p", { class: "font-mono text-xs font-semibold" }, r.error.code), h("p", {}, r.error.detail), r.error.hint ? h("p", { class: "text-xs opacity-80" }, r.error.hint) : null);
  }
  const data = { chart: r.chart || { type: "table" }, columns: r.columns || [], rows: r.rows || [], kinds: r.kinds || {}, links: {} };
  if (!data.rows.length) return h("p", { class: "text-sm text-ink-3" }, "No rows.");
  const chart = chartBlock(data);
  const table = dataTable(data.columns, data.rows, {}, data.kinds);
  if (!chart) return table;
  if (compact) return h("div", { class: "space-y-2" }, chart, h("details", {}, h("summary", { class: "text-xs text-ink-3 cursor-pointer select-none" }, `${data.rows.length}${r.truncated ? "+" : ""} rows`), table));
  return h("div", { class: "space-y-3" }, chart, table);
}

// ------------------------------------------------------------------ /app/insights
export async function renderInsights(main, query = {}) {
  document.title = "Insights — SORlean";
  const tab = ["boards", "questions", "definitions", "delivery"].includes(query.tab) ? query.tab : "boards";
  const body = h("div", { class: "space-y-3" });
  const tabs = h("div", { class: "flex gap-1 border-b border-line overflow-x-auto scroll-thin", role: "tablist" },
    [["boards", "Boards"], ["questions", "Questions"], ["definitions", "Definitions"], ["delivery", "Delivery"]].map(([k, l]) =>
      h("a", { href: `/app/insights?tab=${k}`, role: "tab", "aria-selected": String(k === tab),
        class: "px-3 h-9 inline-flex items-center text-sm whitespace-nowrap border-b-2 -mb-px " + (k === tab ? "border-accent text-ink font-medium" : "border-transparent text-ink-3 hover:text-ink") }, l)));
  const newBoard = canWrite("core") ? h("button", { type: "button", class: "btn btn-primary", onclick: () => {
    const t = h("input", { class: "input", placeholder: "Monday review", maxlength: 200, autofocus: true });
    const err = formError(); const f = field("Title", t);
    modal({ title: "New board", body: h("div", { class: "space-y-3" }, err, f), actions: [{ label: "Cancel" }, { label: "Create", kind: "primary", onClick: async () => {
      if (!t.value.trim()) { f.showError("Name the board."); return false; }
      try { const b = await post("/core/insight_boards", { title: t.value.trim() }); navigate(`/app/insights/boards/${b.id}`); } catch (e) { err.show(e); return false; }
    } }] });
  } }, icon("plus", "w-3.5 h-3.5"), "New board") : null;
  clear(main).append(h("div", { class: "px-4 sm:px-6 py-5 space-y-4 animate-fade-in max-w-6xl mx-auto" },
    h("div", { class: "flex flex-wrap items-start gap-3" },
      h("div", { class: "flex-1 min-w-[14rem]" },
        h("h1", { class: "text-lg font-semibold tracking-tight flex items-center gap-2" }, icon("pulse", "w-5 h-5 text-accent"), "Insights"),
        h("p", { class: "text-sm text-ink-3 mt-0.5" }, "AI dashboards and automated reports: keep what the assistant answers, check it once, and get it every week. Every number runs with the viewer's permissions.")),
      h("a", { href: "/app/assistant", class: "btn" }, icon("sparkles", "w-3.5 h-3.5"), "Ask a question"), newBoard),
    tabs, body));
  try {
    if (tab === "boards") await drawBoards(body);
    else if (tab === "questions") await drawQuestions(body, query);
    else if (tab === "definitions") await drawDefinitions(body);
    else await drawDelivery(body);
  } catch (e) { fill(body, resultBlock({ error: { code: e.code || "error", detail: errText(e), hint: e.hint } })); }
}

const empty = (title, text, cta) => h("div", { class: "card p-8 text-center space-y-2" }, icon("pulse", "w-6 h-6 text-ink-3 mx-auto"), h("p", { class: "font-medium" }, title),
  h("p", { class: "text-sm text-ink-3 max-w-md mx-auto" }, text), cta || null);

async function drawBoards(body) {
  const boards = (await get("/core/insight_boards", { fields: "id,title,description,is_shared,owner_id,updated_at", order: "-updated_at", limit: 200 })).data;
  if (!boards.length) return fill(body, empty("No boards yet", "Ask the assistant a question, then pin the answer to a board. Filters, schedules and alerts follow.",
    h("a", { href: "/app/assistant", class: "btn btn-primary" }, "Ask the assistant")));
  fill(body, h("div", { class: "grid sm:grid-cols-2 lg:grid-cols-3 gap-3" }, boards.map((b) => h("a", { href: `/app/insights/boards/${b.id}`, class: "card p-4 hover:border-accent/50 transition-colors space-y-1.5 block" },
    h("div", { class: "flex items-center gap-2" }, h("p", { class: "font-medium flex-1 min-w-0 truncate" }, b.title), sharedBadge(b)),
    b.description ? h("p", { class: "text-sm text-ink-3 line-clamp-2" }, b.description) : null,
    h("p", { class: "text-2xs text-ink-3" }, (b.owner_id === me() ? "Yours" : "Shared with you") + " · updated " + fmtRelative(b.updated_at))))));
}

async function drawQuestions(body, query) {
  const onlyVerified = query.verified === "1";
  const rows = (await get("/core/insight_questions", { fields: "id,title,prompt,is_shared,verified_at,owner_id,updated_at", order: "-updated_at", limit: 500,
    ...(onlyVerified ? { filter: { verified_at: { is_null: false } } } : {}) })).data;
  const toggle = h("label", { class: "flex items-center gap-2 text-sm" }, h("input", { type: "checkbox", class: "rounded border-line-strong mt-0.5", checked: onlyVerified,
    onchange: (e) => navigate(`/app/insights?tab=questions${e.target.checked ? "&verified=1" : ""}`) }), "Verified only");
  if (!rows.length) return fill(body, toggle, empty("No saved questions", "Ask the assistant a question and press Save under the answer.",
    h("a", { href: "/app/assistant", class: "btn btn-primary" }, "Ask the assistant")));
  fill(body, toggle, h("div", { class: "card divide-y divide-line" }, rows.map((q) => h("a", { href: `/app/insights/questions/${q.id}`, class: "flex flex-wrap items-center gap-2 px-4 py-3 hover:bg-subtle/60" },
    h("div", { class: "flex-1 min-w-[12rem]" }, h("p", { class: "text-sm font-medium" }, q.title), q.prompt ? h("p", { class: "text-xs text-ink-3 truncate" }, q.prompt) : null),
    verifiedBadge(q), sharedBadge(q), h("span", { class: "text-2xs text-ink-3" }, fmtRelative(q.updated_at))))));
}

async function drawDefinitions(body) {
  const rows = (await get("/core/insight_definitions", { fields: "id,title,body,context,updated_at", order: "title", limit: 500 })).data;
  const edit = (d = {}) => {
    const title = h("input", { class: "input", value: d.title || "", maxlength: 200, placeholder: "Revenue" });
    const text = h("textarea", { class: "input", rows: 4, maxlength: 4000, placeholder: "Posted customer invoices net of credit notes, by invoice date, in the company currency." }, d.body || "");
    const ctx = select([["relevant", "When a question mentions it"], ["always", "With every question"]], d.context || "relevant");
    const err = formError();
    modal({ title: d.id ? "Edit definition" : "New definition", description: "The assistant applies definitions when it writes SQL, so everyone gets the same numbers for the same words.",
      body: h("div", { class: "space-y-3" }, err, field("Term", title), field("Definition", text, "Plain words, or table and column names."), field("Send to the assistant", ctx)),
      actions: [
        d.id ? { label: "Delete", kind: "danger", onClick: async (close) => { try { await del(`/core/insight_definitions/${d.id}`); close(); drawDefinitions(body); } catch (e) { err.show(e); return false; } } } : null,
        { label: "Cancel" },
        { label: "Save", kind: "primary", onClick: async () => {
          try { const v = { title: title.value.trim(), body: text.value.trim(), context: ctx.value };
            if (d.id) await patch(`/core/insight_definitions/${d.id}`, v); else await post("/core/insight_definitions", v); drawDefinitions(body); }
          catch (e) { err.show(e); return false; }
        } }].filter(Boolean) });
  };
  const add = isCurator() ? h("button", { type: "button", class: "btn", onclick: () => edit() }, icon("plus", "w-3.5 h-3.5"), "New definition") : null;
  const intro = h("div", { class: "flex flex-wrap items-center gap-2" }, h("p", { class: "text-sm text-ink-3 flex-1 min-w-[14rem]" },
    "What your words mean in this company. The assistant reads the definitions that apply before it writes SQL. ", isCurator() ? "" : "Curators (people who design a domain) keep them."), add);
  fill(body, intro, rows.length ? h("div", { class: "card divide-y divide-line" }, rows.map((d) => h("div", { class: "px-4 py-3 flex items-start gap-3" },
    h("div", { class: "flex-1 min-w-0" }, h("p", { class: "text-sm font-medium" }, d.title, " ", d.context === "always" ? badge("Always", "badge-blue") : null),
      h("p", { class: "text-sm text-ink-2 whitespace-pre-wrap" }, d.body)),
    isCurator() ? h("button", { type: "button", class: "btn btn-ghost btn-sm", onclick: () => edit(d) }, icon("edit", "w-3.5 h-3.5"), "Edit") : null)))
    : empty("No definitions yet", "Define the words your company uses (revenue, active customer, overdue) so the assistant gets them right every time."));
}

async function drawDelivery(body) {
  const [subs, alerts, runs, channels] = await Promise.all([
    get("/core/insight_subscriptions", { fields: "id,board_id,question_id,recipient_id,channel,schedule,next_run_at,last_run_at,active,owner_id", order: "next_run_at", limit: 200 }).then((r) => r.data),
    get("/core/insight_alerts", { fields: "id,question_id,column_name,op,threshold,channel,check_every,last_state,last_value,last_checked_at,active,recipient_id", order: "id", limit: 200 }).then((r) => r.data),
    get("/core/insight_deliveries", { fields: "id,subscription_id,alert_id,channel,status,error,rows_count,value,started_at", order: "-id", limit: 30 }).then((r) => r.data).catch(() => []),
    chatChannels()]);
  const titles = new Map();
  const qids = [...new Set([...subs.map((s) => s.question_id), ...alerts.map((a) => a.question_id)].filter(Boolean))];
  const bids = [...new Set(subs.map((s) => s.board_id).filter(Boolean))];
  if (qids.length) (await get("/core/insight_questions", { filter: { id: { in: qids } }, fields: "id,title", limit: 500 })).data.forEach((q) => titles.set("q" + q.id, q.title));
  if (bids.length) (await get("/core/insight_boards", { filter: { id: { in: bids } }, fields: "id,title", limit: 500 })).data.forEach((b) => titles.set("b" + b.id, b.title));
  const toggle = (path, row) => h("button", { type: "button", class: "btn btn-sm", onclick: async () => {
    try { await patch(path, { active: !row.active }); drawDelivery(body); } catch (e) { toast(errText(e), { kind: "error", hint: e.hint }); } } }, row.active ? "Pause" : "Resume");
  const remove = (path) => h("button", { type: "button", class: "btn btn-ghost btn-sm", "aria-label": "Remove", onclick: async () => {
    if (!(await confirmDialog({ title: "Remove it?", message: "Nothing more is sent.", confirmLabel: "Remove", danger: true }))) return;
    try { await del(path); drawDelivery(body); } catch (e) { toast(errText(e), { kind: "error", hint: e.hint }); } } }, icon("trash", "w-3.5 h-3.5"));
  const chLabel = (c) => Object.fromEntries(CHANNELS)[c] || c;
  const section = (title, rows) => h("section", { class: "space-y-2" }, h("h2", { class: "text-sm font-semibold" }, title), rows);
  const chatAdd = isAdmin() ? h("button", { type: "button", class: "btn btn-sm", onclick: () => {
    const kind = select([["discord", "Discord"], ["slack", "Slack"]], "discord");
    const name = h("input", { class: "input", placeholder: "#sales-weekly", maxlength: 100 });
    const url = h("input", { class: "input font-mono text-xs", autocomplete: "off" });
    const how = h("p", { class: "text-2xs text-ink-3" });
    const sync = () => {
      url.placeholder = kind.value === "discord" ? "https://discord.com/api/webhooks/…" : "https://hooks.slack.com/services/…";
      how.textContent = kind.value === "discord" ? "In Discord: the channel's settings › Integrations › Webhooks › New Webhook › Copy Webhook URL."
        : "In Slack: create an app with an incoming webhook for the channel and copy its URL.";
    };
    kind.addEventListener("change", sync); sync();
    const err = formError();
    modal({ title: "Add a chat channel", description: "Digests and alerts can be posted there. The webhook URL is stored write-only: nobody can read it back.",
      body: h("div", { class: "space-y-3" }, err, field("Service", kind), field("Name", name), field("Webhook URL", url), how),
      actions: [{ label: "Cancel" }, { label: "Add channel", kind: "primary", onClick: async () => {
        try { await post("/core/insight_chat_destinations", { kind: kind.value, name: name.value.trim(), webhook_url: url.value.trim() }); drawDelivery(body); } catch (e) { err.show(e); return false; } } }] });
  } }, icon("plus", "w-3.5 h-3.5"), "Add chat channel") : null;
  fill(body,
    section("Subscriptions", subs.length ? h("div", { class: "card divide-y divide-line" }, subs.map((s) => h("div", { class: "px-4 py-3 flex flex-wrap items-center gap-2" },
      h("a", { href: s.board_id ? `/app/insights/boards/${s.board_id}` : `/app/insights/questions/${s.question_id}`, class: "text-sm font-medium flex-1 min-w-[10rem] hover:text-accent" },
        titles.get(s.board_id ? "b" + s.board_id : "q" + s.question_id) || "—"),
      badge(chLabel(s.channel), "badge-gray"), h("span", { class: "text-xs text-ink-3" }, `every ${s.schedule}`, " · ", s.active ? `next ${fmtRelative(s.next_run_at)}` : "paused"),
      s.recipient_id !== me() ? badge("for a colleague", "badge-violet") : null, toggle(`/core/insight_subscriptions/${s.id}`, s), remove(`/core/insight_subscriptions/${s.id}`))))
      : h("p", { class: "text-sm text-ink-3" }, "Open a board or a question and press Subscribe.")),
    section("Alerts", alerts.length ? h("div", { class: "card divide-y divide-line" }, alerts.map((a) => h("div", { class: "px-4 py-3 flex flex-wrap items-center gap-2" },
      h("a", { href: `/app/insights/questions/${a.question_id}`, class: "text-sm font-medium flex-1 min-w-[10rem] hover:text-accent" }, titles.get("q" + a.question_id) || "—"),
      h("span", { class: "text-xs text-ink-2" }, `${a.column_name} ${Object.fromEntries(OPS)[a.op]} ${a.threshold ?? ""}`),
      a.last_state === "triggered" ? badge("Triggered", "badge-red") : a.last_state === "ok" ? badge("OK", "badge-green") : null,
      h("span", { class: "text-xs text-ink-3" }, a.last_checked_at ? `checked ${fmtRelative(a.last_checked_at)}` : "not checked yet"),
      toggle(`/core/insight_alerts/${a.id}`, a), remove(`/core/insight_alerts/${a.id}`))))
      : h("p", { class: "text-sm text-ink-3" }, "Open a question and press Alert me.")),
    section("Recent deliveries", runs.length ? h("div", { class: "card divide-y divide-line" }, runs.map((d) => h("div", { class: "px-4 py-2 flex flex-wrap items-center gap-2 text-sm" },
      badge(d.status, d.status === "failed" ? "badge-red" : d.status === "sent" ? "badge-green" : "badge-gray"),
      h("span", { class: "text-ink-2" }, d.alert_id ? "Alert check" : "Digest", " · ", chLabel(d.channel)),
      d.error ? h("span", { class: "text-xs text-rose-600 dark:text-rose-300 flex-1 min-w-[10rem]" }, d.error) : h("span", { class: "flex-1" }),
      h("span", { class: "text-2xs text-ink-3" }, fmtDateTime(d.started_at)))))
      : h("p", { class: "text-sm text-ink-3" }, "Nothing sent yet.")),
    section("Chat channels", h("div", { class: "space-y-2" }, channels.length ? h("div", { class: "flex flex-wrap gap-2" }, channels.map((c) => badge(`${c.name} · ${c.kind === "discord" ? "Discord" : "Slack"}`, "badge-gray"))) : h("p", { class: "text-sm text-ink-3" }, "None yet: add a Slack or Discord channel to post digests and alerts there."), chatAdd)));
}

// ------------------------------------------------------------------ /app/insights/boards/:id
export async function renderInsightBoard(main, id, query = {}) {
  document.title = "Board — Insights — SORlean";
  let editing = false;
  const page = h("div", { class: "px-4 sm:px-6 py-5 space-y-4 animate-fade-in max-w-6xl mx-auto" }, h("p", { class: "text-sm text-ink-3" }, "Loading the board…"));
  clear(main).append(page);
  const reload = () => draw(currentFilters());
  const currentFilters = () => Object.fromEntries(Object.entries(Object.fromEntries(new URLSearchParams(location.search))).filter(([k]) => k !== "edit"));
  async function draw(values) {
    let data;
    try { data = await get(`/insights/boards/${id}/data`, values); }
    catch (e) { return fill(page, h("a", { href: "/app/insights", class: "text-sm text-ink-3 hover:text-ink" }, "← Insights"), resultBlock({ error: { code: e.code || "error", detail: errText(e), hint: e.hint } })); }
    const b = data.board;
    document.title = `${b.title} — Insights — SORlean`;
    const mayEdit = canWrite("core") && (b.owner_id === me() || (b.is_shared && isCurator()));
    const inputs = data.filters.map((f) => ({ f, input: h("input", { class: "input h-8 text-sm", value: f.raw ?? "", placeholder: f.kind === "date" ? "start_of_year" : "", "aria-label": f.label }) }));
    const apply = () => { const v = Object.fromEntries(inputs.map(({ f, input }) => [f.name, input.value.trim()]).filter(([, x]) => x)); setQuery(v); draw(v); };
    const filterBar = data.filters.length || mayEdit ? h("form", { class: "flex flex-wrap items-end gap-2", onsubmit: (e) => { e.preventDefault(); apply(); } },
      inputs.map(({ f, input }) => h("label", { class: "text-2xs text-ink-3 space-y-0.5" }, h("span", { class: "block" }, f.label), input,
        f.error ? h("span", { class: "block text-rose-600" }, f.error) : null)),
      data.filters.length ? h("button", { type: "submit", class: "btn btn-sm" }, "Apply") : null,
      mayEdit ? h("button", { type: "button", class: "btn btn-ghost btn-sm", onclick: () => filterDialog(b, reload) }, icon("filter", "w-3.5 h-3.5"), "Add filter") : null) : null;
    const cardEl = (c, i) => {
      const span = c.width === 3 ? "lg:col-span-3" : c.width === 2 ? "lg:col-span-2" : "";
      const move = async (d) => {
        const other = data.cards[i + d]; if (!other) return;
        try { await Promise.all([patch(`/core/insight_board_cards/${c.card_id}`, { position: i + d }), patch(`/core/insight_board_cards/${other.card_id}`, { position: i })]); reload(); }
        catch (e) { toast(errText(e), { kind: "error" }); }
      };
      return h("div", { class: `card p-4 space-y-3 min-w-0 ${span}`, "data-card": "" },
        h("div", { class: "flex items-start gap-2" },
          c.question_id ? h("a", { href: `/app/insights/questions/${c.question_id}`, class: "text-sm font-semibold flex-1 min-w-0 hover:text-accent" }, c.title) : h("p", { class: "text-sm font-semibold flex-1" }, c.title),
          verifiedBadge({ verified_at: c.verified || null })),
        editing && mayEdit ? h("div", { class: "flex flex-wrap gap-1" },
          h("button", { type: "button", class: "btn btn-sm", disabled: i === 0, "aria-label": "Move earlier", onclick: () => move(-1) }, icon("chevronLeft", "w-3.5 h-3.5")),
          h("button", { type: "button", class: "btn btn-sm", disabled: i === data.cards.length - 1, "aria-label": "Move later", onclick: () => move(1) }, icon("chevronRight", "w-3.5 h-3.5")),
          h("button", { type: "button", class: "btn btn-sm", onclick: async () => { try { await patch(`/core/insight_board_cards/${c.card_id}`, { width: (c.width % 3) + 1 }); reload(); } catch (e) { toast(errText(e), { kind: "error" }); } } },
            icon("columns", "w-3.5 h-3.5"), `Width ${c.width}`),
          c.question_id ? h("button", { type: "button", class: "btn btn-sm", onclick: () => mapDialog(c, data.filters, reload) }, "Parameters") : null,
          h("button", { type: "button", class: "btn btn-sm btn-danger", onclick: async () => { try { await del(`/core/insight_board_cards/${c.card_id}`); reload(); } catch (e) { toast(errText(e), { kind: "error" }); } } },
            icon("trash", "w-3.5 h-3.5"), "Remove")) : null,
        resultBlock(c, { compact: true }));
    };
    fill(page,
      h("a", { href: "/app/insights", class: "text-sm text-ink-3 hover:text-ink" }, "← Insights"),
      h("div", { class: "flex flex-wrap items-start gap-2" },
        h("div", { class: "flex-1 min-w-[14rem]" }, h("h1", { class: "text-lg font-semibold tracking-tight flex items-center gap-2" }, b.title, sharedBadge(b)),
          b.description ? h("p", { class: "text-sm text-ink-3 mt-0.5" }, b.description) : null),
        h("button", { type: "button", class: "btn btn-sm", onclick: reload }, icon("restore", "w-3.5 h-3.5"), "Refresh"),
        canWrite("core") ? h("button", { type: "button", class: "btn btn-sm", onclick: () => subscribeDialog({ board: true, id: b.id, title: b.title }) }, icon("send", "w-3.5 h-3.5"), "Subscribe") : null,
        mayEdit ? h("button", { type: "button", class: "btn btn-sm", onclick: () => shareDialog(b, data.filters, reload) }, icon("external", "w-3.5 h-3.5"), "Share") : null,
        mayEdit ? h("button", { type: "button", class: "btn btn-sm" + (editing ? " btn-primary" : ""), onclick: () => { editing = !editing; draw(currentFilters()); } }, icon("edit", "w-3.5 h-3.5"), editing ? "Done" : "Edit layout") : null,
        mayEdit ? h("button", { type: "button", class: "btn btn-ghost btn-sm", "aria-label": "Board settings", onclick: () => boardSettingsDialog(b, reload) }, icon("settings", "w-3.5 h-3.5")) : null),
      filterBar,
      data.cards.length ? h("div", { class: "grid grid-cols-1 lg:grid-cols-3 gap-4" }, data.cards.map(cardEl))
        : empty("This board is empty", "Ask the assistant a question and press Pin to board under the answer, or pin a saved question from its page.",
          h("a", { href: "/app/assistant", class: "btn btn-primary" }, "Ask the assistant")),
      h("p", { class: "text-2xs text-ink-3" }, `Each card ran as ${state.displayName}, with your permissions.`));
  }
  if (query.edit === "1") editing = true;
  draw(currentFilters());
}

// ------------------------------------------------------------------ /app/insights/questions/:id
export async function renderInsightQuestion(main, id, query = {}) {
  document.title = "Question — Insights — SORlean";
  const page = h("div", { class: "px-4 sm:px-6 py-5 space-y-4 animate-fade-in max-w-4xl mx-auto" }, h("p", { class: "text-sm text-ink-3" }, "Running the question…"));
  clear(main).append(page);
  const reload = () => draw();
  async function draw() {
    let q, r, alerts = [];
    try {
      q = await get(`/core/insight_questions/${id}`, { fields: "id,title,prompt,sql_text,chart,params,is_shared,verified_at,verified_by,owner_id,updated_at" });
      const values = Object.fromEntries(new URLSearchParams(location.search));
      [r, alerts] = await Promise.all([post(`/insights/questions/${id}/run`, { params: values }),
        get("/core/insight_alerts", { filter: { question_id: q.id }, fields: "id,column_name,op,threshold,last_state,active", limit: 50 }).then((x) => x.data).catch(() => [])]);
    } catch (e) { return fill(page, h("a", { href: "/app/insights?tab=questions", class: "text-sm text-ink-3 hover:text-ink" }, "← Questions"), resultBlock({ error: { code: e.code || "error", detail: errText(e), hint: e.hint } })); }
    document.title = `${q.title} — Insights — SORlean`;
    const mine = q.owner_id === me(), mayEdit = canWrite("core") && (mine || (q.is_shared && isCurator()));
    const inputs = (q.params || []).map((p) => ({ p, input: h("input", { class: "input h-8 text-sm", value: (r.params || {})[p.name] ?? "", placeholder: p.kind === "date" ? "start_of_year" : "" }) }));
    const numeric = (r.columns || []).filter((c) => (r.rows || []).some((x) => x[c] !== null) && (r.rows || []).every((x) => x[c] === null || !isNaN(Number(x[c]))));
    const verifyBtn = canWrite("core") && mayVerify(q.sql_text) ? h("button", { type: "button", class: "btn btn-sm", onclick: async () => {
      try { await action("core", q.verified_at ? "insight_question_unverify" : "insight_question_verify", { question_id: q.id }); toast(q.verified_at ? "Verification withdrawn" : "Verified: the assistant now uses it as an example"); reload(); }
      catch (e) { toast(errText(e), { kind: "error", hint: e.hint }); } } }, icon(q.verified_at ? "x" : "shield", "w-3.5 h-3.5"), q.verified_at ? "Withdraw verification" : "Verify") : null;
    fill(page,
      h("a", { href: "/app/insights?tab=questions", class: "text-sm text-ink-3 hover:text-ink" }, "← Questions"),
      h("div", { class: "flex flex-wrap items-start gap-2" },
        h("div", { class: "flex-1 min-w-[14rem]" },
          h("h1", { class: "text-lg font-semibold tracking-tight flex flex-wrap items-center gap-2" }, q.title, sharedBadge(q), verifiedBadge(q)),
          q.prompt ? h("p", { class: "text-sm text-ink-3 mt-0.5" }, `Asked as “${q.prompt}”`) : null),
        canWrite("core") ? h("button", { type: "button", class: "btn btn-sm", onclick: () => pinDialog({ ...q, params: q.params }) }, icon("grid", "w-3.5 h-3.5"), "Pin to board") : null,
        canWrite("core") ? h("button", { type: "button", class: "btn btn-sm", onclick: () => subscribeDialog({ id: q.id, title: q.title }) }, icon("send", "w-3.5 h-3.5"), "Subscribe") : null,
        canWrite("core") && numeric.length ? h("button", { type: "button", class: "btn btn-sm", onclick: () => alertDialog(q, numeric) }, icon("alert", "w-3.5 h-3.5"), "Alert me") : null,
        verifyBtn,
        mayEdit ? h("button", { type: "button", class: "btn btn-sm", onclick: () => questionEditDialog(q, reload) }, icon("edit", "w-3.5 h-3.5"), "Edit") : null,
        mine ? h("button", { type: "button", class: "btn btn-sm", onclick: async () => {
          try { await patch(`/core/insight_questions/${q.id}`, { is_shared: !q.is_shared }); toast(q.is_shared ? "Now private" : "Shared with the company"); reload(); }
          catch (e) { toast(errText(e), { kind: "error", hint: e.hint }); } } }, q.is_shared ? "Make private" : "Share") : null,
        mine ? h("button", { type: "button", class: "btn btn-ghost btn-sm", "aria-label": "Delete question", onclick: async () => {
          if (!(await confirmDialog({ title: "Delete this question?", message: "It moves to the trash and leaves every board it is on.", confirmLabel: "Delete", danger: true }))) return;
          try { await del(`/core/insight_questions/${q.id}`); toast("Question deleted"); navigate("/app/insights?tab=questions"); } catch (e) { toast(errText(e), { kind: "error", hint: e.hint }); } } }, icon("trash", "w-3.5 h-3.5")) : null),
      inputs.length ? h("form", { class: "flex flex-wrap items-end gap-2", onsubmit: (e) => { e.preventDefault(); setQuery(Object.fromEntries(inputs.map(({ p, input }) => [p.name, input.value.trim()]))); draw(); } },
        inputs.map(({ p, input }) => h("label", { class: "text-2xs text-ink-3 space-y-0.5" }, h("span", { class: "block" }, p.label || p.name), input)),
        h("button", { type: "submit", class: "btn btn-sm" }, "Run")) : null,
      h("div", { class: "card p-4 space-y-3" }, resultBlock(r),
        h("p", { class: "text-2xs text-ink-3" }, `Ran as ${state.displayName} in ${r.ms} ms`, r.truncated ? " · first 500 rows" : "")),
      sqlDetails(q.sql_text, { open: false }),
      alerts.length ? h("div", { class: "card p-4 space-y-2" }, h("p", { class: "text-sm font-semibold" }, "Alerts on this question"),
        alerts.map((a) => h("p", { class: "text-sm text-ink-2" }, `${a.column_name} ${Object.fromEntries(OPS)[a.op]} ${a.threshold ?? ""}`, " · ",
          a.active ? (a.last_state === "triggered" ? "triggered" : "watching") : "paused")),
        h("a", { href: "/app/insights?tab=delivery", class: "text-xs text-accent hover:underline" }, "Manage alerts")) : null,
      q.verified_at ? null : h("p", { class: "text-xs text-ink-3" }, mayVerify(q.sql_text)
        ? "Check the SQL against what the title says, then press Verify: the assistant uses verified questions as examples, and only verified boards can be shared outside SORlean."
        : `Not verified yet. Someone who designs ${domainsOf(q.sql_text).join(", ") || "the core domain"} can verify it.`));
  }
  draw();
}
