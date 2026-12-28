// UI primitives: DOM builder, icons, toasts, modals, menus, formatting.

const URL_ATTRS = new Set(["href", "src", "action", "formaction", "xlink:href"]);
const SAFE_URL = /^(?:https?:|mailto:|tel:|blob:|#|\/(?!\/)|\.{0,2}\/|[^:]*$)/i;

/** True for URLs that can't run script (no javascript:, data:, vbscript: ...). */
export function safeUrl(v) {
  const s = String(v).replace(/[\u0000-\u0020\u007f-\u009f]/g, "");
  return SAFE_URL.test(s);
}

/** h("div", {class: "x", onclick: fn}, child, "text", [more]). Children are text, never HTML. */
export function h(tag, attrs, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === undefined || v === null || v === false) continue;
    if (k === "class") el.className = v;
    else if (URL_ATTRS.has(k.toLowerCase()) && !safeUrl(v)) continue;   // drop script URLs built from data
    else if (k.startsWith("on") && typeof v !== "function") continue;   // never inline handlers from strings
    else if (k === "dataset") Object.assign(el.dataset, v);
    else if (k === "style" && typeof v === "object") Object.assign(el.style, v);
    else if (k.startsWith("on") && typeof v === "function") el.addEventListener(k.slice(2), v);
    else if (k === "value" && "value" in el) el.value = v;
    else if (k === "checked" || k === "selected" || k === "disabled" || k === "readOnly") el[k] = !!v;
    else el.setAttribute(k, v === true ? "" : v);
  }
  append(el, children);
  return el;
}

function append(el, children) {
  for (const c of children) {
    if (c === null || c === undefined || c === false) continue;
    if (Array.isArray(c)) append(el, c);
    else el.append(c instanceof Node ? c : document.createTextNode(String(c)));
  }
}

export const clear = (el) => { while (el.firstChild) el.firstChild.remove(); return el; };
/** Replace an element's children, skipping null/false and flattening arrays (unlike replaceChildren). */
export const fill = (el, ...children) => { clear(el); append(el, children); return el; };
export const $ = (sel, root = document) => root.querySelector(sel);

