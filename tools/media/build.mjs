#!/usr/bin/env node
// build.mjs [--kit kit.json] [--glyphs Glyphs.php] [--contours contours.svg] [--out DIR] [--lua FILE] [--preview DIR]:
// renders addon/Scarlet/Media/ Crests.tga, Tick.tga, Glow.tga, Glyphs.tga, Mark.tga, NavIcons.tga, Contours.tga and
// Pill.tga (white on alpha, 32-bit, uncompressed, bottom-left origin) and writes addon/Scarlet/CrestKit.lua. The pieces
// and every crest number come from the crest kit the app and the site draw with (default: the sibling scarlet-web
// checkout's resources/crests/kit.json); the glyph paths come from the same checkout's app/View/Sc/Glyphs.php; the
// contour lines come from the sibling scarlet-app checkout's app/ui/contours.svg. Node only, no packages. Run it again
// after the kit, a glyph or the contours change.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { deflateSync } from "node:zlib";

const here = dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const flag = (name) => {
  const i = args.indexOf(name);
  return i < 0 ? null : args.splice(i, 2)[1];
};
const outDir = resolve(flag("--out") ?? join(here, "../../addon/Scarlet/Media"));
const luaPath = resolve(flag("--lua") ?? join(here, "../../addon/Scarlet/CrestKit.lua"));
const previewDir = flag("--preview");
const web = join(here, "../../../scarlet-web");
const kitPath = resolve(flag("--kit") ?? join(web, "resources/crests/kit.json"));
const glyphsPath = resolve(flag("--glyphs") ?? join(web, "app/View/Sc/Glyphs.php"));
const contoursPath = resolve(flag("--contours") ?? join(here, "../../../scarlet-app/app/ui/contours.svg"));
if (args.length) {
  console.error("usage: node tools/media/build.mjs [--kit kit.json] [--glyphs Glyphs.php] [--contours contours.svg] [--out DIR] [--lua FILE] [--preview DIR]");
  process.exit(2);
}

const GLYPH_ORDER = [
  "characters", "level", "hours", "kills", "deaths", "quests", "dungeons", "gold",
  "zones", "distance", "skills", "fish", "gather", "jumps", "swim", "emote",
  "crown", "shield", "clock", "pin", "creature", "item", "talents", "spell",
  "pet", "heal", "fire", "wing", "link", "arrow", "lock", "check",
];
const CREST_CELL = 128;
const CREST_COLUMNS = 4;
const BACK_STROKE = 3.6;
const CREST_CELLS = [
  "shield-character", "shield-class", "shield-account", "ring-account",
  "crown", "great-crown", "gem", "banner",
  "wings", "spurs", "laurels", "rays",
  "rays-back", "crown-back", "great-crown-back", "banner-back",
];
const NAV_ICONS = [
  ["recap", '<circle cx="12" cy="12" r="8.6"/><path d="M12 7v5.2l3.4 2"/>'],
  ["feats", '<path d="m12 3 7.2 3v5.6c0 4.3-3 7.6-7.2 9.4-4.2-1.8-7.2-5.1-7.2-9.4V6z"/>'],
  ["dungeons", '<path d="M4.5 20.5v-9a7.5 7.5 0 0 1 15 0v9z"/><path d="M9.5 20.5v-5a2.5 2.5 0 0 1 5 0v5"/>'],
  ["overview", '<circle cx="12" cy="8" r="3.6"/><path d="M4.8 20c.7-4 3.5-6.1 7.2-6.1s6.5 2.1 7.2 6.1"/>'],
  ["stats", '<path d="M4 19.5h16M7 16v-5m5 5V6m5 10v-8"/>'],
  ["characters", '<circle cx="9" cy="8.4" r="3"/><circle cx="17" cy="9.4" r="2.4"/><path d="M3.4 19c.6-3.4 2.9-5.2 5.6-5.2s5 1.8 5.6 5.2M15.4 14.2c2.6-.2 4.5 1.3 5.2 4.2"/>'],
  ["items", '<path d="M4.5 7.5 12 3.5l7.5 4v9L12 20.5l-7.5-4z"/><path d="M12 11.5v9M4.5 7.5 12 11.5l7.5-4"/>'],
  ["settings", '<circle cx="12" cy="12" r="3"/><path d="M12 3.5v2.2m0 12.6v2.2M3.5 12h2.2m12.6 0h2.2m-14-6 1.6 1.6m9.8 9.8 1.6 1.6m0-13-1.6 1.6m-9.8 9.8-1.6 1.6"/>'],
  ["pin", '<path d="M12 3.5a5.8 5.8 0 0 1 5.8 5.8c0 4.3-5.8 11.2-5.8 11.2S6.2 13.6 6.2 9.3A5.8 5.8 0 0 1 12 3.5Z"/><circle cx="12" cy="9.3" r="2"/>'],
  ["close", '<path d="M6 6L18 18M18 6L6 18"/>'],
];
const NAV_COLUMNS = 8;
const NAV_STROKE = 1.75;
const MARK_CELL = 64;
const MARK_STROKE = 2.6;
const MARK_CURVE = "M3 19c5 0 3.4-7 8-7s3.4-6.4 8-6.4";
const MARK_DOT = [19.6, 5.4, 2.8];
const CONTOUR_SIZE = [512, 256];
const CONTOUR_CROP = [1088, 372];
const CONTOUR_STROKE = 1.15;
const CONTOUR_WEIGHTS = [0.4, 0.7, 1];
const PILL_SIZE = [64, 32];
const GLYPH_CELL = 64;
const GLYPH_STROKE = 1.8;
const SUBSCANS = 8;
const CURVE_STEPS = 20;

