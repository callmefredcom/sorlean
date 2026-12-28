/** @type {import('tailwindcss').Config} */
const v = (name) => `rgb(var(--${name}) / <alpha-value>)`;
module.exports = {
  content: ["./public/index.html", "./public/landing.html", "./public/docs.html", "./public/prompt-builder.html", "./public/api-spec.html", "./public/3d-immersive.html", "./public/design-system.html", "./public/hub.html", "./public/js/**/*.js", "../server/seo.py"],
  darkMode: "class",
  theme: {
    extend: {
      fontFamily: {
        sans: ["InterVariable", "Inter", "ui-sans-serif", "system-ui", "-apple-system", "Segoe UI", "Roboto", "sans-serif"],
        mono: ["ui-monospace", "SFMono-Regular", "Menlo", "monospace"],
      },
      colors: {
        bg: v("bg"),
        surface: v("surface"),
        subtle: v("subtle"),
        muted: v("muted"),
        line: v("line"),
        "line-strong": v("line-strong"),
        ink: v("ink"),
        "ink-2": v("ink-2"),
        "ink-3": v("ink-3"),
        accent: v("accent"),
        "accent-ink": v("accent-ink"),
        "accent-soft": v("accent-soft"),
      },
      fontSize: { "2xs": ["11px", "16px"], xs: ["12px", "16px"], sm: ["13px", "20px"], base: ["14px", "22px"] },
      boxShadow: {
        pop: "0 1px 2px rgb(0 0 0 / .06), 0 8px 24px -4px rgb(0 0 0 / .12)",
        modal: "0 24px 64px -12px rgb(0 0 0 / .35)",
      },
      keyframes: {
        "fade-in": { from: { opacity: 0 }, to: { opacity: 1 } },
        "pop-in": { from: { opacity: 0, transform: "translateY(6px) scale(.98)" }, to: { opacity: 1, transform: "none" } },
        "slide-in": { from: { opacity: 0, transform: "translateY(8px)" }, to: { opacity: 1, transform: "none" } },
        "slide-down": { from: { opacity: 0, transform: "translateY(-8px)" }, to: { opacity: 1, transform: "none" } },
        // a new row in a live list: a soft background that fades out; the row itself is never transparent, so nothing blinks
        highlight: { from: { backgroundColor: "rgb(var(--accent-soft))" }, to: { backgroundColor: "transparent" } },
      },
      animation: {
        "fade-in": "fade-in .12s ease-out",
        "pop-in": "pop-in .14s ease-out",
        "slide-in": "slide-in .18s ease-out",
        "slide-down": "slide-down .2s ease-out",
        highlight: "highlight 2.4s ease-out",
      },
    },
  },
  plugins: [],
};
