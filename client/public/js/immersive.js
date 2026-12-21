// Schema world (/3d-immersive): every table of the schema as a star in a 3D world, grouped by domain and joined by its
// foreign keys, built from the public /openapi.json like the 2D schema map (schema_map.js). Orbit, zoom and pan with the
// mouse or with one and two fingers; click a table for its columns, relations and REST endpoint. The flow pills replay
// what one action does in the database, table by table (the steps name the SQL functions that do it), and Live mode
// lights up the tables the It Is Alive team touches as it works (GET /demo/alive, polled like the Alive page). The guided
// tour strings it all together, narrated (assets/tour/: captions in narration.json, voice by tools/gen_tour_audio.py).
// Deep links: #t=sales.sales_order, #d=accounting, #flow=quote-to-cash, #live, #tour (muted: no sound before a gesture),
// #tour&loop (a booth screen: it starts over after the end card), #build=a,b,c&name=… (a flow someone built and shared).
// In a VR headset (WebXR), the same world floats in front of the visitor: point at tables, grip for the next flow.
import * as THREE from "../vendor/three/three.module.min.js";
import { OrbitControls } from "../vendor/three/OrbitControls.js";
import { loadSchemaModel } from "./schema_map.js";
import { STATS } from "./stats.js";
import { applyTheme, currentTheme } from "./state.js";
import { h, icon, fill, clear, toast, copyButton } from "./ui.js";

const POLL_MS = 5000;                 // as the It Is Alive page
const HOP_MS = 1300, DWELL_MS = 3400; // a flow: travel to the next table, then read its caption
const TOUR_DWELL = 900;               // the same flows in the tour, where the narration carries the story
const MAX_LABELS = 36;
const INTRO_SEEN = "sorlean.world.intro", TOUR_SOUND = "sorlean.world.sound";
const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;

// ------------------------------------------------------------------ the flows: what one action does, table by table
const FLOWS = [
  { id: "quote-to-cash", name: "Quote to cash", icon: "cart", steps: [
    ["sales.sales_order", "sales.order_confirm", "Confirming a quotation checks the customer's credit limit and signature and turns it into a sales order."],
    ["inventory.transfer", "sales.order_confirm", "In the same transaction it creates the delivery for the goods and reserves them in stock."],
    ["inventory.movement", "inventory.transfer_validate", "Shipping validates the transfer: each line's quantity moves out of stock."],
    ["accounting.journal_entry", "sales.order_create_invoice", "Everything invoiceable on the order becomes a draft customer invoice. An invoice is a journal entry, nothing more."],
    ["accounting.journal_line", "accounting.journal_entry_post", "Posting checks the balance and lock dates, numbers the invoice and freezes its lines: revenue, tax, receivable."],
    ["accounting.payment", "accounting.register_payment", "The customer pays: a payment is created and posted through a bank journal…"],
    ["accounting.reconciliation", "accounting.reconcile", "…and matched with the invoice's receivable line. The invoice is paid."],
    ["core.event", "core.emit", "Every one of these actions ended in core.emit: an event that webhooks, workflows and AI agents all read the same way."],
  ] },
  { id: "post-invoice", name: "Post an invoice", icon: "receipt", steps: [
    ["accounting.journal_entry", "accounting.journal_entry_post", "Posting a draft invoice or bill first runs every blocker check: balanced, party set, period not locked."],
    ["accounting.journal", "accounting.journal_entry_post", "Its journal decides the numbering and, when hash_chain is on, chains the entry's integrity hash to the previous one."],
    ["core.sequence", "core.next_number", "The document number comes from a gap-free sequence, per journal and per year."],
    ["accounting.journal_line", "accounting.journal_entry_post", "The lines are frozen: amounts in company currency, due dates, the open residual."],
    ["accounting.account", "accounting.journal_entry_post", "Each line lands on an account of the chart: the general ledger is a query, not a copy."],
    ["accounting.analytic_entry", "accounting.journal_entry_post", "Analytic distributions become analytic entries, for cost centres and projects."],
    ["core.event", "core.emit", "accounting.journal_entry.posted is recorded, and every head hears it."],
  ] },
  { id: "stock-to-gl", name: "Stock to ledger", icon: "box", steps: [
    ["inventory.transfer", "inventory.transfer_validate", "Validating a receipt or a delivery moves the picked quantities; the rest goes to a backorder."],
    ["inventory.movement_line", "inventory.movement_done", "Each move line carries its quantity, lot or serial, from one location to another."],
    ["inventory.stock_level", "inventory.stock_level_add", "Stock on hand is updated per product and location."],
    ["inventory.valuation_layer", "inventory.movement_value", "Goods entering or leaving company stock are valued: a valuation layer, FIFO or average cost."],
    ["accounting.category_account", "inventory.stock_account", "The product category names the stock, input and output accounts."],
    ["accounting.journal_entry", "inventory.stock_entry", "A valuation entry is posted in the miscellaneous journal, so the stock accounts always equal the stock valuation."],
    ["core.event", "core.emit", "inventory.transfer.done is recorded for every listener."],
  ] },
  { id: "intercompany", name: "Intercompany", icon: "building", steps: [
    ["accounting.journal_entry", "accounting.journal_entry_post", "A company posts a customer invoice to a sister company of its group."],
    ["core.event", "core.emit", "core.emit records accounting.journal_entry.posted and runs the database hooks registered on that topic."],
    ["core.company", "accounting.intercompany_mirror", "The hook finds the buyer in the group and reads its setting: mirror bills as drafts, or post them."],
    ["accounting.journal_entry", "accounting.intercompany_mirror", "The vendor bill appears in the sister company, linked to the invoice that made it."],
    ["accounting.journal_line", "accounting.intercompany_mirror", "Same lines, same prices; each sales tax becomes its purchase tax. No integration to build or to break."],
  ] },
  { id: "year-end-close", name: "Year-end close", icon: "lock", steps: [
    ["accounting.fiscal_year", "accounting.fiscal_year_close", "Closing a year is refused while an earlier year is open or a draft is dated in it."],
    ["accounting.journal_line", "accounting.fiscal_year_close", "Every income and expense balance of the year is read from the posted lines…"],
    ["accounting.account", "accounting.fiscal_year_close", "…and transferred to the result account."],
    ["accounting.journal_entry", "accounting.fiscal_year_close", "One closing entry is posted, like any other entry."],
    ["core.company", "accounting.fiscal_year_close", "The books are locked up to the year end: the database refuses any write before it."],
    ["core.event", "core.emit", "accounting.fiscal_year.closed is recorded."],
  ] },
  { id: "events-webhooks", name: "Events & webhooks", icon: "bolt", steps: [
    ["core.event", "core.emit", "Every action ends in core.emit, in its own transaction: an event in core.event, the outbox."],
    ["core.webhook", "core.webhook_enqueue", "Each active webhook of the company whose pattern matches the topic…"],
    ["core.webhook_delivery", "core.webhook_enqueue", "…gets a delivery queued: sent if and only if the transaction commits."],
    ["core.workflow_run", "core.workflow_on_event", "Workflows start or advance on the same event. The schema is the product; every head is replaceable."],
  ] },
];

// It Is Alive steps (server/alive.py) as the tables they touch, in order
const LIVE_PATHS = {
  lead: ["crm.lead"], quote: ["crm.lead", "sales.sales_order"], requote: ["core.party", "sales.sales_order"], lost: ["crm.lead"],
  confirm: ["sales.sales_order", "inventory.transfer"],
  ship: ["inventory.transfer", "inventory.movement_line", "inventory.stock_level", "inventory.valuation_layer", "accounting.journal_entry"],
  invoice: ["sales.sales_order", "accounting.journal_entry"], post: ["accounting.journal_entry", "accounting.journal_line"],
  collect: ["accounting.payment", "accounting.journal_entry", "accounting.reconciliation"],
  buy: ["purchasing.purchase_order", "inventory.transfer"],
  receive: ["inventory.transfer", "inventory.stock_level", "inventory.valuation_layer", "accounting.journal_entry"],
  bill: ["purchasing.purchase_order", "accounting.journal_entry"], pay: ["accounting.payment", "accounting.journal_entry", "accounting.reconciliation"],
  produce: ["mfg.production_order", "inventory.movement", "inventory.valuation_layer"],
  fix_stop: ["mfg.work_center"], report_stop: ["mfg.work_center"], run_wo: ["mfg.work_order"], output: ["mfg.work_order"],
  hire: ["hr.applicant", "hr.employee"], recruit: ["hr.applicant"], expense: ["hr.expense"], approve: ["hr.expense"],
  customer: ["core.party"], chatter: ["comms.message"],
};

// ------------------------------------------------------------------ page chrome
const $id = (id) => document.getElementById(id);
const stage = $id("stage"), labelsEl = $id("labels"), main = $id("main"), legendEl = $id("legend"), panelEl = $id("panel"), dockEl = $id("dock");
$id("theme")?.addEventListener("click", () => applyTheme(currentTheme() === "dark" ? "light" : "dark"));
const store = { get: (k) => { try { return localStorage.getItem(k); } catch { return null; } }, set: (k, v) => { try { localStorage.setItem(k, v); } catch { /* blocked */ } } };

