#!/usr/bin/env node
// Scarlet's guardrails: fails on code the WoW Forever client cannot run or that defers work the wrong way. Every Lua
// file under addon/ is read whole; `ship` runs this as the `guardrails` gate.
//
//   node tools/guardrails/check.mjs [file.lua ...]
//
// forever-api     A global Forever lacks although it documents a C_ function of that name (forever-lacks.txt, built
//                 by forever-lacks.mjs). Calling, aliasing, storing, `_G.X`, `_G["X"]` and `hooksecurefunc("X", ...)`
//                 count. Allowed: a test of the global (`if X then`, `not X`, `X == nil`, `type(X)`) and a local or
//                 parameter of that name declared earlier in the file.
// regen-deferral  PLAYER_REGEN_ENABLED registered to run work after combat; ns.Defer is the one way to wait for combat
//                 to end. Registration is a RegisterEvent/RegisterUnitEvent argument, a handler-table key (ns.Listen
//                 registers every key), or the event name stored anywhere else. A file that registers
//                 PLAYER_REGEN_DISABLED as well tracks combat state and passes.
// tag             A malformed exception tag, one past its date, or one that excuses nothing.
//
// An exception is a comment on the line or on the line above:
//   -- guardrails-allow: <check> [until YYYY-MM-DD] by <approver>: <reason>
// Blind spots: a local declared anywhere earlier in the file counts, whatever its scope; names built at runtime
// (`_G[name]`, "PLAYER_REGEN_" .. x) are not seen; a file with one frame tracking combat and another deferring passes.

import { readdirSync, readFileSync, statSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, "..", "..");
const CHECKS = new Set(["forever-api", "regen-deferral"]);
const TAG = /^guardrails-allow:/;
const TAG_FULL = /^guardrails-allow:\s+([\w-]+)(?:\s+until\s+(\d{4}-\d{2}-\d{2}))?\s+by\s+([^:]+?):\s*(\S.*)$/;
const TEST_NEXT = new Set(["then", "==", "~="]);
const UNREGISTER = new Set(["UnregisterEvent", "IsEventRegistered"]);

function lacks() {
  const out = new Map();
  for (const line of readFileSync(path.join(HERE, "forever-lacks.txt"), "utf8").split(/\r?\n/)) {
    if (!line || line.startsWith("#")) continue;
    const [name, ...namespaces] = line.split(" ");
    out.set(name, namespaces);
  }
  return out;
}

