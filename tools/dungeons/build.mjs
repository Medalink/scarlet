#!/usr/bin/env node
// build.mjs <OpenMap folder> [--out FILE] | --enrich [--out FILE]: writes addon/Scarlet/DungeonData.lua, the catalog of
// dungeons and raids the Dungeons page shows: per instance map id its name, raid flag, level range, wings, bosses (game
// encounter id, name, wing, portrait) in game order, rare spawns, floors (name, yards, tile file ids or tile texture
// stems) and boss pins. A drawn floor's artist credit is left out. With an OpenMap folder it reads OpenMap's
// Data/Forever tables Places.lua, DungeonMaps.lua, DungeonDrawn.lua, DungeonMinimap.lua and DungeonBosses.lua
// (OpenMap is MIT licensed: its notice is copied into the header of the file this writes). With --enrich it keeps the
// floors, pins and license header of the file already written and only replaces the bosses, wings and rares. Both
// modes merge tools/dungeons/forever-meta.json. Facts only, keys sorted, so a second run changes nothing. Node only,
// no packages.
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const at = args.indexOf("--out");
const out = resolve(at < 0 ? join(here, "../../addon/Scarlet/DungeonData.lua") : args.splice(at, 2)[1]);
const enrichAt = args.indexOf("--enrich");
const enrich = enrichAt >= 0;
if (enrich) args.splice(enrichAt, 1);
const root = args[0];
if (enrich ? args.length !== 0 : !root || args.length !== 1) {
  console.error("usage: node tools/dungeons/build.mjs <OpenMap folder> [--out FILE]\n       node tools/dungeons/build.mjs --enrich [--out FILE]");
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

const lua = (v) => {
  if (v === null || v === undefined) return "nil";
  if (typeof v === "number") return String(v);
  if (typeof v === "boolean") return String(v);
  if (typeof v === "string") return JSON.stringify(v);
  if (Array.isArray(v)) return `{${v.map(lua).join(",")}}`;
  const keys = Object.keys(v).sort();
  return `{${keys.map((k) => `${/^[A-Za-z_][A-Za-z0-9_]*$/.test(k) ? k : `[${JSON.stringify(k)}]`}=${lua(v[k])}`).join(",")}}`;
};

const meta = JSON.parse(readFileSync(join(here, "forever-meta.json"), "utf8"));
const BOSS_ALIASES = { gelihast: "geilhast" };
const norm = (name) => {
  const n = String(name).toLowerCase().replace(/[^a-z0-9]/g, "");
  return BOSS_ALIASES[n] ?? n;
};

const bases = new Map();
const skipped = [];
let header;

if (enrich) {
  const existing = readFileSync(out, "utf8");
  const old = new LuaTables(existing).assignment("ns.DUNGEONS");
  const lines = existing.split("\n");
  const schemaAt = lines.findIndex((l) => l.startsWith("-- ns.DUNGEONS["));
  if (schemaAt < 0) throw new Error("no schema comment in the existing file");
  header = lines.slice(0, schemaAt);
  for (const [key, d] of Object.entries(old)) {
    const names = d.bosses.map((b) => (typeof b === "string" ? b : b.name));
    const base = { name: d.name, raid: d.raid, minLevel: d.minLevel, maxLevel: d.maxLevel };
    if (d.floors) base.floors = d.floors;
    if (d.pins) base.pins = d.pins.map(([n, floor, x, y]) => ({ boss: names[n - 1], floor, x, y }));
    bases.set(Number(key), base);
  }
} else {
  const places = parse("Data/Forever/Places.lua", "ns.MapPlaces");
  const blizzard = parse("Data/Forever/DungeonMaps.lua", "ns.MapDungeonMaps");
  const drawn = parse("Data/Forever/DungeonDrawn.lua", "ns.MapDungeonDrawn", { P: "", "ns.Media.tex": "" });
  const minimap = parse("Data/Forever/DungeonMinimap.lua", "ns.MapDungeonMinimap", { P: "", "ns.Media.tex": "" });
  const pins = parse("Data/Forever/DungeonBosses.lua", "ns.MapDungeonBosses");
  const license = readFileSync(join(root, "LICENSE.txt"), "utf8").trim();
  header = [
    "-- @generated by tools/dungeons/build.mjs from OpenMap's Data/Forever tables. Do not edit by hand.",
    "-- Source: OpenMap (https://github.com/openmap-world/openmap), MIT licensed; its notice follows.",
    ...license.split("\n").map((l) => (l ? `--   ${l}` : "--")),
    "--",
  ];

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

  for (const mapID of [...dungeons.keys()].sort((a, b) => a - b)) {
    const wings = dungeons.get(mapID);
    const bosses = places.bosses[mapID] ?? [];
    const floors = floorsFor(mapID);
    const base = {
      name: commonName(wings.map((w) => w.name)),
      raid: wings.some((w) => w.raid),
      minLevel: Math.min(...wings.map((w) => w.minLevel)),
      maxLevel: Math.max(...wings.map((w) => w.maxLevel)),
    };
    if (floors.length) {
      base.floors = floors.map((f) => {
        const o = { kind: f.kind, tiles: f.tiles };
        if (f.name) o.name = f.name;
        if (f.wing) o.wing = f.wing;
        if (f.yards) o.yards = f.yards;
        return o;
      });
      base.pins = [];
      for (const key of new Set(floors.map((f) => f.pinKey))) {
        const set = pins[key];
        if (!set) continue;
        const offset = floors.findIndex((f) => f.pinKey === key);
        if (offset < 0) continue;
        for (const [boss, [floorIndex, x, y]] of Object.entries(set)) {
          if (!bosses.includes(boss)) {
            skipped.push(`${mapID} ${boss}`);
            continue;
          }
          const into = offset + floorIndex - 1;
          if (floors[into]?.pinKey !== key) continue;
          base.pins.push({ boss, floor: into + 1, x, y });
        }
      }
    }
    bases.set(mapID, base);
  }
}

const result = {};
let floorCount = 0;
let pinCount = 0;
const ids = [...new Set([...bases.keys(), ...Object.keys(meta).map(Number)])].sort((a, b) => a - b);
for (const mapID of ids) {
  const base = bases.get(mapID);
  const m = meta[mapID];
  const record = {
    name: base?.name ?? m.name,
    raid: base?.raid ?? m.raid,
    minLevel: base?.minLevel ?? m.minLevel,
    maxLevel: base?.maxLevel ?? m.maxLevel,
    bosses: m ? m.bosses.map((b) => ({ ...b })) : [],
  };
  if (m?.wings?.length > 1) record.wings = m.wings.map((w) => ({ ...w }));
  if (m?.separateWings) record.separateWings = true;
  if (m?.rares?.length) record.rares = m.rares.map((r) => ({ ...r }));
  if (base?.floors) {
    record.floors = base.floors;
    floorCount += base.floors.length;
    const slotOf = new Map();
    record.bosses.forEach((b, n) => {
      if (!slotOf.has(norm(b.name))) slotOf.set(norm(b.name), n + 1);
    });
    const list = [];
    for (const p of base.pins ?? []) {
      const slot = slotOf.get(norm(p.boss));
      if (!slot) {
        skipped.push(`${mapID} ${p.boss}`);
        continue;
      }
      list.push([slot, p.floor, p.x, p.y]);
      pinCount++;
    }
    list.sort((a, b) => a[0] - b[0] || a[1] - b[1]);
    if (list.length) record.pins = list;
  }
  result[mapID] = record;
}

const schema = [
  "-- ns.DUNGEONS[instance map id] = { name, raid, minLevel, maxLevel,",
  "--   bosses = { { id = game encounter id, name, wing, rare = true, npc = creature id, display = portrait id }, ... } in game order,",
  "--   wings = { { name, short, minLevel, maxLevel, subzones = { area names } }, ... } (only when the id holds several),",
  "--   rares = { { npc, name, wing }, ... } (rare spawns that are not encounters),",
  '--   floors = { { kind = "blizzard" | "drawn" | "minimap", tiles = { 12, row-major: file ids, or texture stems },',
  "--     name, wing, yards = { east, south, across } }, ... },",
  "--   pins = { { boss number, floor number, x, y }, ... } (x, y 0..1 across and down the floor's 1002 x 668 picture) }",
];
header = header.map((l) =>
  l.startsWith("-- @generated by")
    ? "-- @generated by tools/dungeons/build.mjs from OpenMap's Data/Forever tables and tools/dungeons/forever-meta.json. Do not edit by hand."
    : l,
);

const body = Object.keys(result).map((id) => `[${id}]=${lua(result[id])},`);
const text = `${[...header, ...schema].join("\n")}\nlocal _, ns = ...\n\nns.DUNGEONS = {\n${body.join("\n")}\n}\n`;
writeFileSync(out, text);
if (skipped.length) console.error(`pins with no boss of that name: ${skipped.join("; ")}`);
console.log(`${Object.keys(result).length} dungeons, ${floorCount} floors, ${pinCount} boss pins -> ${out}`);
