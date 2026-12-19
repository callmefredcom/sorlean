// "procedural-office": original artwork drawn in code (CC0, no external assets).
// Asset names in the map JSON resolve here. A gallery pack can later replace any of them.
import { shade } from './iso.js';

const FLOOR = {
  carpet: ['#56736b', '#62807a'], rug: ['#9c4434', '#c35a44', '#b44f3c'],
  meeting: ['#4f6a88', '#587493'], parquet: ['#b07c4b'], mat: ['#3b3533'],
  // playground materials
  tiles: ['#e3e1d8'], concrete: ['#8e8f93'], wood: ['#c9a06a'], lino: ['#d9e4e7'], gravel: ['#a39a8c'],
  grass: ['#6f9a5a'], slate: ['#4e5560'], terracotta: ['#b8653f'], lounge: ['#7a5c8a', '#8a6c9a'],
};
// A world may give its own wall and floor colours; these are the original office.
const DEFAULT_PALETTE = { frame: '#9c6f44', frameL: '#6a4c34', frameR: '#4f392a', floorA: '#c48f59', floorB: '#cd9962',
  floorC: '#c5915c', wallBack: '#efe5d1', wallLeft: '#bfae92', wallLeftFace: '#e2d5bc', skirtBack: '#a99579',
  skirtLeft: '#9d8a70', capBack: '#e2d6bf', capLeft: '#d6c8ae', post: '#7c6753' };

