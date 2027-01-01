// The showcase page (showcase.html): one card per front end this installation serves (GET /heads/index.json).
import { h } from "./ui.js";

const cards = document.getElementById("cards");
const plural = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;

function card(e) {
  const adds = e.adds || {};
  const meta = [adds.tables && plural(adds.tables, "table"), adds.actions && plural(adds.actions, "action"),
                adds.hooks && plural(adds.hooks, "hook"), adds.assertions && plural(adds.assertions, "test assertion")].filter(Boolean).join(" · ");
  return h("li", { class: "card" },
    h("a", { class: "shot", href: e.path, "aria-label": `Open ${e.name}` },
      e.card ? h("img", { src: e.path + e.card, alt: `${e.name}: its own front end`, loading: "lazy", width: 1200, height: 800 }) : null),
    h("div", { class: "body" },
      h("h2", {}, e.name || e.slug),
      e.business ? h("p", { class: "biz" }, e.business) : null,
      e.tagline ? h("p", { class: "tag" }, e.tagline) : null,
      (e.rules || []).length ? h("ul", {}, e.rules.slice(0, 3).map((r) => h("li", {}, r))) : null,
      meta ? h("p", { class: "meta" }, meta) : null,
      e.look ? h("p", { class: "look" }, `Interface: ${e.look}`) : null,
      (e.domains || []).length ? h("p", { class: "look" }, `Domains it would keep: ${e.domains.join(", ")}`) : null,
      h("div", { class: "go" },
        h("a", { class: "btn primary", href: e.path }, "Open it"),
        e.source ? h("a", { class: "btn", href: e.source, rel: "noopener" }, "Read the SQL") : null)));
}

fetch("/heads/index.json", { headers: { Accept: "application/json" } })
  .then((r) => (r.ok ? r.json() : []))
  .catch(() => [])
  .then((list) => {
    const shown = list.filter((e) => e.name);
    document.getElementById("none").hidden = shown.length > 0;
    cards.replaceChildren(...shown.map(card));
  });