const KIT = JSON.parse(readFileSync(kitPath, "utf8"));
const PIECES = KIT.pieces;
if (!PIECES) throw new Error(`${kitPath}: no pieces`);
const CREST_UNITS = KIT.box;
const GLYPHS = Object.fromEntries(
  [...readFileSync(glyphsPath, "utf8").matchAll(/^\s*'([\w-]+)' => '((?:[^'\\]|\\.)*)',$/gm)].map(([, name, svg]) => [name, svg.replace(/\\(['\\])/g, "$1")]),
);
if (!Object.keys(GLYPHS).length) throw new Error(`${glyphsPath}: no glyph paths`);

const num = (n) => Number.parseFloat(n);

function* scanPath(d) {
  let i = 0;
  const skip = () => {
    while (i < d.length && /[\s,]/.test(d[i])) i++;
  };
  const number = () => {
    skip();
    const m = /^[-+]?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?/i.exec(d.slice(i));
    if (!m) throw new Error(`bad number at ${i} in ${d}`);
    i += m[0].length;
    return num(m[0]);
  };
  const flagBit = () => {
    skip();
    const c = d[i++];
    if (c !== "0" && c !== "1") throw new Error(`bad arc flag in ${d}`);
    return c === "1" ? 1 : 0;
  };
  while (true) {
    skip();
    if (i >= d.length) return;
    const cmd = d[i++];
    const count = { M: 2, L: 2, H: 1, V: 1, C: 6, S: 4, Q: 4, T: 2, A: 7, Z: 0 }[cmd.toUpperCase()];
    if (count === undefined) throw new Error(`unknown command ${cmd} in ${d}`);
    if (count === 0) {
      yield [cmd];
      continue;
    }
    let first = true;
    while (true) {
      skip();
      if (i >= d.length || /[A-Za-z]/.test(d[i])) break;
      const params = [];
      for (let k = 0; k < count; k++) params.push(cmd.toUpperCase() === "A" && (k === 3 || k === 4) ? flagBit() : number());
      let c = cmd;
      if (!first && cmd === "M") c = "L";
      if (!first && cmd === "m") c = "l";
      yield [c, ...params];
      first = false;
    }
  }
}

