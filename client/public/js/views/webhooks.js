// Watch a webhook arrive (/app/alive/webhooks): a visitor registers a real webhook on the living company (core.webhook),
// pointing at an inspector on this server, and sees the deliveries come in as the team works: the signed request, its
// headers and its JSON, with how to check the signature. The same mechanism delivers to your own endpoints. Public; the
// inspector and its webhook expire after half an hour.
import { get, post } from "../api.js";
import { applyTheme, currentTheme } from "../state.js";
import { h, icon, fill, logo, copyButton, toast, fmtDateTime, fmtRelative } from "../ui.js";

const TOPICS = [["sales.%", "Sales", "quotes, confirmed orders"], ["accounting.%", "Accounting", "invoices posted, payments"], ["inventory.%", "Warehouse", "shipments, receipts"],
  ["mfg.%", "Workshop", "production, stoppages, output"], ["hr.%", "HR", "candidates, hires, expenses"], ["%", "Everything", "every event of the company"]];
const KEY = "sorlean.inspector";

export function renderWebhooks(target, { inApp = false } = {}) {
  document.title = "Watch a webhook arrive — SORlean";
  let timer = null, dead = false, last = 0, ownUrl = () => "", urlError = () => {};
  const panel = h("div", { class: "mt-6" });
  const body = h("div", { class: "max-w-4xl mx-auto px-4 sm:px-6 py-8" },
    h("p", { class: "text-xs font-medium uppercase tracking-wide text-accent" }, "For developers"),
    h("h1", { class: "mt-1 text-2xl sm:text-3xl font-semibold tracking-tight" }, "Watch a webhook arrive"),
    h("p", { class: "mt-3 text-ink-2 leading-7 max-w-3xl" }, "SORlean delivers business events to the addresses you register: each event is queued in the transaction that emits it, signed with HMAC-SHA256, retried until it is delivered. ",
      "Register one here on the living company and watch the requests arrive as the team works."),
    h("p", { class: "mt-3 text-sm text-ink-2 leading-6 max-w-3xl rounded-lg border border-line bg-subtle px-4 py-3" }, icon("info", "inline w-4 h-4 mr-1 -mt-0.5 text-ink-3"),
      "By default the deliveries go to an inspector on this server, which stands in for your system: in your own SORlean, the address is your shop, your CRM, an n8n or Zapier trigger. ",
      "To see them leave SORlean for real, give your own public address below (a free request bin from webhook.site works)."),
    panel);
  if (inApp) fill(target, body);
  else {
    const themeBtn = h("button", { type: "button", class: "btn btn-ghost btn-icon", "aria-label": "Toggle dark mode", onclick: () => applyTheme(currentTheme() === "dark" ? "light" : "dark") }, icon("moon"));
    fill(target, h("div", { class: "min-h-screen bg-bg" },
      h("header", { class: "border-b border-line" }, h("div", { class: "max-w-4xl mx-auto px-4 sm:px-6 h-14 flex items-center gap-3" },
        h("a", { href: "/", "aria-label": "SORlean home" }, logo(28)), h("span", { class: "font-semibold text-sm" }, "Webhook inspector"),
        h("div", { class: "ml-auto flex items-center gap-2" }, h("a", { href: "/docs/api-compatibility#webhooks", class: "btn btn-ghost hidden sm:inline-flex" }, "Webhooks in the docs"), themeBtn,
          h("a", { href: "/app/start", class: "btn btn-primary" }, "Start here")))),
      h("main", { id: "main" }, body)));
  }

  const saved = (() => { try { const x = JSON.parse(sessionStorage.getItem(KEY) || "null"); return x && new Date(x.expires_at) > new Date() ? x : null; } catch { return null; } })();
  if (saved) watch(saved); else choose();

  function choose() {
    const urlInput = h("input", { id: "own-url", type: "url", class: "input", placeholder: "https://webhook.site/your-id (optional)", autocomplete: "off", spellcheck: "false" });
    const urlErr = h("p", { class: "field-error", hidden: true, role: "alert" });
    const showErr = (msg) => { urlErr.hidden = !msg; urlErr.replaceChildren(...(msg ? [icon("alert", "w-3.5 h-3.5 mt-px"), msg] : [])); urlInput.classList.toggle("input-error", !!msg); if (msg) urlInput.focus(); };
    urlInput.addEventListener("input", () => showErr(null));
    ownUrl = () => urlInput.value.trim();
    urlError = showErr;
    fill(panel, h("div", { class: "card p-5" },
      h("label", { class: "label", for: "own-url" }, "Send to my own address"),
      urlInput, urlErr,
      h("p", { class: "text-xs text-ink-3 mt-1 mb-5" }, "Leave it empty to use the inspector on this server. A public http(s) address only; the webhook and its deliveries stop after half an hour."),
      h("p", { class: "font-medium text-ink" }, "What should it receive?"),
      h("p", { class: "text-sm text-ink-3 mt-0.5" }, "A topic pattern, as you would give your own webhook (SQL LIKE: sales.% is every sales event)."),
      h("div", { class: "mt-4 grid sm:grid-cols-3 gap-2" }, TOPICS.map(([t, label, sub]) => h("button", { type: "button", class: "card p-3 text-left hover:border-accent/50 transition-colors",
        onclick: (e) => start(t, e.currentTarget) }, h("p", { class: "text-sm font-medium text-ink" }, label), h("p", { class: "text-xs text-ink-3" }, sub), h("p", { class: "text-2xs font-mono text-ink-3 mt-1" }, t))))));
  }

  async function start(topic, btn) {
    const url = ownUrl();
    if (url && !/^https?:\/\/[^\s/]+\.[^\s]+/.test(url)) return urlError("Give a full address, starting with https://");
    btn.disabled = true;
    try {
      const ins = await post("/demo/alive/webhook", url ? { topic, url } : { topic }, { auth: false });
      try { sessionStorage.setItem(KEY, JSON.stringify(ins)); } catch { /* this tab only */ }
      watch(ins);
    } catch (e) {
      btn.disabled = false;
      if (e.field === "url") return urlError(e.detail);
      toast(e.status === 404 ? "There is no living company on this server." : e.detail || e.message, { kind: "error", hint: e.hint });
    }
  }

  function watch(ins) {
    const list = h("ol", { class: "space-y-3", "aria-live": "polite" });
    const status = h("p", { class: "text-sm text-ink-3" }, "Waiting for the first event… the team takes a step every minute or so.");
    const verify = `import hmac, hashlib
# headers: X-Sorlean-Timestamp, X-Sorlean-Signature (sha256=...); body: the raw request body
expected = hmac.new(b"${ins.secret}", f"{timestamp}.{body}".encode(), hashlib.sha256).hexdigest()
assert hmac.compare_digest("sha256=" + expected, signature)`;
    fill(panel,
      h("div", { class: "card p-5 space-y-3" },
        ins.own ? h("p", { class: "text-sm text-ink-2" }, "Deliveries leave SORlean for your own address: this page shows what was sent and how your server answered.") : null,
        h("div", { class: "flex flex-wrap items-center gap-2" }, h("span", { class: "badge badge-green" }, "Registered"),
          h("span", { class: "text-sm text-ink-2" }, `Receiving ${ins.topic === "%" ? "every event" : ins.topic} of the living company until ${new Date(ins.expires_at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}`)),
        field("Delivery address", ins.url), field("Signing secret", ins.secret),
        h("details", { class: "text-sm" }, h("summary", { class: "cursor-pointer text-accent" }, "Check a signature yourself"),
          h("div", { class: "relative mt-2" }, h("pre", { class: "rounded-lg border border-line bg-subtle p-3 text-xs font-mono overflow-x-auto scroll-thin" }, verify),
            h("div", { class: "absolute top-2 right-2" }, copyButton(verify, { label: "Copy" })))),
        h("div", { class: "flex gap-2" }, h("button", { type: "button", class: "btn btn-sm", onclick: () => { stop(); try { sessionStorage.removeItem(KEY); } catch { /* fine */ } choose(); } }, "Choose another topic"))),
      h("div", { class: "mt-6 flex items-center gap-2" }, h("span", { class: "relative flex w-2 h-2" }, h("span", { class: "absolute inline-flex h-full w-full rounded-full bg-emerald-400 opacity-60 animate-ping" }),
        h("span", { class: "relative inline-flex w-2 h-2 rounded-full bg-emerald-500" })), h("h2", { class: "text-base font-semibold" }, "Deliveries")),
      h("div", { class: "mt-2" }, status), h("div", { class: "mt-3" }, list));
    last = 0;
    const shown = new Set();
    if (ins.own) status.textContent = "Waiting for the first event… then open your request bin: each delivery arrives there, signed.";
    const poll = async () => {
      if (dead) return;
      try {
        const r = await get(`/demo/hooks/${ins.token}`, { after: last }, { auth: false });
        for (const d of r.deliveries) { last = Math.max(last, d.id); list.prepend(card(d)); }
        if (r.own) {
          // only a delivery seen for the first time slides in; the others redraw in place (their status may have moved on)
          fill(list, r.sent.map((d) => sentRow(d, !shown.has(d.id))));
          r.sent.forEach((d) => shown.add(d.id));
          if (r.sent.length) status.textContent = `${r.sent.length} sent to your address. Newest first; the requests themselves are in your request bin.`;
        } else if (list.children.length) status.textContent = `${list.children.length} received. Newest first.`;
        if (r.expired) { status.textContent = "This inspector has expired: its webhook is gone. Choose a topic to start another."; return; }
      } catch (e) {
        if (e.status === 404) { try { sessionStorage.removeItem(KEY); } catch { /* fine */ } status.textContent = "This inspector has expired."; return; }
      }
      timer = setTimeout(poll, 3000);
    };
    poll();
  }

  function sentRow(d, fresh) {
    const tone = d.status === "delivered" ? "badge-green" : d.status === "dead" ? "badge-red" : "badge-amber";
    return h("li", { class: "card px-4 py-3 flex flex-wrap items-center gap-x-3 gap-y-1" + (fresh ? " animate-slide-down" : "") },
      h("span", { class: `badge ${tone}` }, d.status === "pending" && d.attempts > 0 ? "retrying" : d.status), h("span", { class: "text-sm font-mono" }, d.topic), d.name ? h("span", { class: "text-sm text-ink-2" }, d.name) : null,
      h("span", { class: "text-xs text-ink-3" }, d.code ? `HTTP ${d.code}` : d.error ? d.error : "", d.attempts > 1 ? ` · ${d.attempts} attempts` : ""),
      d.at ? h("time", { class: "ml-auto text-2xs text-ink-3", datetime: d.at, title: fmtDateTime(d.at) }, fmtRelative(d.at)) : null);
  }

  function card(d) {
    let json = null;
    try { json = JSON.parse(d.body); } catch { /* not JSON */ }
    const topic = json?.topic || json?.event?.topic || "";
    return h("li", { class: "card overflow-hidden animate-slide-down" },
      h("div", { class: "flex flex-wrap items-center gap-2 px-4 py-2.5 border-b border-line bg-subtle/60" },
        h("span", { class: "badge badge-blue font-mono" }, "POST"), h("span", { class: "text-sm font-medium font-mono" }, topic || "event"),
        h("time", { class: "ml-auto text-2xs text-ink-3", datetime: d.received_at, title: fmtDateTime(d.received_at) }, fmtRelative(d.received_at))),
      h("div", { class: "px-4 py-3 space-y-2" },
        h("dl", { class: "grid grid-cols-[auto_minmax(0,1fr)] gap-x-3 gap-y-0.5 text-xs" }, Object.entries(d.headers).map(([k, v]) => [h("dt", { class: "text-ink-3 font-mono" }, k), h("dd", { class: "font-mono text-ink-2 truncate", title: v }, v)])),
        h("pre", { class: "rounded-md bg-subtle p-3 text-xs font-mono overflow-x-auto scroll-thin max-h-72" }, json ? JSON.stringify(json, null, 2) : d.body)));
  }

  function field(label, value) {
    return h("div", {}, h("p", { class: "text-2xs uppercase tracking-wide font-semibold text-ink-3" }, label),
      h("div", { class: "flex items-center gap-2 min-w-0" }, h("code", { class: "font-mono text-sm text-ink truncate" }, value), copyButton(value, { title: `Copy the ${label.toLowerCase()}` })));
  }
  function stop() { clearTimeout(timer); }
  const leave = () => { dead = true; stop(); };
  if (inApp) target.addEventListener("view:leave", leave, { once: true }); else window.addEventListener("popstate", leave, { once: true });
}