function longBracket(src, i) {
  const m = /^\[(=*)\[/.exec(src.slice(i, i + 64));
  if (!m) return null;
  const close = `]${m[1]}]`;
  const end = src.indexOf(close, i + m[0].length);
  return { open: m[0].length, end: end === -1 ? src.length : end + close.length, close: close.length };
}

export function lex(src) {
  const tokens = [];
  const comments = [];
  let line = 1;
  let i = 0;
  const count = (from, to) => {
    for (let k = from; k < to; k++) if (src[k] === "\n") line++;
  };
  while (i < src.length) {
    const c = src[i];
    if (c === "\n") { line++; i++; continue; }
    if (/\s/.test(c)) { i++; continue; }
    if (src.startsWith("--", i)) {
      const at = line;
      const long = longBracket(src, i + 2);
      if (long) {
        comments.push({ line: at, text: src.slice(i + 2 + long.open, long.end - long.close).trim() });
        count(i, i + 2 + (long.end - (i + 2)));
        i = long.end;
      } else {
        const end = src.indexOf("\n", i);
        const stop = end === -1 ? src.length : end;
        comments.push({ line: at, text: src.slice(i + 2, stop).trim() });
        i = stop;
      }
      continue;
    }
    if (c === "[") {
      const long = longBracket(src, i);
      if (long) {
        tokens.push({ t: "str", v: src.slice(i + long.open, long.end - long.close), line });
        count(i, long.end);
        i = long.end;
        continue;
      }
    }
    if (c === '"' || c === "'") {
      let j = i + 1;
      let v = "";
      while (j < src.length && src[j] !== c && src[j] !== "\n") {
        if (src[j] === "\\") { v += src[j + 1] ?? ""; j += 2; } else { v += src[j]; j++; }
      }
      tokens.push({ t: "str", v, line });
      i = j + 1;
      continue;
    }
    const name = /^[A-Za-z_]\w*/.exec(src.slice(i, i + 256));
    if (name) { tokens.push({ t: "name", v: name[0], line }); i += name[0].length; continue; }
    const num = /^(0[xX][\da-fA-F]+|\d*\.?\d+(?:[eE][+-]?\d+)?)/.exec(src.slice(i, i + 64));
    if (num && num[0]) { tokens.push({ t: "num", v: num[0], line }); i += num[0].length; continue; }
    const op = /^(\.\.\.|\.\.|==|~=|<=|>=|.)/s.exec(src.slice(i, i + 3))[0];
    tokens.push({ t: "op", v: op, line });
    i += op.length;
  }
  return { tokens, comments };
}

function tags(file, comments, problems, today) {
  const byLine = new Map();
  for (const c of comments) {
    if (!TAG.test(c.text)) continue;
    const m = TAG_FULL.exec(c.text);
    if (!m || !CHECKS.has(m[1])) {
      problems.push(`${file}:${c.line}: [tag] write it as "guardrails-allow: <${[...CHECKS].join("|")}> [until YYYY-MM-DD] by <approver>: <reason>"`);
      continue;
    }
    if (m[2] && m[2] < today) problems.push(`${file}:${c.line}: [tag] expired on ${m[2]}: fix the code or renew the tag`);
    byLine.set(c.line, { line: c.line, check: m[1], used: false });
  }
  return byLine;
}

function excused(byLine, line, check) {
  for (const at of [line, line - 1]) {
    const tag = byLine.get(at);
    if (tag && tag.check === check) {
      tag.used = true;
      return true;
    }
  }
  return false;
}

function foreverApi(tokens, missing, report) {
  const locals = new Set();
  const declare = (k) => {
    for (; k < tokens.length && tokens[k].t === "name"; k += 2) {
      locals.add(tokens[k].v);
      if (tokens[k + 1]?.v !== ",") break;
    }
  };
  for (let k = 0; k < tokens.length; k++) {
    const tok = tokens[k];
    const prev = tokens[k - 1];
    if (tok.v === "local" && tok.t === "name") {
      declare(tokens[k + 1]?.v === "function" ? k + 2 : k + 1);
      continue;
    }
    if (tok.v === "for" && tok.t === "name") { declare(k + 1); continue; }
    if (tok.v === "function" && tok.t === "name") {
      let j = k + 1;
      while (j < tokens.length && tokens[j].v !== "(") j++;
      for (j++; j < tokens.length && tokens[j].v !== ")"; j++) if (tokens[j].t === "name") locals.add(tokens[j].v);
      continue;
    }
    let name;
    let start = k;
    let end = k;
    if (tok.t === "name" && missing.has(tok.v) && !locals.has(tok.v)) {
      if (prev?.v === "." || prev?.v === ":") {
        if (!(prev.v === "." && tokens[k - 2]?.v === "_G")) continue;
        start = k - 2;
      }
      name = tok.v;
    } else if (tok.t === "str" && missing.has(tok.v)) {
      if (prev?.v === "(" && tokens[k - 2]?.v === "hooksecurefunc") {
        report(tok.line, `hooksecurefunc("${tok.v}") hooks a global Forever lacks; hook ${missing.get(tok.v)[0]}.${tok.v}`);
        continue;
      }
      if (!(prev?.v === "[" && tokens[k - 2]?.v === "_G" && tokens[k + 1]?.v === "]")) continue;
      name = tok.v;
      start = k - 2;
      end = k + 1;
    }
    if (!name) continue;
    const before = tokens[start - 1];
    const after = tokens[end + 1];
    const test = TEST_NEXT.has(after?.v) || before?.v === "not" || (before?.v === "(" && tokens[start - 2]?.v === "type")
      || ((before?.v === "if" || before?.v === "elseif") && (after?.v === "and" || after?.v === "or"));
    if (test) continue;
    report(tok.line, `${name} does not exist on Forever; call ${missing.get(name).map((ns) => `${ns}.${name}`).join(" or ")}`);
  }
}

function regenSites(tokens, event) {
  const sites = [];
  for (let k = 0; k < tokens.length; k++) {
    const tok = tokens[k];
    if (tok.v !== event || (tok.t !== "name" && tok.t !== "str")) continue;
    const prev = tokens[k - 1];
    const next = tokens[k + 1];
    if (tok.t === "str") {
      if (prev?.v === "==" || prev?.v === "~=" || next?.v === "==" || next?.v === "~=") continue;
      if (prev?.v === "(" && UNREGISTER.has(tokens[k - 2]?.v)) continue;
    }
    sites.push(tok.line);
  }
  return sites;
}

function luaFiles(dir) {
  const out = [];
  for (const name of readdirSync(dir).sort()) {
    const full = path.join(dir, name);
    if (statSync(full).isDirectory()) out.push(...luaFiles(full));
    else if (name.endsWith(".lua")) out.push(full);
  }
  return out;
}

export function check(files, today = new Date().toISOString().slice(0, 10)) {
  const missing = lacks();
  const problems = [];
  for (const full of files) {
    const file = path.relative(ROOT, full).split(path.sep).join("/");
    const { tokens, comments } = lex(readFileSync(full, "utf8").replace(/\r/g, ""));
    const byLine = tags(file, comments, problems, today);
    const report = (check) => (line, message) => {
      if (!excused(byLine, line, check)) problems.push(`${file}:${line}: [${check}] ${message}`);
    };
    foreverApi(tokens, missing, report("forever-api"));
    if (!regenSites(tokens, "PLAYER_REGEN_DISABLED").length) {
      const deferral = report("regen-deferral");
      for (const line of regenSites(tokens, "PLAYER_REGEN_ENABLED")) {
        deferral(line, "PLAYER_REGEN_ENABLED runs work after combat; call ns.Defer(key, fn) instead");
      }
    }
    for (const tag of byLine.values()) {
      if (!tag.used) problems.push(`${file}:${tag.line}: [tag] excuses nothing on its line or the next; delete it`);
    }
  }
  return problems;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const given = process.argv.slice(2);
  const files = given.length ? given.map((f) => path.resolve(f)) : luaFiles(path.join(ROOT, "addon"));
  const problems = check(files);
  for (const p of problems) console.log(p);
  console.log(`guardrails: ${files.length} Lua files, ${problems.length} problem${problems.length === 1 ? "" : "s"}`);
  process.exit(problems.length ? 1 : 0);
}