export function drawRoom(r, map) {
  const { W, H } = r.v, wh = map.wall_height ?? 56, P = { ...DEFAULT_PALETTE, ...(map.palette || {}) };
  r.box(0, 0, W, H, 8, -8, { t: P.frame, l: P.frameL, r: P.frameR });
  for (let i = 0; i < W; i++) for (let j = 0; j < H; j++) {
    const v = (i * 7 + j * 13) % 6;
    r.floor(i + 0.04, j + 0.04, i + 0.96, j + 0.96, v === 0 ? P.floorA : (i + j) % 2 ? P.floorB : P.floorC);
  }
  for (const f of map.floors || []) {
    const cols = FLOOR[f.style] || ['#777'];
    cols.forEach((c, k) => { const inset = k * 0.15; r.floor(f.x1 + inset, f.y1 + inset, f.x2 - inset, f.y2 - inset, c); });
    if (f.style === 'carpet') for (let x = Math.ceil(f.x1); x < f.x2; x++) r.floor(x, f.y1 + 0.1, x + 0.04, f.y2 - 0.1, '#5a776f');
    if (f.style === 'tiles' || f.style === 'lino') {
      const alt = f.style === 'tiles' ? '#cfcdc3' : '#c9d7db';
      for (let x = Math.floor(f.x1); x < f.x2; x++) for (let y = Math.floor(f.y1); y < f.y2; y++) if ((x + y) % 2) r.floor(Math.max(f.x1, x), Math.max(f.y1, y), Math.min(f.x2, x + 1), Math.min(f.y2, y + 1), alt);
    }
    if (f.style === 'wood') for (let y = Math.ceil(f.y1); y < f.y2; y++) r.floor(f.x1 + 0.1, y, f.x2 - 0.1, y + 0.04, '#a9823f');
    if (f.style === 'concrete') for (let x = Math.ceil(f.x1); x < f.x2; x += 2) r.floor(x, f.y1 + 0.1, x + 0.05, f.y2 - 0.1, '#7c7d81');
    if (f.style === 'gravel') for (let x = f.x1 + 0.3; x < f.x2 - 0.2; x += 0.55) for (let y = f.y1 + 0.3; y < f.y2 - 0.2; y += 0.6) r.floor(x, y, x + 0.12, y + 0.12, (x * 7 + y * 3) % 2 < 1 ? '#8e857a' : '#bcb3a4');
    if (f.style === 'grass') for (let x = f.x1 + 0.2; x < f.x2 - 0.2; x += 0.7) for (let y = f.y1 + 0.2; y < f.y2 - 0.2; y += 0.8) r.floor(x, y, x + 0.1, y + 0.2, '#5d8a4a');
  }
  r.box(-0.35, -0.35, 0.35, 0.35, wh, 0, { t: P.post, l: '#c4b195', r: '#b5a286' });
  r.box(-0.35, 0, 0.35, H, wh, 0, { t: P.post, l: P.wallLeft, r: P.wallLeftFace });
  r.box(0, -0.35, W, 0.35, wh, 0, { t: P.post, l: P.wallBack, r: P.wallLeft });
  r.backWall(0, W, 0, 3, P.skirtBack); r.leftWall(0, H, 0, 3, P.skirtLeft);
  r.backWall(0, W, wh - 4, wh, P.capBack); r.leftWall(0, H, wh - 4, wh, P.capLeft);
  for (const d of map.decor || []) {
    const q = d.wall === 'left' ? r.leftWall.bind(r) : r.backWall.bind(r), a = d.from, b = d.to;
    if (d.asset === 'window') {
      q(a - 0.08, b + 0.08, 13, 45, '#6d5843'); q(a, b, 30, 43, '#bfe6f6'); q(a, b, 15, 30, '#93cfea');
      for (let k = 0; k < 4; k++) { const s = a + (b - a) * k / 4 + 0.04, w = (b - a) / 4 - 0.08; q(s, s + w, 15, 19 + (k * 7) % 10, '#76a9c8'); }
      q((a + b) / 2 - 0.04, (a + b) / 2 + 0.04, 15, 43, '#6d5843'); q(a - 0.14, b + 0.14, 11, 14, '#f5eddc');
    } else if (d.asset === 'poster') {
      q(a, b, 15, 43, '#2b2e36'); q(a + 0.12, b - 0.12, 16.5, 41.5, '#ff7a59'); q(a + 0.35, b - 0.35, 22, 35, '#ffe9df'); q(a + 0.5, b - 0.5, 25, 31, '#c95638');
    } else if (d.asset === 'entrance_door') {
      q(a, b, 0, 38, '#6d5843'); q(a + 0.15, b - 0.15, 0, 36, '#2a2d34'); q(a + 0.15, b - 0.15, 0, 9, '#363b45'); q(a + 0.45, b - 0.45, 40, 45, '#3aa37a');
    } else if (d.asset === 'board') {
      q(a, b, 17, 47, '#6b4a2e'); q(a + 0.12, b - 0.12, 18.5, 45.5, '#cf9f6a'); q(a + 0.12, b - 0.12, 40.5, 45.5, '#2f3a36');
    } else if (d.asset === 'client_door') {
      q(a, b, 0, 38, '#36574a'); q(a + 0.1, b - 0.1, 40, 46, '#f4f1ea'); q(a + 0.3, b - 0.3, 42, 44, '#3aa37a');
    } else if (d.asset === 'menu_board') {
      q(a, b, 18, 46, '#5a3b25'); q(a + 0.1, b - 0.1, 19.5, 44.5, '#20231f');
      for (let k = 0; k < 5; k++) q(a + 0.3, b - 0.3 - (k % 2) * 0.5, 40 - k * 4, 41 - k * 4, k % 2 ? '#f2e2a6' : '#f8f6ec');
    } else if (d.asset === 'wall_shelf') {
      for (const z of [26, 36]) { q(a, b, z, z + 1.5, '#6d5843'); for (let k = 0; k < 5; k++) { const s = a + 0.15 + (b - a - 0.3) * k / 5; q(s, s + 0.16, z + 1.5, z + 7 + (k * 3) % 5, ['#4e7a58', '#b0442c', '#d9b24c', '#5f7f9c', '#9a5c8a'][k]); } }
    } else if (d.asset === 'notice_board') {
      q(a, b, 18, 44, '#6d5843'); q(a + 0.08, b - 0.08, 19, 43, '#c9a06a');
      for (let k = 0; k < 4; k++) q(a + 0.25 + (k % 2) * 0.9, a + 0.95 + (k % 2) * 0.9, 24 + Math.floor(k / 2) * 9, 31 + Math.floor(k / 2) * 9, k % 3 ? '#f8f6ec' : '#bde0fe');
    } else if (d.asset === 'roller_door') {
      q(a, b, 0, 44, '#6d6f74'); for (let z = 2; z < 42; z += 5) q(a + 0.05, b - 0.05, z, z + 3, '#8a8d93'); q(a + 0.1, b - 0.1, 44, 46, '#f2b84b');
    } else if (d.asset === 'mirror') {
      q(a, b, 16, 44, '#c9a06a'); q(a + 0.08, b - 0.08, 17, 43, '#dbeef5'); q(a + 0.15, a + 0.35, 20, 40, '#f3fbff');
    } else if (d.asset === 'plans_board') {
      q(a, b, 18, 46, '#4a4e58'); q(a + 0.1, b - 0.1, 19.5, 44.5, '#2f5e9e'); for (let k = 0; k < 4; k++) q(a + 0.3, b - 0.3, 24 + k * 5, 25 + k * 5, '#bde0fe'); q(a + 0.3, a + 0.4, 24, 40, '#bde0fe');
    } else if (d.asset === 'screen_wall') {
      q(a, b, 18, 46, '#1a1c22'); q(a + 0.08, b - 0.08, 19.5, 44.5, '#101218'); for (let k = 0; k < 3; k++) q(a + 0.3, a + 1.3 + (k % 2) * 0.6, 26 + k * 5, 28 + k * 5, k === 1 ? '#6fe3b9' : '#9dbcff');
    }
  }
}

// Wall items that change: door panels. Cards and paper are entity roles, drawn by the scene.
export function drawWallDynamic(r, map, doorsOpenUntil, t) {
  for (const d of map.decor || []) {
    if (d.asset !== 'client_door') continue;
    const a = d.from, b = d.to, open = t < (doorsOpenUntil.get(d.opens_on) || 0);
    r.backWall(a + 0.15, b - 0.15, 0, 36, open ? '#18201d' : '#4f9a78');
    if (!open) { r.backWall(a + 0.4, b - 0.4, 21, 32, '#c3ead9'); r.backWall(b - 0.35, b - 0.27, 15, 18, '#f2b84b'); }
    else r.backWall(a + 0.15, b - 0.15, 0, 4, '#2f4a3f');
  }
}