// ------------------------------------------------------------------ icons (24px stroke set)
const P = {
  home: "M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z",
  users: "M16 19v-1a4 4 0 0 0-4-4H7a4 4 0 0 0-4 4v1M9.5 10a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7zM21 19v-1a4 4 0 0 0-3-3.87M15.5 3.13a3.5 3.5 0 0 1 0 6.75",
  target: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM12 12h.01",
  cart: "M3 4h2l2.4 11.2a1 1 0 0 0 1 .8h9.2a1 1 0 0 0 1-.76L20.5 8H6.2M9 20.5h.01M18 20.5h.01",
  receipt: "M6 3h12v18l-3-2-3 2-3-2-3 2zM9 8h6M9 12h6M9 16h3",
  box: "M21 8 12 3 3 8v8l9 5 9-5zM3 8l9 5 9-5M12 13v8",
  warehouse: "M3 21V9l9-6 9 6v12M7 21v-8h10v8M7 17h10",
  badge: "M4 7a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2zM9 11a2 2 0 1 0 4 0 2 2 0 0 0-4 0M7.5 17a3.5 3.5 0 0 1 7 0M16 10h2M16 13h2",
  folder: "M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z",
  check: "M5 12.5 10 17 19 7",
  checkSquare: "M4 5a1 1 0 0 1 1-1h14a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1zM8 12l3 3 5-6",
  search: "M10.5 18a7.5 7.5 0 1 0 0-15 7.5 7.5 0 0 0 0 15zM21 21l-5.2-5.2",
  plus: "M12 5v14M5 12h14",
  x: "M6 6l12 12M18 6 6 18",
  chevronDown: "M6 9l6 6 6-6",
  chevronRight: "M9 6l6 6-6 6",
  chevronLeft: "M15 6l-6 6 6 6",
  sun: "M12 17a5 5 0 1 0 0-10 5 5 0 0 0 0 10zM12 1v2M12 21v2M4.2 4.2l1.4 1.4M18.4 18.4l1.4 1.4M1 12h2M21 12h2M4.2 19.8l1.4-1.4M18.4 5.6l1.4-1.4",
  moon: "M20 14.5A8.5 8.5 0 0 1 9.5 4 8.5 8.5 0 1 0 20 14.5z",
  logout: "M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3M10 16l-4-4 4-4M6 12h10",
  filter: "M4 5h16l-6 8v6l-4-2v-4z",
  columns: "M4 5h16v14H4zM10 5v14M15 5v14",
  trash: "M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3",
  restore: "M3 12a9 9 0 1 0 3-6.7L3 8M3 3v5h5",
  lock: "M6 11h12v10H6zM8 11V8a4 4 0 1 1 8 0v3",
  bolt: "M13 2 4 14h7l-1 8 9-12h-7z",
  store: "M3 9l1.5-5h15L21 9M3 9h18M3 9a3 3 0 0 0 6 0 3 3 0 0 0 6 0 3 3 0 0 0 6 0M5 12v8h14v-8M10 20v-5h4v5",
  minus: "M5 12h14",
  card: "M3 6h18v12H3zM3 10h18M7 15h3",
  cash: "M3 7h18v10H3zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM6 10v.01M18 14v.01",
  printer: "M6 9V3h12v6M6 18H4v-7h16v7h-2M8 14h8v7H8z",
  pause: "M9 5v14M15 5v14",
  barcode: "M4 6v12M7 6v12M10 6v12M14 6v12M16 6v12M20 6v12",
  image: "M4 5h16v14H4zM4 16l4.5-4.5 3.5 3.5 3-3 5 5M15.5 9.5h.01",
  camera: "M4 8h3l2-3h6l2 3h3v11H4zM12 17a4 4 0 1 0 0-8 4 4 0 0 0 0 8z",
  message: "M4 5h16v11H8l-4 4z",
  paperclip: "M20 11.5 12 19.5a5 5 0 0 1-7-7l8.5-8.5a3.3 3.3 0 0 1 4.7 4.7l-8.5 8.5a1.7 1.7 0 0 1-2.4-2.4L15 7",
  history: "M3 12a9 9 0 1 0 3-6.7L3 8M3 3v5h5M12 7v5l3 2",
  building: "M4 21V5a1 1 0 0 1 1-1h9a1 1 0 0 1 1 1v16M15 9h4a1 1 0 0 1 1 1v11M8 8h3M8 12h3M8 16h3M2 21h20",
  bank: "M3 10h18M12 3l9 5H3zM5 10v8M9.5 10v8M14.5 10v8M19 10v8M3 21h18",
  grid: "M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z",
  menu: "M4 6h16M4 12h16M4 18h16",
  more: "M5 12h.01M12 12h.01M19 12h.01",
  arrowUp: "M12 19V5M6 11l6-6 6 6",
  arrowDown: "M12 5v14M6 13l6 6 6-6",
  external: "M14 4h6v6M20 4l-9 9M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5",
  file: "M7 3h7l5 5v12a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1zM14 3v5h5M9 13h6M9 17h6",
  eye: "M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z",
  settings: "M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z",
  globe: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM3.6 9h16.8M3.6 15h16.8M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18",
  world3d: "M12 18a6 6 0 1 0 0-12 6 6 0 0 0 0 12zM2.94 16.23A10 3.6 -25 0 1 21.06 7.77A10 3.6 -25 0 1 2.94 16.23zM19.5 6.2h.01",
  key: "M15 9a3 3 0 1 0 0 .01M13 11 4 20M7 17l2 2M9 15l2 2",
  info: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 11v5M12 8h.01",
  alert: "M12 3 2 20h20zM12 10v4M12 17h.01",
  shield: "M12 3 4 6v6c0 5 3.5 8 8 9 4.5-1 8-4 8-9V6z",
  download: "M12 4v12M7 11l5 5 5-5M5 20h14",
  upload: "M12 20V8M7 13l5-5 5 5M5 4h14",
  copy: "M9 9h11v11H9zM5 15H4V4h11v1",
  pulse: "M3 12h4l3-7 4 14 3-7h4",
  edit: "M4 20h4L19 9l-4-4L4 16zM14 6l4 4",
  eyeOff: "M3 3l18 18M10.6 6.1A9.8 9.8 0 0 1 12 6c5 0 9 6 9 6a17 17 0 0 1-2.6 3.3M6.6 6.6C4.4 8.1 3 12 3 12s4 6 9 6c1.4 0 2.7-.4 3.8-1M9.9 9.9a3 3 0 0 0 4.2 4.2",
  sidebar: "M4 4h16v16H4zM9 4v16",
  code: "M8 7l-5 5 5 5M16 7l5 5-5 5M14 4l-4 16",
  database: "M12 8c4.97 0 9-1.12 9-2.5S16.97 3 12 3 3 4.12 3 5.5 7.03 8 12 8zM3 5.5V12c0 1.38 4.03 2.5 9 2.5s9-1.12 9-2.5V5.5M3 12v6.5C3 19.88 7.03 21 12 21s9-1.12 9-2.5V12",
  send: "M4 12 20 4l-6 16-3-7zM11 13l9-9",
  gauge: "M4.5 18a9 9 0 1 1 15 0M12 13l4-4.5M12 14a1 1 0 1 0 0-2 1 1 0 0 0 0 2zM7.5 11.5h.01M12 7.5h.01",
  sparkles: "M12 3l1.9 4.9L18.8 9.8l-4.9 1.9L12 16.6l-1.9-4.9L5.2 9.8l4.9-1.9zM19 14.5l.8 2.1 2.1.8-2.1.8-.8 2.1-.8-2.1-2.1-.8 2.1-.8zM5.5 15.5l.7 1.8 1.8.7-1.8.7-.7 1.8-.7-1.8-1.8-.7 1.8-.7z",
  workflow: "M3 5a2 2 0 0 1 2-2h3a2 2 0 0 1 2 2v3a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM14 16a2 2 0 0 1 2-2h3a2 2 0 0 1 2 2v3a2 2 0 0 1-2 2h-3a2 2 0 0 1-2-2zM6.5 10v4a2 2 0 0 0 2 2H14M11 6.5h5a2 2 0 0 1 2 2V14",
  inbox: "M3 13l2.5-8h13L21 13v6a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1zM3 13h5l1.5 3h5L16 13h5",
  play: "M7 4.5v15l12-7.5z",
  volume: "M11 5 6 9H3v6h3l5 4zM15.5 8.5a5 5 0 0 1 0 7M18.5 5.5a9 9 0 0 1 0 13",
  volumeOff: "M11 5 6 9H3v6h3l5 4zM22 9l-6 6M16 9l6 6",
  vr: "M3 9a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2h-4.5l-1.6-2.4a1 1 0 0 0-1.8 0L9.5 17H5a2 2 0 0 1-2-2zM7.5 12h.01M16.5 12h.01",
  clock: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3.5 2",
  userCheck: "M15 19v-1a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v1M8.5 10a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7zM16 11l2 2 4-4",
};

