// Matchers, body kinds, byte notations, substitution and RE2 patterns of the spec.
import type { Problem, Reply } from "./types";
import type { Tree } from "./tree";
import { clark, parseXml } from "./xml";

export type Ctx = {
  spec: any;
  tree?: Tree;
  port?: number;
  saved?: Map<string, Reply>;
  /** Headers of the response under check, for same_as_header. */
  headers?: [string, string][];
};

export const header = (headers: [string, string][], name: string): string[] =>
  headers.filter(([n]) => n.toLowerCase() === name.toLowerCase()).map(([, v]) => v);

/** name.Header of a saved response. */
export function savedHeader(ref: string, ctx: Ctx): string {
  const dot = ref.indexOf(".");
  const reply = ctx.saved?.get(ref.slice(0, dot));
  if (!reply) throw new Error(`no saved response for ${ref}`);
  const values = header(reply.headers, ref.slice(dot + 1));
  if (!values.length) throw new Error(`saved response has no header for ${ref}`);
  return values[0]!;
}

/** An RE2 pattern as a JavaScript one for latin1 text. Throws on what has no safe conversion. */
export function re2(pattern: string): RegExp {
  let source = pattern;
  let flags = "";
  const lead = /^\(\?i\)/.exec(source);
  if (lead) { flags = "i"; source = source.slice(lead[0].length); }
  let out = "";
  let inClass = false;
  const scoped: { depth: number }[] = [];
  let depth = 0;
  const fold = () => scoped.length > 0;
  for (let i = 0; i < source.length; i++) {
    const c = source[i]!;
    if (c === "\\") {
      const hex = /^\\x\{([0-9a-fA-F]+)\}/.exec(source.slice(i));
      if (hex) {
        const n = parseInt(hex[1]!, 16);
        if (n > 0xffff) throw new Error(`cannot convert \\x{${hex[1]}} in ${pattern}`);
        out += "\\u" + n.toString(16).padStart(4, "0");
        i += hex[0].length - 1;
        continue;
      }
      const next = source[i + 1] ?? "";
      if (next === "A" && !inClass) out += "^";
      else if (next === "z" && !inClass) out += "$";
      else if ("QEpPCa".includes(next)) throw new Error(`cannot convert \\${next} in ${pattern}`);
      else out += c + next;
      i++;
      continue;
    }
    if (inClass) {
      if (c === "[" && source[i + 1] === ":") throw new Error(`cannot convert a POSIX class in ${pattern}`);
      if (c === "]") inClass = false;
      else if (fold() && /[A-Za-z]/.test(c)) {
        if (source[i + 1] === "-" || source[i - 1] === "-") throw new Error(`cannot convert a letter range under (?i:) in ${pattern}`);
        out += c.toLowerCase() + c.toUpperCase();
        continue;
      }
      out += c;
      continue;
    }
    if (c === "[") {
      inClass = true;
      out += c;
      if (source[i + 1] === "^") { out += "^"; i++; }
      if (source[i + 1] === "]") { out += "\\]"; i++; }
      continue;
    }
    if (c === "(") {
      depth++;
      const rest = source.slice(i);
      if (rest.startsWith("(?i:")) { scoped.push({ depth }); out += "(?:"; i += 3; continue; }
      if (rest.startsWith("(?P<")) { out += "(?<"; i += 3; continue; }
      if (rest.startsWith("(?") && !/^\(\?(:|<[A-Za-z_])/.test(rest)) throw new Error(`cannot convert inline flags in ${pattern}`);
      out += c;
      continue;
    }
    if (c === ")") {
      if (scoped.at(-1)?.depth === depth) scoped.pop();
      depth--;
      out += c;
      continue;
    }
    if (c === ".") { out += "[^\\n]"; continue; }
    if (fold() && /[A-Za-z]/.test(c)) { out += `[${c.toLowerCase()}${c.toUpperCase()}]`; continue; }
    out += c;
  }
  return new RegExp(out, flags);
}

const show = (v: unknown): string => (v === undefined ? "nothing" : JSON.stringify(v).slice(0, 300));
const members = (v: string): string[] => v.split(",").map((m) => m.trim()).filter(Boolean).sort();

/** value: undefined when the header or field is not there. */
export function matchValue(matcher: any, value: string | number | null | undefined, ctx: Ctx): Problem[] {
  const wrong = (want: string): Problem[] => [`${want}, got ${show(value)}`];
  if (matcher === null) return value === null ? [] : wrong("expected null");
  if (typeof matcher === "string" || typeof matcher === "number") {
    const want = typeof matcher === "string" ? substitute(matcher, ctx) : matcher;
    return value === want ? [] : wrong(`expected ${show(want)}`);
  }
  if (matcher.absent) return value === undefined ? [] : wrong("expected no header");
  if (value === undefined || value === null) return wrong(`expected ${show(matcher)}`);
  const text = String(value);
  if (matcher.pattern !== undefined) return re2(matcher.pattern).test(text) ? [] : wrong(`expected to match ${matcher.pattern}`);
  if (matcher.set !== undefined) {
    return JSON.stringify(members(text)) === JSON.stringify([...matcher.set].sort()) ? [] : wrong(`expected the set ${matcher.set}`);
  }
  if (matcher.equals !== undefined) {
    const want = savedHeader(matcher.equals, ctx);
    return text === want ? [] : wrong(`expected ${show(want)}`);
  }
  if (matcher.differs !== undefined) {
    const not = savedHeader(matcher.differs, ctx);
    return text !== not ? [] : wrong(`expected another value than ${show(not)}`);
  }
  if (matcher.between !== undefined) {
    const [low, high] = matcher.between;
    return /^-?[0-9]+$/.test(text) && Number(text) >= low && Number(text) <= high ? [] : wrong(`expected ${low} to ${high}`);
  }
  if (matcher.same_as_header !== undefined) {
    const want = header(ctx.headers ?? [], matcher.same_as_header)[0];
    return want !== undefined && text === want ? [] : wrong(`expected the value of ${matcher.same_as_header} ${show(want)}`);
  }
  return [`unknown matcher ${show(matcher)}`];
}

export function checkHeaders(expected: Record<string, any>, headers: [string, string][], ctx: Ctx): Problem[] {
  const problems: Problem[] = [];
  for (const [name, matcher] of Object.entries(expected ?? {})) {
    const values = header(headers, name);
    // a repeated header is matched as one list; SC-1 reports the repetition
    const value = values.length ? values.join(", ") : undefined;
    for (const p of matchValue(matcher, value, { ...ctx, headers })) problems.push(`header ${name}: ${p}`);
  }
  return problems;
}

/** Body of a reply against #Body. partial: only the bytes read so far are there, they are compared as a prefix. */
export function checkBody(body: any, reply: Reply, ctx: Ctx, partial = false): Problem[] {
  const got = Buffer.from(reply.body.buffer, reply.body.byteOffset, reply.body.byteLength);
  if (body.empty) return got.length ? [`body: expected none, got ${got.length} bytes`] : [];
  if (body.text !== undefined || body.text_of_200 !== undefined) {
    if (body.text === undefined && reply.status !== 200) return [];
    const want = Buffer.from(substitute(body.text ?? body.text_of_200, ctx));
    const same = partial ? want.subarray(0, got.length).equals(got) : want.equals(got);
    return same ? [] : [`body: expected ${show(want.toString())}, got ${show(got.toString())}`];
  }
  if (body.file !== undefined) {
    const tree = ctx.tree;
    if (!tree) return ["body: no tree to compare with"];
    const size = tree.fileSize(body.file);
    const first = body.first ?? 0;
    const last = body.last ?? size - 1;
    const length = Math.max(0, last - first + 1);
    const problems: Problem[] = [];
    if (partial ? got.length > length : got.length !== length) problems.push(`body: expected ${length} bytes of ${body.file}, got ${got.length}`);
    if (!tree.compareFile(body.file, first, got.subarray(0, length))) problems.push(`body: differs from ${body.file} from offset ${first}`);
    if (reply.status === 206) {
      const range = header(reply.headers, "Content-Range")[0];
      const want = `bytes ${first}-${last}/${size}`;
      if (range !== want) problems.push(`body: Content-Range should be ${want}, got ${show(range)}`);
    }
    return problems;
  }
  if (body.dav_error !== undefined) {
    const { root, problems } = parseXml(got);
    if (!root) return problems.map((p) => `body: ${p}`);
    const elements = root.children.filter((c) => typeof c !== "string");
    const blank = (c: unknown) => typeof c === "string" && /^[ \t\r\n]*$/.test(c);
    const inner = elements[0];
    const ok = clark(root) === "{DAV:}error" && root.attrs.length === 0 && elements.length === 1
      && root.children.every((c) => typeof c !== "string" || blank(c))
      && typeof inner === "object" && clark(inner) === `{DAV:}${body.dav_error}` && inner.attrs.length === 0 && inner.children.length === 0;
    return ok ? [] : [`body: not a DAV: error holding one empty ${body.dav_error}: ${show(got.toString())}`];
  }
  return [`body: unknown kind ${show(body)}`];
}

/** mulberry32; the caller prints the seed. */
export function makeRandom(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** #Bytes: a part or a list of parts. */
export function bytesOf(spec: any, random: () => number = makeRandom(1)): Buffer {
  const parts: any[] = Array.isArray(spec) ? spec : [spec];
  return Buffer.concat(parts.map((p) => {
    if (typeof p === "string") return Buffer.from(p);
    if (p.hex !== undefined) return Buffer.from(p.hex, "hex");
    if (p.repeat !== undefined) return Buffer.from(String(p.repeat).repeat(p.count));
    if (p.random !== undefined) {
      const out = Buffer.alloc(p.random);
      for (let i = 0; i < out.length; i++) out[i] = Math.floor(random() * 256);
      return out;
    }
    throw new Error(`unknown bytes ${show(p)}`);
  }));
}

const DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/** The present date and time that many years on as date_rfc850; the 28th instead of 29 February. */
export function yearsOn(years: number, now = new Date()): string {
  const day = now.getUTCMonth() === 1 && now.getUTCDate() === 29 ? 28 : now.getUTCDate();
  const d = new Date(now.getTime());
  d.setUTCFullYear(now.getUTCFullYear() + years, now.getUTCMonth(), day);
  const two = (n: number) => String(n % 100).padStart(2, "0");
  return `${DAYS[d.getUTCDay()]}, ${two(day)}-${MONTHS[d.getUTCMonth()]}-${two(d.getUTCFullYear())} ${two(d.getUTCHours())}:${two(d.getUTCMinutes())}:${two(d.getUTCSeconds())} GMT`;
}

/** {root} {work} {port} {name.Header} {!name.ETag} {+49y}. Other braces, as {DAV:}, stay. */
export function substitute(text: string, ctx: Ctx): string {
  return text.replace(/\{(!?)(root|work|port|\+[0-9]+y|[A-Za-z0-9_]+\.[A-Za-z0-9-]+)\}/g, (all, not, key) => {
    if (key === "root" || key === "work") {
      if (!ctx.tree) throw new Error(`no tree for ${all}`);
      return key === "root" ? ctx.tree.root : ctx.tree.workDir;
    }
    if (key === "port") {
      if (ctx.port === undefined) throw new Error("no port");
      return String(ctx.port);
    }
    if (key.startsWith("+")) return yearsOn(parseInt(key.slice(1), 10));
    const value = savedHeader(key, ctx);
    if (!not) return value;
    const at = value.length - 2; // the last character before the closing quote
    if (at < 1 || !value.endsWith('"')) throw new Error(`no other entity tag from ${value}`);
    return value.slice(0, at) + (value[at] === "x" ? "y" : "x") + '"';
  });
}
