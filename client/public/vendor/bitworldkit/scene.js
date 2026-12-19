// Bitworldkit 0.2.0 engine (Apache-2.0, see LICENSE and NOTICE), copied from ADSYME. SORlean additions, marked
// "SORlean:": destroy() for a scene shown in a modal, and speech bubbles that follow scenery actors too.
// The live scene: applies committed action batches to visuals and draws them.
// Authoritative positions are the committed ones; walking, paths and effects are cosmetic.
import { makeView, Raster, unproject } from './iso.js';
import { buildGrid, route, attachZones } from './pathfinding.js';
import { drawRoom, drawWallDynamic, objectDrawer, objectKey, extraLayers, looks, drawPerson, drawCard,
         drawPaperStack, hash } from './office-theme.js';

const RM = matchMedia('(prefers-reduced-motion: reduce)').matches;
const num = v => (v == null ? v : Number(v));

export class Scene {
  constructor(canvas, { onSelect, onLabel } = {}) {
    this.cv = canvas; this.ctx = canvas.getContext('2d');
    this.buf = document.createElement('canvas'); this.bg = document.createElement('canvas');
    this.onSelect = onSelect || (() => {}); this.onLabel = onLabel || null; this.labelRects = []; this.selectedLabel = null;
    this.entities = new Map(); this.actors = []; this.metrics = {};
    this.fx = []; this.flyers = []; this.bubbles = []; this.doors = new Map();
    this.selected = null; this.showLabels = true; this.live = false; this.dim = 0.5;
    this.S = 1; this.S0 = 1; this.DX = 0; this.DY = 0; this.dpr = 1; this.last = performance.now();
    this.zoom = 1; this.panX = 0; this.panY = 0; this.canPanAt = () => true; this.onViewChange = null;
    this.ro = new ResizeObserver(() => this.resize()); this.ro.observe(canvas);
    canvas.addEventListener('click', e => { if (this.dragged) { this.dragged = false; return; } this.click(e); });
    // Pan and zoom: wheel or pinch to zoom around the pointer, drag the floor to move, two fingers on touch.
    canvas.addEventListener('wheel', e => { e.preventDefault(); this.zoomAt(Math.exp(-e.deltaY * (e.ctrlKey ? 0.01 : 0.0015)), e.clientX, e.clientY); }, { passive: false });
    this.pointers = new Map();
    canvas.addEventListener('pointerdown', e => {
      this.pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
      if (this.pointers.size === 1) this.panStart = this.canPanAt(e) ? { x: e.clientX, y: e.clientY, panX: this.panX, panY: this.panY, moved: false } : null;
      if (this.pointers.size === 2) { const [a, b] = [...this.pointers.values()]; this.pinch = { d: Math.hypot(a.x - b.x, a.y - b.y) }; this.panStart = null; }
    });
    canvas.addEventListener('pointermove', e => {
      if (!this.pointers.has(e.pointerId)) return;
      this.pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
      if (this.pointers.size === 2 && this.pinch) {
        const [a, b] = [...this.pointers.values()], d = Math.hypot(a.x - b.x, a.y - b.y);
        if (d > 0 && this.pinch.d > 0) this.zoomAt(d / this.pinch.d, (a.x + b.x) / 2, (a.y + b.y) / 2);
        this.pinch.d = d; return;
      }
      const s = this.panStart; if (!s) return;
      const dx = e.clientX - s.x, dy = e.clientY - s.y;
      if (!s.moved && Math.hypot(dx, dy) < 4) return;
      if (!s.moved) { s.moved = true; canvas.setPointerCapture(e.pointerId); }
      this.panX = s.panX + dx; this.panY = s.panY + dy; this.applyView(); this.dragged = true;
    });
    const end = e => { this.pointers.delete(e.pointerId); if (this.pointers.size < 2) this.pinch = null; if (!this.pointers.size) this.panStart = null; };
    canvas.addEventListener('pointerup', end); canvas.addEventListener('pointercancel', end);
    requestAnimationFrame(t => this.frame(t));
  }

