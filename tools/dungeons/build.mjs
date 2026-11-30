#!/usr/bin/env node
// build.mjs <OpenMap folder> [--out FILE]: writes addon/Scarlet/DungeonData.lua, the catalog of dungeons and raids the
// Dungeons page shows: per instance map id its name, raid flag, level range, wings, boss names in game order, floors
// (name, yards, tile file ids or tile texture stems) and boss pins. A drawn floor's artist credit is left out. It reads OpenMap's
// Data/Forever tables Places.lua, DungeonMaps.lua, DungeonDrawn.lua, DungeonMinimap.lua and DungeonBosses.lua (OpenMap is MIT licensed:
// its notice is copied into the header of the file this writes). Facts only, keys sorted, so a second run changes
// nothing. Node only, no packages.
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const at = args.indexOf("--out");
const out = resolve(at < 0 ? join(here, "../../addon/Scarlet/DungeonData.lua") : args.splice(at, 2)[1]);
const root = args[0];
if (!root || args.length !== 1) {
  console.error("usage: node tools/dungeons/build.mjs <OpenMap folder> [--out FILE]");
  process.exit(2);
}

const read = (file) => readFileSync(join(root, file), "utf8");

class LuaTables {
  constructor(source, vars = {}) {
    this.s = source;
    this.i = 0;
    this.vars = vars;
  }

  fail(why) {
    const line = this.s.slice(0, this.i).split("\n").length;
    throw new Error(`${why} at line ${line}`);
  }

  skip() {
    for (;;) {
      const c = this.s[this.i];
      if (c === " " || c === "\t" || c === "\r" || c === "\n") this.i++;
      else if (c === "-" && this.s[this.i + 1] === "-") {
        while (this.i < this.s.length && this.s[this.i] !== "\n") this.i++;
      } else return;
    }
  }

  peek() {
    this.skip();
    return this.s[this.i];
  }

  eat(token) {
    this.skip();
    if (!this.s.startsWith(token, this.i)) this.fail(`expected ${token}`);
    this.i += token.length;
  }

  ident() {
    this.skip();
    const m = /^[A-Za-z_][A-Za-z0-9_.]*/.exec(this.s.slice(this.i, this.i + 80));
    if (!m) this.fail("expected a name");
    this.i += m[0].length;
    return m[0];
  }

  string() {
    const quote = this.s[this.i++];
    let v = "";
    while (this.s[this.i] !== quote) {
      let c = this.s[this.i++];
      if (c === "\\") {
        c = this.s[this.i++];
        v += c === "n" ? "\n" : c === "t" ? "\t" : c;
      } else v += c;
    }
    this.i++;
    return v;
  }

  primary() {
    const c = this.peek();
    if (c === "{") return this.table();
    if (c === '"' || c === "'") return this.string();
    if (/[0-9-]/.test(c)) {
      const m = /^-?[0-9]+(\.[0-9]+)?/.exec(this.s.slice(this.i, this.i + 40));
      this.i += m[0].length;
      return Number(m[0]);
    }
    const name = this.ident();
    if (name === "true") return true;
    if (name === "false") return false;
    if (name === "nil") return null;
    if (!(name in this.vars)) this.fail(`unknown name ${name}`);
    return this.vars[name];
  }

  value() {
    let v = this.primary();
    while (this.peek() === "." && this.s[this.i + 1] === ".") {
      this.i += 2;
      v = String(v) + String(this.primary());
    }
    return v;
  }

  table() {
    this.eat("{");
    const array = [];
    const keyed = {};
    let hasKey = false;
    while (this.peek() !== "}") {
      if (this.peek() === "[") {
        this.eat("[");
        const key = this.value();
        this.eat("]");
        this.eat("=");
        keyed[key] = this.value();
        hasKey = true;
      } else if (/[A-Za-z_]/.test(this.peek()) && /^[A-Za-z_][A-Za-z0-9_]*\s*=[^=]/.test(this.s.slice(this.i, this.i + 80))) {
        const key = this.ident();
        this.eat("=");
        keyed[key] = this.value();
        hasKey = true;
      } else array.push(this.value());
      const next = this.peek();
      if (next === "," || next === ";") this.i++;
    }
    this.eat("}");
    if (!hasKey) return array;
    array.forEach((v, n) => {
      keyed[n + 1] = v;
    });
    return keyed;
  }

  assignment(target) {
    const at = this.s.indexOf(`${target} =`);
    if (at < 0) this.fail(`no ${target} table`);
    this.i = at + target.length + 2;
    return this.value();
  }
}

const parse = (file, target, vars) => new LuaTables(read(file), vars).assignment(target);

const places = parse("Data/Forever/Places.lua", "ns.MapPlaces");
const blizzard = parse("Data/Forever/DungeonMaps.lua", "ns.MapDungeonMaps");
const drawn = parse("Data/Forever/DungeonDrawn.lua", "ns.MapDungeonDrawn", { P: "", "ns.Media.tex": "" });
const minimap = parse("Data/Forever/DungeonMinimap.lua", "ns.MapDungeonMinimap", { P: "", "ns.Media.tex": "" });
const pins = parse("Data/Forever/DungeonBosses.lua", "ns.MapDungeonBosses");
const license = readFileSync(join(root, "LICENSE.txt"), "utf8").trim();

const stem = (path) => path.replace(/^.*[\\/]/, "");

