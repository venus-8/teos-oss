// Writes server/spec_values.blood from spec/gen/spec.json.
// bun server/tools/gen.ts          write
// bun server/tools/gen.ts --check  exit 1 when the file is stale
// Patterns of the spec become DFA functions, so the server needs no regex library.
import { existsSync, readFileSync, writeFileSync } from "node:fs";

const spec = JSON.parse(readFileSync(`${import.meta.dir}/../../spec/gen/spec.json`, "utf8"));
const target = `${import.meta.dir}/../spec_values.blood`;

// ---- regex subset -> DFA over bytes
type Node = { eps: number[]; edges: { set: Set<number>; to: number }[] };
function compile(patterns: string[]) {
  const nodes: Node[] = [];
  const node = () => nodes.push({ eps: [], edges: [] }) - 1;
  const all = () => new Set(Array.from({ length: 256 }, (_, i) => i));
  const start = node();
  const accept = node();
  for (const p of patterns) {
    if (!p.startsWith("^")) throw new Error("unanchored pattern " + p);
    const open = !p.endsWith("$");
    const src = p.slice(1, open ? p.length : -1);
    let i = 0;
    type Frag = () => [number, number];
    const alt = (): Frag => {
      const list = [seq()];
      while (src[i] === "|") { i++; list.push(seq()); }
      return () => {
        const a = node(), b = node();
        for (const f of list) { const [x, y] = f(); nodes[a].eps.push(x); nodes[y].eps.push(b); }
        return [a, b];
      };
    };
    const seq = (): Frag => {
      const list: Frag[] = [];
      while (i < src.length && src[i] !== "|" && src[i] !== ")") list.push(quant(atom()));
      return () => {
        const a = node();
        let end = a;
        for (const f of list) { const [x, y] = f(); nodes[end].eps.push(x); end = y; }
        return [a, end];
      };
    };
    const charset = (set: Set<number>): Frag => () => {
      const a = node(), b = node();
      nodes[a].edges.push({ set, to: b });
      return [a, b];
    };
    const atom = (): Frag => {
      const c = src[i++];
      if (c === "(") { const f = alt(); if (src[i++] !== ")") throw new Error("( in " + p); return f; }
      if (c === "[") {
        if (src[i] === "^") throw new Error("negated class in " + p);
        const set = new Set<number>();
        while (src[i] !== "]") {
          if (i >= src.length) throw new Error("[ in " + p);
          let a = src[i++];
          if (a === "\\") a = src[i++];
          if (src[i] === "-" && src[i + 1] !== "]") {
            const b = src[i + 1]; i += 2;
            for (let k = a.charCodeAt(0); k <= b.charCodeAt(0); k++) set.add(k);
          } else set.add(a.charCodeAt(0));
        }
        i++;
        return charset(set);
      }
      if (c === "\\") {
        const e = src[i++];
        if (/[A-Za-z0-9]/.test(e)) throw new Error("escape \\" + e + " in " + p);
        return charset(new Set([e.charCodeAt(0)]));
      }
      if (".*+?{}^$".includes(c)) throw new Error(c + " in " + p);
      return charset(new Set([c.charCodeAt(0)]));
    };
    const quant = (f: Frag): Frag => {
      let min = 1, max = 1;
      const c = src[i];
      if (c === "?") { min = 0; i++; }
      else if (c === "*") { min = 0; max = Infinity; i++; }
      else if (c === "+") { max = Infinity; i++; }
      else if (c === "{") {
        const m = /^\{(\d+)(,(\d*))?\}/.exec(src.slice(i));
        if (!m) throw new Error("{ in " + p);
        min = Number(m[1]); max = m[2] === undefined ? min : m[3] === "" ? Infinity : Number(m[3]);
        i += m[0].length;
      } else return f;
      return () => {
        const a = node();
        let end = a;
        for (let k = 0; k < min; k++) { const [x, y] = f(); nodes[end].eps.push(x); end = y; }
        const b = node();
        if (max === Infinity) {
          const [x, y] = f();
          nodes[end].eps.push(x, b); nodes[y].eps.push(x, b);
        } else {
          for (let k = min; k < max; k++) { const [x, y] = f(); nodes[end].eps.push(x, b); end = y; }
          nodes[end].eps.push(b);
        }
        return [a, b];
      };
    };
    const [x, y] = alt()();
    if (i !== src.length) throw new Error("trailing text in " + p);
    nodes[start].eps.push(x);
    if (open) { nodes[y].edges.push({ set: all(), to: y }); }
    nodes[y].eps.push(accept);
  }
  const closure = (s: number[]) => {
    const seen = new Set(s), todo = [...s];
    while (todo.length) for (const t of nodes[todo.pop()!].eps) if (!seen.has(t)) { seen.add(t); todo.push(t); }
    return [...seen].sort((a, b) => a - b);
  };
  const states = [closure([start])];
  const ids = new Map([[states[0].join(), 0]]);
  const trans: number[][] = [];
  for (let s = 0; s < states.length; s++) {
    const row: number[] = [];
    for (let c = 0; c < 256; c++) {
      const to = states[s].flatMap((n) => nodes[n].edges.filter((e) => e.set.has(c)).map((e) => e.to));
      if (!to.length) { row.push(-1); continue; }
      const set = closure(to), key = set.join();
      if (!ids.has(key)) { ids.set(key, states.length); states.push(set); }
      row.push(ids.get(key)!);
    }
    trans.push(row);
  }
  return { trans, accepting: states.map((s) => s.includes(accept)) };
}