  // ------------------------------------------------------------ loading
  loadMap(map) {
    this.map = map; this.view = makeView(map);
    for (const c of [this.buf, this.bg]) { c.width = this.view.BW; c.height = this.view.BH; }
    this.r = new Raster(this.buf.getContext('2d'), this.view);
    drawRoom(new Raster(this.bg.getContext('2d'), this.view), map);
    this.grid = attachZones(buildGrid(map), map);
    this.objects = [];
    for (const o of map.objects || []) {
      this.objects.push({ k: objectKey(o), d: objectDrawer(o) });
      for (const extra of extraLayers(o)) this.objects.push(extra);
    }
    this.actors = (map.scenery_actors || []).map(a => ({ ...a, actor: true, alpha: 1, path: [], queue: [], walk: 0,
      dir: a.facing || 'down', busy: 0, look: looks(a.id, a.style), state: {}, home: { x: a.x, y: a.y, seated: !!a.seated, dir: a.facing || 'down' } }));
    this.ambientAt = performance.now() + 4000;
    this.resize();
  }

  setSnapshot(s) {
    if (!this.map || this.mapRevision !== s.map_revision) { this.loadMap(s.map); this.mapRevision = s.map_revision; }
    this.entities.clear(); this.fx = []; this.flyers = []; this.bubbles = [];
    for (const e of s.entities) this.entities.set(e.id, this.visual(e, false));
    this.metrics = Object.fromEntries(s.metrics.map(m => [m.key, { value: num(m.value), unit: m.unit }]));
    if (this.selected && !this.selected.actor) this.selected = this.entities.get(this.selected.id) || null;
  }

  visual(e, fresh) {
    const role = this.map.roles?.[e.role] || {};
    return { id: e.id, role: e.role, render: role.render || 'person', x: num(e.x), y: num(e.y), z: num(e.z) || 0,
      location: e.location, state: e.state || {}, path: [], queue: [], walk: 0, dir: 'down', flip: false,
      alpha: fresh ? 0 : 1, fadeIn: fresh, look: looks(e.id, role.style), born: performance.now(), seated: this.seatAt(e.location) };
  }

  // Standing places marked as seats (tables, benches, stools): people sit when they get there.
  seatAt(location) { return !!this.map.locations?.[location]?.seats; }

  // ------------------------------------------------------------ batches
  applyBatch(batch) {
    for (const a of batch.actions) {
      const v = a.id != null ? this.entities.get(a.id) : null;
      switch (a.op) {
        case 'upsert_entity': {
          if (!v) {
            const nv = this.visual(a, true);
            if (a.from && nv.render === 'person') { nv.x = num(a.from.x); nv.y = num(a.from.y); nv.queue.push({ move: { x: num(a.x), y: num(a.y) } }); }
            this.entities.set(a.id, nv);
          } else {
            Object.assign(v, { role: a.role, state: a.state, location: a.location });
            if (num(a.x) !== v.x || num(a.y) !== v.y) this.enqueueMove(v, a);
          }
          break;
        }
        case 'move': if (v) { v.location = a.location; this.enqueueMove(v, a); } break;
        case 'set_state': if (v) v.state = a.state; break;
        case 'despawn': if (v) { v.queue.push({ despawn: true }); v.leaving = true; } break;
        case 'set_metric': this.metrics[a.key] = { value: num(a.value), unit: a.unit }; break;
        case 'emit': {
          const after = a.after != null ? this.entities.get(a.after) : null;
          if (after && !RM) after.queue.push({ emit: a }); else this.fire(a);
          break;
        }
        default: break; // unknown ops are ignored by older clients; config_published triggers a reload upstream
      }
    }
  }

  enqueueMove(v, a) {
    if (v.render !== 'person') { v.x = num(a.x); v.y = num(a.y); v.z = num(a.z) || 0; return; }
    v.queue.push({ move: { x: num(a.x), y: num(a.y) } });
  }

