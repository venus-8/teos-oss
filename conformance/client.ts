// Raw TCP client on libc sockets (bun:ffi), and the reactor that also serves the server pipes.
// libc because the runner has to bound what it takes from a socket, tell FIN from RST and reset.
import { dlopen, FFIType as T, ptr, read } from "bun:ffi";
import type { Reply } from "./types";

export const libc = dlopen("libc.so.6", {
  socket: { args: [T.i32, T.i32, T.i32], returns: T.i32 },
  connect: { args: [T.i32, T.ptr, T.u32], returns: T.i32 },
  bind: { args: [T.i32, T.ptr, T.u32], returns: T.i32 },
  close: { args: [T.i32], returns: T.i32 },
  send: { args: [T.i32, T.ptr, T.u64, T.i32], returns: T.i64 },
  recv: { args: [T.i32, T.ptr, T.u64, T.i32], returns: T.i64 },
  read: { args: [T.i32, T.ptr, T.u64], returns: T.i64 },
  shutdown: { args: [T.i32, T.i32], returns: T.i32 },
  setsockopt: { args: [T.i32, T.i32, T.i32, T.ptr, T.u32], returns: T.i32 },
  getsockopt: { args: [T.i32, T.i32, T.i32, T.ptr, T.ptr], returns: T.i32 },
  getsockname: { args: [T.i32, T.ptr, T.ptr], returns: T.i32 },
  poll: { args: [T.ptr, T.u64, T.i32], returns: T.i32 },
  pipe2: { args: [T.ptr, T.i32], returns: T.i32 },
  fcntl: { args: [T.i32, T.i32, T.i32], returns: T.i32 },
  __errno_location: { args: [], returns: T.ptr },
}).symbols;

export const errno = (): number => read.i32(libc.__errno_location() as any, 0);
export const now = (): number => performance.timeOrigin + performance.now();
export const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, Math.max(0, ms)));

const EAGAIN = 11, ECONNRESET = 104, EPIPE = 32, EINPROGRESS = 115;
const NONBLOCK = 0x800, CLOEXEC = 0x80000, DONTWAIT = 0x40, NOSIGNAL = 0x4000;

// ---- reactor: every poller returns true when it made progress.
const pollers = new Set<() => boolean>();
let running = false;
export function addPoller(p: () => boolean) {
  pollers.add(p);
  if (!running) { running = true; void loop(); }
  return () => { pollers.delete(p); };
}
async function loop() {
  let idle = 0;
  while (pollers.size) {
    let progress = false;
    for (const p of [...pollers]) if (p()) progress = true;
    idle = progress ? 0 : idle + 1;
    if (idle < 3) await new Promise<void>((r) => setImmediate(r));
    else await sleep(1);
  }
  running = false;
}

// ---- connections
export class Refused extends Error {}
export class Timeout extends Error {}

function sockaddr(host: string, port: number): { family: number; raw: Uint8Array } {
  const v6 = host.includes(":");
  const raw = new Uint8Array(v6 ? 28 : 16);
  raw[0] = v6 ? 10 : 2;
  raw[2] = port >> 8; raw[3] = port & 255;
  if (!v6) raw.set(host.split(".").map(Number), 4);
  else {
    const [a, b] = host.split("::");
    const head = a ? a.split(":") : [], tail = b ? b.split(":") : [];
    const words = b === undefined ? head : [...head, ...Array(8 - head.length - tail.length).fill("0"), ...tail];
    words.forEach((w, i) => { const n = parseInt(w, 16); raw[8 + 2 * i] = n >> 8; raw[9 + 2 * i] = n & 255; });
  }
  return { family: raw[0]!, raw };
}

export type End = { how: "fin" | "reset"; at: number };
type Chunk = { data: Uint8Array; at: number };
/** Bytes held beyond what a step asks for. Below the 65536 that read_only may take in excess. */
export const LOOKAHEAD = 32768;
const scratch = new Uint8Array(262144);

export class Conn {
  private queue: Chunk[] = [];
  queued = 0;
  cap = Infinity;
  end: End | null = null;
  closed = false;
  localPort = 0;
  openedAt = 0;
  lastSentAt = 0;
  sentSinceResponse = false;
  /** Raw send steps only. One character per byte so framing offsets survive split writes. */
  sent = "";
  private remove = () => {};
  private sendReset = false;
  private constructor(public fd: number, public address: string) {}

