#!/usr/bin/env node
// Scarlet's guardrails: fails on code the WoW Forever client cannot run or that defers work the wrong way. Every Lua
// file under addon/ is read whole; `ship` runs this as the `guardrails` gate.
//
//   node tools/guardrails/check.mjs [file.lua ...]
//
// forever-api     A global Forever lacks although it documents a C_ function of that name (forever-lacks.txt, built
//                 by forever-lacks.mjs). Calling, aliasing (`local X = X` too), storing, `_G.X`, `_G["X"]`,
//                 `hooksecurefunc("X", ...)` and `hooksecurefunc(_G, "X", ...)` count. Allowed: a test of the global
//                 (`if X then`, `not X`, `X == nil`, `type(X)`), a table key, and a local or parameter of that name
//                 declared in an earlier statement of the file.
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

import { readdirSync, readFileSync, realpathSync, statSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, "..", "..");
const CHECKS = new Set(["forever-api", "regen-deferral"]);
const TAG = /^guardrails-allow:/;
const TAG_FULL = /^guardrails-allow: ([\w-]+)(?: until (\d{4}-\d{2}-\d{2}))? by ([^\s:](?:[^:]*[^\s:])?): (\S.*)$/;
const UNREGISTER = new Set(["UnregisterEvent", "IsEventRegistered"]);
const BINARY = ["..", "+", "-", "*", "/", "%", "^", "==", "~=", "<", ">", "<=", ">=", ".", ":", ","];
const OPENS = new Map([["(", 1], ["{", 1], ["[", 1], [")", -1], ["}", -1], ["]", -1]]);
const BLOCKS = new Map([["function", 1], ["if", 1], ["do", 1], ["repeat", 1], ["end", -1], ["until", -1]]);
const STATEMENT = ["local", "return", "if", "for", "while", "repeat", "do", "end", "else", "elseif", "until", "break"];
const KEYWORDS = new Set([...STATEMENT, "and", "or", "not", "then", "in", "function", "true", "false", "nil"]);

const isOp = (tok, ...values) => tok?.t === "op" && values.includes(tok.v);
const isName = (tok, ...values) => tok?.t === "name" && values.includes(tok.v);
const depthOf = (tok) => (tok.t === "op" ? OPENS.get(tok.v) : tok.t === "name" ? BLOCKS.get(tok.v) : 0) ?? 0;
const continuesAfter = (tok) => isOp(tok, ...BINARY, "=", "#") || isName(tok, "and", "or", "not");
const continuesBefore = (tok) => tok.t === "str" || isOp(tok, ...BINARY, "[", "{") || isName(tok, "and", "or");
const endsValue = (tok) => tok.t === "num" || tok.t === "str" || isOp(tok, ")", "]", "}", "...")
  || (tok.t === "name" && (!KEYWORDS.has(tok.v) || isName(tok, "end", "true", "false", "nil")));
const endsStatement = (tok, prev) => isOp(tok, ";") || isName(tok, ...STATEMENT)
  || (tok.t === "name" && (!KEYWORDS.has(tok.v) || tok.v === "function") && endsValue(prev))
  || (tok.line > prev.line && !continuesAfter(prev) && !continuesBefore(tok));