function arcPoints(x0, y0, rx, ry, rotation, large, sweep, x, y) {
  if (rx === 0 || ry === 0) return [[x, y]];
  const phi = (rotation * Math.PI) / 180;
  const cos = Math.cos(phi);
  const sin = Math.sin(phi);
  const dx = (x0 - x) / 2;
  const dy = (y0 - y) / 2;
  const x1 = cos * dx + sin * dy;
  const y1 = -sin * dx + cos * dy;
  rx = Math.abs(rx);
  ry = Math.abs(ry);
  const lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry);
  if (lambda > 1) {
    rx *= Math.sqrt(lambda);
    ry *= Math.sqrt(lambda);
  }
  const sign = large === sweep ? -1 : 1;
  const num2 = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1;
  const den = rx * rx * y1 * y1 + ry * ry * x1 * x1;
  const coef = sign * Math.sqrt(Math.max(0, num2 / den));
  const cxp = (coef * rx * y1) / ry;
  const cyp = (-coef * ry * x1) / rx;
  const cx = cos * cxp - sin * cyp + (x0 + x) / 2;
  const cy = sin * cxp + cos * cyp + (y0 + y) / 2;
  const angle = (ux, uy, vx, vy) => Math.atan2(ux * vy - uy * vx, ux * vx + uy * vy);
  const theta = angle(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry);
  let delta = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry);
  if (!sweep && delta > 0) delta -= 2 * Math.PI;
  if (sweep && delta < 0) delta += 2 * Math.PI;
  const steps = Math.max(4, Math.ceil(Math.abs(delta) / (Math.PI / 24)));
  const out = [];
  for (let k = 1; k <= steps; k++) {
    const t = theta + (delta * k) / steps;
    out.push([cx + rx * Math.cos(t) * cos - ry * Math.sin(t) * sin, cy + rx * Math.cos(t) * sin + ry * Math.sin(t) * cos]);
  }
  out[out.length - 1] = [x, y];
  return out;
}

function flattenPath(d) {
  const subpaths = [];
  let cur = null;
  let x = 0;
  let y = 0;
  let sx = 0;
  let sy = 0;
  let lastCtrl = null;
  const start = (px, py) => {
    cur = { pts: [[px, py]], closed: false };
    subpaths.push(cur);
    x = sx = px;
    y = sy = py;
  };
  const cubic = (x1, y1, x2, y2, px, py) => {
    for (let k = 1; k <= CURVE_STEPS; k++) {
      const t = k / CURVE_STEPS;
      const u = 1 - t;
      cur.pts.push([
        u * u * u * x + 3 * u * u * t * x1 + 3 * u * t * t * x2 + t * t * t * px,
        u * u * u * y + 3 * u * u * t * y1 + 3 * u * t * t * y2 + t * t * t * py,
      ]);
    }
    lastCtrl = [x2, y2];
    x = px;
    y = py;
  };
  for (const [c, ...p] of scanPath(d)) {
    const rel = c === c.toLowerCase();
    const ox = rel ? x : 0;
    const oy = rel ? y : 0;
    switch (c.toUpperCase()) {
      case "M":
        start(p[0] + ox, p[1] + oy);
        lastCtrl = null;
        break;
      case "L":
        if (!cur) start(x, y);
        x = p[0] + ox;
        y = p[1] + oy;
        cur.pts.push([x, y]);
        lastCtrl = null;
        break;
      case "H":
        x = p[0] + ox;
        cur.pts.push([x, y]);
        lastCtrl = null;
        break;
      case "V":
        y = p[0] + oy;
        cur.pts.push([x, y]);
        lastCtrl = null;
        break;
      case "C":
        cubic(p[0] + ox, p[1] + oy, p[2] + ox, p[3] + oy, p[4] + ox, p[5] + oy);
        break;
      case "S": {
        const c1 = lastCtrl ? [2 * x - lastCtrl[0], 2 * y - lastCtrl[1]] : [x, y];
        cubic(c1[0], c1[1], p[0] + ox, p[1] + oy, p[2] + ox, p[3] + oy);
        break;
      }
      case "Q": {
        const x1 = p[0] + ox;
        const y1 = p[1] + oy;
        const px = p[2] + ox;
        const py = p[3] + oy;
        cubic(x + (2 / 3) * (x1 - x), y + (2 / 3) * (y1 - y), px + (2 / 3) * (x1 - px), py + (2 / 3) * (y1 - py), px, py);
        break;
      }
      case "A": {
        const pts = arcPoints(x, y, p[0], p[1], p[2], p[3], p[4], p[5] + ox, p[6] + oy);
        for (const q of pts) cur.pts.push(q);
        x = p[5] + ox;
        y = p[6] + oy;
        lastCtrl = null;
        break;
      }
      case "Z":
        cur.closed = true;
        x = sx;
        y = sy;
        lastCtrl = null;
        break;
      default:
        throw new Error(`unsupported command ${c}`);
    }
  }
  return subpaths;
}