  // ------------------------------------------------------------ effects
  P(x, y, z = 0) { return this.view.P(x, y, z); }
  burst(at, n, cols, spread = 1.4) {
    if (RM) return;
    for (let i = 0; i < n; i++) { const a = Math.random() * Math.PI * 2, s = (20 + Math.random() * 50) * spread;
      this.fx.push({ x: at.X, y: at.Y, vx: Math.cos(a) * s, vy: Math.sin(a) * s - 50 * spread, life: 1 + Math.random() * 0.6, col: cols[i % cols.length] }); }
  }
  fly(from, to, kind, delay = 0) { if (!RM) this.flyers.push({ a: from, b: to, kind, t: -delay, dur: 0.9 }); }
  bubble(text, target) { if (text) this.bubbles.push({ text: String(text).slice(0, 80), ...target, t: performance.now(), dur: 2600 }); }

  fire(a) {
    const x = num(a.x), y = num(a.y), z = num(a.z) || 0, here = this.P(x, y, z + 18);
    const from = a.from ? this.P(num(a.from.x), num(a.from.y), (num(a.from.z) || 0) + 10) : null;
    const where = a.entity != null ? { ent: a.entity } : { at: { x, y, z: z + 34 } };
    switch (a.effect) {
      case 'celebrate':
        if (a.location) this.doors.set(a.location, performance.now() + 1400);
        this.burst(here, 46, ['#ff7a59', '#6fe3b9', '#f2b84b', '#9dbcff', '#ffffff'], 1.3);
        this.bubble(a.text, where); break;
      case 'coins':
        if (a.from && this.carry(a.from, { x, y }, 'coin')) break;
        for (let i = 0; i < 6; i++) this.fly(from || here, this.P(x, y, z + 2), 'coin', i * 0.12);
        this.busyNear(a.from); break;
      case 'document':
        if (a.from && this.carry(a.from, { x, y }, 'doc')) break;
        this.fly(from || here, this.P(x, y, z + 20), 'doc'); this.busyNear(a.from); break;
      case 'carry': {
        const [kind, style] = String(a.text || 'box').split('@');
        if (!this.carry(a.from || { x, y }, { x, y }, kind, style)) this.fly(from || here, this.P(x, y, z + 20), 'doc');
        break;
      }
      case 'steam':
        for (let i = 0; i < 14; i++) this.fx.push({ x: here.X + (Math.random() - 0.5) * 14, y: here.Y + 6, vx: (Math.random() - 0.5) * 6, vy: -14 - Math.random() * 10, life: 1.2 + Math.random() * 0.8, col: i % 3 ? '#f4f4f4' : '#d9d9d9', float: true, delay: i * 0.08 });
        this.busyNear({ x, y }, 3); break;
      case 'ring':
        this.burst(here, 14, ['#f2b84b', '#fff3b0', '#ffffff'], 0.7); this.bubble(a.text || '£', where); this.busyNear({ x, y }, 1.5); break;
      case 'work':
        this.busyNear({ x, y }, 3, true); break;
      case 'warning': this.burst(here, 10, ['#ff6b78', '#ffffff'], 0.6); this.bubble(a.text, where); break;
      case 'cancel': this.burst(here, 18, ['#ff6b78', '#7a2633']); this.bubble(a.text, where); break;
      case 'sparkle': this.burst(here, 10, ['#fff3b0', '#ffffff'], 0.8); break;
      case 'speak': this.bubble(a.text, where); break;
      default: break;
    }
  }

  busyNear(from, seconds = 2.5, everyone = false) {
    if (!from) return;
    let best = null, bd = 9;
    for (const s of this.actors) { const d = Math.hypot(s.x - num(from.x), s.y - num(from.y)); if (d < bd) { bd = d; best = s; } }
    if (best && bd < 4) {
      const pool = this.actors.filter(s => s.style === best.style && Math.hypot(s.x - num(from.x), s.y - num(from.y)) < 4);
      if (everyone) pool.forEach(s => { s.busy = seconds; });
      else (pool[Math.floor(Math.random() * pool.length)] || best).busy = seconds;
    }
  }