const DEAD = 65535;
function emitMatcher(name: string, patterns: string[]) {
  const { trans, accepting } = compile(patterns);
  const arms = trans.map((row, s) => {
    const ranges: { lo: number; hi: number; to: number }[] = [];
    for (let c = 0; c < 256; c++) {
      if (row[c] < 0) continue;
      const last = ranges[ranges.length - 1];
      if (last && last.to === row[c] && last.hi === c - 1) last.hi = c;
      else ranges.push({ lo: c, hi: c, to: row[c] });
    }
    if (!ranges.length) return "";
    const tests = ranges.map((r) => {
      const cond = r.lo === r.hi ? `c == ${r.lo}` : r.lo === 0 ? (r.hi === 255 ? "true" : `c <= ${r.hi}`) : r.hi === 255 ? `c >= ${r.lo}` : `c >= ${r.lo} && c <= ${r.hi}`;
      return `if ${cond} { ${r.to} }`;
    });
    return `        ${s} => ${tests.join(" else ")} else { ${DEAD} }\n`;
  }).join("");
  const final = accepting.map((a, s) => (a ? s : -1)).filter((s) => s >= 0);
  return `priv fn ${name}_step(state: u32, c: u8) -> u32 {
    match state {
${arms}        _ => ${DEAD}
    }
}

priv fn ${name}_final(state: u32) -> bool {
    match state {
        ${final.join(" | ")} => true
        _ => false
    }
}

pub fn ${name}(s: [u8]) -> bool {
    let n = s.len()
    loop (i: u64 = 0, state: u32 = 0) {
        if i >= n { break ${name}_final(state) }
        let next = ${name}_step(state, s[i])
        if next == ${DEAD} { break false }
        continue(i + 1, next)
    }
}
`;
}

// ---- values
const q = (s: string) => {
  if (!/^[ -~]*$/.test(s) || s.includes("$")) throw new Error("text needs escaping: " + s);
  return JSON.stringify(s);
};
const up = (s: string) => s.replace(/[^A-Za-z0-9]+/g, "_").toUpperCase();
const num = (v: unknown) => {
  if (!Number.isSafeInteger(v) || (v as number) < 0) throw new Error("not a number: " + v);
  return String(v);
};
const strs = (name: string, doc: string, list: string[]) =>
  `/// ${doc}\npub const ${name}: [str; ${list.length}] = [${list.map(q).join(", ")}]\n`;