  static async open(host: string, port: number, deadline = now() + 3000, cap = Infinity): Promise<Conn> {
    const to = sockaddr(host, port);
    const fd = libc.socket(to.family, 1 | NONBLOCK | CLOEXEC, 0);
    if (fd < 0) throw new Error(`socket: errno ${errno()}`);
    const from = sockaddr(host, 0);
    if (libc.bind(fd, ptr(from.raw), from.raw.length) !== 0) { const e = errno(); libc.close(fd); throw new Error(`bind ${host}: errno ${e}`); }
    if (libc.connect(fd, ptr(to.raw), to.raw.length) !== 0) {
      const e = errno();
      if (e !== EINPROGRESS) { libc.close(fd); throw new Refused(`connect errno ${e}`); }
      const pfd = new Uint8Array(8);
      const view = new DataView(pfd.buffer);
      view.setInt32(0, fd, true); view.setInt16(4, 4, true);
      while (libc.poll(ptr(pfd), 1, 0) === 0) {
        if (now() > deadline) { libc.close(fd); throw new Refused("connect timed out"); }
        await sleep(1);
      }
    }
    const c = new Conn(fd, host);
    c.cap = cap;
    const err = c.soError();
    if (err) { libc.close(fd); throw new Refused(`connect errno ${err}`); }
    const name = new Uint8Array(28), len = new Uint32Array([28]);
    libc.getsockname(fd, ptr(name), ptr(len));
    c.localPort = (name[2]! << 8) | name[3]!;
    c.openedAt = now();
    c.remove = addPoller(() => c.pump());
    return c;
  }

  soError(): number {
    const val = new Int32Array(1), len = new Uint32Array([4]);
    libc.getsockopt(this.fd, 1, 4, ptr(val), ptr(len));
    return val[0]!;
  }

  private pump(): boolean {
    let progress = false;
    // Yield to consumers and other sockets after a burst. A wait must not stop
    // the next poll from stamping further data and the FIN or reset behind it.
    const until = Math.min(this.cap, this.queued + (4 << 20));
    while (!this.closed && !this.end && this.queued < until) {
      const max = Math.min(scratch.length, until - this.queued);
      const n = Number(libc.recv(this.fd, ptr(scratch), max, DONTWAIT));
      if (n > 0) {
        this.queue.push({ data: scratch.slice(0, n), at: now() });
        this.queued += n;
        progress = true;
      } else if (n === 0) {
        this.end = { how: this.sendReset ? "reset" : "fin", at: now() };
        progress = true;
      } else {
        const e = errno();
        if (e !== EAGAIN) { this.end = { how: "reset", at: now() }; progress = true; }
        break;
      }
    }
    return progress;
  }

  /** Up to max queued bytes; null when the connection has ended and nothing is left. */
  async take(max: number, deadline: number): Promise<Chunk | null> {
    for (;;) {
      const c = this.queue[0];
      if (c) {
        if (c.data.length <= max) { this.queue.shift(); this.queued -= c.data.length; return c; }
        this.queue[0] = { data: c.data.subarray(max), at: c.at };
        this.queued -= max;
        return { data: c.data.subarray(0, max), at: c.at };
      }
      if (this.end || this.closed) return null;
      if (now() > deadline) throw new Timeout("no byte in time");
      await sleep(1);
    }
  }
  unshift(c: Chunk) { if (c.data.length) { this.queue.unshift(c); this.queued += c.data.length; } }
  peekAt(): number | null { return this.queue[0]?.at ?? null; }

