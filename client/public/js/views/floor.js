// Plant floor (/app/floor): the wall display. One tile per active station, laid out plant > line > position, coloured by
// where it stands (running, down, planned stop, idle), with a live timer, the reason a stopped station stopped, the
// operation a running one is on, and today's OEE against its target. Everything comes from mfg.floor_status, polled
// every 30 seconds (15 on the wall) and paused while the tab is hidden. Who may write manufacturing reports a stop or
// the station running again from a tile (mfg.downtime_start / downtime_end); the database decides everything else.
import { get, action } from "../api.js";
import { recordHref } from "../spec.js";
import { canRead, canWrite, prefs } from "../state.js";
import { h, icon, clear, toast, modal, emptyState, forbiddenState, fmtDate } from "../ui.js";
import { problemBox } from "../forms.js";
import { navigate } from "../router.js";
import { reloadOnCompanyChange } from "./entity/common.js";

// one look per state: the tile's tint and border, its status dot and text, the summary card
const STATES = {
  running: { label: "Running", icon: "play", dot: "bg-emerald-500", text: "text-emerald-700 dark:text-emerald-300",
    tile: "border-emerald-300/80 dark:border-emerald-400/25 bg-gradient-to-b from-emerald-50/90 to-surface dark:from-emerald-400/[0.07] dark:to-surface", band: "bg-emerald-500" },
  down: { label: "Down", icon: "alert", dot: "bg-rose-500", text: "text-rose-700 dark:text-rose-300",
    tile: "border-rose-300 dark:border-rose-400/40 bg-gradient-to-b from-rose-50 to-surface dark:from-rose-500/[0.12] dark:to-surface floor-alarm", band: "bg-rose-500" },
  planned_stop: { label: "Planned stop", icon: "clock", dot: "bg-amber-500", text: "text-amber-700 dark:text-amber-300",
    tile: "border-amber-300/80 dark:border-amber-400/30 bg-gradient-to-b from-amber-50/90 to-surface dark:from-amber-400/[0.08] dark:to-surface", band: "bg-amber-500" },
  idle: { label: "Idle", icon: "more", dot: "bg-zinc-400 dark:bg-zinc-500", text: "text-ink-3",
    tile: "border-line bg-surface", band: "bg-zinc-300 dark:bg-zinc-600" },
};
const ORDER = ["down", "planned_stop", "running", "idle"];
const CATEGORY = { breakdown: "Breakdown", setup: "Setup", changeover: "Changeover", material: "Material", no_operator: "No operator", quality: "Quality", planned: "Planned", other: "Other" };
const CATEGORY_HINT = { breakdown: "A machine or tool failed", setup: "Setting the station up", changeover: "Switching to another product", material: "Nothing to work on",
  no_operator: "Nobody to run it", quality: "Stopped for a quality problem", other: "Anything else" };
/** The category beside a reason, unless it only repeats the reason's name ("Breakdown · Breakdown"). */
const categoryOf = (reasonName, cat) => (cat && cat !== "planned" && (CATEGORY[cat] || cat).toLowerCase() !== String(reasonName || "").toLowerCase() ? CATEGORY[cat] || cat : null);
const POLL_MS = 30000, WALL_POLL_MS = 15000;

/** 754 -> "12:34", 4000 -> "1:06:40": the stopwatch a tile shows for how long it has been in its state. */
function stopwatch(sec) {
  sec = Math.max(0, Math.floor(sec));
  const hh = Math.floor(sec / 3600), mm = Math.floor((sec % 3600) / 60), ss = sec % 60;
  const p = (n) => String(n).padStart(2, "0");
  return hh ? `${hh}:${p(mm)}:${p(ss)}` : `${mm}:${p(ss)}`;
}
const pct = (v) => (v === null || v === undefined ? "—" : `${Math.round(Number(v))}%`);
const qty = (v) => Number(v || 0).toLocaleString();