function validDate(day) {
  const at = new Date(`${day}T00:00:00Z`);
  return !Number.isNaN(at.getTime()) && at.toISOString().slice(0, 10) === day;
}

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
      const at = line;
      let j = i + 1;
      let v = "";
      while (j < src.length && src[j] !== c && src[j] !== "\n") {
        if (src[j] === "\\") {
          if (src[j + 1] === "\n") line++;
          v += src[j + 1] ?? "";
          j += 2;
        } else {
          v += src[j];
          j++;
        }
      }
      tokens.push({ t: "str", v, line: at });
      i = src[j] === "\n" ? j : j + 1;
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
    if (!m || !CHECKS.has(m[1]) || (m[2] && !validDate(m[2]))) {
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
  const pending = [];
  const open = [];
  const declared = (k) => {
    const names = [];
    while (tokens[k]?.t === "name") {
      names.push(tokens[k].v);
      if (!isOp(tokens[k + 1], ",")) return { names, next: k + 1 };
      k += 2;
    }
    return { names, next: k };
  };
  const hooked = (k) => (isOp(tokens[k - 1], "(") && isName(tokens[k - 2], "hooksecurefunc"))
    || (isOp(tokens[k - 1], ",") && isName(tokens[k - 2], "_G") && isOp(tokens[k - 3], "(")
      && isName(tokens[k - 4], "hooksecurefunc"));
  for (let k = 0; k < tokens.length; k++) {
    const tok = tokens[k];
    const prev = tokens[k - 1];
    const ends = pending.length > 0 && endsStatement(tok, prev);
    for (let p = pending.length - 1; p >= 0; p--) {
      const entry = pending[p];
      if (entry.depth === 0 && ends) {
        for (const n of entry.names) locals.add(n);
        pending.splice(p, 1);
      } else {
        entry.depth += depthOf(tok);
      }
    }
    const step = depthOf(tok);
    if (step === 1) open.push(tok.v);
    else if (step === -1) open.pop();
    if (isName(tok, "local")) {
      if (isName(tokens[k + 1], "function")) {
        if (tokens[k + 2]?.t === "name") locals.add(tokens[k + 2].v);
        continue;
      }
      const { names, next } = declared(k + 1);
      if (!isOp(tokens[next], "=")) {
        for (const n of names) locals.add(n);
        continue;
      }
      pending.push({ names, depth: 0 });
      k = next;
      continue;
    }
    if (isName(tok, "for")) {
      for (const n of declared(k + 1).names) locals.add(n);
      continue;
    }
    if (isName(tok, "function")) {
      let j = k + 1;
      while (j < tokens.length && !isOp(tokens[j], "(")) j++;
      for (j++; j < tokens.length && !isOp(tokens[j], ")"); j++) if (tokens[j].t === "name") locals.add(tokens[j].v);
      continue;
    }
    let name;
    let start = k;
    let end = k;
    if (tok.t === "name" && missing.has(tok.v) && !locals.has(tok.v)) {
      if (isOp(prev, ".", ":")) {
        if (!(isOp(prev, ".") && isName(tokens[k - 2], "_G"))) continue;
        start = k - 2;
      } else if (open.at(-1) === "{" && isOp(prev, "{", ",", ";") && isOp(tokens[k + 1], "=")) {
        continue;
      }
      name = tok.v;
    } else if (tok.t === "str" && missing.has(tok.v)) {
      if (hooked(k)) {
        report(tok.line, `hooksecurefunc hooks ${tok.v}, a global Forever lacks; hook ${missing.get(tok.v)[0]}.${tok.v}`);
        continue;
      }
      if (!(isOp(prev, "[") && isName(tokens[k - 2], "_G") && isOp(tokens[k + 1], "]"))) continue;
      name = tok.v;
      start = k - 2;
      end = k + 1;
    }
    if (!name) continue;
    const before = tokens[start - 1];
    const after = tokens[end + 1];
    const called = after?.t === "str" || isOp(after, "(", ".", ":", "[", "{");
    const test = !called && (isName(after, "then") || isOp(after, "==", "~=") || isName(before, "not")
      || (isOp(before, "(") && isName(tokens[start - 2], "type"))
      || (isName(before, "if", "elseif") && isName(after, "and", "or")));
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
      if (isOp(prev, "==", "~=") || isOp(next, "==", "~=")) continue;
      if (isOp(prev, "(") && tokens[k - 2]?.t === "name" && UNREGISTER.has(tokens[k - 2].v)) continue;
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

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const given = process.argv.slice(2);
  const files = given.length ? given.map((f) => path.resolve(f)) : luaFiles(path.join(ROOT, "addon"));
  const problems = check(files);
  for (const p of problems) console.log(p);
  console.log(`guardrails: ${files.length} Lua files, ${problems.length} problem${problems.length === 1 ? "" : "s"}`);
  process.exit(problems.length ? 1 : 0);
}
