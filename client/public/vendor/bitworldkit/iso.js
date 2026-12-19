// 2:1 dimetric ("isometric") projection and a tiny pixel rasteriser.
// Native tiles are 32x16; the whole scene is drawn into a low-resolution buffer and scaled up
// with nearest-neighbour sampling, so edges stay crisp at any integer zoom.

export const TW = 32, TH = 16;

export function project(x, y, z = 0, w = TW, h = TH) {
  return { x: (x - y) * w / 2, y: (x + y) * h / 2 - z };
}

// Inverse of project() on the ground plane (z = 0). Remove camera offset and zoom first.
export function unproject(px, py, w = TW, h = TH) {
  return { x: px / w + py / h, y: py / h - px / w };
}

export function makeView(map) {
  const W = map.width, H = map.height, wall = map.wall_height ?? 56;
  const OX = H * TW / 2 + 16, OY = wall + 24;
  const BW = (W + H) * TW / 2 + 32, BH = OY + (W + H) * TH / 2 + 24;
  const P = (x, y, z = 0) => { const p = project(x, y, z); return { X: OX + p.x, Y: OY + p.y }; };
  return { W, H, OX, OY, BW, BH, P };
}

export function shade(hex, f) {
  const n = parseInt(hex.slice(1), 16), c = v => Math.max(0, Math.min(255, Math.round(v * f)));
  return '#' + ((1 << 24) | (c(n >> 16) << 16) | (c((n >> 8) & 255) << 8) | c(n & 255)).toString(16).slice(1);
}

export class Raster {
  constructor(ctx, view) { this.c = ctx; this.v = view; }

  // Scanline fill for convex polygons: no anti-aliasing, so no blended edge colours.
  poly(pts, col) {
    const c = this.c; c.fillStyle = col;
    let y0 = 1e9, y1 = -1e9;
    for (const p of pts) { if (p.Y < y0) y0 = p.Y; if (p.Y > y1) y1 = p.Y; }
    y0 = Math.floor(y0); y1 = Math.ceil(y1);
    const n = pts.length;
    for (let y = y0; y < y1; y++) {
      const yc = y + 0.5; let l = 1e9, r = -1e9;
      for (let i = 0; i < n; i++) {
        const a = pts[i], b = pts[(i + 1) % n];
        if ((a.Y <= yc && b.Y > yc) || (b.Y <= yc && a.Y > yc)) {
          const x = a.X + (yc - a.Y) * (b.X - a.X) / (b.Y - a.Y);
          if (x < l) l = x; if (x > r) r = x;
        }
      }
      if (r > l) { const L = Math.round(l), R = Math.round(r); if (R > L) c.fillRect(L, y, R - L, 1); }
    }
  }

  box(x, y, w, d, h, z, col) {
    const P = this.v.P;
    const t = typeof col === 'string' ? { t: col, l: shade(col, 0.84), r: shade(col, 0.68) } : col;
    this.poly([P(x, y + d, z), P(x + w, y + d, z), P(x + w, y + d, z + h), P(x, y + d, z + h)], t.l);
    this.poly([P(x + w, y, z), P(x + w, y + d, z), P(x + w, y + d, z + h), P(x + w, y, z + h)], t.r);
    this.poly([P(x, y, z + h), P(x + w, y, z + h), P(x + w, y + d, z + h), P(x, y + d, z + h)], t.t);
  }

  floor(x1, y1, x2, y2, col) { const P = this.v.P; this.poly([P(x1, y1), P(x2, y1), P(x2, y2), P(x1, y2)], col); }
  // A quad on the back wall (the y = 0 plane) and on the left wall (the x = 0 plane).
  backWall(x1, x2, z1, z2, col, y = 0) { const P = this.v.P; this.poly([P(x1, y, z1), P(x2, y, z1), P(x2, y, z2), P(x1, y, z2)], col); }
  leftWall(y1, y2, z1, z2, col, x = 0) { const P = this.v.P; this.poly([P(x, y1, z1), P(x, y2, z1), P(x, y2, z2), P(x, y1, z2)], col); }
  px(x, y, w, h, col) { this.c.fillStyle = col; this.c.fillRect(Math.round(x), Math.round(y), w, h); }
}
