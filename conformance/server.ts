// The process under test: exactly the given environment, standard error (the log) and standard output
// through pipes of 65536 bytes, signals, exit status, free ports.
import { ptr } from "bun:ffi";
import { addPoller, libc, now } from "./client";
import type { LogLine } from "./types";

/** Words of a command line; single and double quotes group. */
export function splitCommand(cmd: string): string[] {
  const words = cmd.match(/(?:[^\s"']+|"[^"]*"|'[^']*')+/g) ?? [];
  return words.map((w) => w.replace(/"([^"]*)"|'([^']*)'/g, (_, a, b) => a ?? b));
}

class Pipe {
  r: number; w: number;
  private remove = () => {};
  private buf = new Uint8Array(65536);
  private single = false;
  retained = false;
  eof = false;
  closed = false;
  constructor(private on: (data: Uint8Array) => void) {
    const fds = new Int32Array(2);
    if (libc.pipe2(ptr(fds), 0x80000) !== 0) throw new Error("pipe2 failed");
    this.r = fds[0]!; this.w = fds[1]!;
    libc.fcntl(this.r, 1031, 65536); // F_SETPIPE_SZ
    libc.fcntl(this.r, 4, 0x800); // F_SETFL O_NONBLOCK, the read end only
    this.resume();
  }
  private pump(): boolean {
    const n = Number(libc.read(this.r, ptr(this.buf), this.single ? 1 : this.buf.length));
    if (n > 0) {
      if (this.single) { this.retained = true; this.pause(); }
      this.on(this.buf.slice(0, n));
      return true;
    }
    if (n === 0) { this.eof = true; this.remove(); }
    return false;
  }
  pause() { this.remove(); }
  arm() { this.single = true; this.retained = false; }
  resume() { this.single = false; if (!this.closed) { this.remove(); this.remove = addPoller(() => this.pump()); } }
  close() { if (!this.closed) { this.closed = true; this.remove(); libc.close(this.r); } }
}

export class Server {
  /** Every line of standard error that is checked, in order. */
  lines: LogLine[] = [];
  // A line can arrive in a later case or during shutdown. Only a client
  // which left before seeing a reply can still have an unpaired request.
  clients = new Map<number, { openedAt: number; remaining?: number }>();
  checkLate(port: number): string[] {
    const client = this.clients.get(port);
    if (!client || client.remaining === 0) return [`unpaired request line on port ${port}`];
    if (client.remaining !== undefined) client.remaining--;
    return [];
  }
  stdout = "";
  exit: { code: number | null; signal: string | null; at: number } | null = null;
  signalledAt = 0;
  readonly startedAt = now();
  /** false after leave log or close log: the log is not checked from then on. */
  logChecked = true;
  private partial: Uint8Array[] = [];
  private pausedBytes = 0;
  private lastRequest = 0;
  private skipping: { lastByte: number } | null = null;
  private err: Pipe;
  private out: Pipe;
  private proc: ReturnType<typeof Bun.spawn>;
  private decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });

  constructor(command: string, args: string[], env: Record<string, string>) {
    const [bin, ...rest] = splitCommand(command);
    if (!bin) throw new Error("empty --server command");
    const exe = bin.includes("/") ? bin : (Bun.which(bin) ?? bin);
    this.err = new Pipe((d) => this.take(d));
    this.out = new Pipe((d) => { this.stdout += new TextDecoder().decode(d); });
    this.proc = Bun.spawn([exe, ...rest, ...args], { env, stdin: "ignore", stdout: this.out.w, stderr: this.err.w });
    libc.close(this.err.w); libc.close(this.out.w);
    void this.proc.exited.then(() => {
      this.exit = { code: this.proc.signalCode ? null : this.proc.exitCode, signal: this.proc.signalCode, at: now() };
    });
  }

  private take(data: Uint8Array) {
    if (this.skipping) this.skipping.lastByte = now();
    // Frame bytes before decoding. A pause can split a UTF-8 character.
    this.pausedBytes += data.length;
    let start = 0, i: number;
    while ((i = data.indexOf(10, start)) >= 0) {
      const end = data.subarray(start, i);
      const bytes = this.partial.length ? Buffer.concat([...this.partial, end]) : end;
      this.partial = [];
      start = i + 1;
      if (this.skipping) continue;
      let raw = "<invalid UTF-8>", json: any = null;
      try { raw = this.decoder.decode(bytes); json = JSON.parse(raw); } catch {}
      if (json?.event === "request") this.lastRequest = now();
      this.lines.push({ raw, at: now(), json });
    }
    if (start < data.length) this.partial.push(data.subarray(start));
  }

  signal(name: "SIGTERM" | "SIGINT" | "SIGKILL") {
    if (!this.exit) { this.signalledAt = now(); this.proc.kill(name); }
  }
  /** Waits for the exit until the deadline, then for the pipes to drain. */
  async waitExit(deadline: number): Promise<boolean> {
    while (!this.exit && now() < deadline) await Bun.sleep(2);
    if (!this.exit) return false;
    const drain = now() + 500;
    while (((this.logChecked && !this.err.eof) || !this.out.eof) && now() < drain) await Bun.sleep(2);
    if (this.logChecked && this.partial.length) {
      this.lines.push({ raw: "<incomplete log line at exit>", at: now(), json: null });
      this.partial = [];
    }
    return true;
  }
  leaveLog() { this.logChecked = false; this.err.pause(); }
  pauseAfterByte() { this.pausedBytes = 0; this.err.arm(); }
  async drainBacklog(deadline: number, max: number): Promise<string | undefined> {
    if (!this.err.retained) return "no log byte retained during pause";
    const start = now();
    this.err.resume();
    while (now() < deadline) {
      if (this.pausedBytes > max) return `log backlog: ${this.pausedBytes} bytes, maximum ${max}`;
      if (now() - Math.max(start, this.lastRequest) >= 1000 && !this.partial.length) return;
      if (this.err.eof) break;
      await Bun.sleep(5);
    }
    return "log did not drain to a line boundary";
  }
  closeLog() { this.logChecked = false; this.err.close(); }
  /** Takes what was written, up to the first line end after one second without a byte; then checks again. */
  async readLog(deadline: number) {
    this.skipping = { lastByte: now() };
    this.err.resume();
    while (now() < deadline && !this.err.eof && (now() - this.skipping.lastByte < 1000 || this.partial.length)) await Bun.sleep(20);
    this.skipping = null;
    this.logChecked = true;
  }
  async stop() {
    this.signal("SIGKILL");
    await this.waitExit(now() + 3000);
    this.err.close(); this.out.close();
  }
}

const taken = new Set<number>();
let next = 20000 + Math.floor(Math.random() * 8000);
/** A port free on every address, below the range of client ports. */
export function freePort(): number {
  for (let i = 0; i < 2000; i++) {
    const port = next >= 29999 ? (next = 20000) : next++;
    if (taken.has(port)) continue;
    try {
      Bun.listen({ hostname: "::", port, socket: { data() {} } }).stop(true);
      taken.add(port);
      return port;
    } catch {}
  }
  throw new Error("no free port");
}
