// "Build it yourself": for a company the setup wizard made, the prompt that has a coding agent (Claude Code or Codex)
// rebuild it in the visitor's own repository, filled from the company's setup (its description, modules, country,
// products and plant floor). The same template as the prompt builder (build-prompt.js); "Adjust every answer" hands the
// answers over to /prompt-builder. Nothing leaves the browser except the anonymous count of POST /prompt-builder/built.
import { state } from "../state.js";
import { h, icon, toast, modal } from "../ui.js";
import { buildPrompt, fromSetup, reportBuilt, slugify } from "../build-prompt.js";

export async function openBuildYourself() {
  const s = state.setup;
  if (!s) return;
  const a = fromSetup(s);
  let info = { countries: s.country ? [{ code: s.country, name: s.country, currency: s.currency }] : [] };
  try {
    const r = await fetch("/demo/setup", { headers: { Accept: "application/json" } });
    if (r.ok) info = await r.json();
  } catch { /* the setup's own country is enough */ }

  const file = () => `${a.folder}-sorlean-prompt.md`;
  const pre = h("pre", { class: "text-xs leading-5 whitespace-pre-wrap font-mono p-4 max-h-[340px] overflow-y-auto scroll-thin bg-subtle rounded-md border border-line", tabindex: "0", "aria-label": "Your prompt" });
  const cmd = h("pre", { class: "text-xs font-mono p-3 bg-subtle rounded-md border border-line whitespace-pre-wrap" });
  const seg = h("div", { class: "seg", role: "group", "aria-label": "Coding agent" });
  const folder = h("input", { class: "input font-mono", value: a.folder, "aria-label": "Folder and repository name", spellcheck: false });
  const agentName = h("span", {});
  const refresh = () => {
    pre.textContent = buildPrompt(a, info);
    agentName.textContent = a.agent === "codex" ? "Codex" : "Claude Code";
    cmd.textContent = `mkdir -p ~/code && cd ~/code\n${a.agent === "codex" ? "codex" : "claude"} "$(cat ~/Downloads/${file()})"`;
    for (const b of seg.children) b.setAttribute("aria-pressed", String(b.dataset.agent === a.agent));
  };
  for (const [k, l] of [["claude", "Claude Code"], ["codex", "Codex"]]) seg.append(h("button", { type: "button", "data-agent": k, onclick: () => { a.agent = k; refresh(); } }, l));
  folder.addEventListener("input", () => { a.folder = slugify(folder.value) || "my-sorlean"; refresh(); });
  const copy = h("button", { type: "button", class: "btn btn-primary", onclick: async () => {
    try { await navigator.clipboard.writeText(pre.textContent); toast("Prompt copied"); reportBuilt(a); }
    catch { toast("Copying is blocked here: select the text, or download the file", { kind: "error" }); }
  } }, icon("copy", "w-4 h-4"), "Copy the prompt");
  const download = h("button", { type: "button", class: "btn", onclick: () => {
    const url = URL.createObjectURL(new Blob([pre.textContent], { type: "text/markdown" }));
    const link = h("a", { href: url, download: file() }); document.body.append(link); link.click(); link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 2000); reportBuilt(a);
  } }, icon("download", "w-4 h-4"), "Download .md");
  // the prompt builder starts from its saved answers (sessionStorage), so these become its starting point
  const adjust = h("a", { href: "/prompt-builder", class: "btn btn-ghost", onclick: () => { try { sessionStorage.setItem("sorlean.prompt", JSON.stringify(a)); } catch { /* storage blocked */ } } },
    "Adjust every answer", icon("chevronRight", "w-4 h-4"));
  refresh();

  const step = (n, title, text) => h("li", { class: "flex gap-3" },
    h("span", { class: "w-6 h-6 rounded-full bg-accent-soft text-accent text-xs font-semibold grid place-items-center shrink-0" }, String(n)),
    h("span", { class: "text-sm text-ink-2 leading-6" }, h("span", { class: "font-medium text-ink" }, title), " ", text));
  modal({
    title: `Build ${a.company} yourself`,
    description: "Take this setup into your own repository, and keep shaping it with your coding agent.",
    size: "lg",
    body: h("div", { class: "space-y-5" },
      h("p", { class: "text-sm text-ink-2 leading-6" }, "This demo company lives for 24 hours. The way to keep it, and to make it truly yours, is to have your coding agent rebuild it: this prompt clones SORlean into your own repository and sets it up for ",
        h("span", { class: "font-medium text-ink" }, a.company), `, with the same modules${s.blueprint?.floor ? ", products and plant floor" : " and products"}, then a first app for your team and the steps to put it online.`),
      h("ol", { class: "space-y-2.5" },
        step(1, "It plans, then waits for you.", "The agent reads the schema, maps your business onto it and stops with a plan, so you approve the design before any code is written."),
        step(2, "Schema first, every time.", "Each change you ask for (a new record, a rule, a step in a process) lands in PostgreSQL first; the API, the web client and your agents follow by themselves."),
        step(3, "Tested, then yours.", "Every change comes with SQL tests and API checks, in your repository, on your own server. Ask for the next change in plain words, and iterate.")),
      h("div", { class: "grid sm:grid-cols-[1fr_auto] gap-4 items-end" },
        h("div", { class: "space-y-1.5" }, h("label", { class: "block text-sm font-medium", for: "by-folder" }, "Folder and repository name"), Object.assign(folder, { id: "by-folder" })),
        h("div", { class: "space-y-1.5" }, h("p", { class: "text-sm font-medium" }, "Your agent"), seg)),
      h("div", { class: "flex flex-wrap gap-2" }, copy, download, adjust),
      pre,
      h("div", { class: "space-y-2" },
        h("p", { class: "text-sm text-ink-2" }, "Download the prompt, have ", agentName, ", git, Python 3.10+, PostgreSQL 15+ and the GitHub CLI installed (the agent checks them first), then start it in a terminal:"),
        cmd)),
  });
}