const commonName = (names) => {
  if (names.length === 1) return names[0];
  const heads = names.map((n) => n.split(" - ")[0]);
  if (heads.every((h) => h === heads[0]) && names.some((n) => n.includes(" - "))) return heads[0];
  const words = names.map((n) => n.split(" "));
  let k = 0;
  while (words.every((w) => w.length > k && w[w.length - 1 - k] === words[0][words[0].length - 1 - k])) k++;
  return k > 0 ? words[0].slice(words[0].length - k).join(" ") : names[0];
};

const dungeons = new Map();
const wingsOf = (row) => (Array.isArray(row) ? row[3] : row[4]);
const entries = [...places.instances.flatMap(wingsOf), ...places.unplaced];
for (const row of entries) {
  const [mapID, name, raid, minLevel, maxLevel] = row;
  if (!mapID) continue;
  if (!dungeons.has(mapID)) dungeons.set(mapID, []);
  dungeons.get(mapID).push({ name, raid: !!raid, minLevel, maxLevel });
}

const floorsFor = (mapID) => {
  const rows = [];
  const add = (list, kind, pinKey) => {
    (list ?? []).forEach((f, n) => {
      const floor = { name: f.name ?? null, kind, wing: f.wing ?? null, yards: f.yards ?? null, pinKey, number: n + 1 };
      floor.tiles = kind === "blizzard" ? f.tiles : f.tiles.map(stem);
      rows.push(floor);
    });
  };
  if (blizzard[mapID]) add(blizzard[mapID], "blizzard", mapID);
  else add(drawn[mapID], "drawn", mapID);
  add(minimap[mapID], "minimap", `minimap:${mapID}`);
  return rows;
};

const lua = (v) => {
  if (v === null || v === undefined) return "nil";
  if (typeof v === "number") return String(v);
  if (typeof v === "boolean") return String(v);
  if (typeof v === "string") return JSON.stringify(v);
  if (Array.isArray(v)) return `{${v.map(lua).join(",")}}`;
  const keys = Object.keys(v).sort();
  return `{${keys.map((k) => `${/^[A-Za-z_][A-Za-z0-9_]*$/.test(k) ? k : `[${JSON.stringify(k)}]`}=${lua(v[k])}`).join(",")}}`;
};

const result = {};
let floorCount = 0;
let pinCount = 0;
const skipped = [];
for (const mapID of [...dungeons.keys()].sort((a, b) => a - b)) {
  const wings = dungeons.get(mapID);
  const bosses = places.bosses[mapID] ?? [];
  const floors = floorsFor(mapID);
  const record = {
    name: commonName(wings.map((w) => w.name)),
    raid: wings.some((w) => w.raid),
    minLevel: Math.min(...wings.map((w) => w.minLevel)),
    maxLevel: Math.max(...wings.map((w) => w.maxLevel)),
    bosses,
  };
  if (wings.length > 1) record.wings = wings.map((w) => [w.name, w.minLevel, w.maxLevel]);
  if (floors.length) {
    record.floors = floors.map((f) => {
      const o = { kind: f.kind, tiles: f.tiles };
      if (f.name) o.name = f.name;
      if (f.wing) o.wing = f.wing;
      if (f.yards) o.yards = f.yards;
      return o;
    });
    floorCount += floors.length;
    const pinned = {};
    const slotOf = new Map();
    bosses.forEach((b, n) => {
      if (!slotOf.has(b)) slotOf.set(b, n + 1);
    });
    for (const key of new Set(floors.map((f) => f.pinKey))) {
      const set = pins[key];
      if (!set) continue;
      const offset = floors.findIndex((f) => f.pinKey === key);
      if (offset < 0) continue;
      for (const [boss, [floorIndex, x, y]] of Object.entries(set)) {
        if (!slotOf.has(boss)) {
          skipped.push(`${mapID} ${boss}`);
          continue;
        }
        const into = offset + floorIndex - 1;
        if (floors[into]?.pinKey !== key) continue;
        pinned[boss] = [into + 1, x, y];
        pinCount++;
      }
    }
    const list = Object.entries(pinned)
      .sort((a, b) => slotOf.get(a[0]) - slotOf.get(b[0]))
      .map(([boss, [floor, x, y]]) => [slotOf.get(boss), floor, x, y]);
    if (list.length) record.pins = list;
  }
  result[mapID] = record;
}

const header = [
  "-- @generated by tools/dungeons/build.mjs from OpenMap's Data/Forever tables. Do not edit by hand.",
  "-- Source: OpenMap (https://github.com/openmap-world/openmap), MIT licensed; its notice follows.",
  ...license.split("\n").map((l) => (l ? `--   ${l}` : "--")),
  "--",
  "-- ns.DUNGEONS[instance map id] = { name, raid, minLevel, maxLevel, bosses = { names in game order },",
  "--   wings = { { name, minLevel, maxLevel }, ... } (only when the id holds several),",
  "--   floors = { { kind = \"blizzard\" | \"drawn\" | \"minimap\", tiles = { 12, row-major: file ids, or texture stems },",
  "--     name, wing, yards = { east, south, across } }, ... },",
  "--   pins = { { boss number, floor number, x, y }, ... } (x, y 0..1 across and down the floor's 1002 x 668 picture) }",
];

const body = Object.keys(result).map((id) => `[${id}]=${lua(result[id])},`);
const text = `${header.join("\n")}\nlocal _, ns = ...\n\nns.DUNGEONS = {\n${body.join("\n")}\n}\n`;
writeFileSync(out, text);
if (skipped.length) console.error(`pins with no boss of that name: ${skipped.join("; ")}`);
console.log(`${Object.keys(result).length} dungeons, ${floorCount} floors, ${pinCount} boss pins -> ${out}`);
