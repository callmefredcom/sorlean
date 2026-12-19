// A* on a four-neighbour grid with a Manhattan heuristic. Paths are cosmetic: the server
// already committed the destination, so an unreachable target means "appear there with a
// visible poof", never a silent teleport.

export function buildGrid(map) {
  const W = map.width, H = map.height, blocked = new Uint8Array(W * H);
  for (const o of map.objects || []) {
    if (o.collision === false) continue;
    const [w, d] = o.footprint || [1, 1];
    for (let i = 0; i < W; i++) for (let j = 0; j < H; j++) {
      const ox = Math.max(0, Math.min(i + 1, o.x + w) - Math.max(i, o.x));
      const oy = Math.max(0, Math.min(j + 1, o.y + d) - Math.max(j, o.y));
      if (ox * oy > 0.2) blocked[j * W + i] = 1;
    }
  }
  for (const [i, j] of map.blocked_cells || []) if (i >= 0 && j >= 0 && i < W && j < H) blocked[j * W + i] = 1;
  return { W, H, blocked };
}

class Heap {
  constructor() { this.a = []; }
  push(n) { const a = this.a; a.push(n); let i = a.length - 1; while (i > 0) { const p = (i - 1) >> 1; if (a[p].f <= a[i].f) break; [a[p], a[i]] = [a[i], a[p]]; i = p; } }
  pop() {
    const a = this.a, top = a[0], last = a.pop();
    if (a.length) { a[0] = last; let i = 0; for (;;) { const l = 2 * i + 1, r = l + 1; let m = i; if (l < a.length && a[l].f < a[m].f) m = l; if (r < a.length && a[r].f < a[m].f) m = r; if (m === i) break; [a[m], a[i]] = [a[i], a[m]]; i = m; } }
    return top;
  }
  get size() { return this.a.length; }
}

// Zones are the map's rooms (generated maps: map.zones, or the ten area floors of a playground map).
// Walking inside the start or destination zone, or between zones, costs 1; crossing someone else's
// room costs more, so people go round along the aisles instead of cutting through the bar.
function zonesOf(map) {
  if (map.zones) return map.zones;
  if (map.locations?.area_1 && (map.floors || []).length >= 10) return map.floors.map(f => [f.x1, f.y1, f.x2, f.y2]);
  return null;
}
export function attachZones(grid, map) {
  const zones = zonesOf(map), { W, H } = grid, zone = new Int8Array(W * H).fill(-1);
  if (zones) for (let i = 0; i < W; i++) for (let j = 0; j < H; j++) {
    const cx = i + 0.5, cy = j + 0.5;
    zones.forEach((z, k) => { if (cx > z[0] + 0.15 && cx < z[2] - 0.15 && cy > z[1] + 0.15 && cy < z[3] - 0.15) zone[j * W + i] = k; });
  }
  // cells touching furniture cost a little more, so walkers keep a polite distance
  const near = new Uint8Array(W * H);
  for (let i = 0; i < W; i++) for (let j = 0; j < H; j++) for (const [a, b] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
    const x = i + a, y = j + b; if (x >= 0 && y >= 0 && x < W && y < H && grid.blocked[y * W + x]) near[j * W + i] = 1;
  }
  grid.zone = zone; grid.near = near; grid.zoned = !!zones;
  return grid;
}

const FOREIGN = 6;

export function route(grid, sx, sy, tx, ty, maxExpand = 6000) {
  const { W, H, blocked } = grid;
  const cl = (v, m) => Math.max(0, Math.min(m - 1, Math.floor(v)));
  const s = cl(sy, H) * W + cl(sx, W), t = cl(ty, H) * W + cl(tx, W);
  const key = s + ':' + t, cache = grid.cache || (grid.cache = new Map()); // per grid: maps differ
  let cells = cache.get(key);
  if (cells === undefined) {
    const zs = grid.zone ? grid.zone[s] : -1, zt = grid.zone ? grid.zone[t] : -1;
    const cost = k => {
      let c = 1;
      if (grid.zoned) { const z = grid.zone[k]; if (z !== -1 && z !== zs && z !== zt) c = FOREIGN; }
      if (grid.near && grid.near[k]) c += 0.4;
      return c;
    };
    cells = astar(W, H, blocked, s, t, maxExpand, cost);
    if (cells) cells = smooth(cells, W, blocked, cost, sx, sy, tx, ty);
    if (cache.size > 500) cache.clear();
    cache.set(key, cells);
  }
  if (cells === null) return null;
  return cells.map(p => ({ ...p }));
}

// String-pulling: keep a waypoint only where a straight walk would hit furniture or enter a room
// the route had been avoiding. Turns a staircase of cells into a few purposeful legs.
function smooth(cells, W, blocked, cost, sx, sy, tx, ty) {
  const pts = cells.map(k => ({ x: (k % W) + 0.5, y: Math.floor(k / W) + 0.5 }));
  pts[0] = { x: sx, y: sy }; pts[pts.length - 1] = { x: tx, y: ty };
  const clear = (a, b) => {
    const n = Math.ceil(Math.hypot(b.x - a.x, b.y - a.y) * 4);
    for (let i = 1; i < n; i++) {
      const x = a.x + (b.x - a.x) * i / n, y = a.y + (b.y - a.y) * i / n, k = Math.floor(y) * W + Math.floor(x);
      if (blocked[k] || cost(k) >= FOREIGN) return false;
      // keep a little clearance from furniture when cutting corners
      for (const [dx, dy] of [[0.3, 0], [-0.3, 0], [0, 0.3], [0, -0.3]]) { const kk = Math.floor(y + dy) * W + Math.floor(x + dx); if (blocked[kk]) return false; }
    }
    return true;
  };
  const out = [pts[0]];
  let i = 0;
  while (i < pts.length - 1) {
    let j = pts.length - 1;
    while (j > i + 1 && !clear(pts[i], pts[j])) j--;
    out.push(pts[j]); i = j;
  }
  return out.slice(1);
}

function astar(W, H, blocked, s, t, maxExpand, cost) {
  const tx = t % W, ty = Math.floor(t / W);
  const h = k => Math.abs((k % W) - tx) + Math.abs(Math.floor(k / W) - ty);
  const g = new Float64Array(W * H).fill(Infinity), prev = new Int32Array(W * H).fill(-1);
  const open = new Heap(); g[s] = 0; open.push({ k: s, f: h(s) });
  let n = 0;
  while (open.size && n++ < maxExpand) {
    const { k } = open.pop();
    if (k === t) { const out = []; for (let c = t; c !== -1; c = prev[c]) out.push(c); return out.reverse(); }
    const i = k % W, j = Math.floor(k / W);
    for (const [a, b] of [[i + 1, j], [i - 1, j], [i, j + 1], [i, j - 1]]) {
      if (a < 0 || b < 0 || a >= W || b >= H) continue;
      const kk = b * W + a;
      if (blocked[kk] && kk !== t && kk !== s) continue;
      const ng = g[k] + cost(kk);
      if (ng < g[kk]) { g[kk] = ng; prev[kk] = k; open.push({ k: kk, f: ng + h(kk) }); }
    }
  }
  return null;
}