export function icon(name, cls = "w-4 h-4") {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("fill", "none");
  svg.setAttribute("stroke", "currentColor");
  svg.setAttribute("stroke-width", "1.75");
  svg.setAttribute("stroke-linecap", "round");
  svg.setAttribute("stroke-linejoin", "round");
  svg.setAttribute("aria-hidden", "true");
  svg.setAttribute("class", "shrink-0 " + cls);
  const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
  path.setAttribute("d", P[name] || P.grid);
  svg.append(path);
  return svg;
}
/** The names icon() draws, in the order they are declared (the design system page shows them all). */
export const iconNames = () => Object.keys(P);

/** A small "copy to clipboard" button; the icon turns into a tick once copied. opts: {label (visible text), title, class}. */
export function copyButton(text, opts = {}) {
  const ic = () => icon("copy", opts.label ? "w-3.5 h-3.5" : "w-3 h-3");
  const btn = h("button", { type: "button", title: opts.title || "Copy", "aria-label": opts.title || `Copy ${String(text).slice(0, 60)}`,
    class: opts.class || (opts.label ? "btn btn-sm" : "inline-flex align-middle items-center ml-0.5 p-0.5 rounded text-ink-3 hover:text-ink hover:bg-subtle focus:outline-none focus-visible:ring-2 focus-visible:ring-accent/40") },
    ic(), opts.label || null);
  btn.addEventListener("click", async (e) => {
    e.preventDefault(); e.stopPropagation();
    try {
      await navigator.clipboard.writeText(String(text));
      btn.replaceChildren(...[icon("check", (opts.label ? "w-3.5 h-3.5" : "w-3 h-3") + " text-emerald-500"), opts.label ? "Copied" : null].filter(Boolean));
      setTimeout(() => btn.replaceChildren(...[ic(), opts.label].filter(Boolean)), 1400);
    } catch { toast("Copy failed: select the text and copy it", { kind: "error" }); }
  });
  return btn;
}

export function logo(size = 28) {
  return h("img", { src: "/app/assets/logo.svg", alt: "SORlean", width: size, height: size, class: "shrink-0" });
}

/** The brand lockup: the mark plus "SOR" heavy, "lean" light. Never in the nav or footer (logo only there). */
export function wordmark(size = 36, textClass = "text-2xl") {
  return h("span", { class: "inline-flex items-center gap-2.5" }, h("img", { src: "/app/assets/logo.svg", alt: "", width: size, height: size, class: "shrink-0" }),
    h("span", { class: `${textClass} tracking-tight leading-none text-ink`, "aria-label": "SORlean" },
      h("span", { class: "font-extrabold", "aria-hidden": "true" }, "SOR"), h("span", { class: "font-light", "aria-hidden": "true" }, "lean")));
}

// ------------------------------------------------------------------ toasts
/** toast("Saved") | toast("Moved to trash", {action: {label: "Undo", run}}) | toast(msg, {kind: "error", hint}) */
export function toast(message, opts = {}) {
  const host = document.getElementById("toasts");
  const kind = opts.kind || "success";
  const tone = { success: "text-emerald-500", error: "text-rose-500", info: "text-accent" }[kind];
  const ic = { success: "check", error: "alert", info: "info" }[kind];
  let timer;
  const close = () => {
    clearTimeout(timer);
    el.style.transition = "opacity .15s, transform .15s";
    el.style.opacity = "0"; el.style.transform = "translateY(4px)";
    setTimeout(() => el.remove(), 160);
  };
  const el = h("div", { class: "pointer-events-auto w-full sm:w-[360px] card shadow-pop px-3 py-2.5 flex items-start gap-2.5 animate-slide-in", role: kind === "error" ? "alert" : "status" },
    h("span", { class: "mt-0.5 " + tone }, icon(ic)),
    h("div", { class: "flex-1 min-w-0" },
      h("p", { class: "text-sm text-ink" }, message),
      opts.hint ? h("p", { class: "text-xs text-ink-3 mt-0.5" }, opts.hint) : null),
    opts.action ? h("button", { class: "btn btn-sm", onclick: async () => { close(); await opts.action.run(); } }, opts.action.label) : null,
    h("button", { class: "btn btn-ghost btn-icon btn-sm -mr-1", "aria-label": "Dismiss", onclick: close }, icon("x", "w-3.5 h-3.5")));
  host.append(el);
  while (host.children.length > 4) host.firstChild.remove();
  const ms = opts.duration ?? (opts.action ? 7000 : kind === "error" ? 7000 : 3500);
  const arm = () => { timer = setTimeout(close, ms); };
  el.addEventListener("mouseenter", () => clearTimeout(timer));
  el.addEventListener("mouseleave", arm);
  arm();
  return close;
}