  // The nearest free staff member (optionally of a style) walks from `from` to `to` carrying `kind`,
  // then goes back to their station. Returns false when nobody is close enough, so the caller can
  // fall back to the old flying object.
  carry(from, to, kind, style) {
    if (RM) return false;
    const fx = num(from.x), fy = num(from.y);
    const zoneAt = (x, y) => { const g = this.grid; if (!g?.zoned) return -1; const i = Math.floor(x), j = Math.floor(y); return i >= 0 && j >= 0 && i < g.W && j < g.H ? g.zone[j * g.W + i] : -1; };
    const zFrom = zoneAt(fx, fy), zTo = zoneAt(num(to.x), num(to.y));
    const free = this.actors.filter(s => !s.queue.length && !s.path.length && !s.carry);
    // Who would a real manager send? Someone of the right trade, close to the job, ideally already
    // in the room where it starts or ends; a stranger from across the building only as a last resort.
    const score = s => {
      const zh = zoneAt(s.home.x, s.home.y);
      return Math.hypot(s.x - fx, s.y - fy) + (style && s.style !== style ? 8 : 0) + (zh === zFrom || zh === zTo ? 0 : 3);
    };
    let best = null, bd = 12;
    for (const s of free) { const d = score(s); if (d < bd) { bd = d; best = s; } }
    if (!best) return false;
    best.queue.push({ move: { x: fx, y: fy } }, { wait: 0.5 }, { carry: kind }, { move: { x: num(to.x), y: num(to.y) } }, { wait: 0.9 }, { carry: null },
      { move: { x: best.home.x, y: best.home.y } }, { sit: true });
    return true;
  }

  // ------------------------------------------------------------ simulation
  update(dt) {
    for (const v of [...this.entities.values(), ...this.actors]) {
      if (v.busy > 0) v.busy -= dt;
      if (v.fadeIn) { v.alpha = Math.min(1, v.alpha + dt * 3); if (v.alpha >= 1) v.fadeIn = false; }
      if (v.waitUntil && performance.now() < v.waitUntil) continue;
      while (!v.path.length && v.queue.length && !v.fade) {
        const task = v.queue.shift();
        if (task.move) {
          const p = route(this.grid, v.x, v.y, task.move.x, task.move.y);
          if (v.actor) v.seated = false;
          if (!p || RM) { if (!RM) this.burst(this.P(v.x, v.y, 8), 10, ['#c9ccd4', '#ffffff'], 1); v.x = task.move.x; v.y = task.move.y; }
          else v.path = p;
        } else if (task.despawn) v.fade = true;
        else if (task.emit) this.fire(task.emit);
        else if (task.wait) { v.waitUntil = performance.now() + task.wait * 1000; v.busy = task.wait; break; }
        else if ('carry' in task) v.carry = task.carry;
        else if (task.sit) { v.seated = v.home.seated; v.dir = v.home.dir; }
      }
      if (v.path.length) {
        const tg = v.path[0], dx = tg.x - v.x, dy = tg.y - v.y, dist = Math.hypot(dx, dy), step = 2.4 * dt;
        if (dist > 1e-4) { v.dir = dx + dy >= -0.01 ? 'down' : 'up'; v.flip = dx - dy < 0; }
        if (dist <= step) { v.x = tg.x; v.y = tg.y; v.path.shift(); } else { v.x += dx / dist * step; v.y += dy / dist * step; }
        v.walk += dt;
      } else v.walk = 0;
      if (v.fade) { v.alpha -= dt * 2; if (v.alpha <= 0) v.dead = true; }
      if (!v.actor && v.render === 'person') v.seated = !v.path.length && !v.queue.length && this.seatAt(v.location);
    }
    // Ambient life: now and then a staff member does a bit of work at their station.
    const now = performance.now();
    if (now > this.ambientAt && this.actors.length) {
      const idle = this.actors.filter(a => !a.queue.length && !a.path.length);
      if (idle.length) idle[Math.floor(Math.random() * idle.length)].busy = 1.5 + Math.random() * 1.5;
      this.ambientAt = now + 2500 + Math.random() * 4000;
    }
    for (const [id, v] of this.entities) if (v.dead) { this.entities.delete(id); if (this.selected === v) { this.selected = null; this.onSelect(null); } }
    this.dim += ((this.live ? 0 : 0.42) - this.dim) * Math.min(1, dt * (RM ? 60 : 2.5));
  }

