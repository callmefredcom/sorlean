// "See the office": the living company as a pixel office (the Bitworldkit engine, client/public/vendor/bitworldkit),
// in a modal. The team sits at their desks; each step they take (GET /demo/alive, polled) walks them to where it
// happens, the warehouse to ship, the workshop to assemble, HR to hire, with a speech bubble saying what they did.
// Clicking someone shows their day: through a seat, their events and changes as the API returns them (row security
// decides); signed out, the team's own log.
import { get } from "../api.js";
import { state } from "../state.js";
import { h, icon, fill, modal, avatar, fmtRelative, fmtDateTime } from "../ui.js";
import { personFeed } from "./activity.js";

const POLL_MS = 4000;
// what each kind of step looks like: the engine's effects (bubbles are added to every step)
const EFFECT = { confirm: "celebrate", hire: "celebrate", produce: "celebrate", collect: "coins", pay: "coins", invoice: "document", post: "document",
  bill: "document", buy: "document", expense: "document", fix_stop: "celebrate", output: "document" };

export async function openOffice({ status, focus = null } = {}) {
  const canvas = h("canvas", { class: "w-full h-full block touch-none cursor-pointer", "aria-label": "The office: click a person to see their activity" });
  const stage = h("div", { class: "relative flex-1 min-h-[320px] h-[52vh] lg:h-[64vh] bg-[#1b1d23] rounded-lg overflow-hidden" }, canvas,
    h("div", { class: "absolute left-2 top-2 flex flex-col gap-1" },
      h("button", { type: "button", class: "btn btn-sm btn-icon", "aria-label": "Zoom in", onclick: () => scene?.zoomAt(1.25) }, icon("plus", "w-3.5 h-3.5")),
      h("button", { type: "button", class: "btn btn-sm btn-icon", "aria-label": "Zoom out", onclick: () => scene?.zoomAt(0.8) }, icon("minus", "w-3.5 h-3.5")),
      h("button", { type: "button", class: "btn btn-sm btn-icon", "aria-label": "Reset the view", onclick: () => scene?.resetView() }, icon("restore", "w-3.5 h-3.5"))),
    h("p", { class: "absolute right-2 bottom-2 text-2xs text-white/70 bg-black/40 rounded px-1.5 py-0.5 pointer-events-none" }, "Drag to move · scroll or pinch to zoom"));
  const side = h("aside", { class: "lg:w-80 shrink-0 flex flex-col min-h-0 border border-line rounded-lg overflow-hidden" });
  const body = h("div", { class: "flex flex-col lg:flex-row gap-3 min-h-0" }, stage, side);
  let scene = null, world = null, timer = null, closed = false, lastStep = 0, current = status, selectedId = focus;

  const m = modal({ title: status?.company ? `${status.company.name}: the office` : "The office", size: "2xl",
    description: "The virtual team at work. Each step they take in SORlean walks them to where it happens. Click a person to see their day.", body });
  m.result.then(() => { closed = true; clearTimeout(timer); scene?.destroy(); });

  drawSide();
  try {
    const [{ Scene }, snap] = await Promise.all([import("../../vendor/bitworldkit/scene.js"), get("/demo/alive/world", null, { auth: false })]);
    if (closed) return;
    world = snap.map;
    scene = new Scene(canvas, { onSelect: (v) => { selectedId = v?.actor ? v.user_id : null; drawSide(); } });
    scene.setSnapshot(snap);
    scene.live = true;
    if (focus) { const a = actorOf(focus); if (a) scene.selected = a; drawSide(); }
    // something happens at once: the latest step of each of the last two people replays
    const steps = (current?.steps || []).slice(0, 2).reverse();
    lastStep = Math.max(0, ...(current?.steps || []).map((s) => s.id));
    steps.forEach((s, i) => setTimeout(() => !closed && animate(s), 600 + i * 1800));
    poll();
  } catch (e) {
    fill(stage, h("div", { class: "absolute inset-0 grid place-items-center text-sm text-white/80 p-6 text-center" }, `The office could not be drawn: ${e.detail || e.message}`));
  }

  function actorOf(userId) { return scene?.actors.find((a) => a.user_id === userId); }

  async function poll() {
    if (closed) return;
    try {
      current = await get("/demo/alive", null, { auth: false });
      const fresh = (current.steps || []).filter((s) => s.id > lastStep).reverse();
      lastStep = Math.max(lastStep, ...(current.steps || []).map((s) => s.id));
      fresh.forEach((s, i) => setTimeout(() => !closed && animate(s), i * 1500));
      if (fresh.length) drawSide();
    } catch { /* the next poll tries again */ }
    timer = setTimeout(poll, POLL_MS);
  }

  function slotIn(zone) {
    const loc = world?.locations?.[world.sorlean?.zones?.[zone]];
    if (!loc) return null;
    const slots = loc.slots || [[loc.x, loc.y]];
    return slots[Math.floor(Math.random() * slots.length)];
  }

  function animate(step) {
    const actor = actorOf(step.user_id);
    if (!actor || !scene) return;
    const text = step.text.length > 64 ? step.text.slice(0, 61) + "…" : step.text;
    const effect = step.ok ? EFFECT[step.kind] : "warning";
    const homeZone = world.sorlean?.homes?.[actor.base]?.zone;
    const fx = (x, y) => [effect && effect !== "warning" ? { op: "emit", effect, x, y, entity: actor.id } : null,
      { op: "emit", effect: effect === "warning" ? "warning" : "speak", x, y, text, entity: actor.id }].filter(Boolean);
    if (step.kind === "customer") {   // the new customer walks in at reception
      const r = slotIn("reception") || [3, 9.5], id = `visitor:${step.id}`;
      scene.applyBatch({ actions: [{ op: "upsert_entity", id, role: "visitor", x: r[0], y: r[1], location: "area_1", state: {}, from: { x: 0.5, y: 9.7 } }] });
      setTimeout(() => scene && scene.applyBatch({ actions: [{ op: "despawn", id }] }), 9000);
    }
    const there = step.zone && step.zone !== homeZone ? slotIn(step.zone) : null;
    if (!there) {   // done from their desk
      actor.busy = 3;
      for (const a of fx(actor.x, actor.y)) scene.fire(a);
      return;
    }
    actor.queue.push({ move: { x: there[0], y: there[1] } }, ...fx(there[0], there[1]).map((a) => ({ emit: a })), { wait: 2.6 },
      { move: { x: actor.home.x, y: actor.home.y } }, { sit: true });
  }

  function drawSide() {
    const team = current?.team || [];
    const who = team.find((t) => t.user_id === selectedId);
    if (!who) {
      fill(side, h("div", { class: "px-4 py-3 border-b border-line" }, h("p", { class: "text-sm font-medium text-ink" }, "The team"),
          h("p", { class: "text-xs text-ink-3" }, "Click someone in the office, or here.")),
        h("ul", { class: "overflow-y-auto scroll-thin divide-y divide-line" }, team.map((t) => h("li", {},
          h("button", { type: "button", class: "w-full text-left flex items-center gap-3 px-4 py-2.5 hover:bg-subtle", onclick: () => { selectedId = t.user_id; if (scene) scene.selected = actorOf(t.user_id) || null; drawSide(); } },
            avatar(t.name, "w-8 h-8 text-2xs"),
            h("div", { class: "min-w-0" }, h("p", { class: "text-sm font-medium truncate" }, t.name), h("p", { class: "text-xs text-ink-3 truncate" }, t.last ? t.last.text : t.job)))))));
      return;
    }
    const mine = (current?.steps || []).filter((s) => s.user_id === who.user_id).slice(0, 12);
    const feed = state.me?.alive
      ? personFeed(who.user_id)
      : h("ol", { class: "divide-y divide-line" }, mine.length ? mine.map((s) => h("li", { class: "px-4 py-2.5" },
          h("p", { class: "text-sm leading-6 " + (s.ok ? "" : "text-amber-700 dark:text-amber-300") }, s.text),
          h("time", { class: "text-2xs text-ink-3", datetime: s.at, title: fmtDateTime(s.at) }, fmtRelative(s.at)))) : h("li", { class: "px-4 py-6 text-sm text-ink-3" }, "Nothing yet today."));
    fill(side,
      h("div", { class: "px-4 py-3 border-b border-line flex items-center gap-3" },
        h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm -ml-2", "aria-label": "Back to the team", onclick: () => { selectedId = null; if (scene) scene.selected = null; drawSide(); } }, icon("chevronLeft")),
        avatar(who.name, "w-9 h-9 text-xs"),
        h("div", { class: "min-w-0" }, h("p", { class: "text-sm font-medium truncate" }, who.name), h("p", { class: "text-xs text-ink-3 truncate" }, who.job || ""))),
      h("div", { class: "px-4 py-2 border-b border-line bg-subtle/60" },
        h("p", { class: "text-xs text-ink-2" }, who.note),
        h("div", { class: "flex flex-wrap gap-1 mt-1.5" }, (who.roles || []).map((r) => h("span", { class: "badge badge-blue" }, r.replace(/_/g, " "))))),
      h("p", { class: "px-4 pt-3 text-2xs uppercase tracking-wide font-semibold text-ink-3" }, state.me?.alive ? "Their activity, as your seat sees it" : "Their latest steps"),
      h("div", { class: "overflow-y-auto scroll-thin min-h-0 flex-1 max-h-[40vh] lg:max-h-none" }, feed),
      state.me?.alive ? h("div", { class: "px-4 py-2 border-t border-line" }, h("a", { href: `/app/activity?user=${who.user_id}`, class: "btn btn-sm w-full", onclick: () => m.close() }, icon("history", "w-3.5 h-3.5"), "Open in the Activity stream")) : null);
  }
  return m;
}