// ------------------------------------------------------------------ notifications
/**
 * notify({title, body, icon, href, meta, actions: [{label, run}]}): a business event for this person, top right,
 * below the top bar (toast() stays bottom right for feedback on what they did). Clicking it opens href.
 * Newest on top, at most three, 8 s each, paused while hovered.
 */
export function notify(opts) {
  let host = document.getElementById("toasts-top");
  if (!host) {
    host = h("div", { id: "toasts-top", class: "fixed z-[90] top-16 right-4 left-4 sm:left-auto flex flex-col items-end gap-2 pointer-events-none", "aria-live": "polite", "aria-atomic": "false" });
    document.body.append(host);
  }
  let timer;
  const close = () => {
    clearTimeout(timer);
    el.style.transition = "opacity .15s, transform .15s";
    el.style.opacity = "0"; el.style.transform = "translateY(-4px)";
    setTimeout(() => el.remove(), 160);
  };
  const open = () => { if (opts.href) { close(); history.pushState({}, "", opts.href); window.dispatchEvent(new PopStateEvent("popstate")); } };
  const el = h("div", { class: "pointer-events-auto w-full sm:w-[380px] card shadow-pop px-3 py-2.5 flex items-start gap-2.5 animate-slide-down border-l-4 border-l-accent", role: "status" },
    h("span", { class: "mt-0.5 w-7 h-7 rounded-full bg-accent-soft text-accent grid place-items-center shrink-0" }, icon(opts.icon || "bolt", "w-3.5 h-3.5")),
    h("div", { class: "flex-1 min-w-0" + (opts.href ? " cursor-pointer" : ""), onclick: open },
      h("p", { class: "text-sm text-ink font-medium" }, opts.title),
      opts.body ? h("p", { class: "text-xs text-ink-2 mt-0.5" }, opts.body) : null,
      opts.meta ? h("p", { class: "text-2xs text-ink-3 mt-1" }, opts.meta) : null,
      opts.actions?.length ? h("div", { class: "flex gap-1 mt-1.5 -ml-1.5" }, opts.actions.map((a) =>
        h("button", { type: "button", class: "btn btn-ghost btn-sm text-2xs", onclick: (e) => { e.stopPropagation(); close(); a.run(); } }, a.label))) : null),
    h("button", { class: "btn btn-ghost btn-icon btn-sm -mr-1", "aria-label": "Dismiss", onclick: close }, icon("x", "w-3.5 h-3.5")));
  host.prepend(el);
  while (host.children.length > 3) host.lastChild.remove();
  const arm = () => { timer = setTimeout(close, opts.duration ?? 8000); };
  el.addEventListener("mouseenter", () => clearTimeout(timer));
  el.addEventListener("mouseleave", arm);
  arm();
  return close;
}

// ------------------------------------------------------------------ modals
const FOCUSABLE = 'a[href],button:not([disabled]),input:not([disabled]):not([type="hidden"]),select:not([disabled]),textarea:not([disabled]),[tabindex]:not([tabindex="-1"])';
const openModals = [];

/**
 * modal({title, description, body, size, actions: [{label, kind, onClick(close) -> value|false}], onClose})
 * Returns {el, close, result: Promise}. Escape and backdrop close with undefined; focus is trapped inside.
 */
