// Every step of runner.steps, the case time limit, late steps and the pairing of request lines with responses.
import * as fs from "node:fs";
import { checkLogLineAlways, checkReplyAlways } from "./always";
import { Conn, Ended, LOOKAHEAD, now, readBody, readHead, Refused, sleep, Timeout } from "./client";
import { checkListing, parseListing } from "./listing";
import { bytesOf, checkBody, checkHeaders, header, makeRandom, matchValue, re2, substitute, type Ctx } from "./match";
import { freePort, Server } from "./server";
import { drainTrial, StallFailure } from "./stall";
import { compareTree, numberedName, rememberTree, shortPath, type Tree } from "./tree";
import type { LogLine, Reply } from "./types";

export class Fail extends Error {}
/** A step began late: the case does not count. */
export class Late extends Error {}

export const STEP_KINDS = [
  "request", "open", "send", "receive", "read", "end", "close", "wait", "start", "signal", "exit", "log",
  "leave log", "read log", "close log", "stall trial", "write", "append", "truncate", "rename", "remove", "directory", "link",
  "set time", "remember tree", "compare tree", "repeat", "parallel", "prefixes", "walk", "survives",
] as const;

const TE = new TextEncoder();
const LARGE = 4 << 20;

export type Exchange = {
  method: string | null; target: string | null; status: number; range: { first: number; last: number } | null;
  mayLackLine?: boolean;
  /** Bytes the response has to carry and bytes received. */
  declared: number; received: number; lastByte: number; left: boolean; headCut?: boolean;
  delayed?: boolean;
};
type Session = {
  lastRaw?: number;
  conn: Conn; server: Server | null; exchanges: Exchange[];
  /** A request may be unanswered when the runner leaves: it may have a line or none. */
  abandoned: boolean;
  ignoreLog: boolean; saidClose: boolean; halfClosed: boolean;
  pending: null | { reply: Reply; ex: Exchange; offset: number; left: number };
  closedAt?: number;
};

export type Scenario = {
  spec: any; def: any; tree: Tree; command: string; seed: number;
  server: Server | null; port: number; saved: Map<string, Reply>;
  usedPorts: Set<string>; ended: number[]; open: number; maxConnections: number;
  /** Lines of the scenario server that SC-1 has looked at; what --version prints. */
  linesChecked: number; version?: string;
  /** What `remember tree` recorded; a later case may compare with it. */
  remembered?: any;
  /** Files the runner made and took away, for `extra` of a listing. */
  history: Map<string, { from: number; to: number; renamed: boolean }[]>;
};

type Case = {
  sc: Scenario; server: Server | null; port: number; host: string; seconds: number;
  sessions: Map<string, Session>; all: Session[]; named: Map<string, Session>;
  boundedReceives: Set<string>;
  servers: { server: Server; args: string[]; logStart: number }[]; second: Map<string, Server>;
  logStart: number; deadline: number; signalled: boolean; tooSlow: boolean;
  pause?: { from: number; until?: number; max?: number; session?: Session };
  inconclusive?: string;
};

export type CaseResult = { verdict: "passed" | "failed" | "not counted" | "too slow" | "inconclusive"; step?: string; message?: string };

const ctxOf = (c: Case, extra: object = {}): Ctx & Record<string, any> =>
  ({ spec: c.sc.spec, tree: c.sc.tree, port: c.port, saved: c.sc.saved, ...extra });

/** Seconds a case may take beyond 30: what its steps name, response starts and 20 MB in a second. */
export function budget(spec: any, steps: any[], settings?: Record<string, string>): number {
  let sum = 0;
  for (const s of steps) {
    const start = s.expect?.within ?? spec.limits.response_start_seconds.value;
    if (s.do === "wait") sum += s.seconds;
    else if (s.do === "request" || s.do === "receive") sum += start + (typeof s.hold === "number" ? s.hold : 0);
    else if (s.do === "end" || s.do === "exit") sum += s.within;
    else if (s.do === "start") sum += spec.limits.startup_seconds.value;
    else if (s.do === "read") {
      const size = s.bytes ?? spec.fixtures[s.file]?.size ?? 0;
      if (s.each) sum += s.each.for_seconds ?? Math.ceil(size / s.each.bytes) * s.each.every_seconds;
      sum += size / 20e6;
    } else if (s.do === "send") {
      const n = bytesOf(s.bytes).length;
      sum += (s.every_seconds ? s.every_seconds * n : 0) + n / 20e6;
    } else if (s.do === "repeat") sum += s.seconds ?? (s.times ?? 1) * budget(spec, s.steps, settings);
    else if (s.do === "parallel") sum += Math.max(...s.tracks.map((t: any[]) => budget(spec, t, settings)));
    else if (s.do === "stall trial") {
      const tolerance = spec.limits.timing_tolerance_seconds.value;
      const probes = s.blocked === 100 ? 4 : 3;
      const extra = s.blocked === 100 ? Number(settings?.TEOS_BODY_TIMEOUT_SECONDS ?? spec.settings.TEOS_BODY_TIMEOUT_SECONDS.default) + tolerance : 0;
      sum += (1 + s.attempts) * (s.probe.after + 3 + tolerance + extra + (2 + probes) * start
        + (s.range_bytes + probes * spec.fixtures.video.size) / 20e6);
    }
    // prefixes has no waits, complete requests or reads. Its sends use the case time.
    else if (s.do === "prefixes") continue;
    else if (s.do === "read log") sum += 3;
    else if (s.do === "log") sum += spec.limits.timing_tolerance_seconds.value;
    else if (s.do === "walk") sum += walkHrefs(spec, s).size * start;
    const size = s.do === "request" && s.expect?.read_only === undefined ? Number(s.expect?.headers?.["Content-Length"] ?? 0) : 0;
    if (size) sum += size / 20e6;
  }
  return sum;
}

// ---- connections
async function room(c: Case) {
  const sc = c.sc;
  if (sc.def.id === "SC-46") return;
  const hold = sc.spec.limits.timing_tolerance_seconds.value * 1000;
  for (;;) {
    while (sc.ended.length && sc.ended[0]! < now() - hold) sc.ended.shift();
    if (sc.open + sc.ended.length < sc.maxConnections) return;
    if (now() > c.deadline) throw new Fail("no room below TEOS_MAX_CONNECTIONS in the time of the case");
    await sleep(20);
  }
}

async function connect(c: Case, host = "127.0.0.1", mode?: "probe" | "unread"): Promise<Session> {
  if (mode !== "probe") await room(c);
  let conn: Conn;
  for (;;) {
    conn = await Conn.open(host, c.port, undefined, mode === "unread" ? 0 : Infinity);
    const key = `${host} ${conn.localPort}`;
    if (!c.sc.usedPorts.has(key)) { c.sc.usedPorts.add(key); break; }
    conn.close();
  }
  c.sc.open++;
  const s: Session = { conn, server: c.server, exchanges: [], abandoned: false, ignoreLog: false, saidClose: false, halfClosed: false, pending: null };
  c.all.push(s);
  return s;
}

function drop(c: Case, s: Session, how: "close" | "reset" = "close") {
  if (s.conn.closed) return;
  if (s.conn.sentSinceResponse && !s.conn.end) s.abandoned = true;
  if (s.pending) s.pending.ex.left = true;
  how === "reset" ? s.conn.reset() : s.conn.close();
  s.closedAt = now();
  c.sc.open--;
  c.sc.ended.push(now());
}

