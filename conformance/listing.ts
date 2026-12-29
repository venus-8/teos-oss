// runner.listing: the multistatus document of a 207.
import type { Problem, Reply } from "./types";
import { header, matchValue, re2, type Ctx } from "./match";
import { numberedName } from "./tree";
import { clark, parseXml, type XmlElement } from "./xml";

export type Property = { text: string; elements: { name: string; empty: boolean }[] };
export type Entry = {
  href: string;
  found: Map<string, Property>;
  missing: string[];
  /** Status lines of the propstats, as they stand. */
  statuses: string[];
  okPropstat: boolean;
};
export type Listing = { entries: Entry[]; problems: Problem[] };

export type ListingCtx = Ctx & {
  /** Request target of this PROPFIND, the directory of a `count` listing; else the first href is taken. */
  target?: string;
  /** For `extra`: whether this file was there between request and end of response; length is its getcontentlength. */
  extraOk?: (href: string, length: string) => boolean;
};

const OK = "HTTP/1.1 200 OK";
const NOT_FOUND = "HTTP/1.1 404 Not Found";

export function parseListing(reply: Reply): Listing {
  const { root, problems } = parseXml(reply.body);
  const out: Listing = { entries: [], problems: problems.map((p) => `listing: ${p}`) };
  if (!root) return out;
  const bad = (m: string) => out.problems.push(`listing: ${m}`);

  // The element children of an element where only elements stand.
  const inside = (e: XmlElement): XmlElement[] => {
    if (e.attrs.length) bad(`${clark(e)} has attributes`);
    const elements: XmlElement[] = [];
    for (const c of e.children) {
      if (typeof c !== "string") elements.push(c);
      else if (!/^[ \t\r\n]*$/.test(c)) bad(`text in ${clark(e)}: ${JSON.stringify(c.slice(0, 80))}`);
    }
    return elements;
  };
  const textOf = (e: XmlElement): string => {
    if (e.attrs.length) bad(`${clark(e)} has attributes`);
    if (e.children.some((c) => typeof c !== "string")) bad(`element inside ${clark(e)}`);
    return e.children.filter((c) => typeof c === "string").join("");
  };

  if (clark(root) !== "{DAV:}multistatus") bad(`document element is ${clark(root)}`);
  for (const response of inside(root)) {
    if (clark(response) !== "{DAV:}response") { bad(`${clark(response)} in multistatus`); continue; }
    const entry: Entry = { href: "", found: new Map(), missing: [], statuses: [], okPropstat: false };
    let hrefs = 0;
    let notFound = 0;
    // PF-12: the order is that of the shape; only the two propstat are free
    const children = inside(response);
    if (children.length && clark(children[0]!) !== "{DAV:}href") bad("href is not the first element of response");
    for (const child of children) {
      if (clark(child) === "{DAV:}href") { hrefs++; entry.href = textOf(child); continue; }
      if (clark(child) !== "{DAV:}propstat") { bad(`${clark(child)} in response`); continue; }
      const parts = inside(child);
      const props = parts.filter((p) => clark(p) === "{DAV:}prop");
      const status = parts.filter((p) => clark(p) === "{DAV:}status");
      if (props.length !== 1 || status.length !== 1 || parts.length !== 2) { bad("propstat does not hold one prop and one status"); continue; }
      if (clark(parts[0]!) !== "{DAV:}prop") bad("status stands before prop");
      const line = textOf(status[0]!);
      entry.statuses.push(line);
      const properties = inside(props[0]!);
      if (line === OK) {
        if (entry.okPropstat) bad("two propstats with 200");
        entry.okPropstat = true;
        for (const p of properties) {
          const name = clark(p);
          if (entry.found.has(name)) bad(`property ${name} twice`);
          if (p.attrs.length) bad(`${name} has attributes`);
          const elements = p.children.filter((c) => typeof c !== "string") as XmlElement[];
          let text = p.children.filter((c) => typeof c === "string").join("");
          // beside a collection white space does not count
          if (elements.length && /^[ \t\r\n]*$/.test(text)) text = "";
          entry.found.set(name, { text, elements: elements.map((x) => ({ name: clark(x), empty: !x.children.length && !x.attrs.length })) });
        }
      } else if (line === NOT_FOUND) {
        if (notFound++) bad("two propstats with 404");
        if (!properties.length) bad("empty propstat with 404");
        for (const p of properties) {
          if (p.children.length || p.attrs.length) bad(`missing property ${clark(p)} is not empty`);
          entry.missing.push(clark(p));
        }
      } else bad(`propstat status ${JSON.stringify(line)}`);
    }
    if (hrefs !== 1) bad(`response with ${hrefs} hrefs`);
    if (!entry.statuses.length) bad(`response ${entry.href} without propstat`);
    out.entries.push(entry);
  }
  return out;
}

