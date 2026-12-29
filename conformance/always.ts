// SC-1: what holds for every response and every log line. Values come from spec.json.
// Times of Reply, LogLine and the contexts are milliseconds since the Unix epoch.
// Not here, the executor's: request lines paired with responses (address, port, order, status, range,
// body_bytes, method, target, arrival time), empty standard output, the version of listening lines
// against --version (checked here when ctx.version is given), and that nothing follows a body.
import type { LogLine, Problem, Reply } from "./types";
import { header, matchValue, re2, type Ctx } from "./match";
import { parseXml } from "./xml";

export type ReplyCtx = Ctx & {
  /** For a 503: when the connection was opened. */
  connectedAt?: number;
  /** The step expects the body to be cut, or left the rest unread. */
  cut?: boolean;
  /** Bytes of body received, when reply.body does not hold all of them. */
  received?: number;
  /** The shape the step expects, for the exception of the error body. */
  shape?: string;
  /** Whether the server ended the connection after this response; undefined: not observed. */
  serverClosed?: boolean;
  /** CN-1 excepts this response: half-closed client, stop or cut after the header section. */
  closeExcepted?: boolean;
};

export type LogCtx = Ctx & {
  /** Beginning of the connection of a request line, or of the process for another kind. */
  since?: number;
  /** What --version prints, without the line end and prefix. */
  version?: string;
};