async function named(c: Case, on: string, host?: string): Promise<Session> {
  let s = c.named.get(on);
  // a name is free again once either side has closed
  if (!s || s.conn.closed || (s.conn.end && !s.conn.queued && !s.pending)) { s = await connect(c, host); c.named.set(on, s); }
  return s;
}

// ---- responses
function merged(c: Case, expect: any): any {
  const shape = expect.shape ? c.sc.spec.shapes[expect.shape] : null;
  return shape ? { ...expect, headers: { ...shape.headers, ...expect.headers }, body: expect.body ?? shape.body, status: expect.status ?? shape.status } : expect;
}

const saysClose = (r: Reply) => header(r.headers, "Connection").some((v) => v.split(",").some((m) => m.trim().toLowerCase() === "close"));

function fileRange(c: Case, body: any, reply: Reply): { name: string; first: number; length: number } {
  const size = c.sc.tree.fileSize(body.file);
  const first = body.first ?? 0;
  return { name: body.file, first, length: Math.max(0, (body.last ?? size - 1) - first + 1) };
}

function rate(c: Case, bytes: number, since: number) {
  const s = (now() - since) / 1000;
  if (s > 1 && bytes / s < 20e6) c.tooSlow = true;
}

// A connection name can be reused. Only the signal stamp is independent of the session.
type Stamps = { send: Map<Session, number>; sent: Map<Session, number>; close: Map<Session, number>; signal?: number };
type SentLine = { method: string; target?: string; leadingBytes?: number; beforeLF?: number };
type Want = SentLine & { expect: any; since: number; sentAt: number; stamps?: Stamps };

/** HT-7 checks every byte. LG-6 allows nulls if the limit can decide before the final LF. */
function mayLackLine(line: SentLine | null, status: number, limits: any): boolean {
  if (!line?.target || (status !== 414 && status !== 431)) return false;
  const head = limits.request_head_bytes.value, target = limits.target_bytes.value;
  const targetStart = (line.leadingBytes ?? 0) + Buffer.byteLength(line.method) + 1;
  // The target wins if both limits are crossed on the same byte.
  if (Buffer.byteLength(line.target) > target && targetStart + target <= head) return status === 414;
  return status === 431 && line.beforeLF !== undefined && line.beforeLF > head;
}

function origin(expect: any, s: Session, stamps: Stamps) {
  if (!expect.since) return now();
  const at = expect.since === "signal" ? stamps.signal : stamps.sent.get(s);
  if (at === undefined) throw new Fail(`no preceding ${expect.since} for time bounds`);
  return at;
}

function checkArrival(what: "response" | "ended", at: number, from: number, expect: any, s: Session, stamps?: Stamps) {
  const after: keyof Stamps | undefined = expect.after;
  if (after) {
    const action = after === "signal" ? stamps?.signal : stamps?.[after].get(s);
    if (action === undefined) throw new Fail(`no preceding ${after} for ${what}`);
    if (at < action) throw new Fail(`${what} before ${after} by ${action - at} ms`);
  }
  const took = Math.max(0, at - from) / 1000;
  if (took < expect.not_before) throw new Fail(`${what} after ${took.toFixed(2)} s, not before ${expect.not_before}`);
  if (took > expect.within + 0.5) throw new Fail(`${what} after ${took.toFixed(2)} s, within ${expect.within}`);
}

/** Head of the next final response (or of 100 when that is expected). */
async function finalHead(c: Case, s: Session, w: Want, statuses: number[], deadline: number) {
  const interim: Reply[] = [];
  for (;;) {
    const head = await readHead(s.conn, w.method, w.sentAt, deadline);
    if (head.reply.status !== 100 || statuses.includes(100)) {
      head.reply.interim = interim;
      if (w.expect.continue === true && head.reply.status !== 100 && !interim.length) throw new Fail("expected 100 Continue first");
      return head;
    }
    if (w.expect.continue === false) throw new Fail("unexpected 100 Continue");
    interim.push(head.reply);
  }
}