export function modal(opts) {
  const host = document.getElementById("modals");
  const prevFocus = document.activeElement;
  let resolve;
  const result = new Promise((r) => (resolve = r));
  const sizes = { sm: "sm:max-w-md", md: "sm:max-w-lg", lg: "sm:max-w-2xl", xl: "sm:max-w-4xl", "2xl": "sm:max-w-6xl" };
  const titleId = "m" + Math.random().toString(36).slice(2);
  const footer = h("div", { class: "flex flex-col-reverse sm:flex-row sm:justify-end gap-2 px-5 py-3 border-t border-line bg-subtle/60 rounded-b-xl" });
  const panel = h("div", {
    class: `relative w-full ${sizes[opts.size || "md"]} bg-surface border border-line rounded-t-xl sm:rounded-xl shadow-modal animate-pop-in flex flex-col max-h-[92vh]`,
    role: "dialog", "aria-modal": "true", "aria-labelledby": titleId,
  },
    opts.bare ? null : h("div", { class: "flex items-start gap-3 px-5 pt-4 pb-3" },
      h("div", { class: "flex-1 min-w-0" },
        h("h2", { id: titleId, class: "text-base font-semibold text-ink" }, opts.title || ""),
        opts.description ? h("p", { class: "text-sm text-ink-3 mt-0.5" }, opts.description) : null),
      h("button", { class: "btn btn-ghost btn-icon btn-sm -mr-2", "aria-label": "Close", onclick: () => close() }, icon("x"))),
    h("div", { class: opts.bare ? "flex-1 min-h-0 flex flex-col" : "px-5 pb-4 overflow-y-auto scroll-thin flex-1" }, opts.body || null),
    opts.actions && opts.actions.length ? footer : null);
  const root = h("div", { class: "fixed inset-0 z-[80] flex items-end sm:items-center justify-center sm:p-4 " + (opts.top ? "sm:items-start sm:pt-[12vh]" : "") },
    h("div", { class: "absolute inset-0 bg-black/40 dark:bg-black/60 animate-fade-in", onclick: () => close() }),
    panel);

  const buttons = [];
  for (const a of opts.actions || []) {
    const b = h("button", { class: "btn " + (a.kind === "primary" ? "btn-primary" : a.kind === "danger" ? "btn-danger" : ""), type: "button" }, a.label);
    b.addEventListener("click", async () => {
      if (!a.onClick) return close(a.value);
      buttons.forEach((x) => (x.disabled = true));
      const label = b.textContent;
      if (a.kind) b.textContent = "Working…";
      try {
        const v = await a.onClick(close);
        if (v !== false && document.body.contains(root)) close(v);
      } finally {
        buttons.forEach((x) => (x.disabled = false));
        b.textContent = label;
      }
    });
    buttons.push(b);
    footer.append(b);
  }

  function onKey(e) {
    if (openModals[openModals.length - 1] !== api) return;
    // a menu or picker opened from the modal closes first; Escape there must not discard the form
    if (e.key === "Escape" && document.querySelector("[data-popover]")) return;
    if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); close(); }
    if (e.key === "Tab") {
      const items = [...panel.querySelectorAll(FOCUSABLE)].filter((x) => x.offsetParent !== null);
      if (!items.length) return;
      const first = items[0], last = items[items.length - 1];
      if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
      else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
    }
    if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) {
      const primary = buttons.find((b, i) => opts.actions[i].kind === "primary" || opts.actions[i].kind === "danger");
      if (primary) { e.preventDefault(); primary.click(); }
    }
  }
  function close(value) {
    if (!document.body.contains(root)) return;
    document.removeEventListener("keydown", onKey, true);
    openModals.splice(openModals.indexOf(api), 1);
    root.remove();
    if (!openModals.length) document.body.style.overflow = "";
    opts.onClose?.(value);
    resolve(value);
    if (prevFocus && document.body.contains(prevFocus)) prevFocus.focus();
  }
  const api = { el: panel, close, result, footer };
  openModals.push(api);
  document.addEventListener("keydown", onKey, true);
  host.append(root);
  document.body.style.overflow = "hidden";
  requestAnimationFrame(() => {
    const target = panel.querySelector("[autofocus]") || panel.querySelector("input,select,textarea") || buttons[buttons.length - 1] || panel.querySelector(FOCUSABLE);
    target?.focus();
  });
  return api;
}

/** confirmDialog({title, message, confirmLabel, danger}) -> Promise<boolean> */
export function confirmDialog({ title, message, confirmLabel = "Confirm", danger = false }) {
  const m = modal({
    title, size: "sm",
    body: h("p", { class: "text-sm text-ink-2" }, message),
    actions: [
      { label: "Cancel", value: false },
      { label: confirmLabel, kind: danger ? "danger" : "primary", onClick: () => true },
    ],
  });
  return m.result.then((v) => v === true);
}

/** A blocking error a user must read (422 with a hint, 403 ...). */
export function errorDialog(err, title = "That didn't work") {
  const m = modal({
    title, size: "sm",
    body: h("div", { class: "space-y-3" },
      h("div", { class: "flex gap-2.5 p-3 rounded-lg bg-rose-50 dark:bg-rose-500/10 text-rose-700 dark:text-rose-300 text-sm" },
        icon("alert", "w-4 h-4 mt-0.5"), h("p", {}, err.detail || err.message)),
      err.hint ? h("div", { class: "flex gap-2.5 text-sm text-ink-2" }, icon("info", "w-4 h-4 mt-0.5 text-ink-3"), h("p", {}, err.hint)) : null,
      err.code ? h("p", { class: "text-2xs text-ink-3 font-mono" }, `${err.status || ""} ${err.code}`) : null),
    actions: [{ label: "OK", kind: "primary", onClick: () => true }],
  });
  return m.result;
}

