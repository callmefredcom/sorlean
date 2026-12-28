// The design system page (/design-system): the web client's tokens and components, live, each with a copy button.
// The colours are read from the stylesheet itself (the :root and .dark rules of app.css), so the page cannot disagree
// with what the client ships; a component's snippet is serialised from the preview drawn beside it, for the same reason.
import { applyTheme, currentTheme } from "./state.js";
import { h, icon, iconNames, fill, toast, copyButton, modal, confirmDialog, stepper, emptyState, badge } from "./ui.js";

const main = document.getElementById("main");
document.getElementById("theme")?.addEventListener("click", () => applyTheme(currentTheme() === "dark" ? "light" : "dark"));

// what each token is for, and the utility a screen reaches for first (literal, so Tailwind compiles them)
const TOKENS = [
  ["bg", "bg-bg", "The page behind everything"],
  ["surface", "bg-surface", "Cards, inputs, modals, menus"],
  ["subtle", "bg-subtle", "Hovered rows, table heads, code blocks"],
  ["muted", "bg-muted", "Skeletons, the current nav item, segmented controls"],
  ["line", "border-line", "Borders and dividers"],
  ["line-strong", "border-line-strong", "A hovered input's border"],
  ["ink", "text-ink", "Headings and body text"],
  ["ink-2", "text-ink-2", "Secondary text and labels"],
  ["ink-3", "text-ink-3", "Hints, placeholders, metadata"],
  ["accent", "bg-accent", "Primary actions, links, focus rings"],
  ["accent-ink", "text-accent-ink", "Text on the accent"],
  ["accent-soft", "bg-accent-soft", "Chips, the current step, highlights"],
];
const STATUS = [
  ["badge-green", "confirmed", "Done, paid, posted, approved"],
  ["badge-amber", "in_progress", "Waiting on someone: sent, partial, to approve"],
  ["badge-red", "cancelled", "Refused, failed, lost, blocked"],
  ["badge-blue", "new", "Open, new, a lead"],
  ["badge-violet", "credit_note", "Refunds and credit notes"],
  ["badge-gray", "draft", "Anything else"],
];
const SIZES = [["text-2xs", "Table headings, badges, metadata"], ["text-xs", "Labels, hints, field errors"], ["text-sm", "Buttons, inputs, table cells"],
  ["text-base", "Body text in the client"], ["text-[15px]", "Help Docs prose"], ["text-lg", "Lead paragraphs"], ["text-xl", "Section headings"],
  ["text-2xl", "Page titles"], ["text-3xl", "Hero titles"]];
const WEIGHTS = [["font-light", "lean, in the wordmark"], ["font-normal", "Body"], ["font-medium", "Buttons, labels, the current tab"],
  ["font-semibold", "Headings"], ["font-extrabold", "SOR, in the wordmark"]];
const RADII = [["rounded", "Badges, kbd"], ["rounded-md", "Buttons, inputs, chips"], ["rounded-lg", "Cards, menus, toasts"], ["rounded-xl", "Modals, kanban columns"], ["rounded-full", "Avatars, dots"]];
const SHADOWS = [["shadow-sm", "Buttons"], ["shadow-pop", "Menus, toasts, popovers"], ["shadow-modal", "Modals"]];

// ------------------------------------------------------------------ the stylesheet as data
/** {":root": {"--bg": "250 250 251", ...}, ".dark": {...}}: the custom properties app.css declares. */
function readTokens() {
  const out = { ":root": {}, ".dark": {} };
  for (const sheet of document.styleSheets) {
    let rules;
    try { rules = sheet.cssRules; } catch { continue; }   // another origin's sheet
    for (const r of rules) {
      if (!(r.selectorText in out)) continue;
      for (const p of r.style) if (p.startsWith("--") && !p.startsWith("--tw-")) out[r.selectorText][p] = r.style.getPropertyValue(p).trim();
    }
  }
  return out;
}

/** "79 70 229" or "#4f46e5" -> "#4f46e5". */
function hex(v) {
  if (!v) return "";
  if (v.startsWith("#")) return v.toLowerCase();
  return "#" + v.split(/\s+/).map((n) => Number(n).toString(16).padStart(2, "0")).join("");
}

const asCss = (vars) => Object.entries(vars).map(([k, v]) => `  ${k}: ${v};`).join("\n");

// ------------------------------------------------------------------ snippets
let ICON_BY_PATH = null;
/** An icon() drawing back to its name, so a snippet says icon("check") instead of an SVG path. */
function iconName(svg) {
  if (!ICON_BY_PATH) ICON_BY_PATH = new Map(iconNames().map((n) => [icon(n).firstChild.getAttribute("d"), n]));
  return ICON_BY_PATH.get(svg.querySelector("path")?.getAttribute("d")) || "grid";
}