function checkEntry(want: any, got: Entry, ctx: Ctx): Problem[] {
  const at = `listing ${want.href}`;
  const problems: Problem[] = [];
  const found: Record<string, any> = want.found ?? {};
  const missing: string[] = want.missing ?? [];
  for (const [name, matcher] of Object.entries(found)) {
    const p = got.found.get(name);
    if (!p) { problems.push(`${at}: ${name} is not found`); continue; }
    if (matcher !== null && typeof matcher === "object" && matcher.element !== undefined) {
      if (p.text !== "" || p.elements.length !== 1 || p.elements[0]!.name !== matcher.element || !p.elements[0]!.empty) {
        problems.push(`${at}: ${name} does not hold exactly one empty ${matcher.element}`);
      }
      continue;
    }
    if (p.elements.length) problems.push(`${at}: ${name} holds elements`);
    for (const m of matchValue(matcher, p.text, ctx)) problems.push(`${at}: ${name}: ${m}`);
  }
  for (const name of got.found.keys()) if (!Object.hasOwn(found, name)) problems.push(`${at}: ${name} is not expected`);
  const needOk = Object.keys(found).length > 0 || missing.length === 0;
  if (needOk !== got.okPropstat) problems.push(`${at}: propstat with 200 ${needOk ? "is not there" : "is not expected"}`);
  if (JSON.stringify([...got.missing].sort()) !== JSON.stringify([...missing].sort())) {
    problems.push(`${at}: missing should be ${JSON.stringify(missing)}, got ${JSON.stringify(got.missing)}`);
  }
  return problems;
}

/** The expected entry of a file that `extra` matches: the properties of a file, by its name. */
function extraEntry(href: string, got: Entry, ctx: Ctx): any {
  const name = decodeURIComponent(href.slice(href.lastIndexOf("/") + 1));
  const { mime, grammars } = ctx.spec;
  const extension = /\.([^.]*)$/.exec(name.slice(1))?.[1]?.toLowerCase();
  const date = got.found.get("{DAV:}getlastmodified")?.text ?? "";
  return {
    href,
    missing: [],
    found: {
      "{DAV:}displayname": name,
      "{DAV:}resourcetype": "",
      "{DAV:}getcontentlength": got.found.get("{DAV:}getcontentlength")?.text === "0" ? "0" : "1",
      "{DAV:}getlastmodified": re2(grammars.date_imf.pattern).test(date) ? date : { pattern: grammars.date_imf.pattern },
      "{DAV:}getcontenttype": (extension !== undefined && mime.by_extension[extension]) || mime.fallback,
      "{DAV:}getetag": { pattern: grammars.own_entity_tag.pattern },
    },
  };
}

export function checkListing(reply: Reply, expected: any, ctx: ListingCtx): Problem[] {
  const { entries, problems } = parseListing(reply);
  if (!entries.length && problems.length) return problems;
  const here: Ctx = { ...ctx, headers: reply.headers };

  if (expected.entries) {
    const hrefs = entries.map((e) => e.href);
    const wanted = expected.entries.map((e: any) => e.href);
    if (hrefs.length !== wanted.length) problems.push(`listing: ${wanted.length} responses expected, got ${hrefs.length}`);
    for (let i = 0; i < Math.max(hrefs.length, wanted.length) && problems.length < 50; i++) {
      if (hrefs[i] !== wanted[i]) { problems.push(`listing: response ${i} should be ${wanted[i] ?? "none"}, got ${hrefs[i] ?? "none"}`); break; }
      problems.push(...checkEntry(expected.entries[i], entries[i]!, here));
    }
  }

  if (expected.count !== undefined) {
    const extra = expected.extra !== undefined ? re2(expected.extra) : null;
    const directory = ctx.target ?? entries[0]?.href ?? "";
    if (entries[0]?.href !== directory) problems.push(`listing: the first response should be ${directory}, got ${entries[0]?.href}`);
    let numbered = 0;
    let last = "";
    for (const entry of entries.slice(1)) {
      if (problems.length >= 50) break;
      const name = entry.href.slice(directory.length);
      if (extra?.test(entry.href)) {
        problems.push(...checkEntry(extraEntry(entry.href, entry, ctx), entry, here));
        const length = entry.found.get("{DAV:}getcontentlength")?.text ?? "";
        if (ctx.extraOk && !ctx.extraOk(entry.href, length)) problems.push(`listing: ${entry.href} of length ${length} was not there`);
      } else {
        const want = directory + numberedName(numbered);
        if (entry.href !== want) { problems.push(`listing: ${want} expected, got ${entry.href}`); break; }
        numbered++;
      }
      // in the order of the bytes of the names, which also makes each stand once
      if (last && Buffer.compare(Buffer.from(decodeName(last)), Buffer.from(decodeName(name))) >= 0) {
        problems.push(`listing: ${entry.href} is not in its place or stands twice`);
      }
      last = name;
    }
    if (numbered + 1 !== expected.count) problems.push(`listing: the directory and ${expected.count - 1} numbered files expected, got ${numbered} files`);
  }
  const type = header(reply.headers, "Content-Type")[0];
  if (type !== ctx.spec.limits.listing_content_type.value) problems.push(`listing: Content-Type is ${JSON.stringify(type)}`);
  return problems;
}

const decodeName = (s: string): string => { try { return decodeURIComponent(s); } catch { return s; } };