/** Report an API error the right way: 422/409 with hint -> modal, otherwise toast. */
export function reportError(err, context) {
  if (!err || err.name === "AbortError") return;
  if (err.status === 401) return;   // handled globally (back to sign in)
  if (err.hint && (err.status === 422 || err.status === 409)) return errorDialog(err, context);
  if (err.status === 403) return toast(context ? `${context}: your roles don't allow this.` : "Your roles don't allow this.", { kind: "error", hint: err.detail });
  toast(context ? `${context}: ${err.detail || err.message}` : err.detail || err.message, { kind: "error", hint: err.hint });
}

// ------------------------------------------------------------------ popover menus
/** popover(anchor, content, {align}) — closes on outside click / Escape; returns close(). */
export function popover(anchor, content, opts = {}) {
  closePopovers();
  const rect = anchor.getBoundingClientRect();
  const el = h("div", { class: "menu fixed " + (opts.class || ""), role: opts.role || "menu", "data-popover": "" }, content);
  document.body.append(el);
  const w = el.offsetWidth, hgt = el.offsetHeight;
  let left = opts.align === "right" ? rect.right - w : rect.left;
  left = Math.max(8, Math.min(left, window.innerWidth - w - 8));
  let top = rect.bottom + 4;
  if (top + hgt > window.innerHeight - 8) top = Math.max(8, rect.top - hgt - 4);
  el.style.left = left + "px"; el.style.top = top + "px";
  anchor.setAttribute("aria-expanded", "true");
  const close = () => {
    el.remove(); anchor.setAttribute("aria-expanded", "false");
    document.removeEventListener("mousedown", outside, true);
    document.removeEventListener("keydown", key, true);
  };
  const outside = (e) => { if (!el.contains(e.target) && !anchor.contains(e.target)) close(); };
  const key = (e) => {
    if (e.key === "Escape") { e.stopPropagation(); close(); anchor.focus(); }
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      const items = [...el.querySelectorAll(".menu-item")];
      if (!items.length) return;
      e.preventDefault();
      const i = items.indexOf(document.activeElement);
      items[(i + (e.key === "ArrowDown" ? 1 : -1) + items.length) % items.length].focus();
    }
  };
  setTimeout(() => {
    document.addEventListener("mousedown", outside, true);
    document.addEventListener("keydown", key, true);
  });
  el._close = close;
  if (opts.focus !== false) requestAnimationFrame(() => (el.querySelector("input,.menu-item") || el).focus?.());
  return close;
}
export function closePopovers() { document.querySelectorAll("[data-popover]").forEach((p) => p._close?.()); }

export function menuItem(label, onClick, opts = {}) {
  return h("button", { class: "menu-item " + (opts.danger ? "text-rose-600 dark:text-rose-400" : ""), role: "menuitem", type: "button", onclick: (e) => { closePopovers(); onClick(e); } },
    opts.icon ? icon(opts.icon, "w-4 h-4 text-ink-3 shrink-0" + (opts.sub ? " self-start mt-0.5" : "")) : null,
    opts.sub ? h("span", { class: "flex-1 min-w-0 py-1" }, h("span", { class: "block font-medium" }, label),
      h("span", { class: "block text-2xs text-ink-3 leading-snug whitespace-normal break-words mt-0.5" }, opts.sub))
      : h("span", { class: "flex-1 truncate" }, label),
    opts.hint ? h("span", { class: "text-2xs text-ink-3" }, opts.hint) : null);
}

// ------------------------------------------------------------------ formatting
const GOOD = new Set(["confirmed", "posted", "won", "paid", "done", "approved", "active", "validated", "on_track", "in_payment", "open_ok", "sale", "accepted", "hired", "completed", "reconciled"]);
const WARN = new Set(["sent", "partial", "in_progress", "waiting", "pending", "not_paid", "to_approve", "at_risk", "changes_requested", "ready", "assigned", "submitted", "progress"]);
const BAD = new Set(["cancelled", "canceled", "lost", "reversed", "refused", "rejected", "off_track", "blocked", "failed", "error", "expired"]);
const INFO = new Set(["open", "new", "lead", "opportunity", "customer_invoice"]);

export function badgeClass(value) {
  const v = String(value);
  if (GOOD.has(v)) return "badge-green";
  if (WARN.has(v)) return "badge-amber";
  if (BAD.has(v)) return "badge-red";
  if (INFO.has(v)) return "badge-blue";
  if (/refund|credit/.test(v)) return "badge-violet";
  return "badge-gray";
}

export function badge(value, cls) {
  return h("span", { class: "badge " + (cls || badgeClass(value)) }, h("span", { class: "dot opacity-70" }), humanizeValue(value));
}

