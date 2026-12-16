// Applies the saved (or system) theme before first paint, so dark mode never flashes.
// Loaded as a blocking script in each page's <head>; kept external so the pages can
// carry a Content-Security-Policy without inline script allowances.
(function () {
  var t = null; try { t = localStorage.getItem("sorlean.theme"); } catch (e) { /* storage blocked */ }
  var dark = t ? t === "dark" : window.matchMedia("(prefers-color-scheme: dark)").matches;
  if (dark) document.documentElement.classList.add("dark");
})();