function circlePath(cx, cy, r) {
  const pts = [];
  for (let k = 0; k < 48; k++) {
    const a = (k / 48) * Math.PI * 2;
    pts.push([cx + Math.cos(a) * r, cy + Math.sin(a) * r]);
  }
  return { pts, closed: true };
}

function rectPath(x, y, w, h, rx) {
  rx = Math.min(rx, w / 2, h / 2);
  if (!rx) return { pts: [[x, y], [x + w, y], [x + w, y + h], [x, y + h]], closed: true };
  const pts = [];
  const corner = (cx, cy, from) => {
    for (let k = 0; k <= 8; k++) {
      const a = from + (k / 8) * (Math.PI / 2);
      pts.push([cx + Math.cos(a) * rx, cy + Math.sin(a) * rx]);
    }
  };
  corner(x + w - rx, y + rx, -Math.PI / 2);
  corner(x + w - rx, y + h - rx, 0);
  corner(x + rx, y + h - rx, Math.PI / 2);
  corner(x + rx, y + rx, Math.PI);
  return { pts, closed: true };
}

function shapesOf(fragment) {
  const out = [];
  for (const m of fragment.matchAll(/<(path|circle|rect)\b([^>]*?)\/?>/g)) {
    const attr = (name, fallback) => {
      const a = new RegExp(`\\b${name}="([^"]*)"`).exec(m[2]);
      return a ? a[1] : fallback;
    };
    if (m[1] === "path") out.push(...flattenPath(attr("d")));
    else if (m[1] === "circle") out.push(circlePath(num(attr("cx", "0")), num(attr("cy", "0")), num(attr("r"))));
    else out.push(rectPath(num(attr("x", "0")), num(attr("y", "0")), num(attr("width")), num(attr("height")), num(attr("rx", "0"))));
  }
  return out;
}

function capsule(p, q, r) {
  const dx = q[0] - p[0];
  const dy = q[1] - p[1];
  const len = Math.hypot(dx, dy);
  const ux = len ? dx / len : 1;
  const uy = len ? dy / len : 0;
  const pts = [];
  const arc = (c, from) => {
    for (let k = 0; k <= 12; k++) {
      const a = from - (k / 12) * Math.PI;
      pts.push([c[0] + (Math.cos(a) * ux - Math.sin(a) * uy) * r, c[1] + (Math.cos(a) * uy + Math.sin(a) * ux) * r]);
    }
  };
  arc(q, Math.PI / 2);
  arc(p, -Math.PI / 2);
  return pts;
}

function strokePolys(subpaths, width) {
  const r = width / 2;
  const polys = [];
  for (const sp of subpaths) {
    const pts = sp.closed ? [...sp.pts, sp.pts[0]] : sp.pts;
    if (pts.length === 1) polys.push(capsule(pts[0], pts[0], r));
    for (let k = 1; k < pts.length; k++) polys.push(capsule(pts[k - 1], pts[k], r));
  }
  return polys;
}

function rasterize(polys, w, h) {
  const cov = new Float32Array(w * h);
  const edges = [];
  for (const poly of polys) {
    for (let k = 0; k < poly.length; k++) {
      const a = poly[k];
      const b = poly[(k + 1) % poly.length];
      if (a[1] === b[1]) continue;
      edges.push(a[1] < b[1] ? { x0: a[0], y0: a[1], x1: b[0], y1: b[1], dir: 1 } : { x0: b[0], y0: b[1], x1: a[0], y1: a[1], dir: -1 });
    }
  }
  edges.sort((a, b) => a.y0 - b.y0);
  for (let sy = 0; sy < h * SUBSCANS; sy++) {
    const y = (sy + 0.5) / SUBSCANS;
    const hits = [];
    for (const e of edges) {
      if (e.y0 > y) break;
      if (y < e.y1) hits.push([e.x0 + ((y - e.y0) / (e.y1 - e.y0)) * (e.x1 - e.x0), e.dir]);
    }
    if (hits.length < 2) continue;
    hits.sort((a, b) => a[0] - b[0]);
    const row = Math.floor(sy / SUBSCANS) * w;
    let wind = 0;
    for (let k = 0; k < hits.length - 1; k++) {
      wind += hits[k][1];
      if (wind === 0) continue;
      const xa = Math.max(0, hits[k][0]);
      const xb = Math.min(w, hits[k + 1][0]);
      for (let px = Math.floor(xa); px < Math.ceil(xb); px++) {
        cov[row + px] += (Math.min(xb, px + 1) - Math.max(xa, px)) / SUBSCANS;
      }
    }
  }
  for (let k = 0; k < cov.length; k++) cov[k] = Math.min(1, cov[k]);
  return cov;
}