function mulberry32(a) {
  return () => { a |= 0; a = (a + 0x6d2b79f5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}
const fib = (k, n) => {   // the k-th of n points spread evenly on the unit sphere
  const y = 1 - (2 * (k + 0.5)) / n, r = Math.sqrt(1 - y * y), th = k * Math.PI * (3 - Math.sqrt(5));
  return new THREE.Vector3(Math.cos(th) * r, y, Math.sin(th) * r);
};

// ------------------------------------------------------------------ layout: domains placed by how much they reference each other, tables inside them
function layoutWorld(model) {
  const rnd = mulberry32(20261221);
  const doms = model.domains;
  const di = new Map(doms.map((d, i) => [d.name, i]));
  const nodes = [], index = new Map();
  for (const d of doms) for (const t of d.tables) { index.set(t.entity, nodes.length); nodes.push({ t, d: di.get(d.name), pos: new THREE.Vector3(), r: 1 }); }
  const edges = [], seen = new Set();
  for (const [ai, n] of nodes.entries()) for (const ref of n.t.refs) {
    const bi = index.get(ref);
    if (bi === undefined) continue;
    const key = ai < bi ? `${ai}:${bi}` : `${bi}:${ai}`;
    if (!seen.has(key)) { seen.add(key); edges.push([ai, bi]); }
  }
  const nbrs = nodes.map(() => []);
  for (const [a, b] of edges) { nbrs[a].push(b); nbrs[b].push(a); }

  // domain centres: a small force layout (springs weighted by cross-domain relations), the most referenced domain at the centre
  const D = doms.length, W = Array.from({ length: D }, () => new Float64Array(D));
  for (const [a, b] of edges) { const x = nodes[a].d, y = nodes[b].d; if (x !== y) { W[x][y]++; W[y][x]++; } }
  const wmax = Math.max(1, ...W.map((row) => Math.max(...row)));
  const rad = doms.map((d) => 14 + 11 * Math.cbrt(d.tables.length));
  const inbound = doms.map((_, i) => W[i].reduce((s, v) => s + v, 0));
  const hub = inbound.indexOf(Math.max(...inbound));
  const C = doms.map((_, i) => (i === hub ? new THREE.Vector3() : fib(i < hub ? i : i - 1, D - 1).multiplyScalar(260)));
  const f = new THREE.Vector3();
  for (let it = 0; it < 400; it++) {
    const cool = 1 - it / 400;
    for (let i = 0; i < D; i++) {
      if (i === hub) continue;
      const force = new THREE.Vector3().addScaledVector(C[i], -0.004);   // gentle gravity
      for (let j = 0; j < D; j++) {
        if (i === j) continue;
        f.subVectors(C[i], C[j]);
        const dist = Math.max(1, f.length()), rest = rad[i] + rad[j] + 55;
        f.divideScalar(dist);
        force.addScaledVector(f, 26000 / (dist * dist));                        // repulsion
        if (dist < rest) force.addScaledVector(f, (rest - dist) * 0.5);         // no overlap
        force.addScaledVector(f, -(W[i][j] / wmax) * (dist - rest) * 0.06);      // relations pull
      }
      C[i].addScaledVector(force.clampLength(0, 12), cool);
    }
  }

  // tables: the most connected near their domain's centre, pulled along their relations and toward the domains they reference
  for (let di2 = 0; di2 < D; di2++) {
    const members = nodes.map((n, i) => i).filter((i) => nodes[i].d === di2).sort((a, b) => nbrs[b].length - nbrs[a].length);
    const n = members.length;
    members.forEach((i, k) => nodes[i].pos.copy(fib(k, n).multiplyScalar(rad[di2] * Math.cbrt((k + 0.5) / n))).add(C[di2])
      .add(new THREE.Vector3(rnd() - 0.5, rnd() - 0.5, rnd() - 0.5)));
    const pull = members.map((i) => {
      const out = new THREE.Vector3();
      for (const j of nbrs[i]) if (nodes[j].d !== di2) out.add(new THREE.Vector3().subVectors(C[nodes[j].d], C[di2]).normalize());
      return out.lengthSq() ? out.normalize().multiplyScalar(rad[di2] * 0.7).add(C[di2]) : C[di2].clone();
    });
    const v = new THREE.Vector3();
    for (let it = 0; it < 90; it++) {
      const cool = 1 - it / 90;
      const moves = members.map(() => new THREE.Vector3());
      for (let a = 0; a < n; a++) {
        const pa = nodes[members[a]].pos;
        for (let b = a + 1; b < n; b++) {
          v.subVectors(pa, nodes[members[b]].pos);
          const d2 = Math.max(1, v.lengthSq());
          v.multiplyScalar(160 / (d2 * Math.sqrt(d2)) * 10);
          moves[a].add(v); moves[b].sub(v);
        }
        for (const j of nbrs[members[a]]) if (nodes[j].d === di2) {
          v.subVectors(nodes[j].pos, pa); const d = v.length();
          moves[a].addScaledVector(v, (d - 13) / Math.max(d, 1) * 0.08);
        }
        moves[a].addScaledVector(v.subVectors(pull[a], pa), 0.03);
      }
      members.forEach((i, a) => {
        nodes[i].pos.addScaledVector(moves[a].clampLength(0, 4), cool);
        v.subVectors(nodes[i].pos, C[di2]);
        if (v.length() > rad[di2] * 1.15) nodes[i].pos.copy(C[di2]).addScaledVector(v.normalize(), rad[di2] * 1.15);
      });
    }
  }
  for (const n of nodes) n.r = (n.t.view ? 0.8 : 1) * (2.1 + Math.min(4.6, Math.sqrt(n.t.refBy.length) * 0.75) + Math.min(1.4, n.t.columns.length * 0.025));
  const worldR = Math.max(...C.map((c, i) => c.length() + rad[i]));
  return { doms, nodes, edges, nbrs, index, centres: C, rad, worldR };
}

// a gentle arc between two points: bent toward the centre of the world across domains, toward the domain's centre within one
function arc(a, b, bend) {
  const mid = new THREE.Vector3().addVectors(a, b).multiplyScalar(0.5);
  return new THREE.QuadraticBezierCurve3(a.clone(), mid.lerp(bend, 0.32), b.clone());
}

function glowTexture() {
  const c = document.createElement("canvas"); c.width = c.height = 128;
  const g = c.getContext("2d"), grd = g.createRadialGradient(64, 64, 0, 64, 64, 64);
  grd.addColorStop(0, "rgba(255,255,255,1)"); grd.addColorStop(0.25, "rgba(255,255,255,.55)"); grd.addColorStop(1, "rgba(255,255,255,0)");
  g.fillStyle = grd; g.fillRect(0, 0, 128, 128);
  const tex = new THREE.CanvasTexture(c); tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

function textSprite(text, sub, color) {
  const c = document.createElement("canvas"), g = c.getContext("2d");
  const font = "600 56px InterVariable, Inter, system-ui, sans-serif", small = "500 30px InterVariable, Inter, system-ui, sans-serif";
  g.font = font; const w = Math.ceil(Math.max(g.measureText(text).width, (g.font = small, g.measureText(sub).width))) + 24;
  c.width = w; c.height = 112;
  g.font = font; g.fillStyle = color; g.textAlign = "center"; g.textBaseline = "top"; g.fillText(text, w / 2, 4);
  g.font = small; g.globalAlpha = 0.7; g.fillText(sub, w / 2, 70);
  const tex = new THREE.CanvasTexture(c); tex.colorSpace = THREE.SRGBColorSpace; tex.anisotropy = 4;
  const sp = new THREE.Sprite(new THREE.SpriteMaterial({ map: tex, transparent: true, depthWrite: false, depthTest: false }));
  sp.scale.set(w / 112 * 13, 13, 1); sp.renderOrder = 10; sp.userData.base = sp.scale.clone();
  return sp;
}

const cssColor = (name) => {   // a design token ("14 14 18") as the sRGB colour it is: the canvas matches the page around it
  const v = getComputedStyle(document.documentElement).getPropertyValue(name).trim().split(/\s+/).map(Number);
  return new THREE.Color().setRGB(v[0] / 255, v[1] / 255, v[2] / 255, THREE.SRGBColorSpace);
};

// ------------------------------------------------------------------ start
(async function start() {
  fill(main, h("div", { class: "flex items-center gap-3 text-sm text-ink-2" }, h("span", { class: "w-4 h-4 rounded-full border-2 border-accent border-t-transparent animate-spin" }), "Loading the schema…"));
  let model;
  try { model = await loadSchemaModel(); } catch (e) {
    fill(main, h("h1", { class: "text-xl font-semibold tracking-tight text-ink" }, "The schema could not be loaded"),
      h("p", { class: "mt-2 text-sm text-ink-2 leading-6" }, e.message || "Reload the page to try again."),
      h("button", { type: "button", class: "btn mt-3", onclick: () => location.reload() }, "Reload"));
    return;
  }
  let renderer;
  try {
    renderer = new THREE.WebGLRenderer({ antialias: true, powerPreference: "high-performance" });
  } catch {
    fill(main, h("h1", { class: "text-xl font-semibold tracking-tight text-ink" }, "The whole schema, in 3D"),
      h("p", { class: "mt-2 text-sm text-ink-2 leading-6" }, "This browser could not start WebGL, which the 3D world needs. The same schema, in 2D, is on ",
        h("a", { href: "/docs/architecture", class: "text-accent hover:underline" }, "the architecture page"), "."));
    return;
  }
  world(model, renderer);
})();

function world(model, renderer) {
  const W = layoutWorld(model);
  const { nodes, edges, nbrs, index } = W;
  const N = nodes.length;
  const colors = W.doms.map((d) => new THREE.Color(d.color));
  const nodeColor = (i) => { const c = colors[nodes[i].d].clone(); return nodes[i].t.view ? c.lerp(new THREE.Color(1, 1, 1), 0.35) : c; };

  // ---------------------------------------------------------------- scene
  renderer.setPixelRatio(Math.min(devicePixelRatio || 1, 2));
  stage.append(renderer.domElement);
  renderer.domElement.style.touchAction = "none";
  renderer.domElement.style.display = "block";
  renderer.xr.enabled = true;
  const scene = new THREE.Scene();
  const camera = new THREE.PerspectiveCamera(50, 1, 1, W.worldR * 30);
  camera.position.set(W.worldR * 0.3, W.worldR * 0.45, W.worldR * (innerWidth < 640 ? 2.6 : 1.95));
  const controls = new OrbitControls(camera, renderer.domElement);
  Object.assign(controls, { enableDamping: true, dampingFactor: 0.08, zoomToCursor: true, minDistance: 12, maxDistance: W.worldR * 6,
    autoRotate: !reduced, autoRotateSpeed: 0.35, rotateSpeed: 0.7 });
  let lastTouch = 0;
  controls.addEventListener("start", () => { controls.autoRotate = false; lastTouch = performance.now(); tween = null; pauseTour(); });

  const glow = glowTexture();
  const bg = new THREE.Color();

  // stars, far away (dark theme only)
  const starGeo = new THREE.BufferGeometry(), sp = [], rs = mulberry32(3);
  for (let i = 0; i < 1600; i++) { const v = fib(i, 1600).multiplyScalar(W.worldR * (6 + rs() * 8)); sp.push(v.x + (rs() - 0.5) * 300, v.y + (rs() - 0.5) * 300, v.z); }
  starGeo.setAttribute("position", new THREE.Float32BufferAttribute(sp, 3));
  const stars = new THREE.Points(starGeo, new THREE.PointsMaterial({ size: 1.4, sizeAttenuation: false, color: 0x9a9ab0, transparent: true, opacity: 0.55, depthWrite: false }));
  scene.add(stars);
  const worldG = new THREE.Group();   // everything but the stars: scaled to arm's length in VR
  scene.add(worldG);

  // tables: one instanced sphere each, lit by a rim glow; aLit dims (< 1) or brightens (> 1) a table
  const lit = new Float32Array(N).fill(1), litTo = new Float32Array(N).fill(1), pulse = new Float32Array(N);
  const geo = new THREE.SphereGeometry(1, 18, 14);
  const litAttr = new THREE.InstancedBufferAttribute(lit, 1); geo.setAttribute("aLit", litAttr);
  const nodeMat = new THREE.ShaderMaterial({
    uniforms: { uBg: { value: bg }, uLight: { value: 0 } },
    vertexShader: `attribute float aLit; varying vec3 vColor; varying vec3 vN; varying vec3 vV; varying float vLit;
      void main() { vColor = instanceColor; vLit = aLit;
        vec4 mv = modelViewMatrix * instanceMatrix * vec4(position, 1.0);
        vN = normalize(normalMatrix * mat3(instanceMatrix) * normal); vV = normalize(-mv.xyz);
        gl_Position = projectionMatrix * mv; }`,
    fragmentShader: `uniform vec3 uBg; uniform float uLight; varying vec3 vColor; varying vec3 vN; varying vec3 vV; varying float vLit;
      void main() { vec3 n = normalize(vN);
        float rim = pow(1.0 - max(dot(n, normalize(vV)), 0.0), 2.2);
        float diff = 0.6 + 0.4 * max(dot(n, normalize(vec3(0.4, 0.8, 0.6))), 0.0);
        vec3 c = vColor * diff + mix(vec3(1.0), vColor, 0.35) * rim * mix(0.9, 0.3, uLight);
        c = mix(uBg, c, clamp(vLit, 0.08, 1.0)) + vColor * max(vLit - 1.0, 0.0) * 0.7;
        gl_FragColor = vec4(c, 1.0);
        #include <colorspace_fragment>
      }`,
  });
  const mesh = new THREE.InstancedMesh(geo, nodeMat, N);
  const m4 = new THREE.Matrix4(), q = new THREE.Quaternion(), sv = new THREE.Vector3();
  const setMatrix = (i, k = 1) => { m4.compose(nodes[i].pos, q, sv.setScalar(nodes[i].r * k)); mesh.setMatrixAt(i, m4); };
  for (let i = 0; i < N; i++) { setMatrix(i); mesh.setColorAt(i, nodeColor(i)); }
  worldG.add(mesh);

  // halos: a soft glow around each table, sized by the table
  const hPos = new Float32Array(N * 3), hCol = new Float32Array(N * 3), hSize = new Float32Array(N);
  nodes.forEach((n, i) => { n.pos.toArray(hPos, i * 3); nodeColor(i).toArray(hCol, i * 3); hSize[i] = n.r * 7; });
  const haloGeo = new THREE.BufferGeometry();
  haloGeo.setAttribute("position", new THREE.BufferAttribute(hPos, 3));
  haloGeo.setAttribute("aColor", new THREE.BufferAttribute(hCol, 3));
  const hSizeAttr = new THREE.BufferAttribute(hSize, 1); haloGeo.setAttribute("aSize", hSizeAttr);
  const haloLit = new THREE.BufferAttribute(lit, 1); haloGeo.setAttribute("aLit", haloLit);   // same values; not instanced here
  const haloMat = new THREE.ShaderMaterial({
    uniforms: { uScale: { value: 1 }, uK: { value: 1 }, uMax: { value: 120 }, uAlpha: { value: 0.5 }, uMap: { value: glow } }, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending,
    vertexShader: `attribute vec3 aColor; attribute float aSize; attribute float aLit; uniform float uScale; uniform float uK; uniform float uMax; varying vec3 vC; varying float vA;
      void main() { vec4 mv = modelViewMatrix * vec4(position, 1.0); gl_PointSize = min(aSize * uK * uScale / -mv.z, uMax); gl_Position = projectionMatrix * mv;
        vC = aColor; vA = clamp(aLit, 0.0, 1.8) * clamp(aLit, 0.0, 1.8) * smoothstep(15.0, 70.0, -mv.z); }`,
    fragmentShader: `uniform float uAlpha; uniform sampler2D uMap; varying vec3 vC; varying float vA;
      void main() { float a = texture2D(uMap, gl_PointCoord).a; gl_FragColor = vec4(vC, a * uAlpha * vA);
        #include <colorspace_fragment>
      }`,
  });
  const halos = new THREE.Points(haloGeo, haloMat);
  worldG.add(halos);

  // relations: every foreign key as an arc, coloured from one domain to the other
  const SEG = 10, bendFor = (a, b) => (nodes[a].d === nodes[b].d ? W.centres[nodes[a].d] : new THREE.Vector3());
  const ePos = new Float32Array(edges.length * SEG * 6), eCol = new Float32Array(edges.length * SEG * 6);
  const edgeCurves = edges.map(([a, b], e) => {
    const cv = arc(nodes[a].pos, nodes[b].pos, bendFor(a, b)), pts = cv.getPoints(SEG), ca = nodeColor(a), cb = nodeColor(b), c = new THREE.Color();
    for (let s = 0; s < SEG; s++) {
      const o = (e * SEG + s) * 6;
      pts[s].toArray(ePos, o); pts[s + 1].toArray(ePos, o + 3);
      c.copy(ca).lerp(cb, s / SEG).toArray(eCol, o); c.copy(ca).lerp(cb, (s + 1) / SEG).toArray(eCol, o + 3);
    }
    return cv;
  });
  const edgeGeo = new THREE.BufferGeometry();
  edgeGeo.setAttribute("position", new THREE.BufferAttribute(ePos, 3));
  edgeGeo.setAttribute("color", new THREE.BufferAttribute(eCol, 3));
  const edgeMat = new THREE.LineBasicMaterial({ vertexColors: true, transparent: true, opacity: 0.2, depthWrite: false });
  worldG.add(new THREE.LineSegments(edgeGeo, edgeMat));
  const hiMat = new THREE.LineBasicMaterial({ vertexColors: true, transparent: true, opacity: 0.95, depthWrite: false });
  const hiLines = new THREE.LineSegments(new THREE.BufferGeometry(), hiMat);
  worldG.add(hiLines);
  const edgeOf = new Map(edges.map(([a, b], e) => [a < b ? `${a}:${b}` : `${b}:${a}`, e]));

  // domain names, floating above each domain
  const domSprites = W.doms.map((d, i) => {
    const s = textSprite(d.name, `${d.tables.length} tables`, d.color);
    s.position.copy(W.centres[i]).add(new THREE.Vector3(0, W.rad[i] + 14, 0)); s.userData.dim = 1;
    worldG.add(s);
    return s;
  });

  // flow paths and travelling sparks
  const fx = new THREE.Group(); worldG.add(fx);
  const sparkMat = () => new THREE.SpriteMaterial({ map: glow, transparent: true, depthWrite: false, blending: lightTheme() ? THREE.NormalBlending : THREE.AdditiveBlending });
  const lightTheme = () => currentTheme() !== "dark";

  // ---------------------------------------------------------------- theme
  function applySceneTheme() {
    const light = lightTheme();
    bg.copy(cssColor("--bg"));
    renderer.setClearColor(bg, 1);
    nodeMat.uniforms.uLight.value = light ? 1 : 0;
    haloMat.blending = light ? THREE.NormalBlending : THREE.AdditiveBlending;
    haloMat.uniforms.uAlpha.value = light ? 0.1 : 0.5;
    edgeMat.blending = hiMat.blending = light ? THREE.NormalBlending : THREE.AdditiveBlending;
    edgeMat.opacity = baseEdgeOpacity();
    haloMat.needsUpdate = edgeMat.needsUpdate = hiMat.needsUpdate = true;
    stars.visible = !light;
    fx.traverse((o) => { if (o.material?.map === glow) { o.material.blending = light ? THREE.NormalBlending : THREE.AdditiveBlending; o.material.needsUpdate = true; } });
  }
  const baseEdgeOpacity = () => (focus ? 0.05 : lightTheme() ? 0.3 : 0.2);
  new MutationObserver(applySceneTheme).observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });

  // ---------------------------------------------------------------- sizing and the render loop
  const size = { w: 1, h: 1 };
  function resize() {
    size.w = stage.clientWidth || innerWidth; size.h = stage.clientHeight || innerHeight;
    renderer.setSize(size.w, size.h, false);
    renderer.domElement.style.width = "100%"; renderer.domElement.style.height = "100%";
    camera.aspect = size.w / size.h; camera.updateProjectionMatrix();
    haloMat.uniforms.uScale.value = size.h * renderer.getPixelRatio() / (2 * Math.tan(THREE.MathUtils.degToRad(camera.fov / 2)));
    haloMat.uniforms.uMax.value = 110 * renderer.getPixelRatio();
    viewOffset();
  }
  new ResizeObserver(resize).observe(stage);
  resize();

  const wide = () => matchMedia("(min-width: 640px)").matches;
  function viewOffset() {   // while the panel is open, the table stays in view: beside it (desktop) or above it (phone)
    const open = !panelEl.classList.contains("hidden");
    if (open) camera.setViewOffset(size.w, size.h, wide() ? 190 : 0, wide() ? 0 : size.h * 0.27, size.w, size.h);
    else camera.clearViewOffset();
  }
  let tween = null;   // a camera flight: {p0, p1, t0, t1, start, dur}
  function flyTo(target, dist, dur = 1300) {
    const dir = new THREE.Vector3().subVectors(camera.position, controls.target).normalize();
    const p1 = target.clone().addScaledVector(dir, dist);
    if (reduced || dur === 0) { camera.position.copy(p1); controls.target.copy(target); tween = null; return; }
    tween = { p0: camera.position.clone(), p1, t0: controls.target.clone(), t1: target.clone(), start: performance.now(), dur };
  }
  const ease = (x) => (x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2);

  let last = performance.now();
  document.addEventListener("visibilitychange", () => {   // the loop goes through three (WebXR needs it to); a headset keeps it
    if (renderer.xr.isPresenting) return;
    if (document.hidden) renderer.setAnimationLoop(null); else { last = performance.now(); renderer.setAnimationLoop(frame); }
  });

  function frame() {
    const now = performance.now(), xr = renderer.xr.isPresenting;
    const dt = Math.min(64, now - last); last = now;
    if (xr) vrInput(dt);
    else {
      if (tween) {
        const k = Math.min(1, (now - tween.start) / tween.dur), e = ease(k);
        camera.position.lerpVectors(tween.p0, tween.p1, e); controls.target.lerpVectors(tween.t0, tween.t1, e);
        if (k >= 1) tween = null;
      }
      if (!reduced && !controls.autoRotate && !focus && !flow && now - lastTouch > 45000) controls.autoRotate = true;
      controls.update(dt / 1000);
    }
    // lit and pulse, eased
    let dirty = false, moved = false;
    for (let i = 0; i < N; i++) {
      const d = litTo[i] - lit[i];
      if (Math.abs(d) > 0.002) { lit[i] += d * Math.min(1, dt / 140); dirty = true; }
      if (pulse[i] > 0.002) {
        pulse[i] *= Math.pow(0.9, dt / 16);
        const k = 1 + Math.sin(Math.min(1, pulse[i]) * Math.PI) * 0.9;
        setMatrix(i, k); hSize[i] = nodes[i].r * 7 * (1 + pulse[i] * 1.6); moved = true;
      } else if (pulse[i] > 0) { pulse[i] = 0; setMatrix(i); hSize[i] = nodes[i].r * 7; moved = true; }
    }
    if (dirty) litAttr.needsUpdate = haloLit.needsUpdate = true;
    if (moved) { mesh.instanceMatrix.needsUpdate = true; hSizeAttr.needsUpdate = true; }
    if (!xr) for (const s of domSprites) {   // domain names: readable from afar, out of the way up close
      const d = camera.position.distanceTo(s.position);
      s.scale.copy(s.userData.base).multiplyScalar(THREE.MathUtils.clamp(d / 380, 0.55, 2.6));
      s.material.opacity = s.userData.dim * THREE.MathUtils.smoothstep(d, 60, 160);
    }
    stepFlow(now); stepSparks(now);
    renderer.render(scene, camera);
    if (!xr) drawLabels(now);
  }

  // ---------------------------------------------------------------- labels (HTML, for the tables that matter right now)
  const pool = [];
  const vp = new THREE.Vector3();
  const transient = new Map();   // node -> until (ms): tables a live step touched
  function label(k) {
    if (!pool[k]) {
      const dot = h("span", { class: "w-1.5 h-1.5 rounded-full shrink-0" }), txt = h("span", {});
      const el = h("div", { class: "absolute left-0 top-0 flex items-center gap-1 px-1.5 h-5 rounded-md text-2xs font-medium whitespace-nowrap bg-surface/85 text-ink border border-line shadow-sm will-change-transform" }, dot, txt);
      labelsEl.append(el); pool[k] = { el, dot, txt, key: -1 };
    }
    return pool[k];
  }
  function drawLabels(now) {
    const want = new Map();   // node -> priority (lower first)
    const add = (i, p) => { if (i !== undefined && i !== null && i >= 0 && (!want.has(i) || want.get(i) > p)) want.set(i, p); };
    add(hover, 0); add(selected, 0);
    const order = new Map();   // a flow being built: its tables, numbered
    if (builder && !flow) builder.steps.forEach((i, k) => { order.set(i, k + 1); add(i, 1); });
    if (flow) flow.steps.forEach((s, k) => { if (k <= flow.i) add(s.n, k === flow.i ? 0 : 1); });
    for (const [i, until] of transient) { if (until < now) transient.delete(i); else add(i, 1); }
    if (selected !== null) nbrs[selected].forEach((j) => add(j, 2));
    if (focus?.domain !== undefined) nodes.forEach((n, i) => { if (n.d === focus.domain && n.t.refBy.length >= 3) add(i, 3); });
    // close to the camera: the nearest tables get their names
    const near = [];
    for (let i = 0; i < N; i++) { const d = camera.position.distanceTo(nodes[i].pos); if (d < 150) near.push([d, i]); }
    near.sort((a, b) => a[0] - b[0]).slice(0, 24).forEach(([, i]) => add(i, 4));
    const list = [...want].sort((a, b) => a[1] - b[1]).slice(0, MAX_LABELS);
    let k = 0;
    for (const [i] of list) {
      vp.copy(nodes[i].pos); vp.y += nodes[i].r; vp.project(camera);
      if (vp.z > 1 || vp.z < -1 || Math.abs(vp.x) > 1.05 || Math.abs(vp.y) > 1.05) continue;
      const L = label(k++);
      const txt = order.has(i) ? `${order.get(i)}. ${nodes[i].t.entity}` : nodes[i].t.entity;
      if (L.key !== i || L.txt.textContent !== txt) { L.key = i; L.txt.textContent = txt; L.dot.style.background = W.doms[nodes[i].d].color; }
      const x = (vp.x + 1) / 2 * size.w, y = (1 - vp.y) / 2 * size.h - 6;
      L.el.style.transform = `translate(${x.toFixed(1)}px, ${y.toFixed(1)}px) translate(-50%, -100%)`;
      L.el.style.opacity = lit[i] < 0.5 && i !== hover ? "0.5" : "1";
      L.el.hidden = false;
    }
    for (; k < pool.length; k++) if (!pool[k].el.hidden) { pool[k].el.hidden = true; pool[k].key = -1; }
  }

  // ---------------------------------------------------------------- picking: the table nearest to the pointer, on screen
  function pickAt(cx, cy, tol) {
    const rect = renderer.domElement.getBoundingClientRect(), x = cx - rect.left, y = cy - rect.top;
    const f = size.h / (2 * Math.tan(THREE.MathUtils.degToRad(camera.fov / 2)));
    let best = null, bestScore = Infinity;
    for (let i = 0; i < N; i++) {
      vp.copy(nodes[i].pos).project(camera);
      if (vp.z > 1 || vp.z < -1) continue;
      const sx = (vp.x + 1) / 2 * size.w, sy = (1 - vp.y) / 2 * size.h;
      const rpx = nodes[i].r * f / camera.position.distanceTo(nodes[i].pos);
      const d = Math.hypot(sx - x, sy - y) - rpx;
      if (d < tol && d + vp.z * 4 < bestScore) { bestScore = d + vp.z * 4; best = i; }
    }
    return best;
  }
  let hover = null, down = null, hoverQueued = false, lastMove = null;
  const cv = renderer.domElement;
  cv.addEventListener("pointerdown", (e) => { down = { x: e.clientX, y: e.clientY, t: performance.now() }; });
  cv.addEventListener("pointerup", (e) => {
    if (!down || Math.hypot(e.clientX - down.x, e.clientY - down.y) > 6 || performance.now() - down.t > 600) return;
    const i = pickAt(e.clientX, e.clientY, e.pointerType === "mouse" ? 8 : 22);
    if (i !== null) select(i, { fly: true }); else if (!flow && !builder && focus) clearFocus();
  });
  cv.addEventListener("pointermove", (e) => {
    if (e.pointerType !== "mouse" || e.buttons) return;
    lastMove = e;
    if (hoverQueued) return;
    hoverQueued = true;
    requestAnimationFrame(() => {
      hoverQueued = false;
      hover = pickAt(lastMove.clientX, lastMove.clientY, 6);
      cv.style.cursor = hover !== null ? "pointer" : "";
    });
  });
  cv.addEventListener("pointerleave", () => { hover = null; });

  // ---------------------------------------------------------------- focus: one table, one domain, or a flow
  let focus = null, selected = null;
  function setLit() {
    for (let i = 0; i < N; i++) litTo[i] = 1;
    const highlight = [];
    if (flow) {
      litTo.fill(0.14);
      flow.steps.forEach((s, k) => { if (k <= flow.i) litTo[s.n] = k === flow.i ? 1.9 : 1.2; });
    } else if (builder) {
      litTo.fill(0.3);
      builder.steps.forEach((i) => { litTo[i] = 1.7; });
    } else if (selected !== null) {
      litTo.fill(0.12);
      litTo[selected] = 1.9;
      for (const j of nbrs[selected]) { litTo[j] = 1; highlight.push(edgeOf.get(selected < j ? `${selected}:${j}` : `${j}:${selected}`)); }
    } else if (focus?.domain !== undefined) {
      nodes.forEach((n, i) => { litTo[i] = n.d === focus.domain ? 1.15 : 0.14; });
      edges.forEach(([a, b], e) => { if (nodes[a].d === focus.domain || nodes[b].d === focus.domain) highlight.push(e); });
    }
    // highlighted relations: a copy of their segments, bright
    const pos = new Float32Array(highlight.length * SEG * 6), col = new Float32Array(highlight.length * SEG * 6);
    highlight.forEach((e, k) => { pos.set(ePos.subarray(e * SEG * 6, (e + 1) * SEG * 6), k * SEG * 6); col.set(eCol.subarray(e * SEG * 6, (e + 1) * SEG * 6), k * SEG * 6); });
    hiLines.geometry.dispose();
    hiLines.geometry = new THREE.BufferGeometry();
    hiLines.geometry.setAttribute("position", new THREE.BufferAttribute(pos, 3));
    hiLines.geometry.setAttribute("color", new THREE.BufferAttribute(col, 3));
    hiMat.opacity = focus?.domain !== undefined ? 0.55 : 0.95;
    edgeMat.opacity = baseEdgeOpacity();
    domSprites.forEach((s, i) => { s.userData.dim = !focus || focus.domain === undefined || focus.domain === i ? 1 : 0.25; });
    drawLegend();
  }
  function select(i, { fly = false, hash = true } = {}) {
    userAct();
    if (builder && !flow) return addStep(i);   // building a flow: a table clicked is its next step
    if (flow) stopFlow();
    selected = i; focus = { table: i };
    controls.autoRotate = false; lastTouch = performance.now();
    pulse[i] = 1;
    setLit(); openPanel(i);
    if (fly) flyTo(nodes[i].pos, Math.max(wide() ? 130 : 170, nodes[i].r * 20));
    if (hash) setHash(`t=${nodes[i].t.entity}`);
  }
  function focusDomain(d, { hash = true } = {}) {
    userAct();
    if (flow) stopFlow();
    if (focus?.domain === d) return clearFocus();
    selected = null; focus = { domain: d }; closePanel();
    controls.autoRotate = false; lastTouch = performance.now();
    setLit();
    flyTo(W.centres[d], (W.rad[d] * 4.2 + 40) * (wide() ? 1 : 1.6));
    if (hash && !builder) setHash(`d=${W.doms[d].name}`);
  }
  function clearFocus() {
    selected = null; focus = null; closePanel(); setLit(); setHash(builder ? builderHash() : ""); showVRLabel(null);
  }
  function resetView() {
    userAct();
    if (flow) stopFlow();
    clearFocus();
    flyTo(new THREE.Vector3(), W.worldR * (wide() ? 2 : 2.6));
  }
  const setHash = (hsh) => { if (!driving) history.replaceState(null, "", hsh ? `#${hsh}` : location.pathname + location.search); };

  // ---------------------------------------------------------------- the details panel
  function openPanel(i) {
    const t = nodes[i].t, d = W.doms[nodes[i].d];
    const chip = (entity) => {
      const j = index.get(entity);
      return h("button", { type: "button", class: "inline-flex items-center gap-1 h-6 px-1.5 rounded-md border border-line bg-subtle hover:border-accent/50 text-2xs font-mono text-ink", onclick: () => j !== undefined && select(j, { fly: true }) },
        h("span", { class: "w-1.5 h-1.5 rounded-full", style: { background: j !== undefined ? W.doms[nodes[j].d].color : "gray" } }), entity);
    };
    const endpoint = `GET /api/v1${t.path}`;
    fill(panelEl, h("div", { class: "card shadow-pop flex flex-col min-h-0 max-h-full overflow-hidden bg-surface/95 backdrop-blur" },
      h("div", { class: "px-4 pt-3 pb-3 border-b border-line" },
        h("div", { class: "sm:hidden mx-auto mb-2 w-10 h-1 rounded-full bg-line-strong" }),
        h("div", { class: "flex items-start gap-2" },
          h("div", { class: "min-w-0 flex-1" },
            h("button", { type: "button", class: "inline-flex items-center gap-1.5 text-2xs font-semibold uppercase tracking-wide hover:underline", style: { color: d.color }, onclick: () => focusDomain(nodes[i].d) },
              h("span", { class: "w-2 h-2 rounded-full", style: { background: d.color } }), d.name),
            h("h2", { class: "mt-1 font-mono text-sm font-semibold text-ink break-all" }, t.entity, t.view ? h("span", { class: "badge badge-gray ml-2 align-middle font-sans" }, "view") : null)),
          h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm -mr-1", "aria-label": "Close", onclick: clearFocus }, icon("x", "w-4 h-4"))),
        t.description ? h("p", { class: "mt-2 text-xs text-ink-2 leading-5 line-clamp-4" }, t.description) : null),
      h("div", { class: "overflow-y-auto scroll-thin px-4 py-3 space-y-4" },
        h("div", {},
          h("p", { class: "label" }, "Its headless endpoint"),
          h("div", { class: "flex items-center gap-1 rounded-md bg-subtle border border-line px-2 py-1.5" },
            h("code", { class: "font-mono text-2xs text-ink flex-1 min-w-0 truncate" }, endpoint), copyButton(endpoint, { title: "Copy the endpoint" })),
          h("p", { class: "mt-1 text-2xs text-ink-3" }, t.view ? "Read only: a view of the database." : "Also POST, PATCH and DELETE, each checked by the database's own row-level rules. ",
            h("a", { href: "/api-spec", class: "text-accent hover:underline" }, "The contract"))),
        t.refs.length ? h("div", {}, h("p", { class: "label" }, `References (${t.refs.length})`), h("div", { class: "flex flex-wrap gap-1" }, t.refs.map(chip))) : null,
        t.refBy.length ? h("div", {}, h("p", { class: "label" }, `Referenced by (${t.refBy.length})`), h("div", { class: "flex flex-wrap gap-1" }, t.refBy.map(chip))) : null,
        h("div", {}, h("p", { class: "label" }, `Columns (${t.columns.length})`),
          h("ul", { class: "divide-y divide-line border border-line rounded-md" }, t.columns.map((c) => h("li", { class: "flex items-center gap-2 px-2 py-1 text-2xs" },
            h("span", { class: "font-mono text-ink truncate" }, c.name),
            c.ref ? h("button", { type: "button", class: "text-accent hover:underline font-mono truncate", onclick: () => index.has(c.ref) && select(index.get(c.ref), { fly: true }) }, `→ ${c.ref}`) : null,
            h("span", { class: "ml-auto font-mono text-ink-3 shrink-0" }, c.type))))))));
    panelEl.className = "fixed z-50 inset-x-0 bottom-0 max-h-[62dvh] sm:inset-x-auto sm:bottom-auto sm:top-[4.25rem] sm:right-6 sm:w-[360px] sm:max-h-[calc(100dvh-11rem)] flex flex-col [&>div]:rounded-b-none sm:[&>div]:rounded-b-lg";
    hideIntro(); viewOffset();
  }
  function closePanel() { panelEl.className = "fixed z-50 hidden"; clear(panelEl); viewOffset(); }

  // ---------------------------------------------------------------- legend: the domains
  let legendOpen = matchMedia("(min-width: 640px)").matches;
  function drawLegend() {
    legendEl.className = "fixed z-30 left-4 sm:left-6 bottom-[8.25rem] sm:bottom-[7.5rem] flex flex-col items-start gap-2";
    fill(legendEl,
      legendOpen ? h("div", { class: "card shadow-pop bg-surface/90 backdrop-blur p-1.5 w-56 max-h-[42dvh] overflow-y-auto scroll-thin" },
        W.doms.map((d, i) => h("button", { type: "button", class: `w-full flex items-center gap-2 h-7 px-2 rounded-md text-xs text-left hover:bg-subtle ${focus?.domain === i ? "bg-subtle font-semibold text-ink" : "text-ink-2"}`,
          "aria-pressed": focus?.domain === i ? "true" : "false", onclick: () => focusDomain(i) },
          h("span", { class: "w-2.5 h-2.5 rounded-full shrink-0", style: { background: d.color, boxShadow: `0 0 8px ${d.color}` } }),
          h("span", { class: "truncate" }, d.name), h("span", { class: "ml-auto text-2xs text-ink-3" }, d.tables.length)))) : null,
      h("div", { class: "flex gap-1.5" },
        h("button", { type: "button", class: "btn bg-surface/90 backdrop-blur", "aria-expanded": legendOpen ? "true" : "false", onclick: () => { legendOpen = !legendOpen; drawLegend(); } },
          icon("grid", "w-3.5 h-3.5"), "Domains"),
        h("button", { type: "button", class: "btn bg-surface/90 backdrop-blur", onclick: resetView, title: "Back to the whole world" }, icon("restore", "w-3.5 h-3.5"), h("span", { class: "hidden sm:inline" }, "Reset view"))));
  }

  // ---------------------------------------------------------------- the intro card (the page's <main>)
  // the catalog's figures, as the landing page quotes them (the world draws only what the API exposes)
  const statsLine = `${STATS.tables} tables · ${STATS.views} views · ${edges.length} relations · ${W.doms.length} domains`;
  $id("stats").textContent = statsLine;
  const touch = matchMedia("(pointer: coarse)").matches;
  function hideIntro() { main.hidden = true; store.set(INTRO_SEEN, "1"); }
  fill(main,
    h("div", { class: "flex items-start gap-2" },
      h("h1", { class: "flex-1 text-xl font-semibold tracking-tight text-ink" }, "The whole schema, in 3D"),
      h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm -mr-1 -mt-0.5", "aria-label": "Close", onclick: hideIntro }, icon("x", "w-4 h-4"))),
    h("p", { class: "mt-1 text-xs text-ink-3" }, statsLine),
    h("p", { class: "mt-2 text-sm text-ink-2 leading-6" }, "Each star is a table of SORlean's PostgreSQL schema, each line a foreign key. The rules, permissions and state machines live in here; the API, this site and AI agents are only heads over it."),
    h("ul", { class: "mt-3 grid grid-cols-2 gap-x-3 gap-y-1 text-2xs text-ink-3" },
      h("li", {}, h("span", { class: "text-ink-2 font-medium" }, "Drag"), " to orbit"),
      h("li", {}, h("span", { class: "text-ink-2 font-medium" }, touch ? "Pinch" : "Scroll"), " to zoom"),
      h("li", {}, h("span", { class: "text-ink-2 font-medium" }, touch ? "Two fingers" : "Right-drag"), " to pan"),
      h("li", {}, h("span", { class: "text-ink-2 font-medium" }, touch ? "Tap a star" : "Click a star"), " for its table")),
    h("div", { class: "mt-4 flex flex-wrap gap-2" },
      h("button", { type: "button", class: "btn btn-primary", onclick: () => startTour({ sound: true }) }, icon("play", "w-3.5 h-3.5"), "Take the guided tour"),
      h("button", { type: "button", class: "btn", onclick: hideIntro }, "Explore freely")));
  if (store.get(INTRO_SEEN) && !matchMedia("(min-width: 640px)").matches) main.hidden = true;

  // ---------------------------------------------------------------- search
  const sw = $id("search-wrap");
  const results = h("div", { class: "absolute right-0 top-10 w-[min(20rem,calc(100vw-2rem))] card shadow-pop p-1 max-h-80 overflow-y-auto scroll-thin", hidden: true, role: "listbox" });
  const input = h("input", { type: "search", class: "input w-full sm:w-56 pl-7", placeholder: "Find a table…", "aria-label": "Find a table", autocomplete: "off", spellcheck: "false" });
  const box = h("div", { class: "hidden sm:block fixed sm:static left-4 right-4 top-[3.75rem] z-50" },
    h("div", { class: "relative" }, h("span", { class: "absolute left-2 top-2 text-ink-3 pointer-events-none" }, icon("search", "w-4 h-4")), input,
      h("span", { class: "kbd absolute right-1.5 top-1.5 hidden sm:inline-flex" }, "/"), results));
  const openBtn = h("button", { type: "button", class: "btn btn-ghost btn-icon sm:hidden", "aria-label": "Find a table",
    onclick: () => { box.classList.toggle("hidden"); if (!box.classList.contains("hidden")) input.focus(); } }, icon("search", "w-4 h-4"));
  fill(sw, openBtn, box);
  let hits = [], active = 0;
  function search() {
    const qv = input.value.trim().toLowerCase().replace(/\s+/g, "_");
    if (!qv) { results.hidden = true; return; }
    hits = nodes.map((n, i) => {
      const e = n.t.entity, nm = n.t.name;
      const s = nm === qv ? 0 : nm.startsWith(qv) ? 1 : e.startsWith(qv) ? 2 : nm.includes(qv) ? 3 : e.includes(qv) ? 4 : 9;
      return [s, i];
    }).filter(([s]) => s < 9).sort((a, b) => a[0] - b[0] || nodes[a[1]].t.entity.localeCompare(nodes[b[1]].t.entity)).slice(0, 10).map(([, i]) => i);
    active = 0;
    fill(results, hits.length ? hits.map((i, k) => h("button", { type: "button", role: "option", class: `menu-item ${k === active ? "bg-subtle" : ""}`, onclick: () => choose(i) },
      h("span", { class: "w-2 h-2 rounded-full shrink-0", style: { background: W.doms[nodes[i].d].color } }),
      h("span", { class: "font-mono text-xs truncate" }, nodes[i].t.entity),
      h("span", { class: "ml-auto text-2xs text-ink-3" }, `${nodes[i].t.columns.length} cols`)))
      : h("p", { class: "px-2 py-2 text-xs text-ink-3" }, "No table matches."));
    results.hidden = false;
  }
  function choose(i) {
    input.value = ""; results.hidden = true; input.blur();
    if (!matchMedia("(min-width: 640px)").matches) box.classList.add("hidden");
    select(i, { fly: true });
  }
  input.addEventListener("input", search);
  input.addEventListener("keydown", (e) => {
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault(); if (!hits.length) return;
      active = (active + (e.key === "ArrowDown" ? 1 : hits.length - 1)) % hits.length;
      [...results.children].forEach((c, k) => c.classList.toggle("bg-subtle", k === active));
    } else if (e.key === "Enter" && hits.length) { e.preventDefault(); choose(hits[active]); }
    else if (e.key === "Escape") { input.value = ""; results.hidden = true; input.blur(); }
  });
  input.addEventListener("blur", () => setTimeout(() => { results.hidden = true; }, 150));
  document.addEventListener("keydown", (e) => {
    if (e.target.closest?.("input, textarea")) return;
    if (e.key === "/") { e.preventDefault(); box.classList.remove("hidden"); input.focus(); }
    else if (e.key === "Escape") { if (tour) exitTour(); else if (flow) stopFlow(); else if (builder) exitBuilder(); else if (focus) clearFocus(); }
    else if (tour && e.key === "ArrowRight") skipTour(1);
    else if (tour && e.key === "ArrowLeft") skipTour(-1);
    else if (tour && e.key === " ") { e.preventDefault(); if (tour.paused || tour.ended) resumeTour(); else pauseTour(); }
    else if (flow && e.key === "ArrowRight") goTo(flow.i + 1);
    else if (flow && e.key === "ArrowLeft") goTo(flow.i - 1);
    else if (flow && e.key === " ") { e.preventDefault(); togglePause(); }
  });

  // ---------------------------------------------------------------- flows
  let flow = null;   // {def, steps: [{n, fn, text}], i, phase: "hop" | "dwell", t0, paused, done, tubes: [], spark}
  function hopCurve(a, b) { return arc(nodes[a].pos, nodes[b].pos, nodes[a].d === nodes[b].d ? W.centres[nodes[a].d] : new THREE.Vector3()); }
  function tube(k) {   // the path of hop k (from step k - 1 to step k), drawn as it is travelled
    const a = flow.steps[k - 1].n, b = flow.steps[k].n;
    const g = new THREE.TubeGeometry(hopCurve(a, b), 48, 0.55, 6, false);
    const m = new THREE.Mesh(g, new THREE.MeshBasicMaterial({ color: colors[nodes[b].d].clone().lerp(new THREE.Color(1, 1, 1), 0.25), transparent: true, opacity: 0.9, depthWrite: false }));
    fx.add(m);
    return m;
  }
  function playFlow(id, { hash = true, dwell = DWELL_MS } = {}) {
    userAct();
    const def = typeof id === "object" ? id : FLOWS.find((f) => f.id === id);
    if (!def) return null;
    if (flow) stopFlow({ keepHash: true });
    const steps = def.steps.map(([e, fn, text, via]) => ({ n: index.get(e), e, fn, text, via })).filter((s) => s.n !== undefined);
    if (steps.length < 2) { toast("This flow's tables are not in this server's schema.", { kind: "error" }); return null; }
    selected = null; focus = { flow: id }; closePanel(); hideIntro();
    controls.autoRotate = false;
    const spark = new THREE.Sprite(sparkMat()); spark.scale.setScalar(16); spark.visible = false; fx.add(spark);
    const trail = Array.from({ length: 6 }, (_, k) => { const s = new THREE.Sprite(sparkMat()); s.scale.setScalar(10 - k * 1.3); s.visible = false; fx.add(s); return s; });
    let resolve;
    const finished = new Promise((r) => { resolve = r; });
    flow = { def, steps, i: 0, phase: "dwell", t0: performance.now(), paused: false, done: false, tubes: [], spark, trail, dwell, resolve };
    arrive(0);
    if (hash && typeof id === "string") setHash(`flow=${id}`);
    drawDock();
    return finished;
  }
  function arrive(k) {
    const s = flow.steps[k];
    pulse[s.n] = 1;
    if (renderer.xr.isPresenting) showVRLabel(s.n, s.fn ? `${s.fn}()` : s.via ? `via ${s.via}` : flow.def.name);
    setLit();
    const prev = k > 0 ? nodes[flow.steps[k - 1].n].pos : null, cur = nodes[s.n].pos;
    if (prev) {
      const mid = new THREE.Vector3().addVectors(prev, cur).multiplyScalar(0.5);
      flyTo(mid, Math.max(135, prev.distanceTo(cur) * 1.3), 1100);
    } else flyTo(cur, 150, 1400);
    drawCaption();
  }
  function goTo(k) {
    if (!flow) return;
    k = Math.max(0, Math.min(flow.steps.length - 1, k));
    flow.tubes.forEach((m) => { fx.remove(m); m.geometry.dispose(); m.material.dispose(); });
    flow.tubes = [];
    for (let j = 1; j <= k; j++) flow.tubes.push(tube(j));
    flow.i = k; flow.phase = "dwell"; flow.t0 = performance.now(); flow.done = false;
    flow.spark.visible = false; flow.trail.forEach((s) => { s.visible = false; });
    arrive(k);
  }
  function togglePause() { if (!flow) return; flow.paused = !flow.paused; if (!flow.paused) flow.t0 = performance.now() - (flow.pausedAt || 0); else flow.pausedAt = performance.now() - flow.t0; drawCaption(); }
  function stopFlow({ keepHash = false } = {}) {
    if (!flow) return;
    flow.tubes.forEach((m) => { fx.remove(m); m.geometry.dispose(); m.material.dispose(); });
    [flow.spark, ...flow.trail].forEach((s) => { fx.remove(s); s.material.dispose(); });
    flow.resolve();
    flow = null; focus = null;
    if (builder) { focus = { builder: true }; drawBuilderPath(); }
    setLit(); drawDock();
    if (!keepHash) setHash("");
  }
  function stepFlow(now) {
    if (!flow || flow.paused || flow.done) return;
    const el = now - flow.t0;
    if (flow.phase === "dwell") {
      if (el < flow.dwell) return;
      if (flow.i >= flow.steps.length - 1) { flow.done = true; flow.resolve(); drawCaption(); return; }
      flow.i++; flow.phase = "hop"; flow.t0 += flow.dwell;   // on the clock, not on the frame: a slow device keeps the pace
      flow.tubes.push(tube(flow.i));
      setLit();
      return;
    }
    const k = reduced ? 1 : Math.min(1, el / HOP_MS), e = ease(k);
    const m = flow.tubes[flow.tubes.length - 1], idx = m.geometry.index.count;
    m.geometry.setDrawRange(0, Math.ceil(idx * e / 36) * 36);
    const curve = hopCurve(flow.steps[flow.i - 1].n, flow.steps[flow.i].n);
    const c = colors[nodes[flow.steps[flow.i].n].d];
    flow.spark.visible = k < 1; flow.spark.position.copy(curve.getPoint(e)); flow.spark.material.color.copy(c);
    flow.trail.forEach((s, j) => { s.visible = k < 1; s.position.copy(curve.getPoint(Math.max(0, e - (j + 1) * 0.035))); s.material.color.copy(c); });
    if (k >= 1) { flow.phase = "dwell"; flow.t0 += HOP_MS; arrive(flow.i); }
  }

  // ---------------------------------------------------------------- live sparks (It Is Alive) and the dock
  const sparks = [];   // {curve, t0, dur, sprite, end}
  function spark(a, b, delay, color) {
    const s = new THREE.Sprite(sparkMat()); s.scale.setScalar(12); s.visible = false; s.material.color.copy(color); fx.add(s);
    sparks.push({ curve: hopCurve(a, b), t0: performance.now() + delay, dur: reduced ? 1 : 750, sprite: s, end: b });
  }
  function stepSparks(now) {
    for (let k = sparks.length - 1; k >= 0; k--) {
      const s = sparks[k], x = (now - s.t0) / s.dur;
      if (x < 0) continue;
      if (x >= 1) { pulse[s.end] = 1; transient.set(s.end, now + 4000); fx.remove(s.sprite); s.sprite.material.dispose(); sparks.splice(k, 1); continue; }
      s.sprite.visible = true; s.sprite.position.copy(s.curve.getPoint(ease(x)));
    }
  }
  const live = { on: false, quiet: false, timer: 0, lastId: null, team: [], step: null };
  function playLive(step) {
    live.step = step;
    let path = (LIVE_PATHS[step.kind] || [step.entity]).map((e) => index.get(e)).filter((i) => i !== undefined);
    if (!path.length && index.has(step.entity)) path = [index.get(step.entity)];
    if (step.ok && step.kind !== "chatter" && index.has("core.event")) path.push(index.get("core.event"));
    if (path.length) {
      pulse[path[0]] = 1; transient.set(path[0], performance.now() + 4000);
      for (let k = 1; k < path.length; k++) spark(path[k - 1], path[k], (k - 1) * 650, step.ok ? colors[nodes[path[k]].d] : new THREE.Color(0xf43f5e));
    }
    drawCaption();
  }
  async function poll() {
    if (!live.on) return;
    try {
      const r = await fetch("/demo/alive", { headers: { Accept: "application/json" } });
      if (!r.ok) throw new Error(String(r.status));
      const s = await r.json();
      if (!s.running || !Array.isArray(s.steps)) throw new Error("not running");
      live.team = s.team || [];
      const steps = [...s.steps].sort((a, b) => a.id - b.id);
      const fresh = live.lastId === null ? steps.slice(-1) : steps.filter((x) => x.id > live.lastId);
      if (steps.length) live.lastId = Math.max(live.lastId ?? 0, steps[steps.length - 1].id);
      fresh.forEach((x, k) => setTimeout(() => live.on && playLive(x), k * 2600));
      if (!fresh.length) drawCaption();
    } catch {
      const quiet = live.quiet;
      setLive(false, { quiet: true });   // not the visitor's doing: a running tour carries on
      if (!quiet) toast("Live mode needs a server where the It Is Alive team is at work.", { kind: "error", hint: "It runs on sorlean.com/app/alive." });
      return;
    }
    if (live.on && !document.hidden) live.timer = setTimeout(poll, POLL_MS);
  }
  document.addEventListener("visibilitychange", () => { if (live.on && !document.hidden) { clearTimeout(live.timer); poll(); } });
  function setLive(on, { quiet = false } = {}) {
    if (!quiet) userAct();
    live.on = on; live.quiet = quiet; clearTimeout(live.timer);
    if (on) { live.lastId = null; live.step = null; poll(); }
    drawDock();
  }

  let captionEl = null;
  function drawCaption() {
    if (!captionEl) return;
    if (tour) return drawTourCard();
    if (flow) {
      const s = flow.steps[flow.i], n = flow.steps.length, d = W.doms[nodes[s.n].d];
      fill(captionEl, h("div", { class: "card shadow-pop bg-surface/95 backdrop-blur p-3 sm:p-4" },
        h("div", { class: "flex items-center gap-2" },
          h("span", { class: "text-2xs font-semibold uppercase tracking-wide text-accent" }, flow.def.name),
          h("span", { class: "text-2xs text-ink-3" }, `Step ${flow.i + 1} of ${n}`),
          h("div", { class: "ml-auto flex items-center gap-0.5" },
            h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Previous step", disabled: flow.i === 0, onclick: () => goTo(flow.i - 1) }, icon("chevronLeft", "w-4 h-4")),
            flow.done ? h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Replay", onclick: () => goTo(0) }, icon("restore", "w-4 h-4"))
              : h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": flow.paused ? "Play" : "Pause", onclick: togglePause }, icon(flow.paused ? "play" : "pause", "w-4 h-4")),
            h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Next step", disabled: flow.i >= n - 1, onclick: () => goTo(flow.i + 1) }, icon("chevronRight", "w-4 h-4")),
            h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": "Close the flow", onclick: () => stopFlow() }, icon("x", "w-4 h-4")))),
        h("div", { class: "mt-1.5 flex items-center gap-1.5 flex-wrap" },
          h("button", { type: "button", class: "inline-flex items-center gap-1 font-mono text-xs font-semibold text-ink hover:underline", onclick: () => select(s.n, { fly: true }) },
            h("span", { class: "w-2 h-2 rounded-full", style: { background: d.color } }), s.e),
          s.fn ? [h("span", { class: "text-2xs text-ink-3" }, "by"), h("code", { class: "font-mono text-2xs text-ink-2 bg-subtle rounded px-1" }, `${s.fn}()`)]
            : s.via ? [h("span", { class: "text-2xs text-ink-3" }, "via"), h("code", { class: "font-mono text-2xs text-ink-2 bg-subtle rounded px-1" }, s.via)] : null),
        h("p", { class: "mt-1.5 text-sm text-ink-2 leading-6" }, s.text),
        h("div", { class: "mt-2 flex gap-1", "aria-hidden": "true" }, flow.steps.map((_, k) => h("span", { class: `h-1 flex-1 rounded-full ${k <= flow.i ? "bg-accent" : "bg-line"}` })))));
    } else if (builder) {
      drawBuilderCard();
    } else if (live.on) {
      const s = live.step, who = s ? live.team.find((m) => m.user_id === s.user_id) : null;
      fill(captionEl, h("div", { class: "card shadow-pop bg-surface/95 backdrop-blur px-3 py-2.5 flex items-start gap-2.5" },
        h("span", { class: "relative flex w-2 h-2 mt-1.5 shrink-0" }, h("span", { class: "absolute inline-flex h-full w-full rounded-full bg-emerald-400 opacity-60 animate-ping" }), h("span", { class: "relative inline-flex w-2 h-2 rounded-full bg-emerald-500" })),
        h("div", { class: "min-w-0 flex-1" },
          h("p", { class: "text-2xs font-semibold uppercase tracking-wide text-emerald-600 dark:text-emerald-400" }, "Live from It Is Alive"),
          s ? h("p", { class: "text-sm text-ink leading-6" }, who ? h("span", { class: "font-medium" }, `${who.name}: `) : null, s.text, !s.ok ? h("span", { class: "text-rose-600 dark:text-rose-400" }, " (refused by the database)") : null)
            : h("p", { class: "text-sm text-ink-2" }, "Waiting for the team's next step…")),
        h("a", { href: "/app/alive", class: "btn btn-ghost btn-sm shrink-0" }, "Watch")));
    } else clear(captionEl);
  }
  function drawDock() {
    captionEl = h("div", { class: "mx-auto w-full max-w-xl px-4 mb-2 pointer-events-auto" });
    const pill = (label, ic, on, onclick, extra) => h("button", { type: "button", class: `btn rounded-full shrink-0 snap-start shadow-pop ${on ? "btn-primary" : "bg-surface/90 backdrop-blur"}`, "aria-pressed": on ? "true" : "false", onclick }, extra || icon(ic, "w-3.5 h-3.5"), label);
    fill(dockEl, captionEl,
      h("div", { class: "flex gap-2 overflow-x-auto scroll-thin snap-x px-4 pb-1 sm:justify-center pointer-events-auto", role: "toolbar", "aria-label": "Information flows" },
        pill("Guided tour", "play", !!tour, () => (tour ? exitTour() : startTour({ sound: true }))),
        pill("Live", null, live.on, () => setLive(!live.on),
          h("span", { class: "relative flex w-2 h-2" }, live.on ? h("span", { class: "absolute inline-flex h-full w-full rounded-full bg-emerald-300 opacity-70 animate-ping" }) : null, h("span", { class: "relative inline-flex w-2 h-2 rounded-full bg-emerald-500" }))),
        FLOWS.map((f) => pill(f.name, f.icon, flow?.def.id === f.id, () => (flow?.def.id === f.id ? stopFlow() : playFlow(f.id)))),
        pill("Build a flow", "workflow", !!builder, () => (builder ? exitBuilder() : startBuilder()))),
      h("p", { class: "hidden sm:block text-center text-2xs text-ink-3 mt-1.5" }, "Drag to orbit · scroll to zoom · right-drag to pan · ", h("span", { class: "kbd" }, "/"), " to search · ", h("span", { class: "kbd" }, "Esc"), " to reset"));
    drawCaption();
  }

  // ---------------------------------------------------------------- the guided tour
  // Each beat drives the world as a visitor would, while its line is shown and, with sound on, spoken. A beat lasts as long
  // as its narration (heard, or read when muted) and as long as the flow it plays. Touching the world pauses the tour;
  // resuming replays the beat. The voice is decoded with Web Audio from files fetched like any other (CSP: connect-src).
  const domainIndex = (name) => W.doms.findIndex((d) => d.name === name);
  const TOUR = [
    { id: "world", run: () => { resetView(); if (!reduced) controls.autoRotate = true; } },
    { id: "core", run: () => { const d = domainIndex("core"); if (d >= 0) { clearFocus(); focusDomain(d, { hash: false }); } } },
    { id: "rules", run: () => { const d = domainIndex("accounting"); if (d >= 0) { clearFocus(); focusDomain(d, { hash: false }); } } },
    { id: "endpoint", run: () => { if (index.has("accounting.journal_entry")) select(index.get("accounting.journal_entry"), { fly: true, hash: false }); } },
    { id: "order", run: () => playFlow("quote-to-cash", { hash: false, dwell: TOUR_DWELL }) },
    { id: "stock", run: () => playFlow("stock-to-gl", { hash: false, dwell: TOUR_DWELL }) },
    { id: "events", run: () => playFlow("events-webhooks", { hash: false, dwell: TOUR_DWELL }) },
    { id: "alive", run: () => { resetView(); if (!live.on) { tour.liveByTour = true; setLive(true, { quiet: true }); } } },
    { id: "end", run: () => { if (!reduced) controls.autoRotate = true; } },
  ];
  let tour = null, driving = false, tourToken = 0, narration = null, actx = null, voice = null;
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  function userAct() { if (tour && !driving) pauseTour(); }
  async function loadNarration() {
    if (narration) return;
    const r = await fetch("/app/assets/tour/narration.json", { headers: { Accept: "application/json" } });
    if (!r.ok) throw new Error(String(r.status));
    narration = new Map((await r.json()).beats.map((b) => [b.id, b]));
  }
  const audioCtx = () => (actx ??= new (window.AudioContext || window.webkitAudioContext)());
  function loadVoice(line) {   // a beat's MP3, decoded once; null when it is missing or the browser cannot play it
    if (!line?.audio) return Promise.resolve(null);
    return (line.loading ??= fetch(`/app/assets/tour/${line.audio}`).then((r) => (r.ok ? r.arrayBuffer() : null))
      .then((b) => (b ? audioCtx().decodeAudioData(b) : null)).catch(() => null));
  }
  function voiceStop() { try { voice?.stop(); } catch { /* already over */ } voice = null; }
  function voicePlay(buf, offset) {
    voiceStop();
    if (!buf || !tour?.sound || offset >= buf.duration) return;
    const ctx = audioCtx(); ctx.resume?.();
    voice = ctx.createBufferSource(); voice.buffer = buf; voice.connect(ctx.destination); voice.start(0, Math.max(0, offset));
  }
  async function startTour({ sound = false, loop = false } = {}) {
    if (sound) audioCtx().resume?.();   // still inside the click: browsers allow sound only after a gesture
    try { await loadNarration(); } catch { toast("The tour could not be loaded.", { kind: "error" }); return; }
    if (tour) exitTour({ quiet: true });
    if (builder) exitBuilder();
    hideIntro();
    tour = { k: 0, sound: sound && store.get(TOUR_SOUND) !== "off", loop, paused: false, ended: false, liveByTour: false, beatStart: 0, buffer: null };
    TOUR.forEach((b) => loadVoice(narration.get(b.id)));   // every line, in the background
    history.replaceState(null, "", loop ? "#tour&loop" : "#tour");
    drawDock();
    runBeat();
  }
  async function runBeat() {
    const token = ++tourToken, b = TOUR[tour.k], line = narration.get(b.id) || { text: "" };
    tour.paused = false; tour.ended = false; tour.buffer = null;
    driving = true;
    let action;
    try { action = b.run(); } finally { driving = false; }
    drawCaption();
    const buf = await Promise.race([loadVoice(line), sleep(2500)]);   // a slow file: the beat goes on, read instead of heard
    if (token !== tourToken) return;
    const ms = buf ? buf.duration * 1000 + 350 : 1200 + line.text.split(/\s+/).length * 330;
    Object.assign(tour, { beatStart: performance.now(), buffer: buf || null });
    voicePlay(buf, 0);
    await Promise.all([sleep(ms), action]);
    if (token !== tourToken) return;
    await sleep(600);
    if (token !== tourToken) return;
    if (tour.k < TOUR.length - 1) { tour.k++; runBeat(); return; }
    tour.ended = true; drawCaption();
    if (tour.loop) { await sleep(10000); if (token === tourToken) { tour.k = 0; runBeat(); } }
  }
  function pauseTour() {
    if (!tour || tour.paused || tour.ended) return;
    tourToken++; tour.paused = true; voiceStop();
    if (flow && !flow.paused) togglePause();
    drawCaption();
  }
  function resumeTour() {
    if (!tour) return;
    if (tour.ended) tour.k = 0;
    if (flow) stopFlow({ keepHash: true });
    runBeat();
  }
  function skipTour(step) {
    if (!tour) return;
    voiceStop();
    tour.k = Math.max(0, Math.min(TOUR.length - 1, tour.k + step));
    if (flow) stopFlow({ keepHash: true });
    runBeat();
  }
  function exitTour({ quiet = false } = {}) {
    if (!tour) return;
    tourToken++; voiceStop();
    const liveByTour = tour.liveByTour;
    tour = null;
    if (flow) stopFlow({ keepHash: true });
    if (liveByTour && live.on) setLive(false, { quiet: true });
    if (!quiet) { setHash(""); drawDock(); }
  }
  function toggleSound() {
    if (!tour) return;
    tour.sound = !tour.sound;
    store.set(TOUR_SOUND, tour.sound ? "on" : "off");
    if (tour.sound && !tour.paused && !tour.ended) voicePlay(tour.buffer, (performance.now() - tour.beatStart) / 1000);
    else voiceStop();
    drawCaption();
  }
  document.addEventListener("visibilitychange", () => { if (document.hidden) pauseTour(); });
  function drawTourCard() {
    const n = TOUR.length, line = narration.get(TOUR[tour.k].id) || { text: "" };
    const btn = (label, ic, onclick) => h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": label, title: label, onclick }, icon(ic, "w-4 h-4"));
    const fs = flow?.steps[flow.i], ls = live.on ? live.step : null;
    const who = ls ? live.team.find((m) => m.user_id === ls.user_id) : null;
    fill(captionEl, h("div", { class: "card shadow-pop bg-surface/95 backdrop-blur p-3 sm:p-4", role: "region", "aria-label": "Guided tour" },
      h("div", { class: "flex items-center gap-2" },
        h("span", { class: "hidden sm:inline text-2xs font-semibold uppercase tracking-wide text-accent whitespace-nowrap" }, "Guided tour"),
        h("span", { class: "text-2xs text-ink-3 whitespace-nowrap" }, `${tour.k + 1} of ${n}`),
        h("div", { class: "ml-auto flex items-center gap-0.5" },
          tour.sound ? btn("Mute the narration", "volume", toggleSound)
            : h("button", { type: "button", class: "btn btn-sm mr-1 text-accent", onclick: toggleSound }, icon("volumeOff", "w-3.5 h-3.5"), "Sound on"),
          btn("Previous", "chevronLeft", () => skipTour(-1)),
          tour.paused || tour.ended ? btn(tour.ended ? "Replay the tour" : "Resume the tour", tour.ended ? "restore" : "play", resumeTour) : btn("Pause", "pause", pauseTour),
          btn("Next", "chevronRight", () => skipTour(1)),
          btn("End the tour", "x", () => exitTour()))),
      h("p", { class: "mt-1.5 text-sm sm:text-base text-ink leading-6", "aria-live": "polite" }, line.text),
      fs ? h("p", { class: "mt-1.5 flex items-center gap-1.5 flex-wrap text-2xs text-ink-3" },
        h("span", { class: "w-2 h-2 rounded-full", style: { background: W.doms[nodes[fs.n].d].color } }),
        h("span", { class: "font-mono text-ink-2" }, fs.e), "by", h("code", { class: "font-mono text-ink-2 bg-subtle rounded px-1" }, `${fs.fn}()`)) : null,
      ls ? h("p", { class: "mt-1.5 flex items-center gap-1.5 text-xs text-ink-2" }, h("span", { class: "w-2 h-2 rounded-full bg-emerald-500 shrink-0" }),
        h("span", { class: "truncate" }, who ? `${who.name}: ` : "", ls.text)) : null,
      tour.paused ? h("div", { class: "mt-2 flex items-center gap-2" },
        h("button", { type: "button", class: "btn btn-sm btn-primary", onclick: resumeTour }, icon("play", "w-3.5 h-3.5"), "Resume the tour"),
        h("span", { class: "text-2xs text-ink-3" }, "Paused while you explore.")) : null,
      tour.ended ? h("div", { class: "mt-3 flex flex-wrap gap-2" },
        h("a", { href: "/app/setup", class: "btn btn-primary" }, "Try the demo"),
        h("a", { href: "/prompt-builder", class: "btn" }, "Build your own"),
        h("button", { type: "button", class: "btn btn-ghost", onclick: resumeTour }, icon("restore", "w-3.5 h-3.5"), "Replay")) : null,
      h("div", { class: "mt-2 flex gap-1", "aria-hidden": "true" }, TOUR.map((_, k) => h("span", { class: `h-1 flex-1 rounded-full ${k < tour.k || (k === tour.k && tour.ended) ? "bg-accent" : k === tour.k ? "bg-accent/50" : "bg-line"}` })))));
  }

  // ---------------------------------------------------------------- build your own flow
  // Tables clicked (or found by search) in the order data travels. Each hop is explained from the schema itself: the
  // foreign key that joins the two tables, or the table they share. It plays like the built-in flows, and the link carries
  // it (#build=a,b,c&name=…), so a flow can be sent to a colleague.
  const MAX_STEPS = 12;
  let builder = null, builderFx = null;   // {steps: [node], name}
  const builderHash = () => `build=${builder.steps.map((i) => nodes[i].t.entity).join(",")}${builder.name ? `&name=${encodeURIComponent(builder.name)}` : ""}`;
  const plain = (name) => name.replace(/_/g, " ");
  function startBuilder(steps = [], name = "") {
    if (tour) exitTour({ quiet: true });
    if (flow) stopFlow({ keepHash: true });
    selected = null; focus = { builder: true }; closePanel(); hideIntro();
    builder = { steps: steps.slice(0, MAX_STEPS), name: name.slice(0, 40) };
    builderChanged();
    drawDock();
  }
  function exitBuilder() {
    builder = null; drawBuilderPath();
    focus = null; setLit(); setHash(""); drawDock();
  }
  function addStep(i) {
    if (builder.steps[builder.steps.length - 1] === i) return;
    if (builder.steps.length >= MAX_STEPS) { toast(`A flow has ${MAX_STEPS} steps at most.`, { kind: "info" }); return; }
    builder.steps.push(i); pulse[i] = 1;
    builderChanged();
  }
  function builderChanged() { drawBuilderPath(); setLit(); setHash(builderHash()); drawCaption(); }
  function drawBuilderPath() {
    if (builderFx) { builderFx.traverse((o) => { o.geometry?.dispose(); o.material?.dispose(); }); fx.remove(builderFx); builderFx = null; }
    if (!builder || builder.steps.length < 2 || flow) return;
    builderFx = new THREE.Group();
    for (let k = 1; k < builder.steps.length; k++) {
      const a = builder.steps[k - 1], b = builder.steps[k];
      builderFx.add(new THREE.Mesh(new THREE.TubeGeometry(hopCurve(a, b), 40, 0.45, 6, false),
        new THREE.MeshBasicMaterial({ color: colors[nodes[b].d].clone().lerp(new THREE.Color(1, 1, 1), 0.25), transparent: true, opacity: 0.75, depthWrite: false })));
    }
    fx.add(builderFx);
  }
  function hop(a, b) {   // what joins two tables, read from the schema: [column, sentence]
    const ta = nodes[a].t, tb = nodes[b].t;
    let c = tb.columns.find((x) => x.ref === ta.entity);
    if (c) return [c.name, `${tb.entity}.${c.name} points to ${ta.entity}: each ${plain(tb.name)} belongs to a ${plain(ta.name)}.`];
    c = ta.columns.find((x) => x.ref === tb.entity);
    if (c) return [c.name, `${ta.entity}.${c.name} points to ${tb.entity}: the ${plain(ta.name)} names its ${plain(tb.name)}.`];
    // a table both are tied to, the most specific one: companies and users are tied to nearly everything, so they explain nothing
    const both = nbrs[a].filter((j) => nbrs[b].includes(j) && nbrs[j].length < N / 4).sort((x, y) => nbrs[x].length - nbrs[y].length)[0];
    if (both !== undefined) return [null, `No foreign key joins them directly: both are tied to ${nodes[both].t.entity}.`];
    return [null, "No foreign key joins these two: in SORlean, a SQL function carries the data from one to the other."];
  }
  const firstSentence = (s) => { const m = /^(.{10,170}?[.;])(\s|$)/.exec(s || ""); return m ? m[1].replace(/;$/, ".") : (s || "").slice(0, 140); };
  function playBuilt() {
    if (!builder || builder.steps.length < 2) return;
    const st = builder.steps;
    playFlow({ id: "custom", name: builder.name || "Your flow", steps: st.map((i, k) => {
      if (k === 0) return [nodes[i].t.entity, null, `It starts at ${nodes[i].t.entity}. ${firstSentence(nodes[i].t.description)}`.trim(), null];
      const [via, text] = hop(st[k - 1], i);
      return [nodes[i].t.entity, null, text, via];
    }) }, { hash: false });
  }
  async function copyBuiltLink() {   // built when clicked, so a name typed after the last table is in it
    const link = `${location.origin}${location.pathname}#${builderHash()}`;
    try { await navigator.clipboard.writeText(link); toast("Link copied", { hint: "It opens this flow and plays it." }); }
    catch { toast("Copy failed: copy the address from the address bar", { kind: "error" }); }
  }
  function drawBuilderCard() {
    const st = builder.steps;
    fill(captionEl, h("div", { class: "card shadow-pop bg-surface/95 backdrop-blur p-3 sm:p-4", role: "region", "aria-label": "Build a flow" },
      h("div", { class: "flex items-center gap-2" },
        h("span", { class: "text-2xs font-semibold uppercase tracking-wide text-accent" }, "Build a flow"),
        h("span", { class: "text-2xs text-ink-3" }, `${st.length} of ${MAX_STEPS} tables`),
        h("button", { type: "button", class: "ml-auto btn btn-ghost btn-icon btn-sm", "aria-label": "Stop building", title: "Stop building", onclick: exitBuilder }, icon("x", "w-4 h-4"))),
      st.length ? null : h("p", { class: "mt-1.5 text-sm text-ink-2 leading-6" }, "Click the tables in the order your data travels, or find them with search. Each hop is explained from the schema."),
      h("input", { type: "text", class: "input mt-2", placeholder: "Name your flow (optional)", maxlength: "40", value: builder.name, "aria-label": "Name of the flow",
        oninput: (e) => { builder.name = e.target.value.slice(0, 40); setHash(builderHash()); } }),
      st.length ? h("ol", { class: "mt-2 flex flex-wrap items-center gap-1 max-h-24 overflow-y-auto scroll-thin" }, st.map((i, k) => h("li", { class: "inline-flex items-center gap-1 h-6 pl-1.5 pr-0.5 rounded-md border border-line bg-subtle text-2xs font-mono text-ink" },
        h("span", { class: "text-ink-3" }, `${k + 1}`), h("span", { class: "w-1.5 h-1.5 rounded-full", style: { background: W.doms[nodes[i].d].color } }), nodes[i].t.entity,
        h("button", { type: "button", class: "p-0.5 rounded text-ink-3 hover:text-ink hover:bg-muted", "aria-label": `Remove ${nodes[i].t.entity}`, onclick: () => { builder.steps.splice(k, 1); builderChanged(); } }, icon("x", "w-3 h-3"))))) : null,
      h("div", { class: "mt-2 flex flex-wrap items-center gap-2" },
        h("button", { type: "button", class: "btn btn-sm btn-primary", disabled: st.length < 2, onclick: playBuilt }, icon("play", "w-3.5 h-3.5"), "Play it"),
        st.length >= 2 ? h("button", { type: "button", class: "btn btn-sm", title: "Copy a link that plays this flow", onclick: copyBuiltLink }, icon("copy", "w-3.5 h-3.5"), "Copy link") : null,
        h("button", { type: "button", class: "btn btn-sm btn-ghost", disabled: !st.length, onclick: () => { builder.steps.pop(); builderChanged(); } }, "Undo"),
        h("button", { type: "button", class: "btn btn-sm btn-ghost", disabled: !st.length, onclick: () => { builder.steps = []; builderChanged(); } }, "Clear"))));
  }

  // ---------------------------------------------------------------- VR (WebXR)
  // Offered only where an immersive-vr session is possible. In the headset the world shrinks to a few metres across, in
  // front of the visitor: the trigger points at a table (its relations light up, its name floats above it), the grip plays
  // the next flow, the thumbstick turns the world and brings it closer. Controllers are drawn as rays: their 3D models
  // would come from a CDN, which the page's CSP keeps out.
  const VR_RADIUS = 2.4;   // metres
  let vrLabel = null, vrFlow = -1;
  function showVRLabel(i, sub) {
    if (vrLabel) { worldG.remove(vrLabel); vrLabel.material.map.dispose(); vrLabel.material.dispose(); vrLabel = null; }
    if (i === null || !renderer.xr.isPresenting) return;
    vrLabel = textSprite(nodes[i].t.entity, sub || "", W.doms[nodes[i].d].color);
    vrLabel.scale.multiplyScalar(1.6);
    vrLabel.position.copy(nodes[i].pos).add(new THREE.Vector3(0, nodes[i].r + 10, 0));
    worldG.add(vrLabel);
  }
  function vrPick(ctrl) {
    const o = new THREE.Vector3().setFromMatrixPosition(ctrl.matrixWorld), dir = new THREE.Vector3(0, 0, -1).transformDirection(ctrl.matrixWorld);
    const k = worldG.scale.x, v = new THREE.Vector3();
    let best = null, bestT = Infinity;
    for (let i = 0; i < N; i++) {
      v.copy(nodes[i].pos).applyMatrix4(worldG.matrixWorld).sub(o);
      const t = v.dot(dir);
      if (t <= 0) continue;
      const off = Math.sqrt(Math.max(0, v.lengthSq() - t * t));
      if (off < Math.max(nodes[i].r * k * 1.8, 0.025) && t < bestT) { bestT = t; best = i; }
    }
    if (best === null) { if (!flow && !builder) clearFocus(); return; }
    select(best);
    const t = nodes[best].t;
    showVRLabel(best, `${t.columns.length} columns · ${t.refs.length + t.refBy.length} relations`);
  }
  function vrInput(dt) {
    for (const src of renderer.xr.getSession()?.inputSources || []) {
      const a = src.gamepad?.axes;
      if (!a) continue;
      const x = a[2] ?? a[0] ?? 0, y = a[3] ?? a[1] ?? 0;
      if (Math.abs(x) > 0.15) worldG.rotation.y += x * dt * 0.0018;
      if (Math.abs(y) > 0.15) worldG.position.z = THREE.MathUtils.clamp(worldG.position.z - y * dt * 0.0025, -9, 1);
    }
  }
  const rayGeo = new THREE.BufferGeometry().setFromPoints([new THREE.Vector3(), new THREE.Vector3(0, 0, -1)]);
  for (const k of [0, 1]) {
    const c = renderer.xr.getController(k);
    const line = new THREE.Line(rayGeo, new THREE.LineBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.6 }));
    line.scale.z = 6; c.add(line);
    c.addEventListener("select", () => vrPick(c));
    c.addEventListener("squeeze", () => { vrFlow = (vrFlow + 1) % FLOWS.length; playFlow(FLOWS[vrFlow].id); });
    scene.add(c);
  }
  async function enterVR() {
    try {
      const session = await navigator.xr.requestSession("immersive-vr", { optionalFeatures: ["local-floor", "bounded-floor"] });
      renderer.xr.setReferenceSpaceType("local-floor");
      await renderer.xr.setSession(session);
      const k = VR_RADIUS / W.worldR;
      worldG.scale.setScalar(k); worldG.position.set(0, 1.4, -VR_RADIUS - 0.8); worldG.rotation.set(0, 0, 0);
      haloMat.uniforms.uK.value = k; haloMat.uniforms.uScale.value = 1100; haloMat.uniforms.uMax.value = 220;
      domSprites.forEach((s) => { s.scale.copy(s.userData.base).multiplyScalar(1.4); s.material.opacity = s.userData.dim; });
      camera.clearViewOffset(); labelsEl.hidden = true;
      session.addEventListener("end", () => {
        worldG.scale.setScalar(1); worldG.position.set(0, 0, 0); worldG.rotation.set(0, 0, 0);
        haloMat.uniforms.uK.value = 1; showVRLabel(null); labelsEl.hidden = false; resize();
      });
    } catch (e) {
      toast("VR could not start on this device.", { kind: "error", hint: e?.message });
    }
  }
  navigator.xr?.isSessionSupported?.("immersive-vr").then((ok) => {
    if (ok) $id("theme")?.before(h("button", { type: "button", id: "vr", class: "btn btn-ghost", title: "Step into the schema with a VR headset", onclick: enterVR },
      icon("vr", "w-4 h-4"), h("span", { class: "hidden sm:inline" }, "Enter VR")));
  }).catch(() => { /* no WebXR: no button */ });

  // ---------------------------------------------------------------- go
  applySceneTheme();
  drawLegend();
  drawDock();
  const fromHash = () => {
    const p = new URLSearchParams(location.hash.slice(1));
    if (p.has("tour")) return startTour({ sound: false, loop: p.has("loop") });
    if (p.has("build")) {
      const st = (p.get("build") || "").split(",").map((e) => index.get(e.trim())).filter((i, k, a) => i !== undefined && a[k - 1] !== i);
      startBuilder(st, p.get("name") || "");
      if (st.length >= 2) playBuilt();
      return;
    }
    if (p.has("live") && !live.on) { setLive(true); setHash(""); }
    if (p.get("flow")) playFlow(p.get("flow"), { hash: false });
    else if (p.get("t") && index.has(p.get("t"))) select(index.get(p.get("t")), { fly: true, hash: false });
    else if (p.get("d")) { const d = W.doms.findIndex((x) => x.name === p.get("d")); if (d >= 0) focusDomain(d, { hash: false }); }
  };
  addEventListener("hashchange", fromHash);
  renderer.setAnimationLoop(frame);
  setTimeout(fromHash, 300);
}
