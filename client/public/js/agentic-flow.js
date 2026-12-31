// The agentic flow page (agentic-flow.html): the steps of the conversation and the copy button.
const tabs = [...document.querySelectorAll(".steps button")];
const panels = [...document.querySelectorAll("[data-panel]")];

function show(i) {
  tabs.forEach((t) => t.setAttribute("aria-selected", String(+t.dataset.step === i)));
  panels.forEach((p) => { p.hidden = +p.dataset.panel !== i; });
}

tabs.forEach((t) => t.addEventListener("click", () => show(+t.dataset.step)));
document.querySelector(".steps").addEventListener("keydown", (e) => {
  const move = e.key === "ArrowRight" ? 1 : e.key === "ArrowLeft" ? -1 : 0;
  if (!move) return;
  const i = (tabs.findIndex((t) => t.getAttribute("aria-selected") === "true") + move + tabs.length) % tabs.length;
  show(i);
  tabs[i].focus();
});

const toast = document.querySelector(".toast");
document.querySelector(".copy").addEventListener("click", async () => {
  try {
    await navigator.clipboard.writeText(document.getElementById("p").textContent);
    toast.textContent = "Copied to clipboard";
  } catch {
    toast.textContent = "Select the text to copy it";
  }
  toast.classList.add("on");
  setTimeout(() => toast.classList.remove("on"), 1800);
});
