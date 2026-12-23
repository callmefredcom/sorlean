// The buyers' hub (/why, /guides, /compare, /for, /cost, /contact): the pages are complete as the server renders them; this adds
// the header menus, the theme toggle, the cost comparator's live figures and the contact form's inline answers.
import { applyTheme, currentTheme } from "./state.js";
import { mountMenu } from "./site-menu.js";
import "./deploy.js";
import "./library.js";

document.getElementById("theme")?.addEventListener("click", () => applyTheme(currentTheme() === "dark" ? "light" : "dark"));
mountMenu("ext-menu-btn", "ext-menu", "ext-menu-wrap");
mountMenu("co-menu-btn", "co-menu", "co-menu-wrap");

// ---------------------------------------------------------------- the cost comparator: the same arithmetic as the server's worked example
const cost = document.querySelector("form[data-cost]");
if (cost) {
  const num = (name) => Math.max(0, Number(cost.elements[name]?.value) || 0);
  const money = (v) => Math.round(v).toLocaleString("en-GB");
  const currency = (cost.querySelector("output")?.textContent || "€").trim().split(" ")[0];
  const yesNo = cost.querySelector('output[name="ceiling_ok"]');
  const words = yesNo ? { yes: yesNo.dataset.yes || "yes", no: yesNo.dataset.no || "no" } : null;   // the page's own words, in its language
  const update = () => {
    const years = Math.max(1, Math.round(num("years")) || 5), months = 12 * years, term = num("months"), start = Math.max(1, Math.round(num("start")) || 2);
    const alt = num("seats") * num("alt_per_seat") * months + num("alt_setup") + num("alt_support") * years;
    let plan = 0;
    const byYear = Array.from({ length: years }, (_, y) => {
      let inPlan = 0, inAfter = 0;
      for (let m = 12 * y + 1; m <= 12 * y + 12; m++) { if (m >= start && m < start + term) inPlan++; else if (m >= start + term) inAfter++; }
      plan += num("monthly") * inPlan + num("after") * inAfter;
      return (y === 0 ? num("kickoff") : 0) + num("monthly") * inPlan + num("after") * inAfter + num("hosting") * 12;
    });
    const sor = num("kickoff") + plan + num("hosting") * months, peak = Math.max(...byYear);
    const set = (name, v) => { const o = cost.querySelector(`output[name="${name}"]`); if (o) o.textContent = `${currency} ${money(v)}`; };
    set("alt_total", alt); set("sor_total", sor); set("alt_year", alt / years); set("sor_year", sor / years); set("sor_peak", peak);
    if (yesNo && words) yesNo.textContent = !num("ceiling") || peak <= num("ceiling") ? words.yes : words.no;
  };
  cost.addEventListener("input", update);
  cost.addEventListener("submit", (e) => { e.preventDefault(); update(); });
}

// ---------------------------------------------------------------- the contact form: post as JSON, show the answer in place
const contact = document.querySelector("form[data-contact]");
if (contact) {
  const sent = contact.querySelector("#contact-sent"), error = contact.querySelector("#contact-error");
  const fieldError = (name, text) => {
    const input = contact.elements[name];
    if (!input) return;
    input.classList.add("input-error");
    let p = input.parentElement.querySelector(".field-error");
    if (!p) { p = document.createElement("p"); p.className = "field-error"; p.setAttribute("role", "alert"); input.parentElement.append(p); }
    p.textContent = text;
    p.hidden = false;
    input.focus();
  };
  const clearErrors = () => {
    for (const el of contact.querySelectorAll(".input-error")) el.classList.remove("input-error");
    for (const p of contact.querySelectorAll("label .field-error")) p.hidden = true;
    error.hidden = true;
  };
  contact.addEventListener("submit", async (e) => {
    e.preventDefault();
    clearErrors();
    const data = Object.fromEntries(new FormData(contact).entries());
    const button = contact.querySelector('button[type="submit"]');
    button.disabled = true;
    try {
      const r = await fetch("/contact", { method: "POST", headers: { "Content-Type": "application/json", Accept: "application/json" }, body: JSON.stringify(data) });
      const body = await r.json().catch(() => ({}));
      if (r.ok) {
        contact.reset();
        sent.hidden = false;
        sent.scrollIntoView({ behavior: "smooth", block: "nearest" });
      } else if (body.field && contact.elements[body.field]) {
        fieldError(body.field, body.detail || body.code);
      } else {
        error.textContent = body.detail ? `${body.detail}${body.hint ? " " + body.hint : ""}` : error.textContent;
        error.hidden = false;
      }
    } catch {
      error.hidden = false;
    } finally {
      button.disabled = false;
    }
  });
}

// a no-script post lands back here with ?sent=1 or ?error=<code>: the server has already shown the outcome; keep the address clean
if (/[?&](sent|error)=/.test(location.search) && history.replaceState) history.replaceState(null, "", location.pathname + location.hash);
