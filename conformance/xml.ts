// Strict, namespace-aware XML 1.0 parser for responses. Nothing is repaired: the first
// well-formedness error ends the parse and is the problem. A DOCTYPE is reported, not read.
import type { Problem } from "./types";

export type XmlAttribute = { ns: string; local: string; value: string };
export type XmlElement = { ns: string; local: string; attrs: XmlAttribute[]; children: (XmlElement | string)[] };
export type XmlResult = { root: XmlElement | null; problems: Problem[] };

const XML_NS = "http://www.w3.org/XML/1998/namespace";
const XMLNS_NS = "http://www.w3.org/2000/xmlns/";

const START = "A-Za-z_\\u00C0-\\u00D6\\u00D8-\\u00F6\\u00F8-\\u02FF\\u0370-\\u037D\\u037F-\\u1FFF\\u200C-\\u200D\\u2070-\\u218F\\u2C00-\\u2FEF\\u3001-\\uD7FF\\uF900-\\uFDCF\\uFDF0-\\uFFFD\\u{10000}-\\u{EFFFF}";
const NCNAME = `[${START}][${START}\\-.0-9\\u00B7\\u0300-\\u036F\\u203F-\\u2040]*`;
const QNAME = new RegExp(`(?:(${NCNAME}):)?(${NCNAME})`, "uy");
const BAD_CHAR = /[^\t\n\r\u0020-\uD7FF\uE000-\uFFFD\u{10000}-\u{10FFFF}]/u;
const legal = (c: number) => c === 9 || c === 10 || c === 13 || (c >= 0x20 && c <= 0xd7ff) || (c >= 0xe000 && c <= 0xfffd) || (c >= 0x10000 && c <= 0x10ffff);

class Bad extends Error {}

export function parseXml(bytes: Uint8Array): XmlResult {
  let text: string;
  try {
    text = new TextDecoder("utf-8", { fatal: true }).decode(bytes); // drops a BOM
  } catch {
    return { root: null, problems: ["xml: not UTF-8"] };
  }
  try {
    return { root: parse(text), problems: [] };
  } catch (e) {
    if (e instanceof Bad) return { root: null, problems: [`xml: ${e.message}`] };
    throw e;
  }
}

