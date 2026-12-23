// The extension prompt library (/prompts, rendered by server/seo.py from hub/prompts.json): instant search over the cards,
// category chips, the count, and ?q= kept in the address so a search can be shared. The page is complete without this.
const lib = document.querySelector("[data-library]");
if (lib) {
  const box = lib.querySelector("#library-q"), cards = [...lib.querySelectorAll("[data-card]")], chips = [...lib.querySelectorAll("[data-filter]")];
  const count = lib.querySelector("[data-count]"), empty = lib.querySelector("[data-empty]");
  const norm = (s) => s.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "");
  let category = "";
  const apply = () => {
    const terms = norm(box.value).split(/\s+/).filter(Boolean);
    let shown = 0;
    for (const card of cards) {
      const on = (!category || card.dataset.category === category) && terms.every((t) => card.dataset.search.includes(t));
      card.hidden = !on;
      if (on) shown++;
    }
    if (count) count.textContent = shown;
    if (empty) empty.hidden = shown > 0;
    const url = new URL(location.href);
    if (box.value.trim()) url.searchParams.set("q", box.value.trim()); else url.searchParams.delete("q");
    if (category) url.searchParams.set("category", category); else url.searchParams.delete("category");
    history.replaceState(null, "", url);
  };
  box.addEventListener("input", apply);
  for (const chip of chips) {
    chip.addEventListener("click", () => {
      category = category === chip.dataset.filter ? "" : chip.dataset.filter;
      for (const c of chips) { const on = c.dataset.filter === category; c.setAttribute("aria-pressed", on ? "true" : "false"); c.classList.toggle("btn-primary", on); }
      apply();
    });
  }
  const url0 = new URL(location.href);
  if (url0.searchParams.get("q")) box.value = url0.searchParams.get("q");
  const cat0 = url0.searchParams.get("category");
  if (cat0 && chips.some((c) => c.dataset.filter === cat0)) {   // the Extensions menu links an area
    category = cat0;
    for (const c of chips) { const on = c.dataset.filter === category; c.setAttribute("aria-pressed", on ? "true" : "false"); c.classList.toggle("btn-primary", on); }
  }
  apply();
  const target = location.hash && document.getElementById(location.hash.slice(1));   // the menu links one prompt: open it
  if (target && target.matches("[data-card]")) {
    const d = target.querySelector("details"); if (d) d.open = true;
    target.classList.add("ring-2", "ring-accent");
    setTimeout(() => target.scrollIntoView({ block: "center" }), 0);
  }
  document.addEventListener("keydown", (e) => {
    if (e.key === "/" && document.activeElement !== box && !/^(input|textarea|select)$/i.test(document.activeElement?.tagName || "")) { e.preventDefault(); box.focus(); }
  });
}
