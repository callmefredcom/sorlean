// The "hand the deployment to your agent" card (server/seo.py deploy_widget) and the prompt on each /deploy/<agent> page:
// the agent tabs, the company and country fields that fill the prompt, and the copy button. The page is complete without this.
function mountDeploy(root = document) {
  for (const w of root.querySelectorAll("[data-deploy]")) {
    const tabs = [...w.querySelectorAll('[role="tab"]')], panels = [...w.querySelectorAll('[role="tabpanel"]')];
    const show = (slug) => {
      tabs.forEach((t) => { const on = t.dataset.agent === slug; t.setAttribute("aria-selected", on ? "true" : "false"); t.classList.toggle("btn-primary", on); });
      panels.forEach((p) => { p.hidden = p.dataset.agent !== slug; });
      try { localStorage.setItem("sorlean.agent", slug); } catch { /* private window */ }
    };
    tabs.forEach((t) => t.addEventListener("click", () => show(t.dataset.agent)));
    let remembered = null;
    try { remembered = localStorage.getItem("sorlean.agent"); } catch { /* private window */ }
    if (remembered && tabs.some((t) => t.dataset.agent === remembered)) show(remembered);

    const company = w.querySelector('[name="company"]'), country = w.querySelector('[name="country"]');
    const fill = () => {
      for (const pre of w.querySelectorAll("[data-template]")) {
        const name = (company?.value || "").trim() || "Your Company Ltd";
        pre.querySelector("code").textContent = pre.dataset.template.replace(/\{company\}/g, name).replace(/\{country\}/g, country?.value || "GB");
      }
    };
    company?.addEventListener("input", fill);
    country?.addEventListener("change", fill);

    for (const b of w.querySelectorAll("[data-copy]")) {
      b.addEventListener("click", async () => {
        const code = b.closest('[role="tabpanel"]')?.querySelector(".hub-deploy-prompt code");   // the prompt, not a command named in the instructions
        if (!code) return;
        try {
          await navigator.clipboard.writeText(code.textContent);
          flash(b, b.dataset.copied || "Copied");
        } catch {
          const range = document.createRange(); range.selectNodeContents(code);
          const sel = getSelection(); sel.removeAllRanges(); sel.addRange(range);
          flash(b, b.dataset.select || "Select the text and copy it");
        }
      });
    }
  }
}

for (const b of document.querySelectorAll("[data-copy-text]")) {   // :::copy blocks: a prompt with a copy button
  b.addEventListener("click", async () => {
    const code = b.closest("[data-copy-block]")?.querySelector("pre code");
    if (!code) return;
    try {
      await navigator.clipboard.writeText(code.textContent);
      flash(b, b.dataset.copied || "Copied");
    } catch {
      const range = document.createRange(); range.selectNodeContents(code);
      const sel = getSelection(); sel.removeAllRanges(); sel.addRange(range);
      flash(b, b.dataset.select || "Select the text and copy it");
    }
  });
}

function flash(button, text) {
  const was = button.textContent;
  button.textContent = text;
  setTimeout(() => { button.textContent = was; }, 1600);
}

mountDeploy();