const desk = (r, x, y, front, on) => {
  r.box(x + 0.04, y + 0.05, 0.1, 0.7, 8, 0, '#9aa0a8'); r.box(x + 1.46, y + 0.05, 0.1, 0.7, 8, 0, '#9aa0a8');
  r.box(x + 0.1, y + 0.1, 1.4, 0.08, 6, 2, '#8a9099');
  r.box(x, y, 1.6, 0.8, 2, 8, { t: '#f4f2ec', l: '#d6d2c7', r: '#bab5aa' });
  if (front) { r.box(x + 0.5, y + 0.12, 0.62, 0.1, 9, 10, { t: '#3a3d45', l: on ? '#80f0c9' : '#2c3038', r: '#25282e' }); r.box(x + 0.55, y + 0.48, 0.52, 0.18, 1, 10, '#d9dce2'); }
  else r.box(x + 0.5, y + 0.55, 0.62, 0.1, 9, 10, { t: '#3a3d45', l: '#4a4e58', r: '#2a2d33' });
  r.box(x + 1.25, y + 0.3, 0.14, 0.14, 3, 10, '#ff7a59');
};

// Each drawer gets the object and a context { live, metrics }; returns nothing.
const ASSETS = {
  sofa_back: (r, o) => { const { x, y } = o; r.box(x, y, 3, 0.25, 14, 0, '#2a6c73'); r.box(x, y, 0.2, 0.9, 9, 0, '#2a6c73'); r.box(x + 0.2, y + 0.25, 2.6, 0.65, 5, 0, '#318891'); for (let i = 0; i < 3; i++) r.box(x + 0.25 + i * 0.86, y + 0.27, 0.8, 0.6, 2, 5, '#3fa2ac'); r.box(x + 2.8, y, 0.2, 0.9, 9, 0, '#2a6c73'); },
  sofa_side: (r, o) => { const { x, y } = o; r.box(x, y, 0.25, 2.4, 14, 0, '#2a6c73'); r.box(x, y, 0.9, 0.2, 9, 0, '#2a6c73'); r.box(x + 0.25, y + 0.2, 0.65, 2, 5, 0, '#318891'); for (let i = 0; i < 2; i++) r.box(x + 0.27, y + 0.25 + i * 0.98, 0.6, 0.92, 2, 5, '#3fa2ac'); r.box(x, y + 2.2, 0.9, 0.2, 9, 0, '#2a6c73'); },
  coffee_table: (r, o) => { const { x, y } = o; r.box(x + 0.18, y + 0.18, 0.84, 0.84, 4, 0, '#5e3f2c'); r.box(x, y, 1.2, 1.2, 1, 4, '#8a5a3c'); r.box(x + 0.25, y + 0.2, 0.42, 0.32, 1, 5, '#f2b84b'); r.box(x + 0.75, y + 0.65, 0.2, 0.2, 2, 5, '#ffffff'); },
  water_cooler: (r, o) => { const { x, y } = o; r.box(x, y, 0.5, 0.5, 14, 0, '#dfe3e8'); r.box(x + 0.1, y + 0.1, 0.3, 0.3, 9, 14, '#8fd0f2'); },
  plant: (r, o) => { const { x, y } = o; r.box(x, y, 0.42, 0.42, 6, 0, '#c26a4b'); r.box(x - 0.06, y - 0.06, 0.54, 0.54, 7, 6, '#3d8a52'); r.box(x + 0.04, y + 0.04, 0.34, 0.34, 6, 13, '#55a866'); r.box(x + 0.12, y + 0.12, 0.18, 0.18, 4, 19, '#6cc07a'); },
  desk_back: (r, o, c) => desk(r, o.x, o.y, false, c.live),
  desk_front: (r, o, c) => desk(r, o.x, o.y, true, c.live),
  chair_north: (r, o) => { r.box(o.x, o.y, 0.44, 0.44, 5, 0, '#2f333c'); r.box(o.x, o.y - 0.04, 0.44, 0.08, 9, 5, '#2f333c'); },
  chair_south: (r, o) => r.box(o.x, o.y, 0.44, 0.44, 5, 0, '#2f333c'),
  chair_south_back: (r, o) => r.box(o.x, o.y + 0.38, 0.44, 0.08, 9, 5, '#2f333c'),
  tall_chair: (r, o) => r.box(o.x, o.y, 0.4, 0.35, 10, 0, '#2f333c'),
  printer: (r, o) => { const { x, y } = o; r.box(x, y, 0.7, 0.6, 9, 0, '#c9cdd4'); r.box(x + 0.05, y + 0.05, 0.6, 0.5, 2, 9, '#3d4048'); r.box(x + 0.15, y + 0.1, 0.35, 0.25, 1, 11, '#ffffff'); },
  reception_desk: (r, o) => { const { x, y } = o; r.box(x, y, 2.2, 0.8, 12, 0, { t: '#2f3a36', l: '#ff7a59', r: '#d9603f' }); r.box(x - 0.05, y - 0.05, 2.3, 0.9, 2, 12, '#f3efe6'); r.box(x + 0.7, y + 0.05, 0.6, 0.1, 8, 14, '#3a3d45'); r.box(x + 1.8, y + 0.3, 0.15, 0.15, 2, 14, '#f2b84b'); },
  glass: (r, o) => { const [w, d] = o.footprint; r.box(o.x, o.y, w, d, 2, 0, '#7f8b98'); r.box(o.x, o.y, w, d, 40, 2, { t: 'rgba(215,240,255,.75)', l: 'rgba(175,222,245,.32)', r: 'rgba(150,205,235,.32)' }); r.box(o.x, o.y, w, d, 2, 42, '#8d99a6'); },
  meeting_table: (r, o) => { const { x, y } = o; r.box(x + 0.65, y + 0.65, 0.3, 0.3, 8, 0, '#4a3b30'); r.box(x, y, 1.6, 1.6, 2, 8, '#8a5a3c'); r.box(x + 0.3, y + 0.3, 0.35, 0.25, 1, 10, '#ffffff'); },
  finance_desk: (r, o) => { const { x, y } = o; r.box(x + 0.04, y + 0.05, 0.1, 0.7, 8, 0, '#9aa0a8'); r.box(x + 1.66, y + 0.05, 0.1, 0.7, 8, 0, '#9aa0a8'); r.box(x, y, 1.8, 0.8, 2, 8, { t: '#f4f2ec', l: '#d6d2c7', r: '#bab5aa' }); r.box(x + 0.6, y + 0.55, 0.62, 0.1, 9, 10, { t: '#3a3d45', l: '#4a4e58', r: '#2a2d33' }); },
  safe: (r, o) => { const { x, y } = o, P = r.v.P; r.box(x, y, 0.8, 0.8, 16, 0, { t: '#5d6574', l: '#707a89', r: '#4a515d' }); r.poly([P(x + 0.2, y + 0.8, 5), P(x + 0.6, y + 0.8, 5), P(x + 0.6, y + 0.8, 11), P(x + 0.2, y + 0.8, 11)], '#cfd5de'); },
  cabinet: (r, o) => { r.box(o.x, o.y, 0.5, 0.7, 18, 0, '#8f98a5'); r.box(o.x, o.y + 0.7, 0.5, 0.01, 1, 12, '#5d6574'); r.box(o.x, o.y + 0.7, 0.5, 0.01, 1, 6, '#5d6574'); },
  coin_pile: (r, o, c) => {
    const v = c.metrics[o.metric]?.value, n = v == null ? 0 : Math.min(10, Math.floor(Number(v) / (o.per_stack || 100000)));
    for (let i = 0; i < n; i++) { const sx = o.x + (i % 5) * 0.22, sy = o.y + Math.floor(i / 5) * 0.25, h = 3 + ((i * 3) % 4); r.box(sx, sy, 0.16, 0.16, h, 0, '#e9b23c'); r.box(sx, sy, 0.16, 0.16, 1, h, '#ffd56b'); }
  },
  chair_east: (r, o) => { r.box(o.x, o.y, 0.44, 0.44, 5, 0, '#2f333c'); r.box(o.x + 0.36, o.y, 0.08, 0.44, 9, 5, '#2f333c'); },
  chair_west: (r, o) => { r.box(o.x, o.y, 0.44, 0.44, 5, 0, '#2f333c'); r.box(o.x, o.y, 0.08, 0.44, 9, 5, '#2f333c'); },
  dining_table: (r, o) => { const { x, y } = o; r.box(x + 0.4, y + 0.4, 0.2, 0.2, 8, 0, '#4a3b30'); r.box(x, y, 1, 1, 2, 8, { t: '#f4f2ec', l: '#d6d2c7', r: '#bab5aa' }); r.box(x + 0.25, y + 0.25, 0.5, 0.5, 1, 10, '#b0442c'); r.box(x + 0.42, y + 0.42, 0.16, 0.16, 4, 11, '#f2b84b'); },
  plates: (r, o) => { const { x, y } = o; for (let i = 0; i < 4; i++) r.box(x + 0.05 + (i % 2) * 0.4, y + 0.05 + Math.floor(i / 2) * 0.3, 0.3, 0.25, 1, 12 + (i % 2), '#ffffff'); r.box(x + 0.1, y + 0.1, 0.2, 0.15, 1, 14, '#e76f51'); },
  stool: (r, o) => { r.box(o.x + 0.08, o.y + 0.08, 0.2, 0.2, 9, 0, '#4a4e58'); r.box(o.x, o.y, 0.36, 0.36, 2, 9, '#a85c50'); },
  yoga_mat: (r, o) => { const { x, y } = o, col = ['#7a9a8a', '#b56b6b', '#6b7fb5', '#c9a84c'][Math.round(x * 3 + y * 7) % 4]; r.box(x, y, 1.8, 0.7, 1, 0, { t: col, l: shade(col, 0.8), r: shade(col, 0.7) }); r.box(x + 1.5, y + 0.05, 0.25, 0.6, 4, 1, { t: shade(col, 1.1), l: shade(col, 0.8), r: shade(col, 0.7) }); },
  locker: (r, o) => { const { x, y } = o; r.box(x, y, 0.6, 0.5, 26, 0, { t: '#5f8a8a', l: '#4a6f6f', r: '#3f5f5f' }); r.box(x, y + 0.5, 0.6, 0.01, 1, 13, '#2f4a4a'); r.box(x + 0.45, y + 0.5, 0.06, 0.01, 3, 18, '#f2b84b'); r.box(x + 0.45, y + 0.5, 0.06, 0.01, 3, 6, '#f2b84b'); },
  espresso: (r, o) => { const { x, y } = o; r.box(x, y, 0.9, 0.6, 12, 0, { t: '#dfe3e8', l: '#9aa0a8', r: '#858b94' }); r.box(x + 0.1, y + 0.1, 0.7, 0.3, 6, 12, { t: '#c9cdd4', l: '#6d6f74', r: '#55575c' }); r.box(x + 0.2, y + 0.6, 0.12, 0.01, 4, 7, '#2a2d34'); r.box(x + 0.55, y + 0.6, 0.12, 0.01, 4, 7, '#2a2d34'); r.box(x + 0.3, y + 0.45, 0.25, 0.12, 3, 12, '#f2b84b'); },
  display_case: (r, o) => { const { x, y } = o; r.box(x, y, 1.6, 0.6, 9, 0, { t: '#f4f2ec', l: '#d6d2c7', r: '#bab5aa' }); r.box(x + 0.05, y + 0.05, 1.5, 0.5, 8, 9, { t: 'rgba(215,240,255,.75)', l: 'rgba(175,222,245,.35)', r: 'rgba(150,205,235,.35)' }); for (let i = 0; i < 4; i++) r.box(x + 0.15 + i * 0.37, y + 0.2, 0.25, 0.22, 3, 9, ['#c08457', '#e9c46a', '#8a5a3c', '#e76f51'][i]); },
  car_lift: (r, o) => { const { x, y } = o, col = ['#b0442c', '#4f7d9a', '#e9c46a', '#5c7a52'][Math.round(x * 2 + y * 5) % 4]; r.box(x, y + 0.5, 0.25, 0.4, 20, 0, '#f2b84b'); r.box(x + 2.35, y + 0.5, 0.25, 0.4, 20, 0, '#f2b84b'); r.box(x + 0.3, y + 0.2, 2.0, 1.0, 2, 10, '#4a4e58'); r.box(x + 0.4, y + 0.3, 1.8, 0.8, 8, 12, { t: col, l: shade(col, 0.75), r: shade(col, 0.6) }); r.box(x + 0.9, y + 0.35, 0.8, 0.7, 6, 20, { t: shade(col, 1.1), l: '#bfe6f6', r: '#93cfea' }); for (const [dx, dy] of [[0.5, 0.25], [1.8, 0.25], [0.5, 1.0], [1.8, 1.0]]) r.box(x + dx, y + dy, 0.3, 0.12, 4, 10, '#2a2d34'); },
  tool_chest: (r, o) => { const { x, y } = o; r.box(x, y, 0.8, 0.5, 16, 0, { t: '#b0442c', l: '#8a3322', r: '#6f2a1c' }); for (let z = 3; z < 15; z += 4) r.box(x, y + 0.5, 0.8, 0.01, 1, z, '#f2b84b'); },
  tyre_rack: (r, o) => { const { x, y } = o; r.box(x, y, 1.4, 0.5, 24, 0, { t: '#7f8794', l: '#5a616c', r: '#4a515d' }); for (let i = 0; i < 2; i++) { r.box(x, y, 1.4, 0.5, 1, 8 + i * 10, '#b8bec8'); for (let k = 0; k < 3; k++) r.box(x + 0.1 + k * 0.45, y + 0.05, 0.35, 0.4, 7, 9 + i * 10, { t: '#2a2d34', l: '#1a1c22', r: '#15171c' }); } },
  // ---- playground furniture (procedural, same style as the originals)
  crate: (r, o) => { const { x, y } = o; r.box(x, y, 0.8, 0.8, 11, 0, { t: '#d2a86b', l: '#a67c45', r: '#8d6838' }); r.box(x + 0.05, y + 0.05, 0.7, 0.04, 1, 11, '#7a5a30'); r.box(x + 0.05, y + 0.4, 0.7, 0.04, 1, 11, '#7a5a30'); },
  pallet: (r, o) => { const { x, y } = o; r.box(x, y, 1.2, 1.0, 3, 0, '#b08a56'); r.box(x + 0.1, y + 0.1, 0.5, 0.5, 9, 3, { t: '#d2a86b', l: '#a67c45', r: '#8d6838' }); r.box(x + 0.62, y + 0.35, 0.5, 0.5, 7, 3, { t: '#d2a86b', l: '#a67c45', r: '#8d6838' }); },
  shelf: (r, o) => { const { x, y } = o; r.box(x, y, 1.2, 0.5, 24, 0, { t: '#8f98a5', l: '#6a727e', r: '#5d6574' }); for (let i = 0; i < 3; i++) { r.box(x, y, 1.2, 0.5, 1, 7 + i * 7, '#c9cdd4'); r.box(x + 0.1 + (i % 2) * 0.3, y + 0.05, 0.35, 0.3, 4, 8 + i * 7, ['#e76f51', '#2a9d8f', '#e9c46a'][i]); } },
  rack: (r, o) => { const { x, y } = o; r.box(x, y, 1.4, 0.6, 30, 0, { t: '#7f8794', l: '#5a616c', r: '#4a515d' }); for (let i = 0; i < 3; i++) { r.box(x, y, 1.4, 0.6, 1, 8 + i * 8, '#b8bec8'); r.box(x + 0.1, y + 0.05, 0.5, 0.45, 5, 9 + i * 8, { t: '#d2a86b', l: '#a67c45', r: '#8d6838' }); r.box(x + 0.75, y + 0.05, 0.5, 0.45, 4, 9 + i * 8, { t: '#c9cdd4', l: '#9aa0a8', r: '#858b94' }); } },
  server: (r, o) => { const { x, y } = o; r.box(x, y, 0.6, 0.6, 28, 0, { t: '#3b4a60', l: '#2c3748', r: '#22293a' }); for (let i = 0; i < 5; i++) r.box(x + 0.05, y + 0.5, 0.08, 0.08, 1, 4 + i * 5, i % 2 ? '#6fe3b9' : '#9dbcff'); },
  counter: (r, o) => { const { x, y } = o; r.box(x, y, 2.2, 0.7, 12, 0, { t: '#2f3a36', l: '#c9a84c', r: '#a8893a' }); r.box(x - 0.05, y - 0.05, 2.3, 0.8, 2, 12, '#f3efe6'); r.box(x + 1.7, y + 0.2, 0.3, 0.2, 3, 14, '#3a3d45'); },
  screen: (r, o) => { const { x, y } = o; r.box(x + 0.6, y + 0.1, 0.2, 0.1, 14, 0, '#4a4e58'); r.box(x, y, 1.4, 0.3, 10, 14, { t: '#2a2d34', l: '#1a1c22', r: '#15171c' }); r.box(x + 0.08, y + 0.3, 1.24, 0.01, 8, 15, '#6fe3b9'); },
  whiteboard: (r, o) => { const { x, y } = o; r.box(x, y, 1.4, 0.3, 20, 0, { t: '#9aa0a8', l: '#f4f2ec', r: '#d6d2c7' }); r.box(x + 0.15, y + 0.3, 0.5, 0.01, 4, 10, '#ff7a59'); r.box(x + 0.75, y + 0.3, 0.4, 0.01, 4, 7, '#2a9d8f'); },
  table_small: (r, o) => { const { x, y } = o; r.box(x + 0.4, y + 0.4, 0.2, 0.2, 8, 0, '#4a3b30'); r.box(x, y, 1, 1, 2, 8, '#8a5a3c'); },
  bench: (r, o) => { const { x, y } = o; r.box(x, y, 1.6, 0.6, 5, 0, '#5e3f2c'); r.box(x, y, 1.6, 0.6, 2, 5, '#8a5a3c'); },
  treatment_table: (r, o) => { const { x, y } = o; r.box(x + 0.2, y + 0.2, 1.4, 0.5, 7, 0, '#9aa0a8'); r.box(x, y, 1.8, 0.9, 3, 7, { t: '#f4f2ec', l: '#d6d2c7', r: '#bab5aa' }); r.box(x + 0.1, y + 0.15, 0.5, 0.6, 2, 10, '#9dbcff'); },
  basin: (r, o) => { const { x, y } = o; r.box(x, y, 0.8, 0.6, 10, 0, { t: '#f4f2ec', l: '#d6d2c7', r: '#bab5aa' }); r.box(x + 0.15, y + 0.12, 0.5, 0.36, 1, 10, '#8fd0f2'); r.box(x + 0.35, y + 0.02, 0.1, 0.1, 5, 10, '#9aa0a8'); },
  stove: (r, o) => { const { x, y } = o; r.box(x, y, 1.4, 0.8, 11, 0, { t: '#c9cdd4', l: '#9aa0a8', r: '#858b94' }); for (let i = 0; i < 4; i++) r.box(x + 0.15 + (i % 2) * 0.65, y + 0.1 + Math.floor(i / 2) * 0.35, 0.4, 0.25, 1, 11, i === 1 ? '#ff7a59' : '#2a2d34'); },
  fridge: (r, o) => { const { x, y } = o; r.box(x, y, 0.8, 0.8, 24, 0, { t: '#dfe3e8', l: '#c9cdd4', r: '#aeb4bd' }); r.box(x, y + 0.8, 0.8, 0.01, 1, 12, '#8a9099'); r.box(x + 0.65, y + 0.8, 0.05, 0.01, 6, 14, '#4a4e58'); },
  till: (r, o) => { const { x, y } = o; r.box(x, y, 0.9, 0.6, 12, 0, { t: '#2f3a36', l: '#c9a84c', r: '#a8893a' }); r.box(x + 0.5, y + 0.1, 0.3, 0.3, 6, 12, '#3a3d45'); r.box(x + 0.55, y + 0.12, 0.2, 0.2, 1, 18, '#6fe3b9'); },
  mirror_station: (r, o) => { const { x, y } = o; r.box(x, y, 1.2, 0.6, 10, 0, { t: '#f4f2ec', l: '#d6d2c7', r: '#bab5aa' }); r.box(x + 0.2, y + 0.02, 0.8, 0.08, 22, 10, { t: '#9aa0a8', l: '#bfe6f6', r: '#93cfea' }); r.box(x + 0.05, y + 0.3, 0.2, 0.2, 3, 10, '#e76f51'); },
  van: (r, o) => { const { x, y } = o; r.box(x, y, 2.2, 1.2, 16, 0, { t: '#f4f2ec', l: '#dfe3e8', r: '#c9cdd4' }); r.box(x + 1.7, y, 0.5, 1.2, 12, 0, { t: '#dfe3e8', l: '#2a2d34', r: '#9aa0a8' }); r.box(x + 0.2, y + 1.2, 0.3, 0.01, 4, 0, '#2a2d34'); r.box(x + 1.7, y + 1.2, 0.3, 0.01, 4, 0, '#2a2d34'); },
};