const out: string[] = [
  "// Generated by tools/gen.ts from spec/gen/spec.json. Do not edit.",
  "namespace teos.values",
  "",
  "// Settings. A name is the variable; DEFAULT, MIN, MAX exist where the spec gives them.",
];
const kinds: Record<string, string> = { directory: "Directory", integer: "Integer", listen: "Listen" };
out.push(`@derive(Copy, Eq)\npub enum Kind {\n    ${Object.values(kinds).join("\n    ")}\n}\n`);
const settings = Object.values<any>(spec.settings);
for (const s of settings) {
  if (!kinds[s.type]) throw new Error("unknown setting type " + s.type);
  if (s.default !== undefined) out.push(`pub const ${s.name}_DEFAULT: ${typeof s.default === "number" ? "u64 = " + num(s.default) : "str = " + q(s.default)}`);
  if (s.min !== undefined) out.push(`pub const ${s.name}_MIN: u64 = ${num(s.min)}`);
  if (s.max !== undefined) out.push(`pub const ${s.name}_MAX: u64 = ${num(s.max)}`);
}
out.push("");
out.push(strs("SETTING_NAMES", "In the order of the spec.", settings.map((s) => s.name)));
out.push(`pub fn setting_kind(name: str) -> Kind {\n    match name {\n${settings.map((s) => `        ${q(s.name)} => .${kinds[s.type]}`).join("\n")}\n        _ => .Integer\n    }\n}\n`);
out.push(`pub fn setting_required(name: str) -> bool {\n    match name {\n${settings.filter((s) => s.required).map((s) => `        ${q(s.name)} => true`).join("\n")}\n        _ => false\n    }\n}\n`);
for (const [fn, key] of [["setting_min", "min"], ["setting_max", "max"]]) {
  out.push(`/// Zero for a setting without one.\npub fn ${fn}(name: str) -> u64 {\n    match name {\n${settings.filter((s) => s[key] !== undefined).map((s) => `        ${q(s.name)} => ${num(s[key])}`).join("\n")}\n        _ => 0\n    }\n}\n`);
}

out.push(`pub const FAMILY_PREFIX: str = ${q(spec.reserved.family_prefix)}\n`);
out.push(strs("RESERVED_PREFIXES", "Kept for later use.", Object.keys(spec.reserved.prefixes)));

out.push("// Limits.");
for (const l of Object.values<any>(spec.limits)) {
  out.push(`pub const ${up(l.name)}: ${typeof l.value === "number" ? "u64 = " + num(l.value) : "str = " + q(l.value)}`);
}
out.push("");

out.push("// Methods (HT-13) and header values of the response shapes.");
const shapes: Record<string, any> = spec.shapes;
const allow = (n: string) => shapes[n].headers.Allow.set as string[];
out.push(strs("METHODS", "Served methods.", allow("options_file")));
out.push(`pub const ALLOW_FILE: str = ${q(allow("options_file").join(", "))}`);
out.push(`pub const ALLOW_DIRECTORY: str = ${q(allow("options_directory").join(", "))}`);
out.push(`pub const ALLOW_METHOD_REFUSED: str = ${q(allow("method_refused").join(", "))}`);
out.push(`pub const DAV_HEADER: str = ${q(shapes.options_file.headers.DAV)}`);
out.push(`pub const ACCEPT_RANGES: str = ${q(shapes.file.headers["Accept-Ranges"])}`);
out.push(`pub const RETRY_AFTER: str = ${q(shapes.overload.headers["Retry-After"])}`);
out.push(`pub const DAV_ERROR_DEPTH: str = ${q(shapes.depth_refused.body.dav_error)}\n`);
out.push("// Status of each response shape.");
for (const [n, s] of Object.entries<any>(shapes)) out.push(`pub const STATUS_${up(n)}: u16 = ${num(s.status)}`);
const statuses: number[] = spec.scenarios["SC-1"].always.statuses;
out.push("");
out.push(`/// Every status the server may send.\npub const STATUSES: [u16; ${statuses.length}] = [${statuses.map(num).join(", ")}]\n`);

out.push("// Content types (GE-5). The extension is given in lower case, without the dot.");
out.push(`pub const MIME_FALLBACK: str = ${q(spec.mime.fallback)}\n`);
out.push(`pub fn mime_by_extension(ext: str) -> str {\n    match ext {\n${Object.entries<string>(spec.mime.by_extension).map(([e, t]) => `        ${q(e)} => ${q(t)}`).join("\n")}\n        _ => MIME_FALLBACK\n    }\n}\n`);

out.push("// Forms of setting values (PR-5) and the ignored names, as DFAs of the patterns of the spec.");
out.push(emitMatcher("form_directory", [spec.formats.directory]));
out.push(emitMatcher("form_integer", [spec.formats.integer]));
out.push(emitMatcher("form_listen", [spec.formats.listen]));
out.push(emitMatcher("ignored_name", Object.values<any>(spec.ignored).map((x) => x.pattern)));

const text = out.join("\n");
if (process.argv.includes("--check")) {
  if (!existsSync(target) || readFileSync(target, "utf8") !== text) {
    console.error("stale: server/spec_values.blood; run bun server/tools/gen.ts");
    process.exit(1);
  }
} else {
  writeFileSync(target, text);
}