function parse(source: string): XmlElement {
  const bad = BAD_CHAR.exec(source);
  if (bad) throw new Bad(`character U+${bad[0].codePointAt(0)!.toString(16)} is not allowed`);
  const s = source.replace(/\r\n?/g, "\n");
  let i = 0;
  const fail = (m: string): never => { throw new Bad(`${m} at character ${i}`); };
  const take = (lit: string): boolean => (s.startsWith(lit, i) ? ((i += lit.length), true) : false);
  const space = (): boolean => {
    const from = i;
    while (i < s.length && " \t\n".includes(s[i]!)) i++;
    return i > from;
  };
  const until = (end: string, what: string): string => {
    const j = s.indexOf(end, i);
    if (j < 0) fail(`${what} is not closed`);
    const body = s.slice(i, j);
    i = j + end.length;
    return body;
  };
  const qname = (): { prefix: string; local: string; raw: string } => {
    QNAME.lastIndex = i;
    const m = QNAME.exec(s);
    if (!m) return fail("a name is expected");
    i = QNAME.lastIndex;
    return { prefix: m[1] ?? "", local: m[2]!, raw: m[0] };
  };
  const reference = (): string => {
    const m = /&(?:(amp|lt|gt|apos|quot)|#([0-9]+)|#x([0-9a-fA-F]+));/y;
    m.lastIndex = i;
    const r = m.exec(s);
    if (!r) return fail("bad reference");
    i = m.lastIndex;
    if (r[1]) return ({ amp: "&", lt: "<", gt: ">", apos: "'", quot: '"' } as Record<string, string>)[r[1]]!;
    const c = r[2] ? parseInt(r[2], 10) : parseInt(r[3]!, 16);
    if (!legal(c)) fail("reference to a character that XML cannot hold");
    return String.fromCodePoint(c);
  };
  const comment = () => {
    const body = until("-->", "comment");
    if (body.includes("--") || body.endsWith("-")) fail("-- in a comment");
  };
  const pi = () => {
    const t = qname();
    if (t.raw.toLowerCase() === "xml") fail("XML declaration not at the start");
    if (!take("?>")) {
      if (!space()) fail("bad processing instruction");
      until("?>", "processing instruction");
    }
  };
  const misc = () => {
    for (;;) {
      space();
      if (take("<!--")) comment();
      else if (s.startsWith("<!DOCTYPE", i)) fail("DOCTYPE is not read");
      else if (take("<?")) pi();
      else return;
    }
  };

  const element = (scope: Map<string, string>, depth: number): XmlElement => {
    if (depth > 200) fail("too deeply nested");
    if (!take("<")) fail("an element is expected");
    const name = qname();
    const raw: { prefix: string; local: string; raw: string; value: string }[] = [];
    let empty = false;
    for (;;) {
      const spaced = space();
      if (take("/>")) { empty = true; break; }
      if (take(">")) break;
      if (!spaced) fail("white space is expected between attributes");
      const a = qname();
      space();
      if (!take("=")) fail("= is expected");
      space();
      const quote = s[i];
      if (quote !== '"' && quote !== "'") fail("a quoted value is expected");
      i++;
      let value = "";
      while (s[i] !== quote) {
        if (i >= s.length) fail("attribute is not closed");
        if (s[i] === "<") fail("< in an attribute");
        if (s[i] === "&") value += reference();
        else { value += "\t\n".includes(s[i]!) ? " " : s[i]; i++; }
      }
      i++;
      if (raw.some((r) => r.raw === a.raw)) fail(`attribute ${a.raw} twice`);
      raw.push({ ...a, value });
    }
    const ns = new Map(scope);
    const attrs: XmlAttribute[] = [];
    for (const a of raw) {
      if (a.raw === "xmlns") {
        if (a.value === XML_NS || a.value === XMLNS_NS) fail("reserved namespace declared");
        ns.set("", a.value);
      } else if (a.prefix === "xmlns") {
        if (!a.value) fail("a prefix is bound to nothing");
        if (a.local === "xmlns" || a.value === XMLNS_NS || (a.local === "xml") !== (a.value === XML_NS)) fail("reserved prefix or namespace");
        ns.set(a.local, a.value);
      }
    }
    const resolve = (prefix: string): string => {
      const uri = ns.get(prefix);
      if (uri === undefined) { if (prefix) fail(`prefix ${prefix} is not declared`); return ""; }
      return uri;
    };
    for (const a of raw) {
      if (a.raw === "xmlns" || a.prefix === "xmlns") continue;
      const uri = a.prefix ? resolve(a.prefix) : "";
      if (attrs.some((x) => x.ns === uri && x.local === a.local)) fail(`attribute ${a.raw} twice`);
      attrs.push({ ns: uri, local: a.local, value: a.value });
    }
    const out: XmlElement = { ns: resolve(name.prefix), local: name.local, attrs, children: [] };
    if (empty) return out;
    let text = "";
    const flush = () => { if (text) out.children.push(text); text = ""; };
    for (;;) {
      if (i >= s.length) fail(`${name.raw} is not closed`);
      if (take("</")) {
        const end = qname();
        space();
        if (end.raw !== name.raw || !take(">")) fail(`${name.raw} is closed by ${end.raw}`);
        flush();
        return out;
      }
      if (take("<!--")) comment();
      else if (take("<![CDATA[")) text += until("]]>", "CDATA");
      else if (take("<?")) pi();
      else if (s[i] === "<") { flush(); out.children.push(element(ns, depth + 1)); }
      else if (s[i] === "&") text += reference();
      else {
        if (s.startsWith("]]>", i)) fail("]]> in text");
        text += s[i];
        i++;
      }
    }
  };

  if (/^<\?xml[ \t\n]/.test(s)) {
    const d = /^<\?xml[ \t\n]+version[ \t\n]*=[ \t\n]*(["'])1\.[0-9]+\1(?:[ \t\n]+encoding[ \t\n]*=[ \t\n]*(["'])([A-Za-z][A-Za-z0-9._-]*)\2)?(?:[ \t\n]+standalone[ \t\n]*=[ \t\n]*(["'])(?:yes|no)\4)?[ \t\n]*\?>/.exec(s);
    if (!d) fail("bad XML declaration");
    if (d![3] && d![3].toLowerCase() !== "utf-8") fail("declared encoding is not UTF-8");
    i = d![0].length;
  }
  misc();
  const root = element(new Map([["xml", XML_NS]]), 0);
  misc();
  if (i !== s.length) fail("something follows the document element");
  return root;
}

/** {namespace}local */
export const clark = (e: { ns: string; local: string }): string => `{${e.ns}}${e.local}`;