const DAY = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const MONTH = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/** Milliseconds of an IMF-fixdate that exists with the right day of the week, else null. */
export function imfTime(text: string): number | null {
  const m = /^(\w{3}), (\d{2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$/.exec(text);
  if (!m) return null;
  const [, day, dd, mon, yyyy, h, min, sec] = m;
  const month = MONTH.indexOf(mon!);
  const d = new Date(0);
  d.setUTCFullYear(+yyyy!, month, +dd!);
  d.setUTCHours(+h!, +min!, +sec!, 0);
  const same = month >= 0 && d.getUTCDate() === +dd! && d.getUTCMonth() === month && d.getUTCHours() === +h!
    && d.getUTCMinutes() === +min! && d.getUTCSeconds() === +sec!;
  return same && DAY[d.getUTCDay()] === day ? d.getTime() : null;
}

export function checkReplyAlways(reply: Reply, ctx: ReplyCtx): Problem[] {
  const spec = ctx.spec;
  const always = spec.scenarios["SC-1"].always;
  const tolerance = spec.limits.timing_tolerance_seconds.value * 1000;
  const problems: Problem[] = [];
  const bad = (m: string) => problems.push(`${reply.method} ${reply.status}: ${m}`);

  for (const interim of reply.interim ?? []) {
    if (interim.status === 100) problems.push(...checkReplyAlways(interim, { ...ctx, received: interim.body.length, serverClosed: undefined }));
  }

  // status line and header section, byte by byte
  const head = Buffer.from(reply.rawHead).toString("latin1");
  if (!head.endsWith("\r\n\r\n")) bad("the header section does not end in an empty line");
  const lines = head.replace(/\r\n\r\n$/, "").split("\r\n");
  const status = lines[0] ?? "";
  if (!re2(spec.grammars.status_line.pattern).test(status) || !status.startsWith(always.version_line + " ")) bad(`status line ${JSON.stringify(status)}`);
  if (status.slice(9, 12) !== String(reply.status)) bad(`status line does not say ${reply.status}`);
  const headerLine = re2(spec.grammars.header_line.pattern);
  const headers: [string, string][] = [];
  for (const line of lines.slice(1)) {
    const m = headerLine.exec(line);
    if (!m) bad(`header line ${JSON.stringify(line.slice(0, 200))}`);
    else headers.push([m.groups!.name!, m.groups!.value!.replace(/[ \t]+$/, "")]);
  }

  if (!always.statuses.includes(reply.status)) bad("status is not one of the statuses");
  const seen = new Set<string>();
  for (const [name] of headers) {
    const low = name.toLowerCase();
    if (seen.has(low)) bad(`header ${name} occurs twice`);
    seen.add(low);
    if (always.forbidden.some((f: string) => f.toLowerCase() === low)) bad(`forbidden header ${name}`);
    if (always.forbidden_prefixes.some((f: string) => low.startsWith(f.toLowerCase()))) bad(`forbidden header ${name}`);
  }
  const one = (name: string) => header(headers, name)[0];
  const received = ctx.received ?? reply.body.length;
  const length = one("Content-Length");

  if (reply.status === 100) {
    if (length !== undefined) bad("Content-Length on 100");
    if (received) bad("a body on 100");
    return problems;
  }

  for (const [name, matcher] of Object.entries(always.required)) {
    for (const p of matchValue(matcher, one(name), ctx)) bad(`${name}: ${p}`);
  }
  const date = one("Date");
  if (date !== undefined) {
    const at = imfTime(date);
    const from = reply.status === 503 ? ctx.connectedAt : reply.times.sent;
    if (at === null) bad(`Date ${date} is no date with its day of the week`);
    else {
      // Date has whole seconds
      if (from !== undefined && at < Math.floor(from / 1000) * 1000 - tolerance) bad(`Date ${date} is before the request`);
      if (at > reply.times.firstByte + tolerance) bad(`Date ${date} is after the first byte of the response`);
    }
  }

  const contentRange = one("Content-Range");
  if ((reply.status === 206 || reply.status === 416) !== (contentRange !== undefined)) {
    bad(contentRange === undefined ? "Content-Range is not there" : "Content-Range on another status");
  }
  const bodyless = reply.method === "HEAD" || reply.status === 304;
  const digits = re2(spec.grammars.digits.pattern);
  if (length === undefined) {
    if (!always.content_length_except.includes(reply.status)) bad("no Content-Length");
  } else if (!digits.test(length)) bad(`Content-Length ${JSON.stringify(length)}`);
  else {
    if (reply.status === 304) bad("Content-Length on 304");
    if (reply.status === 206) {
      const r = /^bytes ([0-9]+)-([0-9]+)\//.exec(contentRange ?? "");
      if (r && Number(length) !== Number(r[2]) - Number(r[1]) + 1) bad(`Content-Length ${length} against ${contentRange}`);
    }
    if (!bodyless) {
      if (received > Number(length)) bad(`body of ${received} bytes, declared ${length}`);
      else if (received < Number(length) && !ctx.cut) bad(`body of ${received} bytes, declared ${length}`);
    }
  }
  if (bodyless && received) bad(`a body of ${received} bytes where none may be`);

  if (one("Allow") !== undefined && !(reply.status === 405 || (reply.status === 200 && reply.method === "OPTIONS"))) {
    bad(`Allow is only on ${always.allow_only_on}`);
  }

  const secret = spec.fixtures.secret.text;
  if (Buffer.from(reply.body.buffer, reply.body.byteOffset, reply.body.byteLength).includes(secret)) bad("the body holds the secret");

  if (reply.status >= 400) {
    const max = always.error_body.max_bytes;
    const type = one("Content-Type");
    // depth_refused: the XML error of PF-3
    const depth = reply.status === 403 && type === spec.limits.listing_content_type.value
      && (ctx.shape === always.error_body.except_shape || isDepthError(reply.body));
    if (!depth) {
      if (received > max) bad(`error body of ${received} bytes`);
      if (reply.method === "HEAD" && length !== undefined && Number(length) > max) bad(`Content-Length ${length} of an error answer to HEAD`);
      if (received && type !== always.error_body.type) bad(`Content-Type of the error body is ${JSON.stringify(type)}`);
    }
  }

  if (ctx.serverClosed !== undefined && !ctx.closeExcepted) {
    const says = header(headers, "Connection").some((v) => v.split(",").some((m) => m.trim().toLowerCase() === "close"));
    if (says !== ctx.serverClosed) bad(says ? "Connection: close, but the connection stayed" : "the server ended the connection without Connection: close");
  }
  return problems;
}

function isDepthError(body: Uint8Array): boolean {
  const { root } = parseXml(body);
  return !!root && root.ns === "DAV:" && root.local === "error"
    && root.children.some((c) => typeof c !== "string" && c.ns === "DAV:" && c.local === "propfind-finite-depth");
}

export function checkLogLineAlways(line: LogLine, ctx: LogCtx): Problem[] {
  const spec = ctx.spec;
  const tolerance = spec.limits.timing_tolerance_seconds.value * 1000;
  const problems: Problem[] = [];
  const bad = (m: string) => problems.push(`log: ${m} in ${line.raw.slice(0, 300)}`);
  let value: any;
  try {
    value = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(Buffer.from(line.raw)));
  } catch {
    bad("not one JSON value");
    return problems;
  }
  if (typeof value !== "object" || value === null || Array.isArray(value)) { bad("not a JSON object"); return problems; }
  const kind = typeof value.event === "string" && Object.hasOwn(spec.log, value.event) ? spec.log[value.event] : null;
  if (!kind) { bad("unknown event"); return problems; }

  const whole = (n: unknown): n is number => typeof n === "number" && Number.isSafeInteger(n);
  for (const [name, field] of Object.entries<any>(kind.fields)) {
    if (!Object.hasOwn(value, name)) { bad(`field ${name} is not there`); continue; }
    const v = value[name];
    if (v === null) { if (!field.nullable) bad(`field ${name} is null`); continue; }
    if (field.type === "string") {
      if (typeof v !== "string") { bad(`field ${name} is no string`); continue; }
      if (field.pattern && !re2(field.pattern).test(v)) bad(`field ${name} does not match ${field.pattern}`);
      if (field.enum && !field.enum.includes(v)) bad(`field ${name} is none of ${field.enum}`);
    } else if (field.type === "integer") {
      if (!whole(v)) { bad(`field ${name} is no integer`); continue; }
      if (field.min !== undefined && v < field.min) bad(`field ${name} is below ${field.min}`);
      if (field.max !== undefined && v > field.max) bad(`field ${name} is above ${field.max}`);
    } else if (field.type === "range") {
      if (typeof v !== "object" || !whole(v.first) || !whole(v.last) || v.first < 0 || v.last < v.first) bad(`field ${name} is no range`);
    } else bad(`field ${name} has the unknown type ${field.type}`);
  }

  if (typeof value.time === "string") {
    const at = Date.parse(value.time);
    if (Number.isNaN(at) || new Date(at).toISOString() !== value.time) bad("time does not exist");
    else {
      if (ctx.since !== undefined && at < ctx.since - tolerance) bad("time is before the beginning");
      if (at > line.at + tolerance) bad("time is later than the line was read");
    }
  }
  if (value.event === "listening" && ctx.version !== undefined && value.version !== ctx.version) bad(`version is not ${ctx.version}`);
  return problems;
}