const transform = (polys, scale, dx, dy) => polys.map((poly) => poly.map(([x, y]) => [x * scale + dx, y * scale + dy]));

function image(w, h) {
  return { w, h, a: new Float32Array(w * h) };
}

function blit(img, cov, cw, ch, ox, oy) {
  for (let y = 0; y < ch; y++) for (let x = 0; x < cw; x++) img.a[(oy + y) * img.w + ox + x] = cov[y * cw + x];
}

function crests() {
  const img = image(CREST_CELL * CREST_COLUMNS, CREST_CELL * (CREST_CELLS.length / CREST_COLUMNS));
  const scale = CREST_CELL / CREST_UNITS;
  const cover = (polys) => rasterize(transform(polys, scale, 0, 0), CREST_CELL, CREST_CELL);
  CREST_CELLS.forEach((name, i) => {
    const back = name.endsWith("-back");
    const key = back ? name.slice(0, -5) : name;
    const piece = PIECES[key];
    if (!piece || (back && !piece.back)) throw new Error(`${kitPath} has no ${back ? "back of " : "piece "}${key}`);
    const subpaths = flattenPath(piece.d);
    let cov = cover(subpaths.map((sp) => sp.pts));
    if (back) {
      const edge = cover(strokePolys(subpaths, BACK_STROKE));
      cov = cov.map((v, k) => Math.max(v, edge[k]));
    }
    blit(img, cov, CREST_CELL, CREST_CELL, (i % CREST_COLUMNS) * CREST_CELL, Math.floor(i / CREST_COLUMNS) * CREST_CELL);
  });
  return img;
}

function glyphs() {
  const columns = 8;
  const img = image(GLYPH_CELL * columns, GLYPH_CELL * (GLYPH_ORDER.length / columns));
  const scale = GLYPH_CELL / 24;
  GLYPH_ORDER.forEach((name, i) => {
    if (!GLYPHS[name]) throw new Error(`${glyphsPath} has no glyph ${name}`);
    const polys = strokePolys(shapesOf(GLYPHS[name]), GLYPH_STROKE);
    blit(img, rasterize(transform(polys, scale, 0, 0), GLYPH_CELL, GLYPH_CELL), GLYPH_CELL, GLYPH_CELL, (i % columns) * GLYPH_CELL, Math.floor(i / columns) * GLYPH_CELL);
  });
  return img;
}

function navIcons() {
  const img = image(GLYPH_CELL * NAV_COLUMNS, GLYPH_CELL * Math.ceil(NAV_ICONS.length / NAV_COLUMNS));
  const scale = GLYPH_CELL / 24;
  NAV_ICONS.forEach(([, svg], i) => {
    const polys = strokePolys(shapesOf(svg), NAV_STROKE);
    blit(img, rasterize(transform(polys, scale, 0, 0), GLYPH_CELL, GLYPH_CELL), GLYPH_CELL, GLYPH_CELL, (i % NAV_COLUMNS) * GLYPH_CELL, Math.floor(i / NAV_COLUMNS) * GLYPH_CELL);
  });
  return img;
}

function mark() {
  const img = image(MARK_CELL, MARK_CELL);
  const scale = MARK_CELL / 24;
  const stroke = rasterize(transform(strokePolys(flattenPath(MARK_CURVE), MARK_STROKE), scale, 0, 0), MARK_CELL, MARK_CELL);
  const dot = rasterize(transform([circlePath(...MARK_DOT).pts], scale, 0, 0), MARK_CELL, MARK_CELL);
  img.a = stroke.map((v, k) => Math.max(v, dot[k]));
  return img;
}

function pill() {
  const [w, h] = PILL_SIZE;
  const img = image(w, h);
  img.a = rasterize([rectPath(0.5, 0.5, w - 1, h - 1, (h - 1) / 2).pts], w, h);
  return img;
}

function distanceToSegment(px, py, ax, ay, bx, by) {
  const dx = bx - ax;
  const dy = by - ay;
  const t = Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)));
  return Math.hypot(px - (ax + t * dx), py - (ay + t * dy));
}