// Words that read wrong when a name is simply split and capitalised: acronyms, abbreviations, domain codes.
const WORDS = { pos: "POS", vat: "VAT", iban: "IBAN", bic: "BIC", bom: "BOM", boms: "BOMs", hs: "HS", oee: "OEE", seo: "SEO", sku: "SKU", url: "URL", urls: "URLs",
  uuid: "UUID", ip: "IP", html: "HTML", css: "CSS", id: "ID", ids: "IDs", crm: "CRM", hr: "HR", api: "API", pdf: "PDF", csv: "CSV", ean: "EAN", qr: "QR", sepa: "SEPA",
  eori: "EORI", utm: "UTM", sms: "SMS", json: "JSON", kpi: "KPI", sla: "SLA", ttl: "TTL", mfg: "manufacturing", "30d": "(30 days)", ai: "AI", llm: "LLM", ocr: "OCR",
  smtp: "SMTP", dns: "DNS", gln: "GLN", mtbf: "MTBF", oss: "OSS", ioss: "IOSS", ecb: "ECB", rrule: "recurrence rule", tz: "time zone", cc: "CC", bcc: "BCC", qty: "quantity", uom: "unit" };
const KEEP_SINGULAR = new Set(["by", "of", "for", "to", "with"]);
function plural(w) {
  if (KEEP_SINGULAR.has(w)) return w;
  if (/[^aeiou]y$/.test(w)) return w.slice(0, -1) + "ies";
  if (/(s|x|z|ch|sh)$/.test(w)) return w + "es";
  return w + "s";
}
/** "tax_ids" -> "Taxes", "is_stocked" -> "Stocked", "vat_label" -> "VAT label", "bom_id" -> "BOM": a column or value name for people. */
export function words(name, { field = false } = {}) {
  if (name === null || name === undefined || name === "") return "";
  let s = String(name);
  const many = field && /_ids$/.test(s);
  if (field) s = s.replace(/_ids?$/, "").replace(/^is_/, "");
  const parts = s.split("_").filter(Boolean);
  if (many && parts.length) parts[parts.length - 1] = plural(parts[parts.length - 1]);
  const out = parts.map((w) => WORDS[w.toLowerCase()] || w).join(" ");
  return out.charAt(0).toUpperCase() + out.slice(1);
}

export function humanizeValue(v) {
  return words(v);
}

const nf = new Intl.NumberFormat(undefined, { maximumFractionDigits: 4 });
export function fmtNumber(v) { return v === null || v === undefined || v === "" ? "" : nf.format(Number(v)); }

export function fmtMoney(v, currency) {
  if (v === null || v === undefined || v === "") return "";
  const code = currency?.code || currency;
  try {
    if (code && /^[A-Z]{3}$/.test(code)) return new Intl.NumberFormat(undefined, { style: "currency", currency: code }).format(Number(v));
  } catch { /* unknown code */ }
  return new Intl.NumberFormat(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(v)) + (code ? " " + code : "");
}

const rtf = new Intl.RelativeTimeFormat(undefined, { numeric: "auto" });
export function fmtRelative(iso) {
  if (!iso) return "";
  const d = new Date(iso);
  if (isNaN(d)) return String(iso);
  const s = (d - Date.now()) / 1000;
  const a = Math.abs(s);
  if (a < 45) return "just now";
  if (a < 3600) return rtf.format(Math.round(s / 60), "minute");
  if (a < 86400) return rtf.format(Math.round(s / 3600), "hour");
  if (a < 86400 * 7) return rtf.format(Math.round(s / 86400), "day");
  return fmtDate(iso);
}

export function fmtDate(iso) {
  if (!iso) return "";
  const d = /^\d{4}-\d{2}-\d{2}$/.test(iso) ? new Date(iso + "T00:00:00") : new Date(iso);
  if (isNaN(d)) return String(iso);
  const sameYear = d.getFullYear() === new Date().getFullYear();
  return d.toLocaleDateString(undefined, { day: "numeric", month: "short", ...(sameYear ? {} : { year: "numeric" }) });
}

export function fmtDateTime(iso) {
  if (!iso) return "";
  const d = new Date(iso);
  return isNaN(d) ? String(iso) : d.toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });
}

export function fmtBytes(n) {
  if (n == null) return "";
  const u = ["B", "KB", "MB", "GB"]; let i = 0; let x = Number(n);
  while (x >= 1024 && i < u.length - 1) { x /= 1024; i++; }
  return `${x.toFixed(i ? 1 : 0)} ${u[i]}`;
}

export function initials(name) {
  return String(name || "?").replace(/[^\p{L}\p{N}\s]/gu, "").split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0].toUpperCase()).join("") || "?";
}

const AVATAR_TONES = ["bg-indigo-500", "bg-sky-500", "bg-emerald-500", "bg-amber-500", "bg-rose-500", "bg-violet-500", "bg-teal-500", "bg-fuchsia-500"];
export function avatar(name, size = "w-6 h-6 text-2xs") {
  let hsh = 0; for (const c of String(name || "")) hsh = (hsh * 31 + c.charCodeAt(0)) | 0;
  return h("span", { class: `inline-grid place-items-center rounded-full text-white font-semibold shrink-0 ${size} ${AVATAR_TONES[Math.abs(hsh) % AVATAR_TONES.length]}`, "aria-hidden": "true" }, initials(name));
}