  // ------------------------------------------------------------ drawing
  resize() {
    if (!this.view) return;
    this.dpr = window.devicePixelRatio || 1;
    const rect = this.cv.getBoundingClientRect();
    this.cv.width = Math.max(1, Math.round(rect.width * this.dpr)); this.cv.height = Math.max(1, Math.round(rect.height * this.dpr));
    const s = Math.min(this.cv.width / this.view.BW, this.cv.height / this.view.BH);
    this.S0 = s >= 2 ? Math.floor(s) : s; // integer zoom keeps pixels square once there is room
    this.applyView();
  }

  applyView() {
    this.S = this.S0 * this.zoom;
    this.DX = Math.round((this.cv.width - this.view.BW * this.S) / 2 + this.panX * this.dpr);
    this.DY = Math.round((this.cv.height - this.view.BH * this.S) / 2 + this.panY * this.dpr);
    if (this.onViewChange) this.onViewChange(this.zoom, this.panX, this.panY);
  }

  // Zoom by a factor keeping the point under (clientX, clientY) where it is; no point given: the centre.
  zoomAt(factor, clientX, clientY) {
    if (!this.view) return;
    const rect = this.cv.getBoundingClientRect();
    const px = clientX == null ? this.cv.width / 2 : (clientX - rect.left) * this.dpr, py = clientY == null ? this.cv.height / 2 : (clientY - rect.top) * this.dpr;
    const bx = (px - this.DX) / this.S, by = (py - this.DY) / this.S;
    this.zoom = Math.max(0.5, Math.min(6, this.zoom * factor));
    const S = this.S0 * this.zoom;
    this.panX = (px - bx * S - (this.cv.width - this.view.BW * S) / 2) / this.dpr;
    this.panY = (py - by * S - (this.cv.height - this.view.BH * S) / 2) / this.dpr;
    this.applyView();
  }

  resetView() { this.zoom = 1; this.panX = 0; this.panY = 0; this.applyView(); }

  // SORlean: stop drawing and observing, for a scene that is closed (the canvas is then discarded)
  destroy() { this.destroyed = true; this.ro.disconnect(); }

  frame(t) {
    if (this.destroyed) return;
    const dt = Math.min(0.05, (t - this.last) / 1000); this.last = t;
    if (this.view && !document.hidden) { this.update(dt); this.draw(t); }
    requestAnimationFrame(tt => this.frame(tt));
  }

