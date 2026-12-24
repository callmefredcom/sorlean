// Help Docs: one set of Markdown pages (client/public/docs/*.md, listed in manifest.json) rendered by two heads —
// the public site at /docs (docs.html) and the in-app reference at /app/help. Rendering builds DOM nodes, never HTML
// strings. Search indexes every page section in the browser; the onboarding checklist keeps its progress per viewer.
import { h, icon, clear, fill, copyButton, wordmark, toast } from "./ui.js";
import "./deploy.js";

const BASE = "/app/docs/";
let manifestP = null;
const pageCache = new Map();

export function loadManifest() {
  return (manifestP ??= fetch(BASE + "manifest.json", { cache: "no-cache" }).then((r) => {
    if (!r.ok) throw new Error("The help docs index could not be loaded.");
    return r.json();
  }).catch((e) => { manifestP = null; throw e; }));
}

export function loadPage(slug) {
  if (!pageCache.has(slug)) {
    pageCache.set(slug, fetch(BASE + encodeURIComponent(slug) + ".md", { cache: "no-cache" }).then((r) => {
      // unknown paths under /app/ come back as the app shell (200, text/html): that is a missing page
      if (!r.ok || /html/.test(r.headers.get("content-type") || "")) throw Object.assign(new Error("Page not found"), { status: r.ok ? 404 : r.status });
      return r.text();
    }).catch((e) => { pageCache.delete(slug); throw e; }));
  }
  return pageCache.get(slug);
}

export const slugify = (s) => String(s).toLowerCase().replace(/[`*_[\]()]/g, "").replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "");

// ------------------------------------------------------------------ onboarding progress (per viewer, best effort)
const PROGRESS_KEY = "sorlean.onboarding";
export function readProgress() {
  try { return JSON.parse(localStorage.getItem(PROGRESS_KEY) || "{}") || {}; } catch { return {}; }
}
function writeProgress(p) {
  try { localStorage.setItem(PROGRESS_KEY, JSON.stringify(p)); } catch { /* private mode: progress lasts for this page only */ }
  window.dispatchEvent(new CustomEvent("sorlean:onboarding", { detail: p }));
}
/** {done, total} of the onboarding checklist on the "start" page. */
export async function onboardingStatus() {
  const md = await loadPage("start");
  const ids = [...md.matchAll(/^- ([a-z0-9-]+) \|/gm)].map((m) => m[1]);
  const p = readProgress();
  return { done: ids.filter((id) => p[id]).length, total: ids.length };
}

// ------------------------------------------------------------------ inline Markdown
function inline(text, ctx) {
  const out = [];
  const re = /(`+)([\s\S]*?)\1|\*\*([^*]+)\*\*|\*([^*\s][^*]*)\*|\[([^\]]+)\]\(([^)\s]+)\)/g;
  let last = 0, m;
  while ((m = re.exec(text))) {
    if (m.index > last) out.push(...urlify(text.slice(last, m.index)));
    if (m[1]) {
      const code = h("code", { class: "font-mono text-[0.86em] px-1 py-px rounded bg-subtle border border-line text-ink break-words" }, m[2]);
      // values people paste somewhere (URLs, variables, paths, commands) get a copy button
      out.push(COPYABLE.test(m[2]) ? h("span", { class: "whitespace-nowrap" }, code, copyButton(m[2])) : code);
    }
    else if (m[3] !== undefined) out.push(h("strong", { class: "font-semibold text-ink" }, inline(m[3], ctx)));
    else if (m[4] !== undefined) out.push(h("em", {}, inline(m[4], ctx)));
    else out.push(link(m[5], m[6], ctx));
    last = re.lastIndex;
  }
  if (last < text.length) out.push(...urlify(text.slice(last)));
  return out;
}

