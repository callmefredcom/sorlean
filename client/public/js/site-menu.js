// A header dropdown (Extensions, For companies): a button that opens a panel; Escape, a click outside or focus leaving closes it.
// The panels' items are written into the page by the server (server/seo.py) from the docs and hub manifests.
export function mountMenu(btnId, panelId, wrapId) {
  const btn = document.getElementById(btnId), menu = document.getElementById(panelId), wrap = document.getElementById(wrapId);
  if (!btn || !menu || !wrap) return;
  const setOpen = (on, focusBack) => {
    menu.hidden = !on;
    btn.setAttribute("aria-expanded", String(on));
    if (!on && focusBack) btn.focus();
  };
  btn.addEventListener("click", () => setOpen(menu.hidden));
  document.addEventListener("keydown", (e) => { if (e.key === "Escape" && !menu.hidden) setOpen(false, true); });
  document.addEventListener("click", (e) => { if (!menu.hidden && !wrap.contains(e.target)) setOpen(false); });
  menu.addEventListener("focusout", (e) => { if (e.relatedTarget && !wrap.contains(e.relatedTarget)) setOpen(false); });
}