  /** "reset" when the server ended the connection under the send. */
  async send(data: Uint8Array, deadline: number, raw = false): Promise<"ok" | "reset"> {
    let off = 0;
    while (off < data.length) {
      if (this.closed) return "reset";
      const part = data.subarray(off, off + 262144);
      const before = now();
      const n = Number(libc.send(this.fd, ptr(part), part.length, DONTWAIT | NOSIGNAL));
      if (n > 0) {
        off += n; this.lastSentAt = before; this.sentSinceResponse = true;
        if (raw) this.sent += Buffer.from(part.buffer, part.byteOffset, n).toString("latin1");
        continue;
      }
      const e = errno();
      if (e === ECONNRESET || e === EPIPE) { if (e === ECONNRESET) this.sendReset = true; return "reset"; }
      if (e !== EAGAIN) throw new Error(`send: errno ${e}`);
      if (now() > deadline) throw new Timeout("server takes no more bytes");
      await sleep(1);
    }
    return "ok";
  }
  shutdownSend() { libc.shutdown(this.fd, 1); }
  close() {
    if (this.closed) return;
    this.closed = true;
    this.remove();
    libc.close(this.fd);
  }
  reset() {
    if (this.closed) return;
    const linger = new Int32Array([1, 0]);
    libc.setsockopt(this.fd, 1, 13, ptr(linger), 8);
    this.close();
  }
}

// ---- responses
export type Head = { reply: Reply; length: number | null };
export class Ended extends Error {
  constructor(msg: string, public got: number, public how: "fin" | "reset" | "no", public prefix: Uint8Array) { super(msg); }
}

/** The next status line and header section. length: bytes of body to come, null for "until the end". */
export async function readHead(conn: Conn, method: string, sentAt: number, deadline: number): Promise<Head> {
  let buf = new Uint8Array(0), first = 0, last = 0, end = -1;
  while (end < 0) {
    const c = await conn.take(8192, deadline);
    if (!c) throw new Ended(buf.length ? `connection ended (${conn.end?.how}) inside a header section` : `connection ended (${conn.end?.how}) without a response`, buf.length, conn.end?.how ?? "no", buf);
    first ||= c.at; last = c.at;
    const from = Math.max(0, buf.length - 3);
    const next = new Uint8Array(buf.length + c.data.length);
    next.set(buf); next.set(c.data, buf.length); buf = next;
    const i = Buffer.from(buf.buffer).indexOf("\r\n\r\n", from, "latin1");
    if (i >= 0) end = i + 4;
    else if (buf.length > 65536) throw new Error("header section over 65536 bytes");
  }
  conn.unshift({ data: buf.slice(end), at: last });
  const rawHead = buf.slice(0, end);
  const lines = Buffer.from(rawHead).toString("latin1").slice(0, -4).split("\r\n");
  const statusLine = lines.shift()!;
  const m = /^HTTP\/\d\.\d (\d{3}) ?(.*)$/.exec(statusLine);
  if (!m) throw new Error(`bad status line ${JSON.stringify(statusLine.slice(0, 80))}`);
  const status = Number(m[1]);
  const headers: [string, string][] = lines.map((l) => {
    const i = l.indexOf(":");
    return i < 0 ? [l, ""] : [l.slice(0, i), l.slice(i + 1).replace(/^[ \t]+|[ \t]+$/g, "")];
  });
  const cl = headers.find(([n]) => n.toLowerCase() === "content-length")?.[1];
  const bodyless = method === "HEAD" || status < 200 || status === 304 || status === 204;
  const length = bodyless ? 0 : cl !== undefined && /^\d+$/.test(cl) ? Number(cl) : null;
  const reply: Reply = {
    status, reason: m[2]!, statusLine, headers, rawHead, body: new Uint8Array(0), bodyComplete: length === 0,
    method, times: { sent: sentAt, firstByte: first, lastByte: last }, closed: "no", interim: [],
  };
  return { reply, length };
}

/**
 * Takes up to `limit` body bytes (null length: until the end) and hands each piece to sink.
 * Returns the bytes taken; `ended` when the connection ended before.
 */
export async function readBody(
  conn: Conn, limit: number, sink: (chunk: Uint8Array) => void, deadline: () => number,
): Promise<{ got: number; ended: boolean; lastAt: number }> {
  let got = 0, lastAt = 0;
  const previous = conn.cap;
  try {
    while (got < limit) {
      // never much more from the socket than this call asks for: read_only and `read` bound it
      conn.cap = Math.max(LOOKAHEAD, Math.min(4 << 20, limit - got));
      const c = await conn.take(limit - got, deadline());
      if (!c) return { got, ended: true, lastAt };
      got += c.data.length; lastAt = c.at;
      sink(c.data);
    }
    return { got, ended: false, lastAt };
  } finally { conn.cap = previous; }
}