// what people paste somewhere else: web addresses, API paths, environment variables, file names, shell commands
const COPYABLE = /:\/\/|^\/[a-z0-9_{}<>-]+\/\S+|^[A-Z][A-Z0-9]*_[A-Z0-9_]+$|^\S+\.(pem|json|xml|cod|sta|ofx|csv|sql|sh|py|env)$|^(curl|export|psql|python3|\.\/)\s/;
/** Bare web addresses in prose become links with a copy button. */
function urlify(text) {
  const parts = text.split(/(https?:\/\/[^\s<>()]*[^\s<>().,;:!?'"])/);
  return parts.map((p, i) => (i % 2
    ? h("span", { class: "whitespace-nowrap" }, h("a", { href: p, target: "_blank", rel: "noopener", class: "text-accent hover:underline underline-offset-2 break-all" }, p), copyButton(p))
    : p)).filter((p) => p !== "");
}

function link(label, href, ctx) {
  const doc = /^\/docs\/?([a-z0-9-]*)(#[a-z0-9-]+)?$/.exec(href);
  if (doc) return h("a", { href: ctx.hrefFor(doc[1] || "start", (doc[2] || "").slice(1)), class: "text-accent hover:underline underline-offset-2", "data-doc": doc[1] || "start", "data-anchor": (doc[2] || "").slice(1) }, inline(label, ctx));
  const external = /^https?:\/\//.test(href);
  const safe = external || href.startsWith("/") || href.startsWith("#") ? href : "#";
  return h("a", { href: safe, class: "text-accent hover:underline underline-offset-2", ...(external ? { target: "_blank", rel: "noopener" } : {}) },
    inline(label, ctx), external ? icon("external", "inline w-3 h-3 ml-0.5 -mt-0.5") : null);
}

// ------------------------------------------------------------------ block Markdown
const CALLOUT = {
  NOTE: { cls: "border-sky-300 bg-sky-50 text-sky-900 dark:border-sky-400/30 dark:bg-sky-400/10 dark:text-sky-100", icon: "info", label: "Note" },
  TIP: { cls: "border-emerald-300 bg-emerald-50 text-emerald-900 dark:border-emerald-400/30 dark:bg-emerald-400/10 dark:text-emerald-100", icon: "sparkles", label: "Tip" },
  WARNING: { cls: "border-amber-300 bg-amber-50 text-amber-900 dark:border-amber-400/30 dark:bg-amber-400/10 dark:text-amber-100", icon: "alert", label: "Important" },
};

/** Markdown (the subset documented in the docs brief) -> {el, title, lede, headings}. */
export function renderMarkdown(md, ctx) {
  const lines = md.replace(/\r\n?/g, "\n").split("\n");
  const blocks = [], headings = [];
  let title = "", lede = null, i = 0;
  const used = new Set();
  const anchor = (text) => { let a = slugify(text) || "section", n = 2; while (used.has(a)) a = `${slugify(text)}-${n++}`; used.add(a); return a; };

  while (i < lines.length) {
    const line = lines[i];
    if (!line.trim()) { i++; continue; }
    let m;
    if ((m = /^```(\w*)\s*$/.exec(line))) {
      const buf = []; i++;
      while (i < lines.length && !/^```\s*$/.test(lines[i])) buf.push(lines[i++]);
      i++;
      blocks.push(m[1] === "prompt" ? promptBlock(buf.join("\n"), ctx) : codeBlock(buf.join("\n"), m[1]));
      continue;
    }
    if (/^:::schema-map\s*$/.test(line)) {   // the interactive map of every table (loaded on demand)
      i++;
      while (i < lines.length && !/^:::\s*$/.test(lines[i])) i++;
      i++;
      const host = h("div", { class: "my-6" }, h("div", { class: "skeleton h-[520px] rounded-xl" }));
      import("./schema_map.js").then(({ mountSchemaMap }) => mountSchemaMap(host, { height: 520, openHref: ctx.schemaHref || null }))
        .catch(() => host.replaceChildren(h("p", { class: "text-sm text-ink-3" }, "The schema map could not be loaded here; open /openapi.json for the full contract.")));
      blocks.push(host);
      continue;
    }
    if ((m = /^:::steps\s*$/.exec(line))) {
      const buf = []; i++;
      while (i < lines.length && !/^:::\s*$/.test(lines[i])) buf.push(lines[i++]);
      i++;
      blocks.push(stepsBlock(buf, ctx));
      continue;
    }
    if ((m = /^:::(bars|matrix|faq|cost|contact)(?:\s+(.*))?$/.exec(line))) {   // the buyers' hub's blocks (server/seo.py draws them there); here a plain fallback
      const kind = m[1], caption = (m[2] || "").trim(), buf = [];
      i++;
      while (i < lines.length && !/^:::\s*$/.test(lines[i])) buf.push(lines[i++]);
      i++;
      if (kind === "faq") { lines.splice(i, 0, ...buf); continue; }   // questions are headings, answers paragraphs: parse them in place
      if (kind === "cost" || kind === "contact") continue;             // forms exist only on the hub's pages
      const rows = buf.filter((b) => b.trim().startsWith("- ")).map((b) => b.trim().slice(2).split("|").map((c) => c.trim()));
      if (caption) blocks.push(h("p", { class: "text-sm font-medium text-ink mt-6" }, caption));
      if (kind === "matrix") {
        const body = buf.map((b) => b.trim()).filter(Boolean).map((b) => b.replace(/^-\s+/, "").split("|").map((c) => c.trim()));
        if (body.length > 1) blocks.push(table(body, ctx));
      } else {
        blocks.push(h("ul", { class: "my-4 pl-6 list-disc space-y-1" }, rows.map((r) => h("li", { class: "text-[15px] leading-7 text-ink-2" }, `${r[0]}: ${r[1] || ""}${r[2] ? " — " + r[2] : ""}`))));
      }
      continue;
    }
    if ((m = /^:::flow(?:\s+(.*))?$/.exec(line))) {
      const buf = []; i++;
      while (i < lines.length && !/^:::\s*$/.test(lines[i])) buf.push(lines[i++]);
      i++;
      blocks.push(flowBlock(buf, (m[1] || "").trim(), ctx));
      continue;
    }
    if ((m = /^(#{1,3})\s+(.*)$/.exec(line))) {
      const level = m[1].length, text = m[2].trim();
      i++;
      if (level === 1) { title = text; continue; }
      const id = anchor(text);
      headings.push({ level, text, id });
      blocks.push(h(level === 2 ? "h2" : "h3", {
        id, class: (level === 2 ? "text-xl font-semibold tracking-tight mt-11 mb-3 pt-1 border-t border-line" : "text-base font-semibold mt-7 mb-2") + " text-ink scroll-mt-24 group",
      }, inline(text, ctx), h("a", { href: "#" + id, class: "ml-2 text-ink-3 opacity-0 group-hover:opacity-100 focus:opacity-100 no-underline", "aria-label": `Link to ${text}`, "data-anchor-link": id }, "#")));
      continue;
    }
    if (/^---+\s*$/.test(line)) { blocks.push(h("hr", { class: "my-8 border-line" })); i++; continue; }
    if (/^>\s?/.test(line)) {
      const buf = [];
      while (i < lines.length && /^>\s?/.test(lines[i])) buf.push(lines[i++].replace(/^>\s?/, ""));
      const kind = /^\[!(NOTE|TIP|WARNING)\]\s*$/.exec(buf[0] || "");
      const c = CALLOUT[kind ? kind[1] : "NOTE"];
      const body = kind ? buf.slice(1) : buf;
      blocks.push(h("div", { class: `my-5 rounded-lg border px-4 py-3 text-[14.5px] leading-6 flex gap-3 ${c.cls}`, role: "note" },
        icon(c.icon, "w-4 h-4 mt-1 shrink-0"),
        h("div", { class: "space-y-2 min-w-0" }, h("p", { class: "font-semibold text-sm" }, c.label), paragraphs(body, ctx))));
      continue;
    }
    if (/^\|.*\|\s*$/.test(line) && /^\|\s*:?-{2,}/.test(lines[i + 1] || "")) {
      const rows = [];
      while (i < lines.length && /^\|.*\|\s*$/.test(lines[i])) rows.push(lines[i++]);
      blocks.push(table(rows, ctx));
      continue;
    }
    if (/^\s*(-|\d+\.)\s+/.test(line)) {
      const buf = [];
      while (i < lines.length && (/^\s*(-|\d+\.)\s+/.test(lines[i]) || (/^\s{2,}\S/.test(lines[i]) && buf.length))) buf.push(lines[i++]);
      blocks.push(list(buf, ctx));
      continue;
    }
    const buf = [];
    while (i < lines.length && lines[i].trim() && !/^(#{1,3}\s|```|>|\||:::|---+\s*$|\s*(-|\d+\.)\s)/.test(lines[i])) buf.push(lines[i++].trim());
    if (!buf.length) { buf.push(lines[i++].trim()); }
    const p = h("p", { class: "my-4 text-[15px] leading-7 text-ink-2" }, inline(buf.join(" "), ctx));
    if (lede === null && !headings.length && blocks.length === 0) { lede = buf.join(" "); p.className = "my-4 text-lg leading-8 text-ink-2"; }
    blocks.push(p);
  }
  return { el: h("div", { class: "docs-article min-w-0" }, blocks), title, lede, headings };
}

function paragraphs(lines, ctx) {
  return lines.join("\n").split(/\n\s*\n/).filter((s) => s.trim()).map((s) => h("p", {}, inline(s.replace(/\n/g, " ").trim(), ctx)));
}

function list(lines, ctx) {
  // nested lists by indentation; a list is ordered when its first item starts with "1."
  const root = { children: [] };
  const stack = [{ indent: -1, node: root }];
  for (const raw of lines) {
    const m = /^(\s*)(-|\d+\.)\s+(.*)$/.exec(raw);
    const top = stack[stack.length - 1].node;
    if (!m) { if (top !== root) top.text += " " + raw.trim(); continue; }
    const indent = m[1].length;
    while (stack.length > 1 && indent <= stack[stack.length - 1].indent) stack.pop();
    const item = { text: m[3], ordered: m[2] !== "-", children: [] };
    stack[stack.length - 1].node.children.push(item);
    stack.push({ indent, node: item });
  }
  const draw = (items, depth) => {
    const ordered = items[0]?.ordered;
    return h(ordered ? "ol" : "ul", { class: (ordered ? "list-decimal" : "list-disc") + " pl-6 space-y-1.5 text-[15px] leading-7 text-ink-2 marker:text-ink-3 " + (depth ? "mt-1.5" : "my-4") },
      items.map((c) => h("li", { class: "pl-1" }, inline(c.text, ctx), c.children.length ? draw(c.children, depth + 1) : null)));
  };
  return draw(root.children, 0);
}

function table(rows, ctx) {
  const cells = (r) => r.trim().replace(/^\||\|$/g, "").split("|").map((c) => c.trim());
  const head = cells(rows[0]);
  return h("div", { class: "my-5 overflow-x-auto scroll-thin rounded-lg border border-line" }, h("table", { class: "w-full text-sm" },
    h("thead", { class: "bg-subtle" }, h("tr", {}, head.map((c) => h("th", { scope: "col", class: "text-left font-semibold text-ink px-3 py-2 whitespace-nowrap" }, inline(c, ctx))))),
    h("tbody", { class: "divide-y divide-line" }, rows.slice(2).map((r) => h("tr", {}, cells(r).map((c) => h("td", { class: "px-3 py-2 align-top text-ink-2 leading-6" }, inline(c, ctx))))))));
}

function codeBlock(code, lang) {
  const btn = h("button", { type: "button", class: "absolute top-2 right-2 btn btn-sm", "aria-label": "Copy code" }, icon("copy", "w-3.5 h-3.5"), "Copy");
  btn.addEventListener("click", async () => {
    try { await navigator.clipboard.writeText(code); btn.lastChild.textContent = "Copied"; setTimeout(() => { btn.lastChild.textContent = "Copy"; }, 1500); }
    catch { btn.lastChild.textContent = "Select and copy"; }
  });
  return h("div", { class: "relative group my-5" },
    lang ? h("span", { class: "absolute top-2 left-3 text-2xs uppercase tracking-wide text-ink-3 font-medium" }, lang) : null,
    // prose to paste (```text: a prompt, a question) wraps; code and configuration keep their lines and scroll
    h("pre", { class: "rounded-lg border border-line bg-subtle pl-4 pr-24 pb-3.5 scroll-thin text-[13px] leading-6 font-mono text-ink " + (lang ? "pt-7" : "pt-3.5")
      + (lang === "text" ? " whitespace-pre-wrap break-words" : " overflow-x-auto"), tabindex: "0" }, h("code", {}, code)),
    btn);
}

// "```prompt": a prompt for a coding agent (the extension prompts): copy it, download it as <page>.md, and the command
// that runs the downloaded file with Claude Code or Codex. The agent choice is remembered per viewer, best effort.
const AGENT_KEY = "sorlean.agent";
// prompts are written hard-wrapped in Markdown: a wrapped line joins the one above. List items keep their own line
// (their indented continuations join them), as do HEADINGS and indented lines under prose, such as commands.
function unwrap(text) {
  const out = [];
  let item = false, prose = false;
  for (const line of text.split("\n")) {
    if (/^\s*(-|\d+\.)\s/.test(line)) { out.push(line); item = true; prose = false; }
    else if (!line.trim() || /^[A-Z][A-Z0-9 ()/&,-]+$/.test(line)) { out.push(line); item = prose = false; }
    else if (/^\s/.test(line)) { if (item) out[out.length - 1] += " " + line.trim(); else { out.push(line); prose = false; } }
    else if ((prose || item) && /^[a-z(`"']/.test(line)) out[out.length - 1] += " " + line;
    else { out.push(line); prose = true; item = false; }
  }
  return out.join("\n");
}
function promptBlock(text, ctx) {
  text = unwrap(text);
  const file = `${ctx.slug || "sorlean-prompt"}.md`;
  let agent = "claude";
  try { agent = localStorage.getItem(AGENT_KEY) === "codex" ? "codex" : "claude"; } catch { /* storage blocked: Claude Code */ }
  const command = () => `${agent} "$(cat ~/Downloads/${file})"`;
  const cmd = h("code", { class: "font-mono text-[13px] text-ink break-all" });
  const seg = h("div", { class: "seg", role: "group", "aria-label": "Coding agent" });
  const refresh = () => {
    cmd.textContent = command();
    for (const b of seg.children) b.setAttribute("aria-pressed", String(b.dataset.agent === agent));
  };
  for (const [k, l] of [["claude", "Claude Code"], ["codex", "Codex"]]) {
    seg.append(h("button", { type: "button", "data-agent": k, onclick: () => { agent = k; try { localStorage.setItem(AGENT_KEY, k); } catch { /* not remembered */ } refresh(); } }, l));
  }
  const copy = (value, done) => navigator.clipboard.writeText(value).then(() => toast(done),
    () => toast("Copying is blocked here: select the text, or download the file", { kind: "error" }));
  const download = () => {
    const url = URL.createObjectURL(new Blob([text + "\n"], { type: "text/markdown" }));
    const a = h("a", { href: url, download: file }); document.body.append(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 2000);
    toast(`Saved ${file}`, { hint: "Run it from your SORlean repository with the command below the prompt." });
  };
  refresh();
  return h("div", { class: "my-6 rounded-xl border border-line bg-surface shadow-sm overflow-hidden" },
    h("div", { class: "flex flex-wrap items-center gap-2 px-4 py-3 border-b border-line" },
      h("span", { class: "text-sm font-semibold text-ink mr-auto flex items-center gap-2" }, icon("sparkles", "w-4 h-4 text-accent"), "Prompt for your coding agent"),
      h("button", { type: "button", class: "btn btn-sm btn-primary", onclick: () => copy(text, "Prompt copied") }, icon("copy", "w-3.5 h-3.5"), "Copy prompt"),
      h("button", { type: "button", class: "btn btn-sm", onclick: download }, icon("download", "w-3.5 h-3.5"), "Download .md")),
    h("pre", { class: "max-h-[420px] overflow-auto scroll-thin bg-subtle px-4 py-3.5 text-[12.5px] leading-6 font-mono text-ink whitespace-pre-wrap", tabindex: "0", "aria-label": "The prompt" }, h("code", {}, text)),
    h("div", { class: "px-4 py-3 border-t border-line space-y-2" },
      h("div", { class: "flex flex-wrap items-center gap-2" }, h("span", { class: "text-sm text-ink-2" }, "Run the downloaded file with"), seg),
      h("div", { class: "flex items-start gap-2 rounded-lg border border-line bg-subtle px-3 py-2" },
        h("span", { class: "text-ink-3 font-mono text-[13px] select-none", "aria-hidden": "true" }, "$"),
        h("div", { class: "flex-1 min-w-0" }, cmd),
        h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm -my-1", "aria-label": "Copy the command", onclick: () => copy(command(), "Command copied") }, icon("copy", "w-3.5 h-3.5")))));
}

// ":::flow Caption" — a workflow diagram: one node per line, "- kind | Title | note", drawn as boxes joined by arrows
// (a row on wide screens, a column on phones). The kind colours the box: person (someone does it), action (a call to
// the API or a function), auto (the database does it by itself), event (something emitted), state (where the record
// stands), decision. A line "-> words" labels the arrow after the node above it.
const FLOW_KINDS = {
  person:   ["userCheck", "border-violet-300 dark:border-violet-500/40 bg-violet-50 dark:bg-violet-500/10", "Someone does this"],
  action:   ["bolt",      "border-accent/40 bg-accent-soft/60", "An action: a call to the API or a function"],
  auto:     ["database",  "border-emerald-300 dark:border-emerald-500/40 bg-emerald-50 dark:bg-emerald-500/10", "The database does this by itself"],
  event:    ["pulse",     "border-amber-300 dark:border-amber-500/40 bg-amber-50 dark:bg-amber-500/10", "An event other things can react to"],
  state:    ["grid",      "border-line bg-surface", "Where the record stands"],
  decision: ["workflow",  "border-line-strong bg-subtle", "A choice"],
};
function flowBlock(lines, caption, ctx) {
  const nodes = [];
  for (const raw of lines) {
    const l = raw.trim();
    let m;
    if ((m = /^->\s*(.*)$/.exec(l)) && nodes.length) nodes[nodes.length - 1].arrow = m[1].trim();
    else if ((m = /^- (\w+) \| ([^|]+)(?:\| (.*))?$/.exec(l))) nodes.push({ kind: FLOW_KINDS[m[1]] ? m[1] : "state", title: m[2].trim(), note: (m[3] || "").trim(), arrow: "" });
  }
  const items = [];
  nodes.forEach((n, idx) => {
    const [ic, cls, tip] = FLOW_KINDS[n.kind];
    items.push(h("div", { class: `flex-1 min-w-[11rem] max-w-xs rounded-lg border px-3 py-2.5 ${cls}`, title: tip, role: "listitem" },
      h("div", { class: "flex items-center gap-1.5 text-sm font-medium text-ink" }, icon(ic, "w-3.5 h-3.5 shrink-0 opacity-70"), n.title),
      n.note ? h("p", { class: "text-xs text-ink-2 leading-5 mt-1" }, inline(n.note, ctx)) : null));
    if (idx < nodes.length - 1) items.push(h("div", { class: "flex md:flex-col items-center gap-1 text-ink-3 self-center px-1", "aria-hidden": "true" },
      h("span", { class: "md:hidden" }, icon("chevronDown", "w-4 h-4")), h("span", { class: "hidden md:inline" }, icon("chevronRight", "w-4 h-4")),
      n.arrow ? h("span", { class: "text-2xs whitespace-nowrap max-w-[7rem] md:max-w-[6rem] truncate", title: n.arrow }, n.arrow) : null));
  });
  return h("figure", { class: "my-6" },
    h("div", { class: "flex flex-col md:flex-row md:flex-wrap items-stretch md:items-start gap-2 rounded-xl border border-line bg-subtle/40 p-3", role: "list", "aria-label": caption || "Workflow" }, items),
    caption ? h("figcaption", { class: "text-xs text-ink-3 mt-2" }, inline(caption, ctx)) : null);
}

// ":::steps" — one line per step: "- id | Title | link | description"
function stepsBlock(lines, ctx) {
  const steps = lines.map((l) => /^- ([a-z0-9-]+) \| ([^|]+)\| ([^|]*)\| (.*)$/.exec(l.trim())).filter(Boolean)
    .map((m) => ({ id: m[1], title: m[2].trim(), href: m[3].trim(), text: m[4].trim() }));
  const bar = h("div", { class: "h-full rounded-full bg-accent transition-[width] duration-300", style: "width:0%" });
  const count = h("span", { class: "text-sm text-ink-2 tabular-nums" });
  const items = h("ol", { class: "divide-y divide-line" });
  const reset = h("button", { type: "button", class: "btn btn-sm btn-ghost text-ink-3" }, "Start over");
  const draw = () => {
    const p = readProgress();
    const done = steps.filter((s) => p[s.id]).length;
    bar.style.width = `${Math.round((100 * done) / Math.max(1, steps.length))}%`;
    count.textContent = done === steps.length ? `All ${steps.length} steps done — you know your way around.` : `${done} of ${steps.length} done`;
    reset.hidden = done === 0;
    fill(items, steps.map((s, n) => {
      const isDone = !!p[s.id];
      const box = h("input", { type: "checkbox", class: "mt-1 h-4 w-4 rounded border-line-strong text-accent focus:ring-accent cursor-pointer", checked: isDone, "aria-label": `Mark “${s.title}” as done` });
      box.addEventListener("change", () => { const q = readProgress(); if (box.checked) q[s.id] = Date.now(); else delete q[s.id]; writeProgress(q); draw(); });
      const go = s.href ? h("a", { href: ctx.appHref(s.href), class: "btn btn-sm " + (isDone ? "" : "btn-primary"), ...(ctx.external && s.href.startsWith("/app/") ? { target: "_blank", rel: "noopener" } : {}) },
        isDone ? "Open again" : "Do it", icon("chevronRight", "w-3.5 h-3.5")) : null;
      go?.addEventListener("click", () => { const q = readProgress(); q[s.id] = q[s.id] || Date.now(); writeProgress(q); setTimeout(draw, 0); });
      return h("li", { class: "flex items-start gap-3 py-3.5 px-4 " + (isDone ? "bg-subtle/60" : "") },
        box,
        h("div", { class: "flex-1 min-w-0" },
          h("p", { class: "font-medium text-[15px] " + (isDone ? "text-ink-3 line-through decoration-ink-3/50" : "text-ink") }, h("span", { class: "text-ink-3 tabular-nums mr-1.5" }, `${n + 1}.`), s.title),
          h("p", { class: "text-sm text-ink-2 leading-6 mt-0.5" }, inline(s.text, ctx))),
        go);
    }));
  };
  reset.addEventListener("click", () => { writeProgress({}); draw(); });
  window.addEventListener("sorlean:onboarding", () => { if (items.isConnected) draw(); });
  draw();
  return h("section", { class: "my-6 rounded-xl border border-line bg-surface shadow-sm overflow-hidden", "aria-label": "Onboarding checklist" },
    h("div", { class: "px-4 pt-4 pb-3 space-y-2 border-b border-line" },
      h("div", { class: "flex items-center gap-2" }, icon("checkSquare", "w-4 h-4 text-accent"), h("p", { class: "font-semibold text-ink flex-1" }, "Your progress"), reset),
      h("div", { class: "h-1.5 rounded-full bg-subtle overflow-hidden", role: "presentation" }, bar), count),
    items);
}

// ------------------------------------------------------------------ search
let indexP = null;
/** Every page split into sections at ## / ### headings: {slug, page, section, heading, anchor, text, keywords}. */
export function searchIndex() {
  return (indexP ??= (async () => {
    const man = await loadManifest();
    const pages = await Promise.all(man.pages.map((p) => loadPage(p.slug).then((md) => [p, md]).catch(() => [p, ""])));
    const out = [];
    for (const [p, md] of pages) {
      let heading = null, anchorId = "", buf = [];
      const used = new Set();
      const push = () => out.push({ slug: p.slug, page: p.title, section: p.section, heading, anchor: anchorId, text: plain(buf.join(" ")), keywords: (p.keywords || []).join(" "), summary: p.summary });
      let inCode = false;
      for (const line of md.split("\n")) {
        if (/^```/.test(line)) { inCode = !inCode; buf.push(" "); continue; }
        const m = !inCode && /^(#{2,3})\s+(.*)$/.exec(line);
        if (m) {
          push();
          heading = m[2].trim();
          let a = slugify(heading) || "section", n = 2; while (used.has(a)) a = `${slugify(heading)}-${n++}`; used.add(a);
          anchorId = a; buf = [];
        } else if (!/^#\s/.test(line)) buf.push(line);
      }
      push();
    }
    return out;
  })().catch((e) => { indexP = null; throw e; }));
}

const plain = (s) => s.replace(/```[\s\S]*?```/g, " ").replace(/:::schema-map[\s\S]*?:::/g, " ").replace(/:::flow[\s\S]*?:::/g, (b) => b.replace(/^- \w+ \|/gm, " ").replace(/^->/gm, " ").replace(/\|/g, " ").replace(/:::(flow)?/g, " ")).replace(/:::steps[\s\S]*?:::/g, (b) => b.replace(/^- [a-z0-9-]+ \|/gm, " ").replace(/\|\s*\/app\/\S*\s*\|/g, ". ").replace(/\|/g, " ").replace(/:::(steps)?/g, " ")).replace(/\[([^\]]+)\]\([^)]+\)/g, "$1")
  .replace(/[`*>#|]/g, " ").replace(/\[!(NOTE|TIP|WARNING)\]/g, " ").replace(/\s+/g, " ").trim();

const norm = (s) => s.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "");

/** Ranked suggestions for a query (prefix match per word; titles and headings weigh more than body text). */
export async function search(q, limit = 8) {
  const words = norm(q).split(/[^a-z0-9_]+/).filter((w) => w.length > 1 || /\d/.test(w));
  if (!words.length) return [];
  const idx = await searchIndex();
  const scored = [];
  for (const e of idx) {
    const title = norm(e.page), head = norm(e.heading || ""), kw = norm(e.keywords), body = norm(e.text), sum = norm(e.summary || "");
    let score = 0, all = true;
    for (const w of words) {
      const re = new RegExp("(^|[^a-z0-9])" + w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
      let s = 0;
      if (re.test(head)) s += 8;
      if (re.test(title)) s += e.heading ? 3 : 9;
      if (!e.heading && re.test(kw)) s += 6;
      if (!e.heading && re.test(sum)) s += 3;
      const hits = (body.match(new RegExp("(^|[^a-z0-9])" + w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "g")) || []).length;
      s += Math.min(hits, 4);
      if (!s) all = false;
      score += s;
    }
    if (!all || !score) continue;
    const phrase = norm(q).trim();
    if (phrase.includes(" ") && (head.includes(phrase) || body.includes(phrase))) score += 6;
    scored.push({ ...e, score, snippet: snippet(e.text || e.summary || "", words) });
  }
  scored.sort((a, b) => b.score - a.score || (a.heading ? 1 : 0) - (b.heading ? 1 : 0));
  const seen = new Set(), out = [];
  for (const s of scored) { const k = s.slug + "#" + s.anchor; if (seen.has(k)) continue; seen.add(k); out.push(s); if (out.length >= limit) break; }
  return out;
}

function snippet(text, words) {
  const t = norm(text);
  let at = -1;
  for (const w of words) { const i = t.indexOf(w); if (i >= 0 && (at < 0 || i < at)) at = i; }
  const start = Math.max(0, at - 50);
  return (start ? "…" : "") + text.slice(start, start + 150).trim() + (text.length > start + 150 ? "…" : "");
}

function highlight(text, words) {
  if (!words.length) return [text];
  const re = new RegExp("(" + words.map((w) => w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("|") + ")", "gi");
  return text.split(re).map((part, i) => (i % 2 ? h("mark", { class: "bg-accent-soft text-ink rounded px-0.5" }, part) : part));
}

/**
 * The docs search box with instant suggestions (ARIA combobox): type to search every section; arrows move, Enter opens,
 * Escape closes. opts: {hrefFor(slug, anchor), onPick(slug, anchor) (else the link is followed), placeholder, autofocus}.
 */
export function searchBox(opts) {
  const id = "docs-sugg-" + Math.random().toString(36).slice(2, 8);
  const input = h("input", {
    type: "search", class: "input pl-9 pr-12 h-10 w-full", placeholder: opts.placeholder || "Search the docs…", autocomplete: "off", spellcheck: "false",
    role: "combobox", "aria-expanded": "false", "aria-controls": id, "aria-autocomplete": "list", "aria-label": "Search the help docs",
  });
  const listEl = h("ul", { id, role: "listbox", class: "absolute left-0 right-0 top-full mt-1.5 z-50 max-h-[min(70vh,480px)] overflow-y-auto scroll-thin rounded-lg border border-line bg-surface shadow-pop py-1", hidden: true });
  const wrap = h("div", { class: "relative w-full" },
    h("span", { class: "absolute left-3 top-1/2 -translate-y-1/2 text-ink-3 pointer-events-none" }, icon("search", "w-4 h-4")),
    input,
    h("kbd", { class: "hidden sm:inline-flex absolute right-2.5 top-1/2 -translate-y-1/2 items-center rounded border border-line px-1.5 text-2xs text-ink-3 font-sans pointer-events-none" }, "/"),
    listEl);
  let results = [], active = -1, seq = 0;

  const open = (on) => { listEl.hidden = !on; input.setAttribute("aria-expanded", on ? "true" : "false"); };
  const pick = (r) => {
    open(false); input.blur();
    if (opts.onPick) opts.onPick(r.slug, r.anchor || "");
    else location.href = opts.hrefFor(r.slug, r.anchor || "");
  };
  async function suggest() {
    const q = input.value.trim(), my = ++seq;
    let rows;
    if (!q) {
      const man = await loadManifest();
      rows = ["start", "manifesto", "api", "demo", "workflows"].map((s) => man.pages.find((p) => p.slug === s)).filter(Boolean)
        .map((p) => ({ slug: p.slug, page: p.title, heading: null, anchor: "", snippet: p.summary, section: p.section }));
    } else {
      try { rows = await search(q); } catch { rows = []; }
    }
    if (my !== seq) return;
    results = rows;
    const words = norm(q).split(/[^a-z0-9_]+/).filter(Boolean);
    fill(listEl, !q ? h("li", { class: "px-3 pt-1.5 pb-1 text-2xs uppercase tracking-wide font-semibold text-ink-3", role: "presentation" }, "Popular") : null,
      rows.length ? rows.map((r, i) => h("li", {
        id: `${id}-${i}`, role: "option", "aria-selected": "false",
        class: "mx-1 px-2.5 py-2 rounded-md cursor-pointer aria-selected:bg-accent-soft hover:bg-subtle",
        onmousedown: (e) => { e.preventDefault(); pick(r); },
        onmousemove: () => { if (active !== i) setActiveIn(i); },
      },
        h("div", { class: "flex items-center gap-1.5 text-sm min-w-0" },
          icon(r.heading ? "chevronRight" : "folder", "w-3.5 h-3.5 text-ink-3 shrink-0"),
          h("span", { class: "font-medium text-ink truncate" }, highlight(r.heading || r.page, words)),
          r.heading ? h("span", { class: "text-ink-3 truncate" }, "· ", r.page) : h("span", { class: "text-2xs text-ink-3 shrink-0" }, r.section || "")),
        r.snippet ? h("p", { class: "text-xs text-ink-3 mt-0.5 line-clamp-2 pl-5" }, highlight(r.snippet, words)) : null))
        : h("li", { class: "px-3 py-3 text-sm text-ink-3", role: "presentation" }, `No match for “${q}”. Try other words, or browse the pages.`));
    open(true);
    listEl._opts = [...listEl.querySelectorAll('[role="option"]')];   // aligned with results
    setActiveIn(q ? 0 : -1);
  }
  function setActiveIn(n) {
    active = n;
    (listEl._opts || []).forEach((li, i) => li.setAttribute("aria-selected", i === n ? "true" : "false"));
    if (n >= 0 && listEl._opts?.[n]) { input.setAttribute("aria-activedescendant", listEl._opts[n].id); listEl._opts[n].scrollIntoView({ block: "nearest" }); }
    else input.removeAttribute("aria-activedescendant");
  }
  let t = null;
  input.addEventListener("input", () => { clearTimeout(t); t = setTimeout(suggest, 60); });
  input.addEventListener("focus", () => { searchIndex().catch(() => {}); suggest(); });
  input.addEventListener("blur", () => setTimeout(() => open(false), 120));
  input.addEventListener("keydown", (e) => {
    const n = (listEl._opts || []).length;
    if (e.key === "ArrowDown") { e.preventDefault(); if (listEl.hidden) suggest(); else if (n) setActiveIn((active + 1) % n); }
    else if (e.key === "ArrowUp") { e.preventDefault(); if (n) setActiveIn((active - 1 + n) % n); }
    else if (e.key === "Enter") { if (active >= 0 && results[active]) { e.preventDefault(); pick(results[active]); } }
    else if (e.key === "Escape") { if (!listEl.hidden) { e.preventDefault(); e.stopPropagation(); open(false); } else input.blur(); }
  });
  return { el: wrap, input, focus: () => input.focus() };
}

/** "/" focuses the search box unless the person is typing somewhere. Returns a function that removes the listener. */
export function slashToSearch(box) {
  const onKey = (e) => {
    if (e.key !== "/" || e.metaKey || e.ctrlKey || e.altKey) return;
    const t = e.target;
    if (t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName))) return;
    if (!box.input.isConnected) return document.removeEventListener("keydown", onKey);
    e.preventDefault(); box.focus();
  };
  document.addEventListener("keydown", onKey);
  return () => document.removeEventListener("keydown", onKey);
}

// ------------------------------------------------------------------ page layout (shared by both heads)
/**
 * Draw the docs into `root`: page nav, article, on-page contents, previous/next.
 * opts: {slug, anchor, hrefFor(slug, anchor), appHref(href), navigate(slug, anchor), external (true on the public site),
 *        top (element placed above the article, e.g. the search box on narrow screens)}
 */
export async function renderDocs(root, opts) {
  const man = await loadManifest();
  const page = man.pages.find((p) => p.slug === opts.slug);
  const ctx = { slug: opts.slug, hrefFor: opts.hrefFor, appHref: opts.appHref || ((x) => x), external: !!opts.external, schemaHref: opts.schemaHref || null };
  const nav = h("nav", { class: "text-sm", "aria-label": "Help docs pages" },
    man.sections.map((sec) => {
      const pages = man.pages.filter((p) => p.section === sec);
      if (!pages.length) return null;
      return h("div", { class: "mb-5" },
        h("p", { class: "px-2 mb-1.5 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, sec),
        h("ul", { class: "space-y-px" }, pages.map((p) => h("li", {}, h("a", {
          href: opts.hrefFor(p.slug, ""), "data-doc": p.slug, "data-anchor": "",
          class: "block rounded-md px-2 py-1.5 " + (p.slug === opts.slug ? "bg-accent-soft text-ink font-medium" : "text-ink-2 hover:text-ink hover:bg-subtle"),
          ...(p.slug === opts.slug ? { "aria-current": "page" } : {}),
        }, p.title)))));
    }));

  let article, toc = null;
  if (!page) {
    article = h("div", { class: "py-10" }, h("h1", { class: "text-2xl font-semibold text-ink" }, "Page not found"),
      h("p", { class: "mt-3 text-ink-2" }, "This help page doesn't exist (any more). ", h("a", { href: opts.hrefFor("start", ""), "data-doc": "start", "data-anchor": "", class: "text-accent hover:underline" }, "Start here"), " or search above."));
  } else {
    let md;
    try { md = await loadPage(page.slug); }
    catch { md = `# ${page.title}\n\nThis page is being written. In the meantime: ${page.summary}`; }
    const r = renderMarkdown(md, ctx);
    const i = man.pages.indexOf(page), prev = man.pages[i - 1], next = man.pages[i + 1];
    article = h("article", { class: "min-w-0" },
      page.slug === "start" ? h("div", { class: "mb-6" }, wordmark(40, "text-3xl")) : null,
      h("p", { class: "text-xs font-medium text-accent mb-2" }, page.section),
      h("h1", { class: "text-3xl sm:text-[34px] leading-tight font-semibold tracking-tight text-ink" }, r.title || page.title),
      r.el,
      h("div", { class: "mt-14 pt-6 border-t border-line grid grid-cols-1 sm:grid-cols-2 gap-3" },
        prev ? h("a", { href: opts.hrefFor(prev.slug, ""), "data-doc": prev.slug, "data-anchor": "", class: "card p-4 hover:border-accent/50 group" },
          h("p", { class: "text-2xs text-ink-3" }, "Previous"), h("p", { class: "font-medium text-ink group-hover:text-accent" }, prev.title)) : h("span"),
        next ? h("a", { href: opts.hrefFor(next.slug, ""), "data-doc": next.slug, "data-anchor": "", class: "card p-4 hover:border-accent/50 group sm:text-right" },
          h("p", { class: "text-2xs text-ink-3" }, "Next"), h("p", { class: "font-medium text-ink group-hover:text-accent" }, next.title)) : null));
    const hs = r.headings.filter((x) => x.level === 2);
    if (hs.length > 1) {
      toc = h("nav", { class: "text-sm", "aria-label": "On this page" },
        h("p", { class: "mb-2 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "On this page"),
        h("ul", { class: "space-y-1.5 border-l border-line" }, hs.map((x) => h("li", {}, h("a", {
          href: "#" + x.id, "data-anchor-link": x.id, class: "block -ml-px border-l border-transparent pl-3 text-ink-3 hover:text-ink hover:border-line-strong leading-5",
        }, x.text)))));
    }
    document.title = `${page.title} — SORlean Help`;
  }

  const mobileNav = h("details", { class: "lg:hidden mb-5 rounded-lg border border-line bg-surface" },
    h("summary", { class: "list-none cursor-pointer px-3 py-2.5 text-sm font-medium text-ink flex items-center gap-2" }, icon("menu", "w-4 h-4"), "Browse the docs", h("span", { class: "flex-1" }), icon("chevronDown", "w-4 h-4 text-ink-3")),
    h("div", { class: "px-2 pb-2" }, nav.cloneNode(true)));
  fill(root, h("div", { class: "grid grid-cols-1 lg:grid-cols-[220px_minmax(0,1fr)] xl:grid-cols-[220px_minmax(0,1fr)_200px] gap-8 xl:gap-10" },
    h("aside", { class: "hidden lg:block" }, h("div", { class: "sticky top-20 max-h-[calc(100vh-6rem)] overflow-y-auto scroll-thin pr-2" }, nav)),
    h("div", { class: "min-w-0 max-w-[760px]" }, opts.top || null, mobileNav, article),
    h("aside", { class: "hidden xl:block" }, toc ? h("div", { class: "sticky top-20" }, toc) : null)));

  // in-page navigation: doc links go through opts.navigate, "#anchor" links scroll smoothly
  root.onclick = (e) => {
    if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    const a = e.target.closest("a");
    if (!a || !root.contains(a)) return;
    if (a.dataset.doc !== undefined && opts.navigate) { e.preventDefault(); opts.navigate(a.dataset.doc, a.dataset.anchor || ""); return; }
    const id = a.dataset.anchorLink;
    if (id) { e.preventDefault(); scrollToAnchor(root, id, true); history.replaceState(history.state, "", location.pathname + location.search + "#" + id); }
  };
  if (opts.anchor) requestAnimationFrame(() => scrollToAnchor(root, opts.anchor, false));
  return { page };
}

function scrollToAnchor(root, id, smooth) {
  const el = root.querySelector("#" + CSS.escape(id));
  if (!el) return;
  el.scrollIntoView({ behavior: smooth ? "smooth" : "auto", block: "start" });
  el.classList.add("bg-accent-soft/60");
  setTimeout(() => el.classList.remove("bg-accent-soft/60"), 1200);
}