export function objectDrawer(o) {
  const f = ASSETS[o.asset];
  if (!f) return (r) => { const [w, d] = o.footprint || [1, 1]; r.box(o.x, o.y, w, d, 6, 0, '#ff00ff'); }; // visible placeholder
  return (r, ctx) => f(r, o, ctx);
}

// Depth key for an object: the centre of its footprint. Chairs facing the viewer get their
// backrest drawn after the person sitting on them.
export function objectKey(o) {
  const [w, d] = o.footprint || [1, 1];
  const k = o.x + w / 2 + o.y + d / 2;
  return o.asset.startsWith('chair') ? k - 0.05 : k;
}

export function extraLayers(o) {
  if (o.asset === 'chair_south') return [{ k: objectKey(o) + 0.4, d: (r) => ASSETS.chair_south_back(r, o) }];
  return [];
}

// ---------------------------------------------------------------- sprites
const SKIN = ['#f2c9a0', '#dda577', '#b0724a', '#7d4b2f', '#f6d9bd'];
const HAIR = ['#2b1d14', '#5a3a22', '#c48a3a', '#1a1a1a', '#8f8f8f', '#a33f2a', '#e2c27a'];
const SHIRT = ['#e76f51', '#2a9d8f', '#e9c46a', '#8ab17d', '#7b6f8a', '#f4a261', '#4f7d9a', '#c08497', '#d4a373'];
const PANTS = ['#3b4256', '#2d2d33', '#5a4a3a', '#40506a'];
const STYLE = { consultant: { shirt: '#34507a', pants: '#2d2d33', lanyard: true }, reception: { shirt: '#2a9d8f' },
  finance: { shirt: '#7b6f8a' }, suit: { shirt: '#3b3b44', pants: '#2d2d33', tie: true },
  // playground staff
  chef: { shirt: '#f4f4f4', pants: '#2d2d33' }, waiter: { shirt: '#1f1f24', pants: '#1f1f24' }, nurse: { shirt: '#4fb3a6', pants: '#2f6f8a' },
  doctor: { shirt: '#f4f4f4', pants: '#40506a' }, developer: { shirt: '#4a4a7a', pants: '#2d2d33', lanyard: true }, warehouse: { shirt: '#ff8c2a', pants: '#3b4256' },
  builder: { shirt: '#ffd21f', pants: '#3b4256' }, stylist: { shirt: '#c08497', pants: '#1f1f24' }, agent: { shirt: '#3b3b44', pants: '#2d2d33', tie: true },
  accountant: { shirt: '#7b6f8a', pants: '#2d2d33', tie: true }, shopkeeper: { shirt: '#8ab17d', pants: '#5a4a3a' },
  instructor: { shirt: '#7a9a8a', pants: '#2d2d33' }, barista: { shirt: '#6b4a2b', pants: '#2d2d33' }, mechanic: { shirt: '#2f5d8a', pants: '#2f5d8a' } };