  draw(t) {
    const r = this.r, g = r.c, { BW, BH } = this.view;
    g.clearRect(0, 0, BW, BH); g.drawImage(this.bg, 0, 0);
    drawWallDynamic(r, this.map, this.doors, t);
    const papers = new Map();
    const list = this.objects.map(o => ({ k: o.k, d: () => o.d(r, { live: this.live, metrics: this.metrics }) }));
    for (const v of this.entities.values()) {
      if (v.render === 'card') drawCard(r, v, t);
      else if (v.render === 'paper') {
        const p = papers.get(v.location) || { at: v, n: 0, overdue: false };
        p.n++; p.overdue ||= v.state?.status === 'overdue'; papers.set(v.location, p);
      } else if (v.render === 'person') list.push({ k: v.x + v.y + 0.01, d: () => drawPerson(r, v, t, v === this.selected) });
    }
    for (const a of this.actors) list.push({ k: a.x + a.y + 0.01, d: () => drawPerson(r, a, t, a === this.selected) });
    for (const p of papers.values()) list.push({ k: p.at.x + p.at.y + 1, d: () => drawPaperStack(r, p.at, p.n, p.overdue, t) });
    list.sort((a, b) => a.k - b.k);
    for (const o of list) o.d();
    if (this.overlay) this.overlay(r);
    for (const f of this.flyers) f.t += 1 / 60;
    this.flyers = this.flyers.filter(f => {
      if (f.t < 0) return true;
      const k = Math.min(1, f.t / f.dur), x = f.a.X + (f.b.X - f.a.X) * k, y = f.a.Y + (f.b.Y - f.a.Y) * k - Math.sin(Math.PI * k) * 26;
      if (f.kind === 'coin') { r.px(x - 1, y - 1, 3, 3, '#f2b84b'); r.px(x - 1, y - 1, 1, 1, '#fff3b0'); }
      else { r.px(x - 2, y - 3, 5, 6, '#ffffff'); r.px(x - 1, y - 1, 3, 1, '#9aa3ad'); r.px(x - 1, y + 1, 3, 1, '#9aa3ad'); }
      if (k >= 1 && f.kind === 'coin') this.burst(f.b, 3, ['#f2b84b', '#fff3b0'], 0.4);
      return k < 1;
    });
    this.fx = this.fx.filter(p => {
      if (p.delay > 0) { p.delay -= 1 / 60; return true; }
      p.life -= 1 / 60; if (!p.float) p.vy += 160 / 60; p.x += p.vx / 60; p.y += p.vy / 60;
      const s = p.float ? (p.life > 0.8 ? 3 : 2) : (p.life > 0.5 ? 2 : 1);
      r.px(p.x, p.y, s, s, p.col); return p.life > 0;
    });

    const c = this.ctx; c.imageSmoothingEnabled = false; c.clearRect(0, 0, this.cv.width, this.cv.height);
    c.drawImage(this.buf, 0, 0, BW, BH, this.DX, this.DY, BW * this.S, BH * this.S);
    if (this.dim > 0.01) { c.fillStyle = `rgba(9,10,16,${this.dim})`; c.fillRect(0, 0, this.cv.width, this.cv.height); }
    if (this.showLabels) this.drawLabels();
    this.bubbles = this.bubbles.filter(b => this.drawBubble(b, t));
  }

  dp(x, y, z) { const q = this.P(x, y, z); return [this.DX + q.X * this.S, this.DY + q.Y * this.S]; }
  // Floor tile under a pointer event (for editors).
  tileAt(e) {
    if (!this.view) return null;
    const rect = this.cv.getBoundingClientRect();
    const nx = ((e.clientX - rect.left) * this.dpr - this.DX) / this.S - this.view.OX, ny = ((e.clientY - rect.top) * this.dpr - this.DY) / this.S - this.view.OY;
    return unproject(nx, ny);
  }
  rr(x, y, w, h, rad) { const c = this.ctx; c.beginPath(); if (c.roundRect) c.roundRect(x, y, w, h, rad); else c.rect(x, y, w, h); }

  labelText(l) {
    let n = null;
    const ents = [...this.entities.values()].filter(v => !v.leaving);
    if (l.count_role) n = ents.filter(v => v.role === l.count_role).length;
    if (l.count_location) n = ents.filter(v => v.location === l.count_location).length;
    if (l.count_state) { const [role, key, val] = l.count_state; n = ents.filter(v => v.role === role && v.state?.[key] === val).length; }
    if (l.metric) n = this.metrics[l.metric]?.value ?? null;
    if (n == null || (l.suffix && !n)) return l.text;
    return `${l.text} · ${n}${l.suffix ? ' ' + l.suffix : ''}`;
  }