export function debounce(fn, ms = 200) {
  let t; return (...a) => { clearTimeout(t); t = setTimeout(() => fn(...a), ms); };
}

/** Empty / error state block. */
export function emptyState({ icon: ic = "grid", title, message, action }) {
  return h("div", { class: "flex flex-col items-center justify-center text-center py-16 px-6" },
    h("div", { class: "w-10 h-10 rounded-full bg-muted grid place-items-center text-ink-3 mb-3" }, icon(ic, "w-5 h-5")),
    h("p", { class: "text-sm font-medium text-ink" }, title),
    message ? h("p", { class: "text-sm text-ink-3 mt-1 max-w-sm" }, message) : null,
    action || null);
}

export function forbiddenState(what) {
  return emptyState({ icon: "shield", title: "Your roles don't allow this", message: `You can't see ${what || "this"} with your current roles. Ask an administrator if you need access.` });
}

// ------------------------------------------------------------------ stepper
/**
 * Progress indicator (the setup wizard's steps, a workflow run's steps).
 * items: [{label, state: "done" | "current" | "pending" | "failed" | "skipped", hint, meta}]
 * opts: vertical (one step per line, hints under the labels), size "sm" (uppercase micro labels) | "md".
 * Returns <ol aria-label="Progress">; the current item carries aria-current="step".
 */
export function stepper(items, { vertical = false, size = "md" } = {}) {
  return h("ol", { class: `stepper ${vertical ? "stepper-v" : "stepper-h"} ${size === "sm" ? "stepper-sm" : ""}`, "aria-label": "Progress" },
    items.map((it, i) => {
      const st = it.state || "pending";
      const dot = h("span", { class: "step-dot is-" + st, "aria-hidden": "true" },
        st === "done" ? icon("check", "w-3 h-3") : st === "failed" ? icon("x", "w-3 h-3") : st === "skipped" ? h("span", { class: "w-2 h-px bg-current" }) : String(i + 1));
      const last = i === items.length - 1;
      return h("li", { class: "step is-" + st, "aria-current": st === "current" ? "step" : null },
        vertical ? h("span", { class: "step-rail" }, dot, last ? null : h("span", { class: "step-line" })) : dot,
        h("span", { class: "step-body" },
          h("span", { class: "step-label" }, it.label, it.meta ? h("span", { class: "step-meta" }, it.meta) : null),
          it.hint ? h("span", { class: "step-hint" }, it.hint) : null),
        vertical || last ? null : h("span", { class: "step-line" }));
    }));
}

// ------------------------------------------------------------------ untrusted HTML (message bodies)
const ALLOWED_TAGS = new Set(["P", "BR", "B", "STRONG", "I", "EM", "U", "S", "STRIKE", "DEL", "SMALL", "SUB", "SUP", "CODE", "PRE", "BLOCKQUOTE",
  "UL", "OL", "LI", "H1", "H2", "H3", "H4", "H5", "H6", "HR", "A", "SPAN", "DIV", "TABLE", "THEAD", "TBODY", "TR", "TH", "TD"]);
const DROP_TAGS = new Set(["SCRIPT", "STYLE", "TEMPLATE", "NOSCRIPT", "IFRAME", "FRAME", "FRAMESET", "OBJECT", "EMBED", "APPLET", "SVG", "MATH",
  "HEAD", "TITLE", "META", "LINK", "BASE", "FORM", "INPUT", "BUTTON", "SELECT", "TEXTAREA", "OPTION", "IMG", "VIDEO", "AUDIO", "SOURCE", "PICTURE", "CANVAS"]);

/**
 * Untrusted HTML -> a DocumentFragment rebuilt from an allowlist: formatting tags only, no attributes except
 * http(s)/mailto links (opened in a new tab without opener). The input is parsed in an inert document, so
 * nothing in it runs or loads; unknown tags are unwrapped to their text.
 */
export function sanitizeHtml(html) {
  const doc = new DOMParser().parseFromString(String(html ?? ""), "text/html");
  const out = document.createDocumentFragment();
  const walk = (src, dst, depth) => {
    for (const n of src.childNodes) {
      if (n.nodeType === 3) { dst.append(document.createTextNode(n.nodeValue)); continue; }
      if (n.nodeType !== 1 || DROP_TAGS.has(n.tagName) || depth > 40) continue;
      if (!ALLOWED_TAGS.has(n.tagName)) { walk(n, dst, depth + 1); continue; }
      const el = document.createElement(n.tagName.toLowerCase());
      if (n.tagName === "A") {
        const href = (n.getAttribute("href") || "").trim();
        if (/^(https?:|mailto:)/i.test(href)) { el.setAttribute("href", href); el.setAttribute("target", "_blank"); el.setAttribute("rel", "noopener noreferrer nofollow"); }
        el.className = "text-accent underline underline-offset-2";
      }
      walk(n, el, depth + 1);
      dst.append(el);
    }
  };
  walk(doc.body, out, 0);
  return out;
}