export function hash(s) { let h = 2166136261; for (const ch of String(s)) h = Math.imul(h ^ ch.charCodeAt(0), 16777619); return h >>> 0; }

export function looks(id, style) {
  const h = hash(id), s = STYLE[style] || {};
  return { skin: SKIN[h % 5], hair: HAIR[(h >>> 3) % 7], shirt: s.shirt || SHIRT[(h >>> 6) % 9],
    pants: s.pants || PANTS[(h >>> 9) % 4], lanyard: !!s.lanyard, tie: !!s.tie };
}

export function drawIcon(r, kind, x, y, t) {
  if (!kind) return;
  y -= Math.floor(t / 450) % 2;
  const bg = '#20232a';
  r.px(x - 4, y - 1, 9, 9, bg); r.px(x - 3, y - 2, 7, 1, bg); r.px(x - 3, y + 8, 7, 1, bg); r.px(x, y + 9, 1, 1, bg);
  if (kind === 'doc') { r.px(x - 2, y + 1, 5, 6, '#ffffff'); r.px(x - 1, y + 3, 3, 1, '#9aa3ad'); r.px(x - 1, y + 5, 3, 1, '#9aa3ad'); }
  else if (kind === 'cal') { r.px(x - 2, y + 1, 5, 6, '#ffffff'); r.px(x - 2, y + 1, 5, 2, '#ff6b78'); r.px(x, y + 4, 1, 1, '#2a2d34'); }
  else if (kind === 'talk') { r.px(x - 2, y + 2, 5, 3, '#6fe3b9'); r.px(x - 1, y + 5, 1, 1, '#6fe3b9'); }
  else if (kind === 'star') { r.px(x, y + 1, 1, 6, '#f2b84b'); r.px(x - 2, y + 3, 5, 2, '#f2b84b'); r.px(x - 1, y + 2, 3, 4, '#f2b84b'); }
  else if (kind === 'plate') { r.px(x - 3, y + 2, 7, 4, '#ffffff'); r.px(x - 2, y + 3, 5, 2, '#e76f51'); r.px(x - 1, y + 1, 3, 1, '#9aa3ad'); }
  else if (kind === 'coin') { r.px(x - 2, y + 1, 5, 5, '#f2b84b'); r.px(x - 1, y + 2, 3, 3, '#ffd56b'); }
  else if (kind === 'bag') { r.px(x - 2, y + 2, 5, 5, '#b08a56'); r.px(x - 1, y + 1, 3, 1, '#6e5437'); }
  else if (kind === 'cup') { r.px(x - 2, y + 2, 4, 4, '#ffffff'); r.px(x + 2, y + 3, 1, 2, '#ffffff'); r.px(x - 1, y + 1, 2, 1, '#6e5437'); }
  else if (kind === 'box') { r.px(x - 3, y + 1, 7, 6, '#d2a86b'); r.px(x - 3, y + 3, 7, 1, '#8d6838'); }
  else if (kind === 'tool') { r.px(x - 1, y + 1, 1, 6, '#9aa0a8'); r.px(x - 3, y + 1, 5, 2, '#4a4e58'); }
  else if (kind === 'key') { r.px(x - 2, y + 2, 3, 3, '#f2b84b'); r.px(x + 1, y + 3, 3, 1, '#f2b84b'); r.px(x + 3, y + 4, 1, 1, '#f2b84b'); }
}