  drawLabels() {
    const c = this.ctx, d = this.dpr, f = Math.max(10, Math.min(13, this.S * 4.2 / d)) * d;
    c.font = `500 ${f}px ui-sans-serif,system-ui,sans-serif`; c.textAlign = 'left'; c.textBaseline = 'middle';
    this.labelRects = [];
    for (const l of this.map.labels || []) {
      const text = this.labelText(l), [X, Y] = this.dp(l.x, l.y, l.z), pad = 7 * d, dw = l.dot ? 10 * d : 0;
      const w = c.measureText(text).width + pad * 2 + dw, h = f + 9 * d;
      const sel = this.selectedLabel && this.selectedLabel === l;
      this.labelRects.push({ l, x: X - w / 2, y: Y - h, w, h });
      c.fillStyle = sel ? 'rgba(201,168,76,.95)' : 'rgba(19,20,25,.84)'; this.rr(X - w / 2, Y - h, w, h, 6 * d); c.fill();
      if (l.dot) { c.fillStyle = l.dot; c.beginPath(); c.arc(X - w / 2 + pad + 3 * d, Y - h / 2, 3 * d, 0, 7); c.fill(); }
      c.fillStyle = sel ? '#1a1a1a' : '#eeece6'; c.fillText(text, X - w / 2 + pad + dw, Y - h / 2 + 0.5 * d);
    }
  }

  drawBubble(b, t) {
    const k = (t - b.t) / b.dur; if (k > 1) return false;
    let x, y, z;
    // SORlean: a bubble follows a scenery actor as well as an entity
    if (b.ent != null) { const v = this.entities.get(b.ent) || this.actors.find(a => a.id === b.ent); if (!v) return false; x = v.x; y = v.y; z = 34; } else ({ x, y, z } = b.at);
    const c = this.ctx, d = this.dpr, [X, Y] = this.dp(x, y, z), f = Math.max(12, Math.min(16, this.S * 4.6 / d)) * d;
    c.globalAlpha = k > 0.85 ? (1 - k) / 0.15 : 1;
    c.font = `700 ${f}px ui-monospace,Menlo,monospace`; c.textAlign = 'center'; c.textBaseline = 'middle';
    const w = c.measureText(b.text).width + 16 * d, h = f + 12 * d, lift = (RM ? 0 : Math.min(1, k * 6)) * 6 * d;
    c.fillStyle = '#ffffff'; this.rr(X - w / 2, Y - h - lift - 6 * d, w, h, 4 * d); c.fill();
    c.beginPath(); c.moveTo(X - 4 * d, Y - 6 * d - lift); c.lineTo(X + 4 * d, Y - 6 * d - lift); c.lineTo(X, Y - lift); c.fill();
    c.fillStyle = '#1b1d23'; c.fillText(b.text, X, Y - h / 2 - lift - 6 * d); c.globalAlpha = 1;
    return true;
  }

  // ------------------------------------------------------------ picking
  click(e) {
    if (!this.view) return;
    const rect = this.cv.getBoundingClientRect();
    if (this.onLabel && this.showLabels) {
      const px = (e.clientX - rect.left) * this.dpr, py = (e.clientY - rect.top) * this.dpr;
      const hitLabel = this.labelRects.find(r => px >= r.x && px <= r.x + r.w && py >= r.y && py <= r.y + r.h);
      if (hitLabel) { this.selectedLabel = this.selectedLabel === hitLabel.l ? null : hitLabel.l; this.onLabel(this.selectedLabel); return; }
    }
    const nx = ((e.clientX - rect.left) * this.dpr - this.DX) / this.S, ny = ((e.clientY - rect.top) * this.dpr - this.DY) / this.S;
    const people = [...this.entities.values(), ...this.actors].filter(v => (v.render || 'person') === 'person' || v.actor)
      .sort((a, b) => (b.x + b.y) - (a.x + a.y));
    let hit = people.find(v => { const q = this.P(v.x, v.y); return nx >= q.X - 7 && nx <= q.X + 7 && ny >= q.Y - 24 && ny <= q.Y + 2; });
    if (!hit) hit = [...this.entities.values()].find(v => v.render === 'card' && (() => { const q = this.P(v.x, v.y, v.z); return Math.abs(nx - q.X) < 8 && ny > q.Y - 8 && ny < q.Y + 6; })());
    this.selected = hit || null;
    this.onSelect(hit || null, e);
  }

  select(id) {
    this.selected = this.entities.get(id) || null;
    return this.selected;
  }
}

export { hash };