/** An element as indented HTML: an element holding only text stays on one line, an icon becomes a comment naming it. */
function serialise(node, depth = 0) {
  const pad = "  ".repeat(depth);
  if (node.nodeType === Node.TEXT_NODE) return node.textContent.trim() ? pad + node.textContent.trim() : "";
  if (node.nodeType !== Node.ELEMENT_NODE) return "";
  if (node.tagName.toLowerCase() === "svg") return `${pad}<!-- icon("${iconName(node)}") -->`;
  const tag = node.tagName.toLowerCase();
  const attrs = [...node.attributes].filter((a) => a.name !== "data-preview").map((a) => (a.value === "" ? ` ${a.name}` : ` ${a.name}="${a.value.replace(/"/g, "&quot;")}"`)).join("");
  const open = `${pad}<${tag}${attrs}>`;
  if (["input", "img", "br", "hr"].includes(tag)) return open;
  const kids = [...node.childNodes];
  if (kids.every((k) => k.nodeType === Node.TEXT_NODE)) return `${open}${node.textContent.trim()}</${tag}>`;
  return [open, ...kids.map((k) => serialise(k, depth + 1)).filter(Boolean), `${pad}</${tag}>`].join("\n");
}

/** A code block with a Copy button in its corner. */
function snippet(code, lang = "HTML") {
  return h("div", { class: "relative min-w-0 rounded-lg border border-line bg-subtle" },
    h("div", { class: "flex items-center justify-between gap-2 px-3 h-9 border-b border-line" },
      h("span", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3" }, lang),
      copyButton(code, { label: "Copy", title: `Copy the ${lang}` })),
    h("pre", { class: "p-3 overflow-x-auto scroll-thin text-xs leading-5 font-mono text-ink" }, h("code", {}, code)));
}

/** The clipboard, with a toast to say it worked (or how to copy by hand when it did not). */
async function copyText(text) {
  try { await navigator.clipboard.writeText(text); toast(`Copied ${text}`); }
  catch { toast("Copy failed: select the text and copy it", { kind: "error" }); }
}

/** A small button showing a value, copying it on click. */
const chipCopy = (text, title) => copyButton(text, { label: text, title: title || `Copy ${text}`,
  class: "inline-flex items-center gap-1 h-6 px-1.5 rounded border border-line bg-surface font-mono text-2xs text-ink-2 hover:text-ink hover:border-line-strong max-w-full" });

function section(id, title, lead, ...body) {
  return h("section", { id, class: "scroll-mt-20 pt-12 first:pt-0" },
    h("h2", { class: "text-xl font-semibold tracking-tight text-ink" }, h("a", { href: "#" + id, class: "hover:text-accent" }, title)),
    lead ? h("p", { class: "mt-2 text-ink-2 max-w-3xl leading-7 text-[15px]" }, lead) : null,
    h("div", { class: "mt-5" }, body));
}

/** A component: its name and use, the live preview, and the code that draws it (serialised from the preview unless given). */
const SPECIMENS = [];   // {title, use, code, lang} of each component, as shown: what "Copy for agents" hands over
function specimen({ id, title, use, preview, code, lang }) {
  code = code || [].concat(preview).map((n) => serialise(n)).join("\n");
  SPECIMENS.push({ title, use, code, lang: lang || "HTML" });
  const stage = h("div", { class: "flex flex-wrap items-center content-center gap-3 p-5 rounded-lg border border-line bg-bg min-w-0" }, preview);
  return h("article", { id, class: "card p-4 sm:p-5 scroll-mt-20 min-w-0" },
    h("div", { class: "flex items-baseline justify-between gap-3 flex-wrap" },
      h("h3", { class: "text-base font-semibold text-ink" }, title),
      h("a", { href: "#" + id, class: "text-2xs text-ink-3 hover:text-accent font-mono" }, "#" + id)),
    h("p", { class: "mt-1 text-sm text-ink-2" }, use),
    h("div", { class: "mt-4 grid gap-3 lg:grid-cols-2 min-w-0" }, stage,
      snippet(code, lang)));
}

// ------------------------------------------------------------------ sections
function intro() {
  const pillar = (ic, title, text) => h("div", { class: "card p-4 sm:p-5" },
    h("div", { class: "w-8 h-8 rounded-md bg-accent-soft text-accent grid place-items-center" }, icon(ic, "w-4 h-4")),
    h("h3", { class: "mt-3 text-base font-semibold text-ink" }, title),
    h("p", { class: "mt-1 text-sm text-ink-2 leading-6" }, text));
  return h("div", {},
    h("p", { class: "text-2xs uppercase tracking-wide font-semibold text-accent" }, "SORlean web client"),
    h("h1", { class: "mt-2 text-2xl sm:text-3xl font-semibold tracking-tight text-ink" }, "Design system"),
    h("p", { class: "mt-3 text-lg leading-8 text-ink-2 max-w-3xl" },
      "Every colour, type size and component the demo's screens are made of, live on this page in light and dark mode. Each one is a click away from your clipboard, ready for the next head you build on SORlean."),
    h("div", { class: "mt-8 grid gap-3 sm:grid-cols-3" },
      pillar("file", "HTML", "Pages are plain HTML files served as they are. View Source shows what the browser runs, and the Help Docs are prerendered on the server for crawlers."),
      pillar("columns", "Tailwind CSS, compiled", "Utility classes compiled once by Tailwind's standalone binary, pinned and checksum-verified. No CDN build, no Node, no npm. The colours are CSS variables, so dark mode is one class on <html>."),
      pillar("code", "Vanilla JavaScript", "ES modules the browser loads directly. Screens are built with a small h() helper and the components on this page. Nothing to transpile, bundle or hydrate.")),
    h("div", { class: "mt-3 rounded-lg border border-accent/30 bg-accent-soft p-4 sm:p-5 flex flex-col sm:flex-row gap-4 sm:items-center" },
      h("div", { class: "flex-1 min-w-0" },
        h("p", { class: "text-sm font-semibold text-ink" }, "No React. No framework. No bundler."),
        h("p", { class: "mt-1 text-sm text-ink-2 leading-6" },
          "There is no React, Vue, Svelte or Angular here, no Next.js or Vite, no package.json and no node_modules. A few single-file libraries are vendored for jobs a framework would not do either: a rich-text editor (Quill), a 3D renderer (three.js) and a barcode reader (ZXing). ",
          "Flask Vibe sets out why this stack holds up when an AI assistant writes much of the code: code you can read, no build tools, no magic. SORlean's server goes one step further: a plain Python WSGI gateway calling SQL.")),
      h("a", { href: "https://www.flaskvibe.com/", class: "btn btn-primary shrink-0 self-start sm:self-auto" }, "Read Flask Vibe", icon("external", "w-3.5 h-3.5"))));
}

function toc() {
  const items = [["colours", "Colours"], ["typography", "Typography"], ["shape", "Shape and depth"], ["components", "Components"], ["icons", "Icons"], ["use", "Use it"]];
  return h("nav", { class: "mt-10 flex flex-wrap gap-2", "aria-label": "On this page" },
    items.map(([id, label]) => h("a", { href: "#" + id, class: "chip pr-2 hover:border-accent/50" }, label)));
}

function colours(tok) {
  const light = tok[":root"], dark = tok[".dark"];
  const swatch = ([name, use, role]) => {
    const v = "--" + name, lh = hex(light[v]), dh = hex(dark[v]);
    return h("div", { class: "card overflow-hidden min-w-0", "data-token": name },
      h("div", { class: "grid grid-cols-2 h-16 border-b border-line" },
        h("div", { style: { background: lh }, title: `Light ${lh}` }), h("div", { style: { background: dh }, title: `Dark ${dh}` })),
      h("div", { class: "p-3 space-y-2" },
        h("div", { class: "flex items-baseline justify-between gap-2" },
          h("p", { class: "text-sm font-semibold text-ink font-mono" }, name),
          h("p", { class: "text-2xs text-ink-3 font-mono" }, `${lh} / ${dh}`)),
        h("p", { class: "text-xs text-ink-3 leading-4 min-h-[2rem]" }, role),
        h("div", { class: "flex flex-wrap gap-1" }, chipCopy(use, `Copy the class ${use}`), chipCopy(`rgb(var(${v}))`, "Copy the CSS value"))));
  };
  const series = Object.keys(light).filter((k) => k.startsWith("--series-")).sort();
  return section("colours", "Colours",
    "Twelve tokens, each an RGB triplet in a CSS variable, with a light and a dark value. Tailwind maps them to classes (bg-surface, text-ink-2, border-line …) that take an opacity too: bg-accent/90, ring-accent/25. Left half light, right half dark.",
    h("div", { class: "grid gap-3 grid-cols-1 sm:grid-cols-2 lg:grid-cols-4" }, TOKENS.map(swatch)),
    h("h3", { class: "mt-8 text-base font-semibold text-ink" }, "Status"),
    h("p", { class: "mt-1 text-sm text-ink-2 max-w-3xl" }, "A record's state reads as a badge. badge(value) picks the tone from the value, so a new state lands in the right colour without a screen knowing it."),
    h("div", { class: "mt-3 grid gap-2 sm:grid-cols-2 lg:grid-cols-3" }, STATUS.map(([cls, value, use]) =>
      h("div", { class: "card p-3 flex items-center gap-3 min-w-0" }, badge(value, cls),
        h("p", { class: "flex-1 min-w-0 text-xs text-ink-3" }, use), chipCopy(cls)))),
    h("h3", { class: "mt-8 text-base font-semibold text-ink" }, "Chart series"),
    h("p", { class: "mt-1 text-sm text-ink-2 max-w-3xl" }, "Insights cards and the assistant's charts colour their series in this order, with a brighter twin in dark mode."),
    h("div", { class: "mt-3 grid grid-cols-2 sm:grid-cols-4 gap-2" }, series.map((v) =>
      h("div", { class: "min-w-0" },
        h("div", { class: "h-10 rounded-md grid grid-cols-2 overflow-hidden border border-line" },
          h("div", { style: { background: hex(light[v]) } }), h("div", { style: { background: hex(dark[v]) } })),
        h("div", { class: "mt-1.5" }, chipCopy(`var(${v})`))))),
    h("div", { class: "mt-6 flex flex-wrap gap-2" },
      copyButton(`:root {\n${asCss(light)}\n}\n.dark {\n${asCss(dark)}\n}\n`, { label: "Copy all tokens as CSS", title: "Copy the :root and .dark blocks" }),
      copyButton(TAILWIND_COLORS, { label: "Copy the Tailwind colours", title: "Copy the colours block of tailwind.config.js" })));
}

const PAGE_HTML = `<!doctype html>\n<html lang="en">\n<head>\n  <meta charset="utf-8">\n  <meta name="viewport" content="width=device-width, initial-scale=1">\n  <link rel="stylesheet" href="/app/assets/app.css">\n  <script src="/app/js/theme-boot.js"></script>\n  <script type="module" src="/app/js/my-screen.js"></script>\n</head>\n<body class="min-h-screen bg-bg">\n  <main id="main" class="mx-auto max-w-5xl px-4 sm:px-6 py-8"></main>\n  <div id="modals"></div>\n  <div id="toasts" class="fixed z-[90] bottom-4 right-4 left-4 sm:left-auto flex flex-col items-end gap-2 pointer-events-none" aria-live="polite"></div>\n</body>\n</html>`;
const SCREEN_JS = `// js/my-screen.js: no framework, no build step\nimport { h, icon, toast } from "/app/js/ui.js";\n\nconst main = document.getElementById("main");\nmain.append(\n  h("h1", { class: "text-2xl font-semibold tracking-tight" }, "Deliveries"),\n  h("button", { class: "btn btn-primary mt-4", onclick: () => toast("Saved") },\n    icon("check"), "Save"),\n);`;

const TAILWIND_COLORS = `// tailwind.config.js: each token becomes a colour that takes an opacity (bg-accent/90)
const v = (name) => \`rgb(var(--\${name}) / <alpha-value>)\`;
module.exports = {
  darkMode: "class",
  theme: {
    extend: {
      colors: {
${TOKENS.map(([n]) => `        ${n.includes("-") ? `"${n}"` : n}: v("${n}"),`).join("\n")}
      },
    },
  },
};`;

function typography() {
  const measured = () => {
    const meta = h("span", { class: "text-2xs text-ink-3 font-mono tabular-nums" });
    requestAnimationFrame(() => {   // the size the stylesheet gives, measured, not typed
      const s = getComputedStyle(meta.closest("[data-type]").querySelector("[data-sample]"));
      meta.textContent = `${parseFloat(s.fontSize)}px / ${parseFloat(s.lineHeight) || "normal"}${s.lineHeight.endsWith("px") ? "px" : ""}`;
    });
    return meta;
  };
  const row = (cls, use, sample, measure) => h("div", { class: "grid gap-2 sm:grid-cols-[210px_1fr] items-baseline py-3 border-b border-line last:border-0", "data-type": cls },
    h("div", { class: "flex flex-wrap items-center gap-2" }, chipCopy(cls), measure ? measured() : null),
    h("div", { class: "min-w-0" }, h("p", { class: `${cls} text-ink truncate`, "data-sample": "" }, sample), h("p", { class: "text-2xs text-ink-3 mt-0.5" }, use)));
  return section("typography", "Typography",
    "Inter, self-hosted as one variable font file (Latin and Latin Extended), with its alternate digits and letterforms switched on. The client's four smallest sizes are tightened for dense business screens; numbers in tables use tabular figures.",
    h("div", { class: "grid gap-3 lg:grid-cols-2" },
      h("div", { class: "card p-5 min-w-0" },
        h("div", { class: "flex items-center justify-between gap-2" }, h("p", { class: "text-xs text-ink-3" }, "Sans: InterVariable"), chipCopy("font-sans")),
        h("p", { class: "mt-3 text-5xl font-semibold tracking-tight text-ink" }, "Aa"),
        h("p", { class: "mt-2 text-sm text-ink-2 break-words" }, "ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz"),
        h("p", { class: "mt-1 text-sm text-ink-2 tabular-nums" }, "0123456789 € £ $ % → ✓")),
      h("div", { class: "card p-5 min-w-0" },
        h("div", { class: "flex items-center justify-between gap-2" }, h("p", { class: "text-xs text-ink-3" }, "Mono: the system's"), chipCopy("font-mono")),
        h("p", { class: "mt-3 text-5xl font-mono text-ink" }, "{ }"),
        h("p", { class: "mt-2 text-sm text-ink-2 font-mono break-words" }, "POST /sales/actions/order_confirm"),
        h("p", { class: "mt-1 text-sm text-ink-2 font-mono" }, "core.require_row('sales.sales_order', 42)"))),
    h("div", { class: "card mt-3 px-4 sm:px-5" }, SIZES.map(([cls, use]) => row(cls, use, "Confirm the order and reserve the stock", true))),
    h("div", { class: "card mt-3 px-4 sm:px-5" }, WEIGHTS.map(([cls, use]) => row(cls, use, "Schema first. Interface optional."))),
    h("div", { class: "mt-3 flex flex-wrap gap-2" },
      chipCopy('font-feature-settings: "cv11", "ss01", "ss03";', "Copy the font features"), chipCopy("tabular-nums"), chipCopy("tracking-tight")));
}

function shape() {
  return section("shape", "Shape and depth",
    "Corners grow with the size of the thing, shadows only where something floats above the page. Controls are 32 px high (28 px small), the top bar 56 px.",
    h("div", { class: "grid gap-3 lg:grid-cols-2" },
      h("div", { class: "card p-5 grid grid-cols-2 sm:grid-cols-3 gap-4" }, RADII.map(([cls, use]) =>
        h("div", { class: "min-w-0" }, h("div", { class: `h-14 border border-line-strong bg-subtle ${cls}` }),
          h("div", { class: "mt-2" }, chipCopy(cls)), h("p", { class: "mt-1 text-2xs text-ink-3" }, use)))),
      h("div", { class: "card p-5 grid grid-cols-3 gap-4" }, SHADOWS.map(([cls, use]) =>
        h("div", { class: "min-w-0" }, h("div", { class: `h-14 rounded-lg border border-line bg-surface ${cls}` }),
          h("div", { class: "mt-3" }, chipCopy(cls)), h("p", { class: "mt-1 text-2xs text-ink-3" }, use))))),
    h("div", { class: "mt-3 card p-5 flex flex-wrap items-center gap-3" },
      h("p", { class: "text-sm text-ink-2 flex-1 min-w-[200px]" }, "Motion is short and quiet: things pop in, slide in or fade in in under 200 ms, and stop moving for anyone who asks for reduced motion."),
      ["animate-pop-in", "animate-slide-in", "animate-fade-in"].map((cls) => chipCopy(cls))));
}

function components() {
  const field = (label, control, error) => h("div", { class: "w-full sm:w-56" }, h("label", { class: "label", for: control.id }, label), control,
    error ? h("p", { class: "field-error", id: control.id + "-error" }, error) : null);
  const tabs = h("div", { class: "flex gap-1 border-b border-line", role: "tablist" },
    h("button", { type: "button", class: "tab", role: "tab", "aria-selected": "true" }, "Details"),
    h("button", { type: "button", class: "tab", role: "tab", "aria-selected": "false" }, "Lines"),
    h("button", { type: "button", class: "tab", role: "tab", "aria-selected": "false" }, "History"));
  tabs.addEventListener("click", (e) => {   // the demo's tabs switch, as they do in the client
    const t = e.target.closest(".tab");
    if (t) tabs.querySelectorAll(".tab").forEach((x) => x.setAttribute("aria-selected", String(x === t)));
  });
  const seg = h("div", { class: "seg", role: "group", "aria-label": "View" },
    h("button", { type: "button", "aria-pressed": "true" }, "List"), h("button", { type: "button", "aria-pressed": "false" }, "Board"), h("button", { type: "button", "aria-pressed": "false" }, "Cards"));
  seg.addEventListener("click", (e) => {
    const b = e.target.closest("button");
    if (b) seg.querySelectorAll("button").forEach((x) => x.setAttribute("aria-pressed", String(x === b)));
  });
  const td = (t, cls) => h("td", cls ? { class: cls } : {}, t);
  const items = [
    { id: "buttons", title: "Buttons", use: "One primary action per screen, ghost buttons in bars and toolbars, danger only to confirm something destructive.",
      preview: [h("button", { type: "button", class: "btn btn-primary" }, "Confirm order"), h("button", { type: "button", class: "btn" }, "Save draft"),
        h("button", { type: "button", class: "btn btn-ghost" }, "Cancel"), h("button", { type: "button", class: "btn btn-danger" }, "Delete"),
        h("button", { type: "button", class: "btn btn-sm" }, "Small"), h("button", { type: "button", class: "btn btn-icon", "aria-label": "Add" }, icon("plus")),
        h("button", { type: "button", class: "btn", disabled: true }, "Disabled")] },
    { id: "fields", title: "Fields and inline errors", use: "A label above every input. Validation errors sit under the field they are about, never in a popup.",
      preview: [field("Customer", h("input", { class: "input", id: "ds-customer", placeholder: "Search parties…" })),
        field("Payment term", h("select", { class: "input", id: "ds-term" }, h("option", {}, "30 days end of month"), h("option", {}, "Immediate"))),
        field("Quantity", h("input", { class: "input input-error", id: "ds-qty", value: "-2", "aria-invalid": "true", "aria-describedby": "ds-qty-error" }), "Must be greater than zero."),
        field("Note", h("textarea", { class: "input", id: "ds-note", rows: "2", placeholder: "Visible on the quotation" }))] },
    { id: "badges", title: "Badges", use: "States and tags. badge(value) in JavaScript picks the tone; the classes below are what it writes.",
      preview: STATUS.map(([cls, value]) => h("span", { class: "badge " + cls }, h("span", { class: "dot opacity-70" }), value.replace(/_/g, " ").replace(/^./, (c) => c.toUpperCase()))) },
    { id: "cards", title: "Cards", use: "The surface for anything grouped: a record's panel, a dashboard tile, a kanban card.",
      preview: h("div", { class: "card p-4 w-full sm:w-72" }, h("p", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3" }, "Open orders"),
        h("p", { class: "mt-1 text-2xl font-semibold tabular-nums text-ink" }, "18"), h("p", { class: "mt-1 text-xs text-ink-3" }, "Waiting to be delivered")) },
    { id: "tabs", title: "Tabs and segmented controls", use: "Tabs move between parts of one record; a segmented control switches how the same rows are shown.",
      preview: [tabs, seg] },
    { id: "table", title: "Tables", use: "Lists of records: sticky headings, one line per row, the whole row is the link.",
      preview: h("div", { class: "w-full overflow-x-auto scroll-thin rounded-lg border border-line bg-surface" },
        h("table", { class: "tbl" },
          h("thead", {}, h("tr", {}, h("th", {}, "Order"), h("th", {}, "Customer"), h("th", { class: "text-right" }, "Total"))),
          h("tbody", {}, h("tr", {}, td("SO-0042"), td("Ardenne Foods"), td("€1,240.00", "text-right tabular-nums")),
            h("tr", {}, td("SO-0043"), td("Brasserie Lune"), td("€318.50", "text-right tabular-nums"))))) },
    { id: "chips", title: "Chips and keys", use: "Chips are values you can remove (a filter, a recipient); kbd shows a keyboard shortcut.",
      preview: [h("span", { class: "chip" }, "State is confirmed", h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm w-5 h-5", "aria-label": "Remove" }, icon("x", "w-3 h-3"))),
        h("span", { class: "text-sm text-ink-2" }, "Search ", h("kbd", { class: "kbd" }, "⌘"), " ", h("kbd", { class: "kbd" }, "K"))] },
    { id: "nav", title: "Navigation items", use: "The sidebar: the current page carries aria-current=\"page\".",
      preview: h("nav", { class: "w-full sm:w-56 space-y-0.5", "aria-label": "Example" },
        h("a", { href: "#nav", class: "nav-item", "aria-current": "page" }, icon("cart"), "Sales orders"),
        h("a", { href: "#nav", class: "nav-item" }, icon("receipt"), "Invoices"),
        h("a", { href: "#nav", class: "nav-item" }, icon("box"), "Products")) },
    { id: "skeleton", title: "Skeletons", use: "What a screen shows while it loads: the shape of what is coming, never a spinner on its own.",
      preview: h("div", { class: "w-full space-y-2" }, h("div", { class: "skeleton h-6 w-48" }), h("div", { class: "skeleton h-4 w-full" }), h("div", { class: "skeleton h-4 w-2/3" })) },
    { id: "stepper", title: "Stepper", use: "The setup wizard's progress and a workflow run's steps.", lang: "JavaScript",
      preview: stepper([{ label: "Company", state: "done" }, { label: "Taxes", state: "current" }, { label: "Users" }]),
      code: `import { stepper } from "/app/js/ui.js";\n\nstepper([\n  { label: "Company", state: "done" },\n  { label: "Taxes", state: "current" },\n  { label: "Users" },\n]);   // { vertical: true } puts a hint under each label` },
    { id: "empty", title: "Empty states", use: "A list with nothing in it says why, and what to do next.", lang: "JavaScript",
      preview: h("div", { class: "w-full card" }, emptyState({ icon: "inbox", title: "No invoices yet", message: "Confirmed orders are invoiced from the order.", action: h("button", { type: "button", class: "btn btn-primary mt-4" }, "Open orders") })),
      code: `import { h, emptyState } from "/app/js/ui.js";\n\nemptyState({\n  icon: "inbox",\n  title: "No invoices yet",\n  message: "Confirmed orders are invoiced from the order.",\n  action: h("button", { class: "btn btn-primary mt-4" }, "Open orders"),\n});` },
    { id: "toast", title: "Toasts", use: "Feedback on something the person just did. Bottom right, gone after a few seconds, never in the way. Try them.", lang: "JavaScript",
      preview: [h("button", { type: "button", class: "btn", onclick: () => toast("Order confirmed") }, "Success"),
        h("button", { type: "button", class: "btn", onclick: () => toast("Moved to trash", { action: { label: "Undo", run: () => toast("Restored", { kind: "info" }) } }) }, "With undo"),
        h("button", { type: "button", class: "btn", onclick: () => toast("Could not reach the bank feed", { kind: "error", hint: "It retries in five minutes." }) }, "Error")],
      code: `import { toast } from "/app/js/ui.js";\n\ntoast("Order confirmed");\ntoast("Moved to trash", { action: { label: "Undo", run: restore } });\ntoast("Could not reach the bank feed", { kind: "error", hint: "It retries in five minutes." });` },
    { id: "modal", title: "Modals and confirmations", use: "Anything that needs a decision. Focus stays inside, Escape closes, the buttons say what they do. The browser's own alert(), confirm() and prompt() are never used.", lang: "JavaScript",
      preview: [h("button", { type: "button", class: "btn btn-danger", onclick: async () => {
          if (await confirmDialog({ title: "Delete this draft?", message: "It moves to the trash, where it can be restored.", confirmLabel: "Delete", danger: true })) toast("Moved to trash");
        } }, "Delete draft…"),
        h("button", { type: "button", class: "btn", onclick: () => modal({ title: "Send the quotation", description: "As a PDF, from your address.",
          body: h("div", { class: "space-y-3" }, h("div", {}, h("label", { class: "label", for: "ds-to" }, "To"), h("input", { class: "input", id: "ds-to", value: "orders@ardenne.example" }))),
          actions: [{ label: "Cancel" }, { label: "Send", kind: "primary", onClick: () => { toast("Quotation sent"); } }] }) }, "Open a modal")],
      code: `import { h, modal, confirmDialog, toast } from "/app/js/ui.js";\n\nif (await confirmDialog({ title: "Delete this draft?", message: "It moves to the trash, where it can be restored.", confirmLabel: "Delete", danger: true })) {\n  toast("Moved to trash");\n}\n\nmodal({\n  title: "Send the quotation",\n  body: h("input", { class: "input", value: "orders@ardenne.example" }),\n  actions: [{ label: "Cancel" }, { label: "Send", kind: "primary", onClick: send }],\n});` },
  ];
  return section("components", "Components",
    "The classes live in client/src/input.css (@layer components), the behaviour in js/ui.js. Each preview below is the real thing, and the HTML beside it is read from the preview, so what you copy is what you see.",
    h("div", { class: "grid gap-4" }, items.map(specimen)));
}

function icons() {
  return section("icons", "Icons",
    "One 24 px stroke set, drawn by icon(name) in js/ui.js: no icon font, no sprite file. Click one to copy its call.",
    h("div", { class: "grid grid-cols-3 sm:grid-cols-6 lg:grid-cols-8 gap-2" }, iconNames().map((n) =>
      h("button", { type: "button", title: `Copy icon("${n}")`, "data-icon": n, onclick: () => copyText(`icon("${n}")`),
        class: "card flex flex-col items-center justify-center gap-2 h-20 px-1 text-2xs text-ink-3 hover:text-ink hover:border-accent/50 min-w-0" },
        icon(n, "w-5 h-5 text-ink"), h("span", { class: "max-w-full truncate" }, n)))),
    h("p", { class: "mt-3 text-xs text-ink-3" }, "The tile shows the name; the copied text is the call, ready to drop into h()."));
}

function use() {
  return section("use", "Use it in your own head",
    "A SORlean installation serves this stylesheet and these modules at /app/. A new screen is an HTML page and one module: the same tokens, the same components, dark mode for free.",
    h("div", { class: "grid gap-3 lg:grid-cols-2" },
      snippet(PAGE_HTML), snippet(SCREEN_JS, "JavaScript")),
    h("ul", { class: "mt-4 space-y-2 text-sm text-ink-2 list-disc pl-5 max-w-3xl" },
      h("li", {}, "Using a class the client has not used before? Add the page to content in client/tailwind.config.js and run ./build.sh from client/: the pinned binary rebuilds assets/app.css."),
      h("li", {}, "Dark mode is the dark class on <html>, set before first paint by theme-boot.js. Use the tokens and nothing else changes."),
      h("li", {}, "Every screen works at 390 px wide, keeps focus visible, and builds its DOM with h(), which never parses HTML from data."),
      h("li", {}, h("a", { href: "/docs/architecture", class: "text-accent hover:underline" }, "How it is built"), " explains how a screen reads the generated contract, and ", h("a", { href: "/docs/extending", class: "text-accent hover:underline" }, "Extending SORlean"), " where the business rules go: the database, never the screen.")));
}

// ------------------------------------------------------------------ the whole system, for a coding agent
/** The page as one Markdown document: the rules, the tokens as the stylesheet declares them, the sizes as measured,
    and every component's code as shown. Built when copied, from what is on the page. */
function agentDoc(tok) {
  const light = tok[":root"], dark = tok[".dark"];
  const fence = (code, lang) => "```" + lang + "\n" + code + "\n```";
  const measuredSize = (cls) => document.querySelector(`[data-type="${cls}"] .tabular-nums`)?.textContent || "";
  return [
    "# SORlean design system",
    "",
    `Source: ${location.origin}/design-system. The design system of the SORlean web client, for a coding agent building a screen or a new head on SORlean.`,
    "",
    "## Rules",
    "- Stack: plain HTML pages, Tailwind CSS compiled by the standalone binary (client/build.sh), vanilla JavaScript ES modules. No React, Vue, Svelte or other framework, no bundler, no npm, no node_modules, no Tailwind CDN.",
    "- Build the DOM with h(tag, attrs, ...children) from /app/js/ui.js. Children are text, never HTML; never set innerHTML from data.",
    "- Use only the colour tokens below (bg-surface, text-ink-2, border-line …), never raw hex or Tailwind palette colours, except the status tones the badge classes already carry. Dark mode is the dark class on <html>: the tokens swap, the markup does not change.",
    "- Never use alert(), confirm() or prompt(). Feedback is toast(), decisions are modal() or confirmDialog(), validation errors are inline under the field (.input-error on the input, .field-error below it).",
    "- Every screen works at 390 px wide with no sideways scroll, in light and dark mode, reachable by keyboard with visible focus.",
    "- One primary button per screen. A record's state is a badge. Loading shows skeletons. An empty list shows emptyState().",
    "- New Tailwind classes: make sure client/tailwind.config.js content covers the file, then run ./build.sh from client/.",
    "- No business rule in the screen: rules live in the database (see /docs/extending).",
    "",
    "## Page skeleton",
    fence(PAGE_HTML, "html"),
    "",
    fence(SCREEN_JS, "js"),
    "",
    "## Colour tokens",
    "Each token is an RGB triplet in a CSS variable; Tailwind classes take an opacity (bg-accent/90, ring-accent/25).",
    "",
    "| Token | Use | Class | Light | Dark |",
    "| --- | --- | --- | --- | --- |",
    ...TOKENS.map(([n, cls, role]) => `| --${n} | ${role} | ${cls} | ${hex(light["--" + n])} | ${hex(dark["--" + n])} |`),
    "",
    "### Status badges",
    "badge(value) from ui.js picks the tone from the value. The classes:",
    "",
    ...STATUS.map(([cls, value, use]) => `- ${cls}: ${use} (e.g. ${value})`),
    "",
    "### Chart series",
    "In this order, as var(--series-n): " + Object.keys(light).filter((k) => k.startsWith("--series-")).sort()
      .map((k) => `${k} ${hex(light[k])} / ${hex(dark[k])}`).join(", ") + ".",
    "",
    "### All tokens as CSS",
    fence(`:root {\n${asCss(light)}\n}\n.dark {\n${asCss(dark)}\n}`, "css"),
    "",
    fence(TAILWIND_COLORS, "js"),
    "",
    "## Typography",
    "Inter (InterVariable, self-hosted) via font-sans; the system monospace via font-mono. font-feature-settings: \"cv11\", \"ss01\", \"ss03\". Numbers in tables: tabular-nums. Titles: tracking-tight.",
    "",
    "| Class | Size / line height | Use |",
    "| --- | --- | --- |",
    ...SIZES.map(([cls, use]) => `| ${cls} | ${measuredSize(cls)} | ${use} |`),
    "",
    "Weights: " + WEIGHTS.map(([cls, use]) => `${cls} (${use})`).join(", ") + ".",
    "",
    "## Shape, depth and motion",
    "- Radius: " + RADII.map(([cls, use]) => `${cls} (${use})`).join(", ") + ".",
    "- Shadow: " + SHADOWS.map(([cls, use]) => `${cls} (${use})`).join(", ") + ".",
    "- Controls are h-8 (h-7 with btn-sm); the top bar is h-14.",
    "- Motion: animate-pop-in, animate-slide-in, animate-fade-in, all under 200 ms; nothing moves under prefers-reduced-motion.",
    "",
    "## Components",
    "The classes are in client/src/input.css (@layer components), the helpers in /app/js/ui.js.",
    ...SPECIMENS.flatMap(({ title, use, code, lang }) => ["", `### ${title}`, use, "", fence(code, lang === "HTML" ? "html" : "js")]),
    "",
    "## Icons",
    "icon(name, cls = \"w-4 h-4\") from ui.js draws a 24 px stroke icon as inline SVG. The names:",
    "",
    iconNames().join(", "),
    "",
  ].join("\n");
}

const TOK = readTokens();
fill(main, intro(), toc(), h("div", { class: "mt-4" }, colours(TOK), typography(), shape(), components(), icons(), use()));
document.getElementById("copy-agents")?.addEventListener("click", async () => {
  try {
    await navigator.clipboard.writeText(agentDoc(TOK));
    toast("Design system copied as Markdown", { hint: "Paste it into Claude Code, Codex or any coding agent." });
  } catch { toast("Copy failed: your browser blocked the clipboard", { kind: "error" }); }
});
if (location.hash) document.getElementById(location.hash.slice(1))?.scrollIntoView();