export function drawPerson(r, p, t, selected) {
  const q = r.v.P(p.x, p.y), x = Math.round(q.X), y = Math.round(q.Y), L = p.look;
  r.c.globalAlpha = Math.max(0, Math.min(1, p.alpha));
  if (selected) {
    const m = '#6fe3b9';
    r.px(x - 4, y - 3, 9, 1, m); r.px(x - 7, y - 2, 3, 1, m); r.px(x + 5, y - 2, 3, 1, m); r.px(x - 8, y - 1, 2, 1, m);
    r.px(x + 7, y - 1, 2, 1, m); r.px(x - 7, y, 3, 1, m); r.px(x + 5, y, 3, 1, m); r.px(x - 4, y + 1, 9, 1, m);
  }
  r.px(x - 4, y - 1, 9, 2, 'rgba(40,20,8,.28)'); r.px(x - 3, y - 2, 7, 1, 'rgba(40,20,8,.18)');
  const walking = p.path && p.path.length > 0, ph = walking ? Math.floor(p.walk * 9) % 2 : 0;
  const b = y - (walking ? ph : 0) + (p.seated ? 3 : 0);
  if (p.seated) r.px(x - 3, y - 4, 6, 2, L.pants);
  else {
    r.px(x - 3, y - 6, 2, ph ? 5 : 6, L.pants); r.px(x + 1, y - 6, 2, ph ? 6 : 5, L.pants);
    r.px(x - 3, y - (ph ? 2 : 1), 2, 1, '#2a2422'); r.px(x + 1, y - (ph ? 1 : 2), 2, 1, '#2a2422');
  }
  r.px(x - 4, b - 13, 8, 7, L.shirt); r.px(x + 3, b - 13, 1, 7, shade(L.shirt, 0.78)); r.px(x - 4, b - 13, 8, 1, shade(L.shirt, 1.12));
  const ty = p.busy > 0 ? Math.floor(t / 120) % 2 : 0;
  r.px(x - 5, b - 12, 1, 5, shade(L.shirt, 0.86)); r.px(x + 4, b - 12, 1, 5, shade(L.shirt, 0.72));
  r.px(x - 5, b - 7 - ty, 1, 1, L.skin); r.px(x + 4, b - 8 + ty, 1, 1, L.skin);
  if (L.lanyard) r.px(x, b - 12, 1, 4, '#ff7a59');
  if (L.tie) { r.px(x, b - 12, 1, 4, '#c0392b'); r.px(x + 5, b - 9, 3, 3, '#5a3d2b'); }
  r.px(x - 3, b - 19, 6, 6, L.skin);
  if (p.dir === 'up') r.px(x - 3, b - 20, 6, 6, L.hair);
  else {
    r.px(x - 3, b - 20, 6, 2, L.hair); r.px(x - 3, b - 18, 1, 2, L.hair); r.px(x + 2, b - 18, 1, 1, L.hair);
    const ex = walking ? (p.flip ? -1 : 1) : 0;
    r.px(x - 2 + ex, b - 16, 1, 1, '#2a1e1a'); r.px(x + 1 + ex, b - 16, 1, 1, '#2a1e1a');
  }
  drawIcon(r, p.carry || p.state?.icon, x, b - 30, t);
  r.c.globalAlpha = 1;
}

