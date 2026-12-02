#!/usr/bin/env node
// Builds tools/guardrails/forever-lacks.txt: the globals the WoW Forever client does not have although it documents a
// C_ function of the same name, so code must call the C_ form. check.mjs reads the file.
//
//   node tools/guardrails/forever-lacks.mjs --docs <Blizzard_APIDocumentationGenerated> --ui <Interface/AddOns> --build <version>
//
// --docs is the Forever client's API documentation export and --ui its Interface/AddOns export (the same inputs as
// tools/apimap.py). A name is listed when a C_ namespace below documents it, the documentation has no global of that
// name, and no Lua file the Forever client loads calls it bare or defines it. Files for other clients (Classic, Cata,
// Mists, Wrath, Vanilla, TBC, Standard and the like, by folder or file name) are skipped. The spec globals the addon
// standard names are always listed: Forever has only their C_SpecializationInfo forms.

import { readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const OUT = path.join(HERE, "forever-lacks.txt");

const NAMESPACES = new Set([
  "C_AddOns", "C_Bank", "C_ChatInfo", "C_Container", "C_CurrencyInfo", "C_CVar", "C_Item", "C_ItemSocketInfo",
  "C_LootHistory", "C_MerchantFrame", "C_Minimap", "C_MountJournal", "C_PaperDollInfo", "C_PartyInfo", "C_PetInfo",
  "C_PetJournal", "C_PvP", "C_QuestLog", "C_Reputation", "C_Sound", "C_SpecializationInfo", "C_Spell", "C_SpellBook",
  "C_StableInfo", "C_ToyBox", "C_TradeInfo", "C_TradeSkillUI", "C_UnitAuras",
]);
const STANDARD = {
  GetActiveSpecGroup: "C_SpecializationInfo",
  GetSpecialization: "C_SpecializationInfo",
  GetSpecializationInfo: "C_SpecializationInfo",
  GetTalentInfo: "C_SpecializationInfo",
};
const OTHER_CLIENT = /(^|[\\/_])(Classic|Cata|Mists|Wrath|Vanilla|TBC|Standard|Mainline_Only|WoWLabs|WoWHack)([\\/_.]|$)/;

function args(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i += 2) {
    const key = argv[i].replace(/^--/, "");
    if (!["docs", "ui", "build"].includes(key) || argv[i + 1] === undefined) throw new Error(`usage: --docs <dir> --ui <dir> --build <version>`);
    out[key] = argv[i + 1];
  }
  for (const key of ["docs", "ui", "build"]) if (!out[key]) throw new Error(`missing --${key}`);
  return out;
}

function luaFiles(dir, skip) {
  const files = [];
  for (const name of readdirSync(dir)) {
    const full = path.join(dir, name);
    if (skip(full)) continue;
    if (statSync(full).isDirectory()) files.push(...luaFiles(full, skip));
    else if (name.endsWith(".lua")) files.push(full);
  }
  return files;
}

function documented(docs) {
  const byName = new Map();
  const globals = new Set();
  for (const file of luaFiles(docs, () => false)) {
    const src = readFileSync(file, "utf8").replace(/\r/g, "");
    const ns = src.match(/Namespace\s*=\s*"(\w+)"/)?.[1];
    const body = src.split("Functions =")[1]?.split("Events =")[0];
    if (!body) continue;
    for (const m of body.matchAll(/^\t\t\{\s*\n\t\t\tName\s*=\s*"(\w+)"/gm)) {
      if (!ns) globals.add(m[1]);
      else if (NAMESPACES.has(ns)) (byName.get(m[1]) ?? byName.set(m[1], new Set()).get(m[1])).add(ns);
    }
  }
  return { byName, globals };
}

function usedBare(ui) {
  const names = new Set();
  const skip = (full) => /Blizzard_APIDocumentationGenerated/.test(full) || OTHER_CLIENT.test(path.relative(ui, full));
  for (const file of luaFiles(ui, skip)) {
    const src = readFileSync(file, "utf8").replace(/\r/g, "").replace(/--[^\n]*/g, "");
    for (const m of src.matchAll(/(?<![\w.:"'])([A-Z]\w*)\s*\(/g)) names.add(m[1]);
    for (const m of src.matchAll(/^\s*(?:function\s+([A-Z]\w*)\s*\(|([A-Z]\w*)\s*=)/gm)) names.add(m[1] ?? m[2]);
  }
  return names;
}

const opt = args(process.argv.slice(2));
const { byName, globals } = documented(opt.docs);
const bare = usedBare(opt.ui);
const rows = new Map(Object.entries(STANDARD).map(([name, ns]) => [name, [ns]]));
for (const [name, nss] of byName) {
  if (globals.has(name) || bare.has(name)) continue;
  rows.set(name, [...nss].sort());
}
const lines = [...rows.keys()].sort().map((name) => `${name} ${rows.get(name).join(" ")}`);
writeFileSync(OUT, [
  `# Globals WoW Forever ${opt.build} lacks, each with the C_ namespace that documents a function of the same name.`,
  "# Built by tools/guardrails/forever-lacks.mjs from the client's API documentation and UI code; do not edit by hand.",
  ...lines,
  "",
].join("\n"));
console.log(`${lines.length} names written to ${path.relative(process.cwd(), OUT)}`);