function clipSegment(a, b, w, h) {
  let t0 = 0;
  let t1 = 1;
  const dx = b[0] - a[0];
  const dy = b[1] - a[1];
  for (const [p, q] of [[-dx, a[0]], [dx, w - a[0]], [-dy, a[1]], [dy, h - a[1]]]) {
    if (p === 0) {
      if (q < 0) return null;
    } else {
      const r = q / p;
      if (p < 0) t0 = Math.max(t0, r);
      else t1 = Math.min(t1, r);
    }
  }
  if (t0 >= t1) return null;
  return [a[0] + t0 * dx, a[1] + t0 * dy, a[0] + t1 * dx, a[1] + t1 * dy];
}

function contours() {
  const [w, h] = CONTOUR_SIZE;
  const img = image(w, h);
  const hw = CONTOUR_STROKE / 2;
  const paths = [...readFileSync(contoursPath, "utf8").matchAll(/<path\b[^>]*?\bd="([^"]*)"/g)];
  if (paths.length > CONTOUR_WEIGHTS.length) throw new Error(`${contoursPath}: more paths than weights`);
  paths.forEach(([, d], layer) => {
    for (const sp of flattenPath(d)) {
      const pts = sp.pts.map(([x, y]) => [x - CONTOUR_CROP[0], y - CONTOUR_CROP[1]]);
      for (let k = 1; k < pts.length; k++) {
        const s = clipSegment(pts[k - 1], pts[k], w, h);
        if (!s) continue;
        const x0 = Math.max(0, Math.floor(Math.min(s[0], s[2]) - hw - 1));
        const x1 = Math.min(w - 1, Math.ceil(Math.max(s[0], s[2]) + hw + 1));
        const y0 = Math.max(0, Math.floor(Math.min(s[1], s[3]) - hw - 1));
        const y1 = Math.min(h - 1, Math.ceil(Math.max(s[1], s[3]) + hw + 1));
        for (let y = y0; y <= y1; y++) {
          for (let x = x0; x <= x1; x++) {
            const cov = Math.max(0, Math.min(1, hw + 0.5 - distanceToSegment(x + 0.5, y + 0.5, s[0], s[1], s[2], s[3])));
            const v = cov * CONTOUR_WEIGHTS[layer];
            if (v > img.a[y * w + x]) img.a[y * w + x] = v;
          }
        }
      }
    }
  });
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) img.a[y * w + x] *= x / (w - 1);
  return img;
}

function tick() {
  const img = image(8, 32);
  for (let y = 0; y < 32; y++) {
    for (let x = 0; x < 8; x++) {
      const d = distanceToSegment(x + 0.5, y + 0.5, 4, 5, 4, 27);
      img.a[y * 8 + x] = Math.max(0, Math.min(1, (2.1 - d) / 1.6));
    }
  }
  return img;
}

function glow() {
  const size = 256;
  const img = image(size, size);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const r = Math.min(1, Math.hypot(x + 0.5 - size / 2, y + 0.5 - size / 2) / (size / 2));
      const s = r * r * (3 - 2 * r);
      img.a[y * size + x] = (1 - s) ** 1.6;
    }
  }
  return img;
}

function tga(img) {
  const out = Buffer.alloc(18 + img.w * img.h * 4);
  out[2] = 2;
  out.writeUInt16LE(img.w, 12);
  out.writeUInt16LE(img.h, 14);
  out[16] = 32;
  out[17] = 8;
  let o = 18;
  for (let y = img.h - 1; y >= 0; y--) {
    for (let x = 0; x < img.w; x++) {
      out[o++] = 255;
      out[o++] = 255;
      out[o++] = 255;
      out[o++] = Math.round(img.a[y * img.w + x] * 255);
    }
  }
  return out;
}