/** The moment the plant's day began, for "today" in its own time zone (the view and the OEE use the same rule). */
function plantMidnight(tz) {
  try {
    const parts = Object.fromEntries(new Intl.DateTimeFormat("en-GB", { timeZone: tz || "UTC", hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23" })
      .formatToParts(new Date()).map((p) => [p.type, Number(p.value)]));
    return new Date(Date.now() - ((parts.hour * 60 + parts.minute) * 60 + parts.second) * 1000);
  } catch { const d = new Date(); d.setHours(0, 0, 0, 0); return d; }
}

/** OEE ring: the value as an arc, coloured against the target, with a tick where the target sits. */
function oeeRing(value, target, size = 56) {
  const NS = "http://www.w3.org/2000/svg";
  const r = 15.5, c = 2 * Math.PI * r, v = value === null || value === undefined ? null : Math.max(0, Math.min(100, Number(value)));
  const t = Number(target || 85);
  const tone = v === null ? "text-ink-3" : v >= t ? "text-emerald-500" : v >= t - 15 ? "text-amber-500" : "text-rose-500";
  const svg = document.createElementNS(NS, "svg");
  svg.setAttribute("viewBox", "0 0 36 36"); svg.setAttribute("width", size); svg.setAttribute("height", size);
  svg.setAttribute("class", "-rotate-90 shrink-0"); svg.setAttribute("aria-hidden", "true");
  const circle = (cls, attrs) => { const e = document.createElementNS(NS, "circle"); e.setAttribute("cx", 18); e.setAttribute("cy", 18); e.setAttribute("r", r);
    e.setAttribute("fill", "none"); e.setAttribute("class", cls); for (const [k, x] of Object.entries(attrs)) e.setAttribute(k, x); return e; };
  svg.append(circle("stroke-muted", { "stroke-width": 3.5 }));
  if (v !== null) svg.append(circle(`${tone} floor-arc`, { stroke: "currentColor", "stroke-width": 3.5, "stroke-linecap": "round", "stroke-dasharray": `${(v / 100) * c} ${c}` }));
  const tick = document.createElementNS(NS, "line");
  const a = (t / 100) * 2 * Math.PI;
  tick.setAttribute("x1", 18 + Math.cos(a) * 12.5); tick.setAttribute("y1", 18 + Math.sin(a) * 12.5);
  tick.setAttribute("x2", 18 + Math.cos(a) * 18.5); tick.setAttribute("y2", 18 + Math.sin(a) * 18.5);
  tick.setAttribute("class", "stroke-ink-2"); tick.setAttribute("stroke-width", 1.25);
  svg.append(tick);
  return h("div", { class: "relative grid place-items-center shrink-0", style: `width:${size}px;height:${size}px` }, svg,
    h("span", { class: "absolute inset-0 grid place-items-center text-xs font-semibold tabular-nums text-ink floor-ring-label" }, v === null ? "—" : `${Math.round(v)}`));
}

export async function renderFloor(main, query = {}) {
  document.title = "Plant floor — SORlean";
  if (!canRead("mfg")) { clear(main).append(forbiddenState("the plant floor")); return; }
  reloadOnCompanyChange(main);

  let rows = [], plants = [], lines = [], reasons = [], loadedAt = 0, failing = false, first = true;
  let plantId = query.plant ? Number(query.plant) : prefs.get("floor.plant", null);
  let focus = null;              // a state picked in the summary: other tiles fade
  let wall = false, timer = null, ticker = null, ctrl = null;
  const prev = new Map();        // station id -> state at the last poll, to notice changes
  const flash = new Set();       // stations that just changed: their tile pulses once

  // ---- scaffold: header, summary, floor
  const clockEl = h("span", { class: "tabular-nums" });
  const liveEl = h("span", { class: "inline-flex items-center gap-1.5 text-xs text-ink-3", role: "status" });
  const subEl = h("p", { class: "text-sm text-ink-3 truncate" });
  const plantPicker = h("div", { class: "flex flex-wrap gap-1.5", role: "group", "aria-label": "Plant" });
  const wallBtn = h("button", { class: "btn", type: "button", onclick: () => setWall(!wall), title: "Full-screen wall display (F)" }, icon("columns"), h("span", { class: "hidden sm:inline" }, "Wall mode"));
  const refreshBtn = h("button", { class: "btn btn-icon", type: "button", "aria-label": "Refresh now", title: "Refresh now", onclick: () => load() }, icon("restore"));
  const summary = h("div", { class: "grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-5 gap-2.5" });
  const floor = h("div", { class: "space-y-6" });
  const announcer = h("div", { class: "sr-only", "aria-live": "polite" });
  const shell = h("div", { class: "floor animate-fade-in px-4 sm:px-6 pt-5 pb-10 space-y-5" },
    h("div", { class: "flex flex-wrap items-start gap-x-4 gap-y-3" },
      h("div", { class: "flex-1 min-w-0" },
        h("div", { class: "flex items-center gap-3" },
          h("h1", { class: "text-lg font-semibold tracking-tight floor-title" }, "Plant floor"),
          liveEl),
        subEl),
      h("div", { class: "flex items-center gap-2" },
        h("div", { class: "hidden sm:flex flex-col items-end leading-tight mr-1" },
          h("span", { class: "text-xl font-semibold text-ink floor-clock" }, clockEl),
          h("span", { class: "text-2xs text-ink-3 floor-date" })),
        refreshBtn, wallBtn)),
    plantPicker, summary, floor, announcer);
  clear(main).append(shell);
  floor.append(h("div", { class: "grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-4 gap-3" }, [1, 2, 3, 4].map(() => h("div", { class: "skeleton h-52 rounded-xl" }))));

  // ---- data
  async function load() {
    ctrl?.abort();
    ctrl = new AbortController();
    const signal = ctrl.signal;
    refreshBtn.querySelector("svg")?.classList.add("animate-spin");
    try {
      const [fs, pl, ln, rs] = await Promise.all([
        get("/mfg/floor_status", { order: "plant_id,line_id,sequence,work_center", limit: 500 }, { signal }),
        first ? get("/mfg/plants", { fields: "id,name,code,timezone", order: "name", limit: 100 }, { signal }) : null,
        first ? get("/mfg/production_lines", { fields: "id,name,code,sequence,plant_id", order: "sequence,name", limit: 500 }, { signal }) : null,
        first ? get("/mfg/downtime_reasons", { fields: "id,code,name,category,planned", order: "planned,name", filter: JSON.stringify({ active: { eq: true } }), limit: 200 }, { signal }).catch(() => ({ data: [] })) : null,
      ]);
      if (pl) plants = pl.data;
      if (ln) lines = ln.data;
      if (rs) reasons = rs.data;
      rows = fs.data;
      noticeChanges();
      loadedAt = Date.now(); failing = false;
      draw();
      first = false;
    } catch (e) {
      if (e.name === "AbortError") return;
      failing = true;
      if (first) { clear(floor).append(e.status === 403 ? forbiddenState("the plant floor") : emptyState({ icon: "alert", title: "Couldn't load the floor", message: e.detail || e.message })); }
      tick();
    } finally {
      refreshBtn.querySelector("svg")?.classList.remove("animate-spin");
    }
    schedule();
  }
  function schedule() {
    clearTimeout(timer);
    if (!document.hidden) timer = setTimeout(load, wall ? WALL_POLL_MS : POLL_MS);
  }

  // a station that changed since the last poll: the tile pulses, a stop gets a toast, the screen reader hears it
  function noticeChanges() {
    flash.clear();
    const said = [];
    for (const r of rows) {
      const was = prev.get(r.work_center_id);
      if (!first && was && was !== r.state) {
        flash.add(r.work_center_id);
        const why = r.downtime_reason ? reasonName(r.downtime_reason) : "";
        if (r.state === "down") toast(`${r.work_center} is down`, { kind: "error", hint: [why, r.equipment].filter(Boolean).join(" · ") || undefined });
        else if (was === "down" && r.state !== "down") toast(`${r.work_center} is back up`, { hint: STATES[r.state].label });
        said.push(`${r.work_center}: ${STATES[r.state].label}${why ? ", " + why : ""}`);
      }
      prev.set(r.work_center_id, r.state);
    }
    if (said.length) announcer.textContent = said.join(". ");
  }

  const reasonOf = (code) => reasons.find((x) => x.code === code);
  const reasonName = (code) => reasonOf(code)?.name || code;
  const plantOf = (id) => plants.find((p) => p.id === id);
  const visibleRows = () => (plantId && plants.some((p) => p.id === plantId) ? rows.filter((r) => r.plant_id === plantId) : rows);

  // ---- drawing
  function draw() {
    const list = visibleRows();
    // plant picker, only when there is a choice
    const usedPlants = plants.filter((p) => rows.some((r) => r.plant_id === p.id));
    plantPicker.hidden = usedPlants.length < 2;
    plantPicker.replaceChildren(...(usedPlants.length < 2 ? [] : [{ id: null, name: "All plants" }, ...usedPlants].map((p) =>
      h("button", { type: "button", "aria-pressed": String((plantId || null) === p.id), class: "btn btn-sm " + ((plantId || null) === p.id ? "border-accent/50 bg-accent-soft text-ink" : "text-ink-2"),
        onclick: () => { plantId = p.id; prefs.set("floor.plant", p.id || undefined); draw(); } }, p.name))));

    // subtitle: the plant (or plants) and the shift on now
    const shown = [...new Set(list.map((r) => r.plant_id))].map(plantOf).filter(Boolean);
    const shifts = [...new Set(list.map((r) => r.shift).filter(Boolean))];
    subEl.replaceChildren(
      shown.length === 1 ? shown[0].name : shown.length ? `${shown.length} plants` : list.length ? "Stations" : "",
      shifts.length ? h("span", { class: "text-ink-3" }, " · ", h("span", { class: "text-ink-2 font-medium" }, shifts.join(", ")), shifts.length === 1 ? " shift" : " shifts") : list.length ? " · between shifts" : "");

    drawSummary(list);
    if (!list.length) {
      clear(floor).append(emptyState({ icon: "grid", title: "No stations on the floor yet",
        message: "Create a plant, its lines and their work centres, and they appear here live.",
        action: h("a", { href: "/app/help/manufacturing#setting-up-your-own-floor", class: "btn mt-4" }, icon("info"), "How to set up the floor") }));
      tick(); return;
    }

    // plant > line (in line order) > station (in position); stations on no line close each plant
    const groups = [];
    for (const pid of [...new Set(list.map((r) => r.plant_id))]) {
      const here = list.filter((r) => r.plant_id === pid);
      const lineIds = [...new Set(here.map((r) => r.line_id).filter(Boolean))]
        .sort((a, b) => (lines.findIndex((l) => l.id === a) - lines.findIndex((l) => l.id === b)));
      const blocks = lineIds.map((lid) => ({ line: lines.find((l) => l.id === lid) || { id: lid, name: here.find((r) => r.line_id === lid)?.line }, stations: here.filter((r) => r.line_id === lid) }));
      const loose = here.filter((r) => !r.line_id);
      if (loose.length) blocks.push({ line: null, stations: loose });
      groups.push({ plant: plantOf(pid) || (pid ? { id: pid, name: here[0].plant } : null), blocks });
    }
    const many = groups.length > 1;
    floor.replaceChildren(...groups.map((g) => h("section", { class: "space-y-4", "aria-label": g.plant?.name || "Stations" },
      many ? h("h2", { class: "flex items-center gap-2 text-sm font-semibold text-ink" }, icon("building", "w-4 h-4 text-ink-3"), g.plant?.name || "No plant",
        h("span", { class: "flex-1 h-px bg-line ml-2" })) : null,
      ...g.blocks.map(lineBlock))));
    tick();
  }

  function drawSummary(list) {
    const count = (s) => list.filter((r) => r.state === s).length;
    const oees = list.map((r) => r.oee_today).filter((v) => v !== null && v !== undefined).map(Number);
    const avg = oees.length ? oees.reduce((a, b) => a + b, 0) / oees.length : null;
    const targets = list.map((r) => Number(r.oee_target || 85));
    const target = targets.length ? targets.reduce((a, b) => a + b, 0) / targets.length : 85;
    const good = list.reduce((a, r) => a + Number(r.good_today || 0), 0), scrap = list.reduce((a, r) => a + Number(r.scrap_today || 0), 0);
    const card = (s) => {
      const st = STATES[s], n = count(s), on = focus === s;
      return h("button", { type: "button", "aria-pressed": String(on), title: on ? "Show every station" : `Highlight the stations that are ${st.label.toLowerCase()}`,
        class: `group relative text-left rounded-xl border px-3.5 py-3 transition-all ${on ? "border-accent ring-2 ring-accent/30 bg-surface" : "border-line bg-surface hover:border-line-strong"} ${n === 0 ? "opacity-60" : ""}`,
        onclick: () => { focus = on ? null : s; draw(); } },
        h("div", { class: "flex items-center gap-2 text-xs font-medium text-ink-2" },
          h("span", { class: `relative w-2.5 h-2.5 rounded-full ${st.dot}` }, s === "down" && n ? h("span", { class: `absolute inset-0 rounded-full ${st.dot} animate-ping opacity-60 pulse` }) : null),
          st.label),
        h("div", { class: `mt-1 text-3xl font-semibold tabular-nums tracking-tight floor-count ${n && s === "down" ? st.text : "text-ink"}` }, String(n)),
        h("div", { class: "text-2xs text-ink-3" }, n === 1 ? "station" : "stations"));
    };
    summary.replaceChildren(...ORDER.map(card),
      h("div", { class: "col-span-2 sm:col-span-3 lg:col-span-1 rounded-xl border border-line bg-surface px-3.5 py-3 flex items-center gap-3" },
        oeeRing(avg, target, 60),
        h("div", { class: "min-w-0" },
          h("div", { class: "text-xs font-medium text-ink-2" }, "OEE today"),
          h("div", { class: "text-2xs text-ink-3 mt-0.5" }, `Target ${Math.round(target)}% · average of ${oees.length} station${oees.length === 1 ? "" : "s"}`),
          h("div", { class: "text-2xs text-ink-3 mt-0.5 tabular-nums" }, `${qty(good)} good · ${qty(scrap)} scrap`))));
  }

  function lineBlock({ line, stations }) {
    const counts = ORDER.map((s) => [s, stations.filter((r) => r.state === s).length]).filter(([, n]) => n);
    const head = h("div", { class: "flex flex-wrap items-center gap-x-3 gap-y-1" },
      h("h3", { class: "text-sm font-semibold text-ink flex items-center gap-2" },
        icon(line ? "workflow" : "grid", "w-4 h-4 text-ink-3"), line ? line.name : "Off-line stations",
        line?.code ? h("span", { class: "font-mono text-2xs font-medium text-ink-3 px-1.5 py-0.5 rounded bg-muted" }, line.code) : null),
      h("div", { class: "flex items-center gap-2.5 text-2xs text-ink-3" }, counts.map(([s, n]) =>
        h("span", { class: "inline-flex items-center gap-1" }, h("span", { class: `w-1.5 h-1.5 rounded-full ${STATES[s].dot}` }), `${n} ${STATES[s].label.toLowerCase()}`))),
      line ? h("span", { class: "text-2xs text-ink-3 hidden md:inline" }, "Flow →") : null);
    if (!line) return h("div", { class: "space-y-2.5" }, head, h("div", { class: "grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-4 gap-3" }, stations.map((r) => tile(r))));
    // a line: tiles in flow order joined by arrows (a column on phones)
    const items = [];
    stations.forEach((r, i) => {
      items.push(tile(r, "md:flex-1 md:min-w-[15rem] md:max-w-[22rem]"));
      if (i < stations.length - 1) items.push(h("div", { class: "flex md:flex-col items-center justify-center text-ink-3/70 shrink-0 -my-1 md:my-0 md:-mx-1", "aria-hidden": "true" },
        h("span", { class: "md:hidden" }, icon("chevronDown", "w-4 h-4")), h("span", { class: "hidden md:inline" }, icon("chevronRight", "w-5 h-5"))));
    });
    return h("div", { class: "space-y-2.5" }, head,
      h("div", { class: "flex flex-col md:flex-row md:flex-wrap md:items-stretch gap-2 rounded-2xl border border-line/70 bg-subtle/50 p-2.5 sm:p-3" }, items));
  }

  function tile(r, extra = "") {
    const st = STATES[r.state] || STATES.idle;
    const dim = focus && focus !== r.state;
    const reason = r.downtime_reason ? reasonOf(r.downtime_reason) : null;
    let detail;
    if (r.state === "down" || r.state === "planned_stop") {
      detail = h("div", { class: "space-y-1 min-w-0" },
        h("div", { class: `flex items-center gap-1.5 text-sm font-semibold ${st.text} min-w-0` }, icon(st.icon, "w-4 h-4"),
          h("span", { class: "truncate" }, reason?.name || r.downtime_reason || "Stopped"),
          categoryOf(reason?.name || r.downtime_reason, r.downtime_category) ? h("span", { class: "text-2xs font-medium opacity-80 shrink-0" }, "· " + categoryOf(reason?.name || r.downtime_reason, r.downtime_category)) : null),
        r.equipment ? h("div", { class: "flex items-center gap-1.5 text-xs text-ink-2 min-w-0" }, icon("settings", "w-3.5 h-3.5 text-ink-3"), h("span", { class: "truncate" }, r.equipment)) : null);
    } else if (r.state === "running") {
      detail = h("div", { class: "space-y-1 min-w-0" },
        h("div", { class: "text-sm font-medium text-ink truncate" }, r.current_operation || "Running"),
        h("div", { class: "flex items-center gap-2 text-xs text-ink-3 min-w-0" },
          r.current_production ? h("span", { class: "font-mono truncate" }, r.current_production) : null,
          h("span", { class: "inline-flex items-center gap-1 shrink-0" }, icon("users", "w-3.5 h-3.5"), `${r.operators || 0}`)));
    } else {
      detail = h("div", { class: "flex items-center gap-2.5 rounded-lg border border-dashed border-line-strong/70 px-3 py-2 text-ink-3" },
        icon("clock", "w-4 h-4 shrink-0"),
        h("div", { class: "min-w-0 leading-tight" }, h("div", { class: "text-sm text-ink-2" }, "Waiting for work"), h("div", { class: "text-2xs" }, "No operator on it, nothing stopped")));
    }
    const oeeTone = r.oee_today === null || r.oee_today === undefined ? "text-ink-3" : Number(r.oee_today) >= Number(r.oee_target || 85) ? "text-emerald-600 dark:text-emerald-400" : "text-ink-2";
    const label = `${r.work_center}, ${st.label}${reason ? ", " + reason.name : ""}${r.equipment ? ", " + r.equipment : ""}. OEE today ${pct(r.oee_today)}. Open details`;
    return h("button", {
      type: "button", "aria-label": label, "data-station": r.work_center_id,
      class: `floor-tile group relative flex flex-col text-left overflow-hidden rounded-xl border shadow-sm transition-all duration-300 hover:shadow-pop hover:-translate-y-px focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-accent/60 ${st.tile} ${dim ? "opacity-30 saturate-50" : ""} ${flash.has(r.work_center_id) ? "floor-flash" : ""} ${extra}`,
      onclick: () => openStation(r),
    },
      h("span", { class: `absolute inset-x-0 top-0 h-1 ${st.band}`, "aria-hidden": "true" }),
      h("div", { class: "flex items-start gap-2 px-4 pt-4" },
        h("div", { class: "flex-1 min-w-0" },
          h("div", { class: "flex items-center gap-2 min-w-0" },
            r.code ? h("span", { class: "font-mono text-2xs font-semibold text-ink-2 px-1.5 py-0.5 rounded bg-surface/80 ring-1 ring-line shrink-0" }, r.code) : null,
            h("span", { class: "text-sm font-semibold text-ink truncate floor-name" }, r.work_center))),
        h("span", { class: `inline-flex items-center gap-1.5 text-2xs font-semibold uppercase tracking-wide ${st.text} shrink-0 mt-0.5` },
          h("span", { class: `relative w-2 h-2 rounded-full ${st.dot}` }, r.state === "down" ? h("span", { class: `absolute inset-0 rounded-full ${st.dot} animate-ping pulse` }) : null),
          st.label)),
      r.since ? h("div", { class: "px-4 pt-2 flex items-baseline gap-2" },
        h("span", { class: `text-3xl font-semibold tabular-nums tracking-tight floor-timer ${r.state === "down" ? st.text : "text-ink"}`, "data-since": r.since }, ""),
        h("span", { class: "text-2xs text-ink-3" }, "since ", new Date(r.since).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }))) : null,
      h("div", { class: `px-4 ${r.since ? "pt-2" : "pt-3"} pb-3 flex-1` }, detail),
      h("div", { class: "mt-auto flex items-center gap-3 px-4 py-3 border-t border-line/70 bg-surface/60" },
        oeeRing(r.oee_today, r.oee_target, 44),
        h("div", { class: "flex-1 min-w-0 leading-tight" },
          h("div", { class: `text-xs font-semibold ${oeeTone}` }, "OEE ", pct(r.oee_today)),
          h("div", { class: "text-2xs text-ink-3" }, `target ${pct(r.oee_target || 85)} · avail. ${pct(r.availability_today)}`)),
        h("div", { class: "text-right leading-tight shrink-0" },
          h("div", { class: "text-xs font-semibold text-ink tabular-nums" }, qty(r.good_today)),
          h("div", { class: "text-2xs text-ink-3 tabular-nums" }, Number(r.scrap_today) ? h("span", { class: "text-rose-600 dark:text-rose-400" }, `${qty(r.scrap_today)} scrap`) : "good"))));
  }

  // ---- the second hand: timers, clock, freshness
  function tick() {
    const now = Date.now();
    for (const el of shell.querySelectorAll("[data-since]")) el.textContent = stopwatch((now - new Date(el.dataset.since)) / 1000);
    const tz = visibleRows().length ? plantOf(visibleRows()[0].plant_id)?.timezone : undefined;
    try {
      clockEl.textContent = new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit", timeZone: tz });
      shell.querySelector(".floor-date").textContent = new Date().toLocaleDateString([], { weekday: "long", day: "numeric", month: "long", timeZone: tz }) + (tz ? ` · ${tz.split("/").pop().replace(/_/g, " ")}` : "");
    } catch { clockEl.textContent = new Date().toLocaleTimeString(); }
    const age = loadedAt ? Math.round((now - loadedAt) / 1000) : null;
    liveEl.replaceChildren(
      h("span", { class: "relative flex w-2 h-2" },
        failing ? null : h("span", { class: "absolute inline-flex h-full w-full rounded-full bg-emerald-400 opacity-60 animate-ping pulse" }),
        h("span", { class: `relative inline-flex w-2 h-2 rounded-full ${failing ? "bg-amber-500" : "bg-emerald-500"}` })),
      failing ? "Reconnecting…" : age === null ? "Connecting…" : age < 5 ? "Live" : `Live · ${age < 60 ? age + " s" : Math.round(age / 60) + " min"} ago`);
  }

  // ---- wall mode: the floor alone, full screen, larger type; Escape or F leaves it
  function setWall(on) {
    wall = on;
    shell.classList.toggle("floor-wall", on);
    wallBtn.setAttribute("aria-pressed", String(on));
    wallBtn.replaceChildren(icon(on ? "x" : "columns"), h("span", { class: "hidden sm:inline" }, on ? "Leave wall mode" : "Wall mode"));
    if (on && document.fullscreenElement !== shell) shell.requestFullscreen?.().catch(() => { /* an overlay is enough without it */ });
    if (!on && document.fullscreenElement) document.exitFullscreen?.().catch(() => {});
    schedule();
  }
  const onFs = () => { if (wall && !document.fullscreenElement) setWall(false); };
  const onKey = (e) => {
    if (e.target.closest?.("input,textarea,select,[contenteditable]") || document.querySelector("#modals > *")) return;
    if (e.key === "f" || e.key === "F") { e.preventDefault(); setWall(!wall); }
    else if (e.key === "Escape" && wall) setWall(false);
  };
  const onVisible = () => { if (document.hidden) clearTimeout(timer); else load(); };
  document.addEventListener("fullscreenchange", onFs);
  document.addEventListener("keydown", onKey);
  document.addEventListener("visibilitychange", onVisible);
  ticker = setInterval(tick, 1000);
  main.addEventListener("view:leave", () => {
    clearTimeout(timer); clearInterval(ticker); ctrl?.abort();
    document.removeEventListener("fullscreenchange", onFs);
    document.removeEventListener("keydown", onKey);
    document.removeEventListener("visibilitychange", onVisible);
    if (document.fullscreenElement) document.exitFullscreen?.().catch(() => {});
  }, { once: true });

  // ---- a station, close up
  async function openStation(r) {
    const st = STATES[r.state] || STATES.idle;
    const reason = r.downtime_reason ? reasonOf(r.downtime_reason) : null;
    const writable = canWrite("mfg");
    const factors = h("div", { class: "grid grid-cols-2 sm:grid-cols-4 gap-2" }, ["OEE", "Availability", "Performance", "Quality"].map(() => h("div", { class: "skeleton h-[68px] rounded-lg" })));
    const week = h("div", { class: "skeleton h-28 rounded-lg" });
    const stops = h("div", { class: "space-y-1.5" }, [1, 2, 3].map(() => h("div", { class: "skeleton h-9" })));
    const links = h("div", { class: "flex flex-wrap gap-2" });
    const timerEl = r.since ? h("span", { class: "tabular-nums", "data-since": r.since }, stopwatch((Date.now() - new Date(r.since)) / 1000)) : null;
    const sinceTick = setInterval(() => { if (timerEl) timerEl.textContent = stopwatch((Date.now() - new Date(r.since)) / 1000); }, 1000);

    const banner = h("div", { class: `rounded-xl border p-4 ${st.tile}` },
      h("div", { class: "flex items-start gap-3" },
        h("span", { class: `grid place-items-center w-9 h-9 rounded-full ${st.band} text-white shrink-0` }, icon(st.icon, "w-4 h-4")),
        h("div", { class: "flex-1 min-w-0" },
          h("div", { class: `text-sm font-semibold ${st.text}` }, st.label, timerEl ? h("span", { class: "text-ink-2 font-medium" }, " for ", timerEl) : null),
          r.state === "down" || r.state === "planned_stop" ? h("div", { class: "text-sm text-ink mt-0.5" }, reason?.name || r.downtime_reason || "",
            categoryOf(reason?.name || r.downtime_reason, r.downtime_category) ? h("span", { class: "text-ink-3" }, " · ", categoryOf(reason?.name || r.downtime_reason, r.downtime_category)) : null,
            r.equipment ? h("span", { class: "text-ink-3" }, " · ", r.equipment) : null) : null,
          r.state === "running" ? h("div", { class: "text-sm text-ink mt-0.5" }, r.current_operation || "", r.current_production ? h("span", { class: "text-ink-3" }, " · ", r.current_production) : null,
            h("span", { class: "text-ink-3" }, ` · ${r.operators || 0} operator${r.operators === 1 ? "" : "s"}`)) : null,
          r.state === "idle" ? h("div", { class: "text-sm text-ink-3 mt-0.5" }, "Nobody is working here and nothing has stopped it.") : null,
          h("div", { class: "text-xs text-ink-3 mt-1", "data-note": "" }),
          r.since ? h("div", { class: "text-2xs text-ink-3 mt-1" }, `Since ${new Date(r.since).toLocaleString([], { dateStyle: "medium", timeStyle: "short" })}${r.shift ? " · " + r.shift + " shift" : ""}`) : null)));

    const section = (title, ...children) => h("section", { class: "space-y-2" }, h("h3", { class: "text-2xs font-semibold uppercase tracking-wide text-ink-3" }, title), ...children);
    const actions = [{ label: "Close", value: null }];
    if (writable && (r.state === "down" || r.state === "planned_stop")) actions.push({ label: "Back running", kind: "primary", onClick: (close) => { close(); backRunning(r); return false; } });
    if (writable && (r.state === "running" || r.state === "idle")) actions.push({ label: "Report a stop", kind: "danger", onClick: (close) => { close(); reportStop(r); return false; } });
    const m = modal({
      title: [r.code, r.work_center].filter(Boolean).join(" · "), size: "lg",
      description: [r.line, r.plant].filter(Boolean).join(" · ") || "Off-line station",
      body: h("div", { class: "space-y-5" }, banner, section("Today", factors), section("Last 7 days", week), section("Recent stops", stops), links),
      actions, onClose: () => clearInterval(sinceTick),
    });

    const wcHref = recordHref("mfg.work_center", r.work_center_id);
    const link = (href, ic, text) => (href ? h("a", { href, class: "btn btn-sm", onclick: (e) => { e.preventDefault(); m.close(); navigate(href); } }, icon(ic, "w-3.5 h-3.5"), text) : null);
    links.append(...[
      link(wcHref, "settings", "Work centre"),
      r.current_work_order_id ? link(recordHref("mfg.work_order", r.current_work_order_id), "checkSquare", "Work order") : null,
      r.equipment_id ? link(recordHref("mfg.equipment", r.equipment_id), "box", "Equipment") : null,
      r.downtime_log_id ? link(recordHref("mfg.time_log", r.downtime_log_id), "clock", "Downtime log") : null,
    ].filter(Boolean));

    const tz = plantOf(r.plant_id)?.timezone;
    const today = plantMidnight(tz);
    // the plant's last seven calendar days, oldest first ("2026-12-11" ... today)
    const dayKey = (d) => { try { return new Intl.DateTimeFormat("en-CA", { timeZone: tz || "UTC" }).format(d); } catch { return d.toISOString().slice(0, 10); } };
    const weekKeys = Array.from({ length: 7 }, (_, i) => dayKey(new Date(Date.now() - (6 - i) * 86400000)));
    const filter = (f) => JSON.stringify(f);
    const [oee, daily, recent, mr, log] = await Promise.allSettled([
      action("mfg", "oee", { work_center_id: r.work_center_id, from: today.toISOString(), to: new Date().toISOString() }),
      get("/mfg/oee_daily", { filter: filter({ work_center_id: { eq: r.work_center_id }, day: { gte: weekKeys[0] } }), order: "day", limit: 7 }),
      get("/mfg/time_logs", { filter: filter({ work_center_id: { eq: r.work_center_id }, loss_type: { in: ["availability", "planned"] } }), order: "-started_at", limit: 5, fields: "id,started_at,ended_at,reason,reason_id,loss_type" }),
      r.downtime_log_id ? get("/mfg/maintenance_requests", { filter: filter({ downtime_log_id: { eq: r.downtime_log_id } }), fields: "id,name", limit: 1 }) : Promise.resolve(null),
      r.downtime_log_id ? get(`/mfg/time_logs/${r.downtime_log_id}`, { fields: "id,reason" }) : Promise.resolve(null),
    ]);

    // today's factors
    const o = oee.status === "fulfilled" ? oee.value || {} : {};
    const target = Number(r.oee_target || 85);
    const factor = (name, v, hint, isOee) => h("div", { class: `rounded-lg border px-3 py-2.5 ${isOee ? "border-accent/30 bg-accent-soft/40" : "border-line bg-subtle/50"}` },
      h("div", { class: "text-2xs text-ink-3" }, name),
      h("div", { class: `text-xl font-semibold tabular-nums ${isOee && v !== null && v !== undefined ? (Number(v) >= target ? "text-emerald-600 dark:text-emerald-400" : "text-ink") : "text-ink"}` }, pct(v)),
      h("div", { class: "text-2xs text-ink-3 truncate", title: hint }, hint));
    factors.replaceChildren(
      factor("OEE", o.oee ?? r.oee_today, `target ${Math.round(target)}%`, true),
      factor("Availability", o.availability, `${Math.round(o.run_minutes || 0)} min run · ${Math.round(o.downtime_minutes || 0)} down`),
      factor("Performance", o.performance, o.performance === null || o.performance === undefined ? "no output yet" : "against standard time"),
      factor("Quality", o.quality, `${qty(o.good_qty)} good · ${qty(o.scrap_qty)} scrap`));

    // the week as bars against the target line
    const measured = new Map((daily.status === "fulfilled" ? daily.value.data : []).map((d) => [d.day, d]));
    const days = weekKeys.map((k) => measured.get(k) || { day: k, oee: null, oee_target: r.oee_target });
    if (!measured.size) week.replaceWith(h("p", { class: "text-sm text-ink-3" }, "Nothing measured in the last 7 days."));
    else {
      const bar = (d) => {
        const v = d.oee === null ? null : Number(d.oee);
        const tone = v === null ? "bg-muted" : v >= Number(d.oee_target || target) ? "bg-emerald-500" : v >= Number(d.oee_target || target) - 15 ? "bg-amber-500" : "bg-rose-500";
        return h("div", { class: "flex-1 flex flex-col items-center gap-1 min-w-0", title: v === null ? `${fmtDate(d.day)}: nothing measured` : `${fmtDate(d.day)}: OEE ${pct(v)}` },
          h("span", { class: "text-2xs tabular-nums text-ink-2" }, v === null ? "—" : Math.round(v)),
          h("div", { class: "w-full max-w-[2.5rem] h-20 rounded-md bg-muted/60 flex items-end overflow-hidden" },
            h("div", { class: `w-full rounded-md ${tone} floor-bar`, style: `height:${v === null ? 0 : Math.max(4, Math.min(100, v))}%` })),
          h("span", { class: `text-2xs truncate ${d.day === weekKeys[6] ? "text-ink font-semibold" : "text-ink-3"}` }, d.day === weekKeys[6] ? "Today" : new Date(d.day + "T00:00:00").toLocaleDateString([], { weekday: "short" })));
      };
      week.replaceWith(h("div", { class: "relative rounded-lg border border-line p-3" },
        h("div", { class: "absolute left-3 right-3 border-t border-dashed border-ink-3/50 pointer-events-none", style: `bottom:${12 + 16 + 4 + (target / 100) * 80}px`, title: `Target ${Math.round(target)}%` }),
        h("div", { class: "flex items-end gap-2" }, days.map(bar))));
    }

    // recent stops
    const stopRows = recent.status === "fulfilled" ? recent.value.data : [];
    stops.replaceChildren(...(stopRows.length ? stopRows.map((t) => {
      const mins = Math.round(((t.ended_at ? new Date(t.ended_at) : new Date()) - new Date(t.started_at)) / 60000);
      const planned = t.loss_type === "planned";
      const named = reasons.find((x) => x.id === t.reason_id)?.name;
      return h("div", { class: "flex items-center gap-3 rounded-lg border border-line px-3 py-2 text-sm" },
        h("span", { class: `w-2 h-2 rounded-full shrink-0 ${!t.ended_at ? "bg-rose-500" : planned ? "bg-amber-500" : "bg-zinc-400"}` }),
        h("div", { class: "flex-1 min-w-0" },
          h("div", { class: "text-ink truncate" }, named || t.reason || (planned ? "Planned stop" : "Stop")),
          named && t.reason && t.reason !== named ? h("div", { class: "text-2xs text-ink-3 truncate" }, t.reason) : null),
        h("div", { class: "text-right shrink-0" },
          h("div", { class: "text-xs tabular-nums text-ink-2" }, t.ended_at ? `${mins} min` : "ongoing"),
          h("div", { class: "text-2xs text-ink-3" }, fmtDate(t.started_at), " ", new Date(t.started_at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }))));
    }) : [h("p", { class: "text-sm text-ink-3" }, "No stops recorded.")]));

    // the note on the open stop and the maintenance request it raised
    const note = log.status === "fulfilled" && log.value?.reason && log.value.reason !== reason?.name ? log.value.reason : null;
    if (note) banner.querySelector("[data-note]").textContent = `“${note}”`;
    const req = mr.status === "fulfilled" ? mr.value?.data?.[0] : null;
    if (req) {
      const href = recordHref("mfg.maintenance_request", req.id);
      if (href) links.append(link(href, "bolt", `Maintenance: ${req.name}`));
    }
  }

  // ---- report a stop: pick the reason (the company's own list), the equipment if one failed, a note
  async function reportStop(r) {
    let picked = null;
    const problem = h("div", { hidden: true });
    const reasonErr = h("p", { class: "field-error", hidden: true }, icon("alert", "w-3.5 h-3.5 mt-px"), "Pick why the station stopped.");
    const tone = (rs) => (rs.planned ? "amber" : rs.category === "breakdown" ? "rose" : "zinc");
    const grid = h("div", { class: "grid grid-cols-1 sm:grid-cols-2 gap-2", role: "radiogroup", "aria-label": "Reason" });
    const drawGrid = () => grid.replaceChildren(...reasons.map((rs) => {
      const on = picked === rs.code;
      return h("button", { type: "button", role: "radio", "aria-checked": String(on),
        class: `flex items-start gap-2.5 text-left rounded-lg border px-3 py-2.5 transition-colors ${on ? "border-accent ring-2 ring-accent/30 bg-accent-soft/50" : "border-line hover:border-line-strong bg-surface"}`,
        onclick: () => { picked = rs.code; reasonErr.hidden = true; drawGrid(); grid.querySelector('[aria-checked="true"]')?.focus(); } },
        h("span", { class: `mt-1 w-2.5 h-2.5 rounded-full shrink-0 ${{ amber: "bg-amber-500", rose: "bg-rose-500", zinc: "bg-zinc-400" }[tone(rs)]}` }),
        h("span", { class: "flex-1 min-w-0" },
          h("span", { class: "block text-sm font-medium text-ink" }, rs.name),
          h("span", { class: "block text-2xs text-ink-3" }, rs.planned ? "Planned: not counted against availability" : categoryOf(rs.name, rs.category) || CATEGORY_HINT[rs.category] || rs.category)),
        h("span", { class: "font-mono text-2xs text-ink-3 mt-0.5" }, rs.code));
    }));
    drawGrid();
    const equipment = h("select", { class: "input", id: "floor-eq" }, h("option", { value: "" }, "None — not a machine fault"));
    const note = h("textarea", { class: "input min-h-[72px]", id: "floor-note", maxlength: 500, placeholder: "What happened, for the next shift and the technician (optional)" });
    get("/mfg/equipment", { filter: JSON.stringify({ work_center_id: { eq: r.work_center_id } }), fields: "id,name", order: "name", limit: 100 })
      .then((d) => { for (const e of d.data) equipment.append(h("option", { value: e.id }, e.name)); if (!d.data.length) equipment.closest("[data-eq]")?.setAttribute("hidden", ""); })
      .catch(() => equipment.closest("[data-eq]")?.setAttribute("hidden", ""));
    const m = modal({
      title: `Report a stop — ${r.work_center}`, size: "lg",
      description: r.state === "running" ? "The operators' running time stops now; their work order stays in progress until they resume." : "The station is marked as stopped from now.",
      body: h("div", { class: "space-y-4" }, problem,
        reasons.length ? h("div", {}, h("div", { class: "label mb-1.5 text-sm font-medium text-ink" }, "Why did it stop?"), grid, reasonErr)
          : h("p", { class: "text-sm text-ink-2" }, "No downtime reasons are defined yet. An administrator adds them under Downtime reasons."),
        h("div", { "data-eq": "" }, h("label", { for: "floor-eq", class: "block mb-1.5 text-sm font-medium text-ink" }, "Equipment that failed"), equipment),
        h("div", {}, h("label", { for: "floor-note", class: "block mb-1.5 text-sm font-medium text-ink" }, "Note"), note)),
      actions: [
        { label: "Cancel", value: null },
        { label: "Report stop", kind: "danger", onClick: async () => {
          problem.hidden = true;
          if (!picked) { reasonErr.hidden = false; return false; }
          try {
            await action("mfg", "downtime_start", { work_center_id: r.work_center_id, reason_code: picked, note: note.value.trim() || null, equipment_id: equipment.value ? Number(equipment.value) : null });
            toast(`${r.work_center}: stop reported`, { hint: reasonName(picked) });
            prev.delete(r.work_center_id);
            load();
            return true;
          } catch (e) {
            if (e.status === 401) return false;
            problem.hidden = false; problem.replaceChildren(problemBox(e));
            return false;
          }
        } },
      ],
    });
    return m.result;
  }

  // ---- back running: closes the open stop
  async function backRunning(r) {
    const problem = h("div", { hidden: true });
    const note = h("textarea", { class: "input min-h-[72px]", id: "floor-fix", maxlength: 500, placeholder: "What fixed it (optional)", autofocus: true });
    const reason = r.downtime_reason ? reasonName(r.downtime_reason) : "no reason given";
    const m = modal({
      title: `Back running — ${r.work_center}`, size: "md",
      description: `Closes the open stop (${reason}) after ${stopwatch((Date.now() - new Date(r.since)) / 1000)}. Operators then restart their work order.`,
      body: h("div", { class: "space-y-3" }, problem, h("label", { for: "floor-fix", class: "block text-sm font-medium text-ink" }, "Note"), note),
      actions: [
        { label: "Cancel", value: null },
        { label: "Mark running", kind: "primary", onClick: async () => {
          problem.hidden = true;
          try {
            await action("mfg", "downtime_end", { work_center_id: r.work_center_id, note: note.value.trim() || null });
            toast(`${r.work_center} is back up`);
            prev.delete(r.work_center_id);
            load();
            return true;
          } catch (e) {
            if (e.status === 401) return false;
            problem.hidden = false; problem.replaceChildren(problemBox(e));
            return false;
          }
        } },
      ],
    });
    return m.result;
  }

  load();
}