const CARD = ['#fff3b0', '#bde0fe', '#ffc8dd', '#caffbf', '#ffd6a5', '#d0bfff', '#a0e7e5', '#fdffb6'];
export function drawCard(r, e, t) {
  const x1 = e.x - 0.31, x2 = e.x + 0.31, z2 = e.z + 4, z1 = z2 - 8, fresh = t - (e.born || 0) < 650;
  r.c.globalAlpha = Math.max(0, Math.min(1, e.alpha));
  r.backWall(x1, x2, z1, z2, fresh ? '#ffffff' : CARD[hash(e.id) % 8]);
  r.backWall(x1 + 0.08, x2 - 0.1, z2 - 4, z2 - 3, 'rgba(40,30,20,.35)');
  r.backWall(x1 + 0.08, x2 - 0.22, z2 - 6, z2 - 5, 'rgba(40,30,20,.25)');
  r.backWall(e.x - 0.04, e.x + 0.04, z2 - 1, z2 + 1, '#d2463a');
  r.c.globalAlpha = 1;
}

export function drawPaperStack(r, at, n, overdue, t) {
  if (!n) return;
  r.box(at.x - 0.25, at.y - 0.15, 0.38, 0.3, Math.min(8, n) * 1.2, at.z - 2, '#ffffff');
  if (overdue && Math.floor(t / 400) % 2 === 0) {
    const q = r.v.P(at.x + 0.5, at.y, at.z + 28), x = Math.round(q.X), y = Math.round(q.Y);
    for (let k = 0; k < 7; k++) r.px(x - k, y + k, k * 2 + 1, 1, '#ff6b78');
    r.px(x, y + 2, 1, 3, '#ffffff'); r.px(x, y + 6, 1, 1, '#ffffff');
  }
}