const crcTable = Array.from({ length: 256 }, (_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
const crc32 = (buf) => {
  let c = 0xffffffff;
  for (const b of buf) c = crcTable[(c ^ b) & 255] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
};
const chunk = (type, data) => {
  const body = Buffer.concat([Buffer.from(type), data]);
  const out = Buffer.alloc(body.length + 8);
  out.writeUInt32BE(data.length, 0);
  body.copy(out, 4);
  out.writeUInt32BE(crc32(body), body.length + 4);
  return out;
};

function png(img, scale) {
  const w = img.w * scale;
  const h = img.h * scale;
  const raw = Buffer.alloc((w * 3 + 1) * h);
  const bg = [0x14, 0x14, 0x16];
  for (let y = 0; y < h; y++) {
    raw[y * (w * 3 + 1)] = 0;
    for (let x = 0; x < w; x++) {
      const a = img.a[Math.floor(y / scale) * img.w + Math.floor(x / scale)];
      for (let c = 0; c < 3; c++) raw[y * (w * 3 + 1) + 1 + x * 3 + c] = Math.round(bg[c] + (255 - bg[c]) * a);
    }
  }
  const head = Buffer.alloc(13);
  head.writeUInt32BE(w, 0);
  head.writeUInt32BE(h, 4);
  head[8] = 8;
  head[9] = 2;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", head), chunk("IDAT", deflateSync(raw)), chunk("IEND", Buffer.alloc(0))]);
}

const luaKey = (k) => (/^[A-Za-z_]\w*$/.test(k) ? k : /^\d+$/.test(k) ? `[${k}]` : `["${k}"]`);

function luaValue(v, pad) {
  if (typeof v === "number" || typeof v === "boolean") return String(v);
  if (typeof v === "string") {
    if (/^#[0-9a-f]{6}$/i.test(v)) return `0x${v.slice(1).toLowerCase()}`;
    if (/[^\x20-\x7e]/.test(v)) throw new Error(`${kitPath}: non-ASCII string ${JSON.stringify(v)}`);
    return JSON.stringify(v);
  }
  const entries = Array.isArray(v) ? v.map((x) => [null, x]) : Object.entries(v).filter(([, x]) => x !== null && x !== undefined);
  const inner = pad + "    ";
  const flat = entries.map(([k, x]) => (k === null ? "" : `${luaKey(k)} = `) + luaValue(x, inner));
  const oneLine = `{ ${flat.join(", ")} }`;
  if (!entries.length) return "{}";
  if (!oneLine.includes("\n") && pad.length + oneLine.length <= 110) return oneLine;
  return `{\n${flat.map((s) => `${inner}${s},\n`).join("")}${pad}}`;
}

function crestKitLua() {
  const zeroBased = (list) => Object.fromEntries(list.map((x, i) => [i, x]));
  const cell = Object.fromEntries(CREST_CELLS.map((name, i) => [name, i + 1]));
  const pieces = {};
  for (const [name, p] of Object.entries(PIECES)) pieces[name] = { box: p.box, fill: p.fill, back: p.back ? true : undefined };
  const table = {
    box: KIT.box,
    center: KIT.center,
    viewBox: Object.fromEntries(Object.entries(KIT.viewBox).map(([k, v]) => [k, v.split(/\s+/).map(Number)])),
    atlas: { columns: CREST_COLUMNS, rows: CREST_CELLS.length / CREST_COLUMNS },
    cells: CREST_CELLS,
    cell,
    pieces,
    tierNames: zeroBased(KIT.tierNames),
    attaches: KIT.attaches.slice(1),
    scopes: KIT.scopes,
    quality: zeroBased(KIT.quality),
    material: KIT.material,
    band: KIT.band,
    gem: KIT.gem,
    ink: KIT.ink,
    light: KIT.light,
    nearAt: KIT.nearAt,
    unearned: KIT.unearned,
    glyphSize: KIT.glyphSize,
  };
  return `local _, ns = ...\n\nns.CrestKit = ${luaValue(table, "")}\n`;
}

const files = { Crests: crests(), Tick: tick(), Glow: glow(), Glyphs: glyphs(), Mark: mark(), NavIcons: navIcons(), Contours: contours(), Pill: pill() };
mkdirSync(dirname(luaPath), { recursive: true });
writeFileSync(luaPath, crestKitLua());
console.log(`${luaPath} written from ${kitPath}`);
mkdirSync(outDir, { recursive: true });
if (previewDir) mkdirSync(previewDir, { recursive: true });
for (const [name, img] of Object.entries(files)) {
  const bytes = tga(img);
  writeFileSync(join(outDir, `${name}.tga`), bytes);
  console.log(`${name}.tga ${img.w}x${img.h} 32-bit uncompressed TGA, ${bytes.length} bytes`);
  if (previewDir) writeFileSync(join(previewDir, `${name}.png`), png(img, name === "Tick" ? 8 : 1));
}