async function receive(c: Case, s: Session, w: Want, anon: boolean, before: Reply[] = []): Promise<Reply> {
  const expect = merged(c, w.expect);
  const statuses: number[] = Array.isArray(expect.status) ? expect.status : [expect.status];
  const upper = w.since + (expect.within + 0.5) * 1000;
  let head;
  try { head = await finalHead(c, s, { ...w, expect: before.length ? { ...expect, continue: "optional" } : expect }, statuses, upper); }
  catch (e) {
    if (e instanceof Timeout) throw new Fail(`no response within ${expect.within} s`);
    throw e;
  }
  const reply = head.reply;
  if (before.length) reply.interim = [...before, ...reply.interim];
  s.conn.sentSinceResponse = false;
  checkArrival("response", reply.times.firstByte, w.since, expect, s, w.stamps);

  const length = head.length;
  const range = /^bytes (\d+)-(\d+)\//.exec(header(reply.headers, "Content-Range")[0] ?? "");
  const line = w.target === undefined && reply.status !== 100 ? sentLine(s, c.sc.spec.grammars.request_line.pattern) : w;
  const ex: Exchange = {
    method: reply.status === 503 ? null : line?.method ?? null, target: reply.status === 503 ? null : line?.target ?? null, status: reply.status,
    mayLackLine: mayLackLine(line, reply.status, c.sc.spec.limits),
    range: reply.status === 206 && range ? { first: Number(range[1]), last: Number(range[2]) } : null,
    declared: length ?? 0, received: 0, lastByte: reply.times.lastByte, left: false,
    delayed: !!c.pause && c.pause.until === undefined,
  };
  if (reply.status !== 100) s.exchanges.push(ex);
  if (!statuses.includes(reply.status)) {
    // the body helps to see why
    const chunks: Uint8Array[] = [];
    await readBody(s.conn, Math.min(length ?? 0, 200), (d) => chunks.push(d), () => now() + 500).catch(() => {});
    throw new Fail(`status ${statuses.join(" or ")} expected, got ${reply.statusLine} ${JSON.stringify(Buffer.concat(chunks).toString().slice(0, 120))}`);
  }

  const problems: string[] = [];
  const partial = expect.read_only !== undefined && (length === null || expect.read_only < length);
  const file = expect.body?.file !== undefined ? fileRange(c, expect.body, reply) : null;
  const large = !!file && file.length > LARGE;
  const kept: Uint8Array[] = [];
  let at = 0;
  const sink = (d: Uint8Array) => {
    if (large) {
      if (at + d.length <= file!.length && !c.sc.tree.compareFile(file!.name, file!.first + at, d) && !problems.length) problems.push(`body differs from ${file!.name} near offset ${file!.first + at}`);
    } else kept.push(d);
    at += d.length;
  };
  const limit = expect.read_only !== undefined ? Math.min(expect.read_only, length ?? Infinity) : (length ?? (1 << 26));
  const started = now();
  const got = await readBody(s.conn, limit, sink, () => c.deadline).catch((e) => {
    throw e instanceof Timeout ? new Fail(`body: ${at} of ${length ?? "undeclared"} bytes, then nothing until the time limit of the case`) : e;
  });
  ex.received = got.got;
  if (got.lastAt) reply.times.lastByte = ex.lastByte = got.lastAt;
  reply.body = Buffer.concat(kept);
  reply.bodyComplete = length !== null && got.got === length;
  if (!partial && length !== null && got.got < length) throw new Fail(`connection ended after ${got.got} of ${length} body bytes`);
  if (!partial && expect.read_only === undefined && got.got > LARGE) rate(c, got.got, started);
  if (partial) s.pending = { reply, ex, offset: got.got, left: length === null ? Infinity : length - got.got };
  else if (expect.read_only !== undefined) s.conn.cap = Infinity;

  const close = saysClose(reply);
  if (reply.status !== 100) s.saidClose = close;
  if (!partial && reply.status !== 100) {
    if (close) {
      const limitAt = now() + 2500;
      while (!s.conn.end && !s.conn.queued && now() < limitAt) await sleep(1);
      if (s.conn.queued) problems.push("bytes after the response that says Connection: close");
      if (s.conn.end?.how === "reset") problems.push("the connection ended by a reset, not in order");
    } else if (anon) {
      await sleep(2);
      if (s.conn.queued) problems.push(`${s.conn.queued} bytes after the response`);
    }
  }
  // CN-1, CN-3: on a pipeline the end follows all queued bytes. The next
  // receive must still consume its entire response before reaching that end.
  const endHere = w.target === undefined && reply.bodyComplete && s.conn.queued ? null : s.conn.end;
  const serverClosed = !partial && reply.status !== 100 ? !!endHere : undefined;
  reply.closed = endHere?.how ?? "no";

  if (expect.connection === "closed" && !(close && serverClosed)) problems.push(`the connection has to be closed: Connection: close ${close}, ended ${serverClosed}`);
  if (expect.connection === "open" && (close || endHere)) problems.push(`the connection has to stay open: Connection: close ${close}, ended ${!!endHere}`);
  const ctx = ctxOf(c, { headers: reply.headers, target: line?.target });
  if (expect.headers) problems.push(...checkHeaders(expect.headers, reply.headers, ctx));
  if (large) {
    if (!partial && got.got !== file!.length) problems.push(`body: expected ${file!.length} bytes of ${file!.name}, got ${got.got}`);
    const want = `bytes ${file!.first}-${file!.first + file!.length - 1}/${c.sc.tree.fileSize(file!.name)}`;
    if (reply.status === 206 && header(reply.headers, "Content-Range")[0] !== want) problems.push(`Content-Range should be ${want}`);
  } else if (expect.body && w.method !== "HEAD" && reply.status !== 100) {
    problems.push(...checkBody(expect.body, reply, ctx, partial));
  }
  if (expect.listing) {
    const extraOk = (href: string, len: string) => {
      const rel = decodeURIComponent(href).replace(/^\//, "");
      return (c.sc.history.get(rel) ?? []).some((h) => h.from <= reply.times.lastByte && h.to >= w.sentAt && (!h.renamed || len === "1"));
    };
    problems.push(...checkListing(reply, expect.listing, { ...ctx, extraOk }));
  }
  if (expect.same_as) problems.push(...sameAs(c, expect.same_as, reply));
  if (expect.save) c.sc.saved.set(expect.save, reply);
  problems.push(...checkReplyAlways(reply, {
    ...ctx, received: got.got, cut: partial, serverClosed, shape: expect.shape,
    connectedAt: s.conn.openedAt, closeExcepted: s.halfClosed || c.signalled,
  }));
  if (problems.length) throw new Fail(problems.slice(0, 6).join("; "));
  return reply;
}

function sameAs(c: Case, name: string, reply: Reply): string[] {
  const one = c.sc.saved.get(name);
  if (!one) return [`no saved response ${name}`];
  const listing = reply.status === 207;
  const heads = (r: Reply) => JSON.stringify(r.headers.map(([n, v]) => [n.toLowerCase(), v])
    .filter(([n]) => n !== "date" && !(listing && n === "content-length")).sort());
  const problems: string[] = [];
  if (one.status !== reply.status) problems.push(`same_as ${name}: status ${one.status} and ${reply.status}`);
  if (heads(one) !== heads(reply)) problems.push(`same_as ${name}: headers differ: ${heads(one)} and ${heads(reply)}`);
  if (!listing) {
    if (!Buffer.from(one.body).equals(Buffer.from(reply.body))) problems.push(`same_as ${name}: bodies differ`);
    return problems;
  }
  const doc = (r: Reply) => {
    const date = header(r.headers, "Date")[0];
    const listing = parseListing(r);
    problems.push(...listing.problems);
    // PF-12 leaves both propstat and property order free, but fixes response order.
    return JSON.stringify(listing.entries.map(({ href, found, missing, okPropstat }) => {
      const properties = [...found.keys()].sort().map((key) => {
        const { text, elements } = found.get(key)!;
        // GE-4 caps a future modification time at the Date of this response.
        return [key, key === "{DAV:}getlastmodified" && text === date ? null : text, elements];
      });
      return [href, okPropstat, properties, missing.sort()];
    }));
  };
  if (doc(one) !== doc(reply)) problems.push(`same_as ${name}: documents differ`);
  return problems;
}

// ---- request
function requestHead(c: Case, st: any, bodyLength: number | null): Uint8Array {
  const headers: string[] = st.headers.map((h: string) => substitute(h, ctxOf(c)));
  let head = `${st.method} ${st.target} ${st.version}\r\n`;
  if (st.host !== null) head += `Host: ${st.host}\r\n`;
  for (const h of headers) head += `${h}\r\n`;
  if (bodyLength !== null && !headers.some((h) => /^(content-length|transfer-encoding)[ \t]*:/i.test(h))) head += `Content-Length: ${bodyLength}\r\n`;
  return TE.encode(head + "\r\n");
}

async function request(c: Case, st: any, stamps: Stamps) {
  const anon = st.on === undefined;
  const s = anon ? await connect(c) : await named(c, st.on);
  try {
    const body = st.body !== undefined ? bytesOf(st.body, makeRandom(c.sc.seed)) : null;
    const head = requestHead(c, st, body ? body.length : null);
    const later = st.hold !== undefined || st.withhold;
    const first = body && !later ? Buffer.concat([head, body]) : head;
    if (st.expect.read_only !== undefined) s.conn.cap = LOOKAHEAD;
    await s.conn.send(first, c.deadline);
    let since = s.conn.lastSentAt;
    const before: Reply[] = [];
    if (body && st.hold !== undefined && !st.withhold) {
      const until = st.hold === "until continue" ? since + (st.expect.within + 0.5) * 1000 : since + st.hold * 1000;
      while (!s.conn.queued && !s.conn.end && now() < until) await sleep(1);
      if (s.conn.queued) {
        const h = await readHead(s.conn, st.method, since, until + 500);
        if (h.reply.status !== 100) throw new Fail(`a final response before the held body was sent: ${h.reply.statusLine}`);
        if (st.expect.continue === false) throw new Fail("unexpected 100 Continue");
        before.push(h.reply);
      } else if (st.hold === "until continue") throw new Fail("no 100 Continue");
      await s.conn.send(body, c.deadline);
      since = s.conn.lastSentAt;
    }
    await receive(c, s, { method: st.method, target: st.target, beforeLF: head.indexOf(10), expect: st.expect, since, sentAt: since, stamps }, anon, before);
  } finally {
    if (anon) drop(c, s);
  }
}

/** Skip one complete raw request. Never search an unframed body for a request line. */
function afterRequest(bytes: string, start: number): number {
  const end = bytes.indexOf("\r\n\r\n", start);
  if (end < 0) return -1;
  let at = end + 4;
  const fields = bytes.slice(start, end).matchAll(/\r\n(content-length|transfer-encoding):([^\r\n]*)/gi);
  const field = fields.next().value;
  if (!field) return at;
  if (!fields.next().done) return -1;
  const value = field[2]!.trim();
  if (field[1]!.toLowerCase() === "content-length") return /^[0-9]+$/.test(value) ? at + Number(value) : -1;
  if (value.toLowerCase() !== "chunked") return -1;
  for (;;) {
    const eol = bytes.indexOf("\r\n", at);
    if (eol < 0) return -1;
    const hex = /^[0-9a-f]+(?=[ \t;]|$)/i.exec(bytes.slice(at, eol));
    if (!hex) return -1;
    const size = parseInt(hex[0], 16);
    if (size === 0) {
      const trailers = bytes.indexOf("\r\n\r\n", eol);
      return trailers < 0 ? -1 : trailers + 4;
    }
    at = eol + 2 + size;
    if (!bytes.startsWith("\r\n", at)) return -1;
    at += 2;
  }
}

/** Only advance for the next final response. A rejected request may have no complete head or body. */
function sentLine(s: Session, pattern: string): SentLine | null {
  const bytes = s.conn.sent;
  const start = s.lastRaw === undefined ? 0 : afterRequest(bytes, s.lastRaw);
  if (start < 0 || start >= bytes.length) return null;
  let at = start;
  while (bytes.startsWith("\r\n", at)) at += 2;
  s.lastRaw = at;
  const end = bytes.indexOf("\r\n", at);
  const groups = end < 0 ? null : re2(pattern).exec(bytes.slice(at, end))?.groups;
  if (!groups) return null;
  return { method: groups.method!, target: groups.target!, leadingBytes: at - start, beforeLF: end + 1 - start };
}

// ---- read, end
async function read(c: Case, st: any) {
  const s = c.named.get(st.on);
  const p = s?.pending;
  if (!s || !p) throw new Fail(`nothing left to read on ${st.on}`);
  const base = p.ex.range?.first ?? 0;
  const problems: string[] = [];
  const sink = (d: Uint8Array) => {
    if (!c.sc.tree.compareFile(st.file, base + p.offset, d) && !problems.length) problems.push(`body differs from ${st.file} near offset ${base + p.offset}`);
    p.offset += d.length; p.left -= d.length; p.ex.received += d.length;
  };
  const take = async (n: number) => {
    const r = await readBody(s.conn, Math.min(n, p.left), sink, () => c.deadline);
    if (r.lastAt) p.ex.lastByte = r.lastAt;
    return r.ended;
  };
  let ended = false;
  const started = now(), had = p.offset;
  if (st.each) {
    const until = st.each.for_seconds === undefined ? Infinity : started + st.each.for_seconds * 1000;
    let next = started;
    while (!ended && p.left > 0 && now() < until) {
      ended = await take(st.each.bytes);
      next += st.each.every_seconds * 1000;
      await sleep(Math.min(next, until) - now());
    }
  } else {
    ended = await take(st.bytes ?? p.left);
    rate(c, p.offset - had, started);
  }
  if (st.expect === "complete" && p.left > 0) problems.push(`${p.left} bytes missing${ended ? ", connection ended" : ""}`);
  if (st.expect === "cut" && !(ended && p.left > 0)) problems.push(p.left ? "expected the connection to be cut" : "expected a cut, the response came whole");
  if (st.expect === "more" && (ended || p.left <= 0)) problems.push("expected more to come");
  if (p.left <= 0) { p.reply.bodyComplete = true; s.pending = null; s.conn.cap = Infinity; }
  if (ended) s.pending = null;
  if (problems.length) throw new Fail(problems.join("; "));
}

async function end(c: Case, st: any, stamps: Stamps) {
  const s = c.named.get(st.on);
  if (!s) throw new Fail(`no connection ${st.on}`);
  const from = origin(st, s, stamps);
  const upper = from + (st.within + 0.5) * 1000;
  while (!s.conn.end && !s.conn.queued && now() < upper) await sleep(1);
  if (s.conn.queued) throw new Fail("the server sent bytes instead of ending the connection");
  if (!s.conn.end) throw new Fail(`the server did not end the connection within ${st.within} s`);
  checkArrival("ended", s.conn.end.at, from, st, s, stamps);
  if (st.how === "in order" && !s.conn.sentSinceResponse && (s.conn.end.how === "reset" || s.conn.soError() === 104)) throw new Fail("ended by a reset, not in order");
}

// ---- server steps
function hostAndPort(c: Case, listen: string) {
  const i = listen.lastIndexOf(":");
  return Number(listen.slice(i + 1)) || c.port;
}

async function start(c: Case, st: any) {
  const env: Record<string, string> = {};
  for (const [k, v] of Object.entries(st.env ?? {})) env[k] = substitute(v as string, ctxOf(c));
  if (!st.as) c.sc.maxConnections = Number(env.TEOS_MAX_CONNECTIONS) || c.sc.spec.settings.TEOS_MAX_CONNECTIONS.default;
  const server = new Server(c.sc.command, st.args, env);
  c.servers.push({ server, args: st.args, logStart: 0 });
  if (st.as) c.second.set(st.as, server);
  else {
    // Later log steps also refer to a process that exited during start.
    c.server = server;
    c.signalled = false;
    c.logStart = 0;
  }
  const within = c.sc.spec.limits.startup_seconds.value;
  const upper = server.startedAt + (within + 0.5) * 1000;
  if (st.expect === "listening") {
    const listen = env.TEOS_LISTEN ?? c.sc.spec.settings.TEOS_LISTEN.default;
    const port = hostAndPort(c, listen);
    if (!st.as) c.port = port;
    while (!server.lines.some((l) => l.json?.event === "listening")) {
      if (server.exit) throw new Fail(`the server exited with ${server.exit.code ?? server.exit.signal}: ${server.lines.map((l) => l.raw).join(" ").slice(0, 300)}`);
      if (now() > upper) throw new Fail(`no listening line within ${within} s`);
      await sleep(1);
    }
    const line = server.lines.find((l) => l.json?.event === "listening")!;
    if (line.json.address !== listen) throw new Fail(`listening line says address ${line.json.address}, expected ${listen}`);
    // accepted right after the line: one attempt, on an address the listener takes
    const host = listen.startsWith("[::1]") ? "::1" : listen.startsWith("127.") ? listen.slice(0, listen.lastIndexOf(":")) : "127.0.0.1";
    try {
      const probe = await Conn.open(host, port);
      c.sc.usedPorts.add(`${host} ${probe.localPort}`);
      c.sc.ended.push(now());
      c.all.push({ conn: probe, server, exchanges: [], abandoned: true, ignoreLog: false, saidClose: false, halfClosed: false, pending: null });
      probe.close();
    } catch (e) { throw new Fail(`no connection right after the listening line: ${(e as Error).message}`); }
    return;
  }
  if (!(await server.waitExit(upper))) throw new Fail(`still running after ${within} s`);
  const exit = server.exit!;
  if (st.expect === "exit") {
    if (exit.code !== 0) throw new Fail(`exit status ${exit.code ?? exit.signal}, expected 0`);
    if (st.stdout !== undefined) {
      const p = matchValue(st.stdout, server.stdout, ctxOf(c));
      if (p.length) throw new Fail(`standard output: ${p.join("; ")}`);
    }
  } else {
    if (exit.code === 0 || exit.code === null) throw new Fail(`startup failure expected, exit ${exit.code ?? exit.signal}`);
    const failures = server.lines.filter((l) => l.json?.event === "startup_failure");
    if (failures.length !== 1) throw new Fail(`${failures.length} startup_failure lines, expected 1: ${server.lines.map((l) => l.raw).join(" ").slice(0, 300)}`);
    if (st.setting !== undefined && failures[0]!.json.setting !== st.setting) throw new Fail(`startup_failure setting ${failures[0]!.json.setting}, expected ${st.setting}`);
    if (server.lines.some((l) => l.json?.event === "listening")) throw new Fail("a listening line beside the startup failure");
  }
}

// ---- log
async function log(c: Case, st: any) {
  const server = c.server;
  if (!server) throw new Fail("log step without a server");
  const port = st.on !== undefined ? c.named.get(st.on)?.conn.localPort : undefined;
  if (st.on !== undefined && port === undefined) throw new Fail(`no connection ${st.on}`);
  const earlier = new Set<number>();
  const mine = new Set(c.all.map((s) => s.conn.localPort));
  for (const key of c.sc.usedPorts) { const p = Number(key.split(" ")[1]); if (!mine.has(p)) earlier.add(p); }
  const find = () => server.lines.slice(c.logStart).filter((l) =>
    l.json?.event === st.event && !(st.event === "request" && earlier.has(l.json.client_port)) &&
    (port === undefined || l.json.client_port === port) &&
    Object.entries(st.fields).every(([k, m]) => !matchValue(m, l.json[k], ctxOf(c)).length));
  const upper = now() + (c.sc.spec.limits.timing_tolerance_seconds.value + 0.5) * 1000;
  while (find().length < st.count && now() < upper) await sleep(2);
  const found = find();
  const seen = () => server.lines.slice(c.logStart).filter((l) => l.json?.event === st.event).slice(-3).map((l) => l.raw).join(" ").slice(0, 500);
  if (found.length !== st.count) throw new Fail(`${st.count} ${st.event} lines with ${JSON.stringify(st.fields)} expected, got ${found.length}; last: ${seen()}`);
  if (st.last) {
    await sleep(200);
    if (server.lines.at(-1) !== found.at(-1)) throw new Fail(`not the last line: ${server.lines.at(-1)?.raw.slice(0, 200)}`);
  }
}

// ---- tree changes
async function changed(path: Buffer) {
  try {
    // A rename changes the link itself, even when its target is outside the tree.
    const age = Date.now() - fs.lstatSync(path).ctimeMs;
    if (age < 20) await sleep(20 - age);
  } catch {}
}

function note(c: Case, rel: string, what: "new" | "gone" | "renamed") {
  const list = c.sc.history.get(rel) ?? [];
  c.sc.history.set(rel, list);
  if (what === "gone") { const last = list.at(-1); if (last) last.to = now(); }
  else list.push({ from: now(), to: Infinity, renamed: what === "renamed" });
}

async function change(c: Case, st: any) {
  const root = c.sc.tree.root;
  const p = st.do === "directory" ? null : shortPath(root, st.path);
  const q = st.do === "rename" ? shortPath(root, st.to) : null;
  try {
    const path = p?.path as Buffer;
    if (st.do !== "directory" && st.do !== "link") await changed(path);
    if (st.do === "write") {
      const fresh = !fs.existsSync(path);
      if (fresh) note(c, st.path, "new");
      if (st.copy_of !== undefined) {
        const size = c.sc.tree.fileSize(st.copy_of);
        const fd = fs.openSync(path, "w");
        try {
          for (let at = 0; at < size; at += 1 << 22) fs.writeSync(fd, c.sc.tree.fileBytes(st.copy_of, at, Math.min(size, at + (1 << 22)) - 1));
        } finally { fs.closeSync(fd); }
      } else fs.writeFileSync(path, st.text ?? "");
      if (st.mtime !== undefined) fs.utimesSync(path, new Date(st.mtime), new Date(st.mtime));
    } else if (st.do === "append") fs.appendFileSync(path, Buffer.alloc(st.bytes, "x"));
    else if (st.do === "truncate") fs.truncateSync(path as any, st.size);
    else if (st.do === "rename") {
      note(c, st.to, "renamed");
      fs.renameSync(path, q!.path as Buffer);
      note(c, st.path, "gone");
    } else if (st.do === "remove") { fs.unlinkSync(path); note(c, st.path, "gone"); }
    else if (st.do === "directory") {
      let so = "";
      for (const part of String(st.path).split("/")) {
        so = so ? `${so}/${part}` : part;
        const d = shortPath(root, so);
        try { fs.mkdirSync(d.path as Buffer); } catch (e: any) { if (e.code !== "EEXIST") throw e; } finally { d.close(); }
      }
    } else if (st.do === "link") fs.symlinkSync(st.to, path);
    else fs.utimesSync(path, new Date(st.mtime), new Date(st.mtime));
  } finally { p?.close(); q?.close(); }
}

// ---- walk
function walkHrefs(spec: any, st: any) {
  const want = new Set<string>(st.reaches);
  for (const f of Object.values<any>(spec.fixtures)) {
    for (let i = 0; i < (f.numbered ?? 0); i++) want.add(f.href + numberedName(i));
  }
  return want;
}

async function walk(c: Case, st: any) {
  const s = await connect(c);
  const met = new Set<string>([st.from]);
  const within = c.sc.spec.limits.response_start_seconds.value;
  const ask = async (method: string, target: string, status: number, headers: string[]) => {
    const bytes = requestHead(c, { method, target, version: "HTTP/1.1", host: "conformance.test", headers }, null);
    await s.conn.send(bytes, c.deadline);
    try {
      const reply = await receive(c, s, { method, target, expect: { status, continue: false, not_before: 0, within }, since: s.conn.lastSentAt, sentAt: s.conn.lastSentAt }, false);
      // Listing sizes are known only on the wire. A HEAD contributes no body.
      c.deadline += (reply.rawHead.length + reply.body.length) / 20e6 * 1000;
      if (now() > c.deadline) throw new Fail("case time limit");
      return reply;
    } catch (e) { throw e instanceof Fail ? new Fail(`${method} ${target}: ${e.message}`) : e; }
  };
  const dirs = [st.from as string];
  try {
    while (dirs.length) {
      const dir = dirs.shift()!;
      const closed = st.closed.includes(dir);
      const reply = await ask("PROPFIND", dir, closed ? 403 : 207, ["Depth: 1"]);
      if (closed) continue;
      const listing = parseListing(reply);
      if (listing.problems.length) throw new Fail(`${dir}: ${listing.problems.slice(0, 3).join("; ")}`);
      if (listing.entries[0]?.href !== dir) throw new Fail(`${dir}: the first response is ${listing.entries[0]?.href}`);
      for (const entry of listing.entries.slice(1)) {
        if (met.has(entry.href)) throw new Fail(`${entry.href} is met twice`);
        met.add(entry.href);
        if (entry.found.get("{DAV:}resourcetype")?.elements.some((e) => e.name === "{DAV:}collection")) { dirs.push(entry.href); continue; }
        const head = await ask("HEAD", entry.href, st.closed.includes(entry.href) ? 403 : 200, []);
        if (st.closed.includes(entry.href)) continue;
        for (const [prop, name] of [["getcontentlength", "Content-Length"], ["getlastmodified", "Last-Modified"], ["getcontenttype", "Content-Type"], ["getetag", "ETag"]]) {
          const listed = entry.found.get(`{DAV:}${prop}`)?.text, got = header(head.headers, name!)[0];
          if (listed !== got) throw new Fail(`${entry.href}: ${prop} ${listed} in the listing, ${name} ${got}`);
        }
      }
    }
  } finally { drop(c, s); }
  const want = walkHrefs(c.sc.spec, st);
  const missing = [...want].filter((h) => !met.has(h)), extra = [...met].filter((h) => !want.has(h));
  if (missing.length || extra.length) throw new Fail(`hrefs missing ${missing.slice(0, 5)}, not expected ${extra.slice(0, 5)}`);
}

// SC-54. A probe must be able to open even when the sole place is taken.
async function admission(c: Case, at: number, status: number | number[]) {
  const { spec } = c.sc;
  while (now() < at) await sleep(at - now());
  const s = await connect(c, "127.0.0.1", "probe");
  try {
    const method = "GET", target = spec.fixtures.video.href;
    const bytes = requestHead(c, { method, target, version: "HTTP/1.1", host: "conformance.test", headers: [] }, null);
    await s.conn.send(bytes, c.deadline);
    const since = s.conn.openedAt;
    const expect = { status, continue: false, within: spec.limits.response_start_seconds.value, not_before: 0 };
    const reply = await receive(c, s, { method, target, expect, since, sentAt: s.conn.lastSentAt || since }, true);
    if (reply.status === 503) {
      const overload = spec.shapes.overload;
      const errors = [...checkHeaders(overload.headers, reply.headers, ctxOf(c)), ...checkBody(overload.body, reply, ctxOf(c))];
      if (errors.length) throw new Fail(errors.join("; "));
    } else {
      const errors = checkBody({ file: "video" }, reply, ctxOf(c));
      if (errors.length || saysClose(reply)) throw new Fail(errors.join("; ") || "probe 200 says close");
    }
    return reply;
  } finally { drop(c, s); }
}

async function stallTrial(c: Case, st: any) {
  const { spec, tree, def } = c.sc;
  const settings = def.server.settings;
  const stall = Number(settings.TEOS_SEND_STALL_TIMEOUT_SECONDS) * 1000;
  const tolerance = spec.limits.timing_tolerance_seconds.value * 1000;
  const before = st.probe.before * 1000, after = st.probe.after * 1000;
  let n = st.range_bytes;
  for (let attempt = 0; attempt <= st.attempts; attempt++) {
    if (n <= 0 || n >= st.range_bytes) n = st.range_bytes;
    const s = await connect(c, "127.0.0.1", "unread");
    const conn = s.conn;
    try {
      const target = spec.fixtures[st.file].href;
      const head = requestHead(c, { method: "GET", target, version: "HTTP/1.1", host: "conformance.test",
        headers: [`Range: bytes=0-${n - 1}`] }, null);
      const pipeline = Buffer.concat([head, bytesOf(st.next)]);
      if (await conn.send(pipeline, c.deadline) !== "ok") throw new Fail("reset sending pipeline");
      const sent = conn.lastSentAt;
      const lines = () => s.server!.lines.filter(l => l.json?.event === "request" && l.json.client_port === conn.localPort);
      const cutProbe = sent + after + 3000;
      // The two early probes can be almost simultaneous. Neither waits for
      // the other to answer. Join both even on failure before closing sockets.
      const rangeEnd = async () => {
        while (!lines().length && now() < cutProbe && !s.server!.exit) await sleep(2);
        const first = lines()[0];
        if (!first || first.json.status !== 206) throw new Fail("no 206 log line by the late probe");
        const end = Date.parse(first.json.time);
        if (!Number.isFinite(end) || end > first.at + tolerance) throw new Fail("invalid 206 end time");
        if (first.json.outcome === "completed") await admission(c, end + before, 503);
        return first;
      };
      const [early, logged] = await Promise.allSettled([admission(c, sent + before, 503), rangeEnd()]);
      if (early.status === "rejected") throw early.reason;
      if (logged.status === "rejected") throw logged.reason;
      const first = logged.value.json;
      const complete = first.outcome === "completed";
      if (n === st.range_bytes && complete) throw new Fail("calibration range was not cut");
      const late = await admission(c, complete ? Date.parse(first.time) + after : cutProbe,
        complete && st.blocked === 100 ? [200, 503] : 200);
      if (late.status === 503)
        await admission(c, late.times.lastByte + Number(settings.TEOS_BODY_TIMEOUT_SECONDS) * 1000 + tolerance, 200);

      const drained = await drainTrial(conn, spec, tree, st, n, c.deadline);
      if (late.status === 503 && !drained.wholeContinue) throw new Fail("late 503 without a whole 100");
      s.exchanges = drained.exchanges;
      const upper = conn.end!.at + tolerance + 500;
      while (lines().length < s.exchanges.length && now() < upper) await sleep(2);
      const requests = lines();
      if (requests.length !== s.exchanges.length) throw new Fail(`${requests.length} lines for ${s.exchanges.length} begun final responses`);
      for (const [i, line] of requests.entries()) {
        const errors = [...checkLogLineAlways(line, { spec, since: conn.openedAt }),
          ...pair(s, s.exchanges[i]!, line, tolerance + 500, def.id)];
        if (errors.length) throw new Fail(errors.join("; "));
        if (line.json.outcome === "cut" && (line.json.cut_reason !== "send_stall" || line.json.duration_ms < stall))
          throw new Fail("expected send_stall covering at least the stall time");
      }
      if (complete && drained.following === 0) return;
      n = complete ? n + drained.following : first.body_bytes;
    } finally { drop(c, s); }
  }
  c.inconclusive = `no block at the first byte of ${st.blocked} in ${st.attempts} attempts`;
}

// ---- the steps
async function step(c: Case, st: any, stamps: Stamps, iteration?: number): Promise<void> {
  switch (st.do) {
    case "request": return request(c, iteration === undefined ? st :
      { ...st, target: st.target.replaceAll("{iteration}", String(iteration)) }, stamps);
    case "open": {
      try { await named(c, st.on, st.to); }
      catch (e) {
        if (!(e instanceof Refused)) throw e;
        if (st.expect !== "refused") throw new Fail(`connection to ${st.to} refused: ${e.message}`);
        return;
      }
      if (st.expect === "refused") throw new Fail(`connection to ${st.to} accepted`);
      return;
    }
    case "send": {
      const s = await named(c, st.on);
      const bytes = bytesOf(st.bytes, makeRandom(c.sc.seed));
      const one = st.every_seconds !== undefined;
      if (c.boundedReceives.has(st.on)) s.conn.cap = LOOKAHEAD;
      stamps.send.set(s, now());
      for (let i = 0; i < bytes.length; i += one ? 1 : bytes.length) {
        const r = await s.conn.send(one ? bytes.subarray(i, i + 1) : bytes, c.deadline, true);
        if (r === "ok") stamps.sent.set(s, s.conn.lastSentAt);
        if (r === "reset" || (one && s.conn.end)) {
          if (!st.tolerate_reset) throw new Fail("the server ended the connection while the runner sent");
          return;
        }
        if (one) {
          // a byte that goes out after the response has come is of no use
          const next = now() + st.every_seconds * 1000;
          while (now() < next && !s.conn.end && !s.conn.queued) await sleep(5);
          if (s.conn.queued && st.tolerate_reset) return;
        }
      }
      return;
    }
    case "receive": {
      const s = c.named.get(st.on);
      if (!s) throw new Fail(`no connection ${st.on}`);
      if (st.if_open && s.saidClose) return;
      const since = origin(st.expect, s, stamps);
      await receive(c, s, { method: st.method, expect: st.expect, since, sentAt: stamps.sent.get(s) ?? since, stamps }, false);
      return;
    }
    case "read": return read(c, st);
    case "end": return end(c, st, stamps);
    case "close": {
      const s = c.named.get(st.on);
      if (!s) throw new Fail(`no connection ${st.on}`);
      stamps.close.set(s, now());
      if (st.how === "sending side") { s.halfClosed = true; s.conn.shutdownSend(); return; }
      drop(c, s, st.how);
      return;
    }
    case "wait": await sleep(st.seconds * 1000); return;
    case "start": return start(c, st);
    case "signal":
      c.signalled = true;
      c.server!.signal(st.name);
      stamps.signal = c.server!.signalledAt;
      return;
    case "exit": {
      const server = c.server!;
      const from = server.signalledAt;
      if (!(await server.waitExit(from + (st.within + 0.5) * 1000))) throw new Fail(`the server did not exit within ${st.within} s`);
      const took = (server.exit!.at - from) / 1000;
      if (took > st.within + 0.5) throw new Fail(`exit after ${took.toFixed(2)} s, within ${st.within}`);
      if (server.exit!.code !== st.status) throw new Fail(`exit status ${server.exit!.code ?? server.exit!.signal}, expected ${st.status}`);
      if (took < st.not_before) throw new Fail(`exit after ${took.toFixed(2)} s, not before ${st.not_before}`);
      return;
    }
    case "log": return log(c, st);
    case "stall trial": return stallTrial(c, st);
    case "leave log":
      if (st.check) {
        c.pause = { from: c.server!.lines.length };
        c.server!.pauseAfterByte();
      } else {
        c.server!.leaveLog();
        for (const s of c.all) s.ignoreLog = true;
      }
      return;
    case "close log": c.server!.closeLog(); for (const s of c.all) s.ignoreLog = true; return;
    case "read log":
      if (st.backlog) {
        const session = c.named.get(st.backlog.on);
        if (!c.pause || !session) throw new Fail("no checked pause or connection for backlog");
        const error = await c.server!.drainBacklog(c.deadline, st.backlog.max_bytes);
        if (error) throw new Fail(error);
        Object.assign(c.pause, { session, until: c.server!.lines.length, max: st.backlog.max_bytes });
        return;
      }
      await c.server!.readLog(c.deadline);
      for (const s of c.all) s.ignoreLog = true;
      c.logStart = c.server!.lines.length;
      return;
    case "write": case "append": case "truncate": case "rename": case "remove": case "directory": case "link": case "set time":
      return change(c, st);
    case "remember tree": c.sc.remembered = rememberTree(c.sc.tree.root); return;
    case "compare tree": {
      if (!c.sc.remembered) throw new Fail("no tree was remembered (the case that does it did not run)");
      const p = compareTree(c.sc.remembered, c.sc.tree.root);
      if (p.length) throw new Fail(p.slice(0, 5).join("; "));
      return;
    }
    case "repeat": {
      const until = st.seconds === undefined ? 0 : now() + st.seconds * 1000;
      for (let i = 0; st.seconds === undefined ? i < st.times : now() < until; i++) await steps(c, st.steps, stamps, i + 1);
      return;
    }
    case "parallel": {
      // Sibling actions become visible only after the join, in timestamp order.
      const tracks: Stamps[] = st.tracks.map(() => ({
        send: new Map(stamps.send), sent: new Map(stamps.sent), close: new Map(stamps.close), signal: stamps.signal,
      }));
      const starts: number[] = [];
      const results = await Promise.allSettled(st.tracks.map((t: any[], i: number) => {
        starts.push(now());
        return steps(c, t, tracks[i]!, iteration);
      }));
      const spread = starts.length ? starts.at(-1)! - starts[0]! : 0;
      if (spread > 100) throw new Late(`parallel tracks began ${Math.round(spread)} ms apart`);
      const bad = results.find((r) => r.status === "rejected") as PromiseRejectedResult | undefined;
      if (bad) throw bad.reason;
      for (const track of tracks) {
        if (track.signal !== undefined) stamps.signal = Math.max(stamps.signal ?? 0, track.signal);
        for (const kind of ["send", "sent", "close"] as const) {
          for (const [s, at] of track[kind]) stamps[kind].set(s, Math.max(stamps[kind].get(s) ?? 0, at));
        }
      }
      return;
    }
    case "prefixes": {
      const bytes = bytesOf(st.bytes);
      for (let n = 0; n < bytes.length; n++) {
        const s = await connect(c);
        if (n) await s.conn.send(bytes.subarray(0, n), c.deadline);
        drop(c, s, st.then);
        s.abandoned = true;
        if (now() > c.deadline) throw new Fail("case time limit");
      }
      return;
    }
    case "walk": return walk(c, st);
    case "survives": {
      if (!c.server || c.server.exit) throw new Fail(`the server is gone: ${c.server?.exit?.code ?? c.server?.exit?.signal}`);
      const video = c.sc.spec.fixtures.video;
      const s = await connect(c, c.host);
      try {
        await s.conn.send(requestHead(c, { method: "GET", target: video.href, version: "HTTP/1.1", host: "conformance.test", headers: [] }, null), c.deadline);
        const at = s.conn.lastSentAt;
        await receive(c, s, { method: "GET", target: video.href, expect: { status: 200, body: { file: "video" }, continue: false, not_before: 0, within: 2 }, since: at, sentAt: at }, true);
      } finally { drop(c, s); }
      return;
    }
    default: throw new Error(`runner: step ${st.do} is not implemented`);
  }
}

/** Steps in order. A step begins within 0.05 s after the end of the one before. */
async function steps(c: Case, list: any[], stamps: Stamps = { send: new Map(), sent: new Map(), close: new Map() }, iteration?: number) {
  let ended = 0;
  for (const [i, st] of list.entries()) {
    if (ended && now() - ended > 50) throw new Late(`step ${i + 1} (${st.do}) began ${Math.round(now() - ended)} ms late`);
    if (now() > c.deadline) throw new Fail("case time limit");
    try { await step(c, st, stamps, iteration); }
    catch (e: any) {
      if (e instanceof Late) throw e;
      const where = `step ${i + 1} ${st.do}${st.on ? ` on ${st.on}` : ""}${st.target ? ` ${st.method} ${String(st.target).slice(0, 60)}` : ""}`;
      const f = new Fail(e instanceof Fail || e instanceof StallFailure ? e.message : e instanceof Ended || e instanceof Timeout || e instanceof Refused ? e.message : `runner error: ${e?.stack ?? e}`);
      (f as any).step = (e as any).step ? `${where} > ${(e as any).step}` : where;
      throw f;
    }
    ended = now();
  }
}

/** One request line for every response and a response for every request line. */
async function pairLines(c: Case): Promise<string[]> {
  const problems: string[] = [];
  const tolerance = (c.sc.spec.limits.timing_tolerance_seconds.value + 0.5) * 1000;
  for (const server of new Set(c.all.map((s) => s.server))) {
    if (!server || !server.logChecked) continue;
    const sessions = c.all.filter((s) => s.server === server && !s.ignoreLog);
    let byPort = new Map<number, LogLine[]>(), indexed = -1;
    const of = (s: Session) => {
      if (indexed !== server.lines.length) {
        byPort = new Map();
        indexed = server.lines.length;
        for (const l of server.lines) {
          if (l.json?.event !== "request") continue;
          const list = byPort.get(l.json.client_port);
          list ? list.push(l) : byPort.set(l.json.client_port, [l]);
        }
      }
      return byPort.get(s.conn.localPort) ?? [];
    };
    const upper = now() + tolerance;
    const required = sessions.map(s => s.exchanges.filter(x => !x.delayed).length);
    while (sessions.some((s, i) => of(s).length < required[i]!) && now() < upper && !server.exit) await sleep(2);
    for (const s of sessions) {
      const lines = of(s);
      let i = 0;
      for (const x of s.exchanges) {
        const line = lines[i];
        if (x.delayed && line?.json.target !== x.target && !earlyNullPair(x, line)) continue;
        if (!line) {
          problems.push(`log: ${s.exchanges.length} responses on port ${s.conn.localPort}, ${lines.length} request lines`);
          break;
        }
        problems.push(...pair(s, x, line, tolerance, c.sc.def.id));
        i++;
      }
      if (lines.length > i + (s.abandoned ? 1 : 0)) problems.push(`log: a request line without a response: ${lines[i]!.raw.slice(0, 250)}`);
      server.clients.set(s.conn.localPort, { openedAt: s.conn.openedAt, remaining: s.abandoned && lines.length === i ? 1 : 0 });
    }
    if (c.pause?.session && server === c.server) {
      // Include notes, extra fields and LF. A late older line before the resumed
      // request still belongs to the backlog. Pairing rejects one after it.
      const { from, until, max, session } = c.pause;
      const resumed = session.exchanges.findLast(x => !x.delayed);
      let bytes = 0;
      for (const [i, line] of server.lines.slice(from).entries()) {
        if (from + i >= until! && line.json?.event === "request" && line.json.target === resumed?.target) break;
        bytes += Buffer.byteLength(line.raw) + 1;
      }
      if (bytes > max!) problems.push(`log backlog: ${bytes} bytes, maximum ${max}`);
    }
  }
  return problems;
}

function earlyNullPair(x: Exchange, line: LogLine | undefined): boolean {
  return !!x.mayLackLine && line?.json.method === null && line.json.target === null;
}

function pair(s: Session, x: Exchange, line: LogLine, tolerance: number, scenario: string): string[] {
  const j = line.json, p: string[] = [];
  const want = (name: string, ok: boolean, what: unknown) => { if (!ok) p.push(`log ${name} ${JSON.stringify(j[name])}, the runner saw ${JSON.stringify(what)}`); };
  const address = s.conn.address === "::1" ? "::1" : s.conn.address;
  want("client_address", j.client_address === address, address);
  want("status", j.status === x.status, x.status);
  if (!earlyNullPair(x, line)) {
    want("method", j.method === x.method, x.method);
    want("target", j.target === x.target, x.target);
  }
  want("range", x.range ? j.range?.first === x.range.first && j.range?.last === x.range.last : j.range === null, x.range);
  if (x.method === "HEAD" || x.status === 304) want("body_bytes", j.body_bytes === 0, 0);
  else if (j.outcome === "completed") want("body_bytes", j.body_bytes === x.declared, x.declared);
  else want("body_bytes", j.body_bytes >= x.received && (j.body_bytes < x.declared || x.declared === 0), `${x.received} of ${x.declared}`);
  if (x.headCut) want("cut header", j.outcome === "cut" && j.body_bytes === 0, "cut with zero body bytes");
  else if (x.received >= x.declared) want("outcome", j.outcome === "completed", "completed");
  else if (j.outcome === "completed") want("outcome", x.left, "a response cut");
  if (j.outcome === "completed") want("cut_reason", j.cut_reason === null, null);
  else want("cut_reason", j.cut_reason !== null, "a cause");
  if (j.cut_reason === "send_stall" && scenario !== "SC-53" && !s.conn.sentSinceResponse && s.conn.end?.how === "reset")
    p.push("send_stall ended by a reset, not in order");
  const end = j.outcome === "cut" ? s.conn.end?.at ?? s.closedAt : x.left ? undefined : x.lastByte;
  if (!x.delayed && end !== undefined && line.at - end > tolerance) p.push(`log line ${Math.round(line.at - end)} ms after response end`);
  return p;
}

function newCase(sc: Scenario, list: any[]): Case {
  // A raw send can elicit a response before its receive step runs.
  const boundedReceives = new Set<string>();
  const visit = (st: any) => {
    if (st.do === "receive" && st.expect.read_only !== undefined) boundedReceives.add(st.on);
    st.steps?.forEach(visit);
    st.tracks?.forEach((track: any[]) => track.forEach(visit));
  };
  list.forEach(visit);
  return {
    boundedReceives,
    sc, server: sc.server, port: sc.port, host: "127.0.0.1", seconds: 30 + budget(sc.spec, list, sc.def.server?.settings),
    sessions: new Map(), all: [], named: new Map(), servers: [], second: new Map(),
    logStart: sc.server?.lines.length ?? 0, deadline: 0, signalled: false, tooSlow: false,
  };
}

export async function runCase(sc: Scenario, def: any): Promise<CaseResult> {
  const c = newCase(sc, def.steps);
  if (!sc.server) c.port = freePort();
  c.deadline = now() + c.seconds * 1000;
  let result: CaseResult = { verdict: "passed" };
  try {
    await steps(c, def.steps);
    for (const s of c.all) if (!s.conn.closed && !s.pending && s.conn.queued) throw new Fail(`${s.conn.queued} bytes after the last response on port ${s.conn.localPort}`);
    for (const s of c.all) drop(c, s);
    const problems = await pairLines(c);
    const lines = sc.server ? [{ server: sc.server, from: sc.linesChecked }] : c.servers.map((x) => ({ server: x.server, from: 0 }));
    const opened = new Set(c.all.map((s) => s.conn.localPort));
    for (const { server, from } of lines) {
      for (const line of server.lines.slice(from)) {
        const request = line.json?.event === "request";
        const since = request ? server.clients.get(line.json.client_port)?.openedAt : server.startedAt;
        if (request && !opened.has(line.json.client_port)) problems.push(...server.checkLate(line.json.client_port));
        problems.push(...checkLogLineAlways(line, { ...ctxOf(c), since, version: sc.version }));
      }
      if (server === sc.server) sc.linesChecked = server.lines.length;
    }
    for (const { server, args } of c.servers) if (server.stdout && !args.includes("--version")) problems.push(`standard output is not empty: ${JSON.stringify(server.stdout.slice(0, 120))}`);
    if (sc.server?.exit) problems.push(`the server of the scenario ended: ${sc.server.exit.code ?? sc.server.exit.signal}`);
    if (problems.length) result = { verdict: "failed", step: "SC-1 checks", message: problems.slice(0, 6).join("; ") };
    else if (c.inconclusive) result = { verdict: "inconclusive", message: c.inconclusive };
  } catch (e: any) {
    // A failed or uncounted case can still have outstanding responses. Their
    // lines must not be assigned to the next case on the same server.
    for (const s of c.all) s.server?.clients.set(s.conn.localPort, { openedAt: s.conn.openedAt });
    result = e instanceof Late ? { verdict: "not counted", message: e.message } : { verdict: "failed", step: e.step, message: e.message };
  } finally {
    for (const s of c.all) drop(c, s);
    for (const { server } of c.servers) await server.stop();
  }
  if (c.tooSlow && result.verdict === "passed") result = { ...result, verdict: "too slow" };
  return result;
}
