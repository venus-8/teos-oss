// The file tree of spec.fixtures. Paths are bytes and may be longer than PATH_MAX:
// every access goes through /proc/self/fd/<parent>/<name> (Linux).
import fs from "node:fs";
import { createHash } from "node:crypto";
import { dlopen, FFIType, read as peek } from "bun:ffi";
import type { Problem } from "./types";

export type Short = { path: Buffer; close(): void };

const SLASH = Buffer.from("/");
const join = (a: Buffer, b: Buffer): Buffer => Buffer.concat([a, SLASH, b]);
const DIR = fs.constants.O_RDONLY | fs.constants.O_DIRECTORY;

function segments(rel: Buffer | string): Buffer[] {
  const b = typeof rel === "string" ? Buffer.from(rel) : rel;
  const out: Buffer[] = [];
  let start = 0;
  for (let i = 0; i <= b.length; i++) {
    if (i === b.length || b[i] === 0x2f) {
      if (i > start) out.push(b.subarray(start, i));
      start = i + 1;
    }
  }
  return out;
}

/**
 * A short alias of base/rel, usable with every node:fs call. All parents have to exist and be
 * searchable and readable. close() after use; the alias is valid in this process only.
 */
export function shortPath(base: string, rel: Buffer | string): Short {
  const parts = segments(rel);
  if (!parts.length) return { path: Buffer.from(base), close() {} };
  let fd = fs.openSync(base, DIR);
  try {
    for (const p of parts.slice(0, -1)) {
      const next = fs.openSync(join(Buffer.from(`/proc/self/fd/${fd}`), p), DIR);
      fs.closeSync(fd);
      fd = next;
    }
  } catch (e) {
    fs.closeSync(fd);
    throw e;
  }
  return { path: join(Buffer.from(`/proc/self/fd/${fd}`), parts[parts.length - 1]!), close: () => fs.closeSync(fd) };
}

export type Tree = {
  root: string;
  workDir: string;
  /** name: key of a file fixture (bytes of its definition), else a path under root (read from disk). first and last inclusive. */
  fileBytes(name: string, first?: number, last?: number): Buffer;
  /** True when chunk is exactly the bytes of that file from offset on. */
  compareFile(name: string, offset: number, chunk: Uint8Array): boolean;
  fileSize(name: string): number;
};

const PIECE = 1 << 20;

/** Bytes [offset, offset+length) of a file fixture, from its definition. */
function fixtureBytes(f: any, offset: number, length: number): Buffer {
  if (f.content === "text") return Buffer.from(Buffer.from(f.text).subarray(offset, offset + length));
  const out = Buffer.alloc(length);
  if (f.content === "sparse") {
    for (const m of f.markers) {
      const t = Buffer.from(m.text);
      const from = Math.max(offset, m.offset);
      const to = Math.min(offset + length, m.offset + t.length);
      if (from < to) t.copy(out, from - offset, from - m.offset, to - m.offset);
    }
    return out;
  }
  // pattern: n mod 251
  const period = Buffer.alloc(251);
  for (let i = 0; i < 251; i++) period[i] = i;
  const shift = offset % 251;
  if (length) out.fill(Buffer.concat([period.subarray(shift), period.subarray(0, shift)]));
  return out;
}

function makeTree(spec: any, workDir: string, root: string): Tree {
  const fixture = (name: string): any => {
    const f = Object.hasOwn(spec.fixtures, name) ? spec.fixtures[name] : undefined;
    return f?.kind === "file" ? f : undefined;
  };
  const size = (name: string): number => {
    const f = fixture(name);
    if (f) return f.size;
    const s = shortPath(root, name);
    try { return fs.statSync(s.path).size; } finally { s.close(); }
  };
  const read = (name: string, offset: number, length: number): Buffer => {
    const f = fixture(name);
    if (f) return fixtureBytes(f, offset, length);
    const s = shortPath(root, name);
    try {
      const fd = fs.openSync(s.path, "r");
      try {
        const out = Buffer.alloc(length);
        let got = 0;
        while (got < length) {
          const n = fs.readSync(fd, out, got, length - got, offset + got);
          if (!n) break;
          got += n;
        }
        return out.subarray(0, got);
      } finally { fs.closeSync(fd); }
    } finally { s.close(); }
  };
  return {
    root,
    workDir,
    fileSize: size,
    fileBytes(name, first = 0, last) {
      const total = size(name);
      const end = Math.min(last ?? total - 1, total - 1);
      const length = Math.max(0, end - first + 1);
      if (length > 1 << 29) throw new Error(`fileBytes: ${length} bytes of ${name} asked at once, use compareFile`);
      return read(name, first, length);
    },
    compareFile(name, offset, chunk) {
      if (offset < 0 || offset + chunk.length > size(name)) return false;
      for (let at = 0; at < chunk.length; at += PIECE) {
        const part = chunk.subarray(at, at + PIECE);
        if (!read(name, offset + at, part.length).equals(part)) return false;
      }
      return true;
    },
  };
}

function setTime(path: Buffer, mtime: string): void {
  const d = new Date(mtime);
  fs.utimesSync(path, d, d);
}

/** Text of the numbered file i of a directory with `numbered`. */
export const numberedName = (i: number): string => `entry-${String(i).padStart(5, "0")}.txt`;

/** Builds every fixture under workDir, which has to be empty. */
export async function buildTree(spec: any, workDir: string): Promise<Tree> {
  fs.mkdirSync(workDir, { recursive: true });
  if (fs.readdirSync(workDir).length) throw new Error(`buildTree: ${workDir} is not empty`);
  const all: any = spec.fixtures;
  const relOf = new Map<string, Buffer>();
  const rel = (key: string): Buffer => {
    let r = relOf.get(key);
    if (!r) {
      const f = all[key];
      const name = f.name_hex ? Buffer.from(f.name_hex, "hex") : Buffer.from(f.name);
      r = f.in ? join(rel(f.in), name) : name;
      relOf.set(key, r);
    }
    return r;
  };
  const depth = (key: string): number => (all[key].in ? 1 + depth(all[key].in) : 0);
  const keys = Object.keys(all).sort((a, b) => depth(a) - depth(b));
  const later: (() => void)[] = []; // modes and times, run deepest first

  for (const key of keys) {
    const f = all[key];
    const s = shortPath(workDir, rel(key));
    try {
      if (f.kind === "directory") {
        fs.mkdirSync(s.path);
        for (let i = 0; i < (f.numbered ?? 0); i++) {
          const p = join(s.path, Buffer.from(numberedName(i)));
          fs.writeFileSync(p, Buffer.from([0]));
          fs.chmodSync(p, 0o644);
          setTime(p, "2024-01-02T03:04:05.250Z");
        }
      } else if (f.kind === "file") {
        if (f.content === "sparse") {
          const fd = fs.openSync(s.path, "w");
          try {
            fs.ftruncateSync(fd, f.size);
            for (const m of f.markers) {
              const t = Buffer.from(m.text);
              fs.writeSync(fd, t, 0, t.length, m.offset);
            }
          } finally { fs.closeSync(fd); }
        } else {
          const fd = fs.openSync(s.path, "w");
          try {
            for (let at = 0; at < f.size; at += PIECE) {
              const part = fixtureBytes(f, at, Math.min(PIECE, f.size - at));
              for (let done = 0; done < part.length;) done += fs.writeSync(fd, part, done, part.length - done);
            }
          } finally { fs.closeSync(fd); }
        }
      } else if (f.kind === "symlink") {
        fs.symlinkSync(Buffer.from(f.target), s.path);
      } else {
        // fifo and socket have UTF-8 names and short paths; made by a child in the parent directory.
        const cwd = `${workDir}/${f.in ? rel(f.in).toString() : ""}`;
        const command = f.kind === "fifo"
          ? ["mkfifo", "--", f.name]
          // the child kills itself so that nothing unlinks the socket
          : [process.execPath, "-e", `require("net").createServer().listen(${JSON.stringify(f.name)}, () => process.kill(process.pid, "SIGKILL"))`];
        const r = Bun.spawnSync(command, { cwd, timeout: 10000 });
        const st = fs.lstatSync(s.path);
        if (f.kind === "fifo" ? !st.isFIFO() : !st.isSocket()) throw new Error(`buildTree: ${f.kind} ${f.name} not made: ${r.stderr}`);
      }
    } finally { s.close(); }
    if (f.kind !== "symlink") {
      later.push(() => {
        const t = shortPath(workDir, rel(key));
        try {
          setTime(t.path, f.mtime);
          fs.chmodSync(t.path, parseInt(f.mode, 8));
        } finally { t.close(); }
      });
    }
  }
  // Deepest first, so a parent is still searchable and readable when its entries are set.
  for (let i = later.length - 1; i >= 0; i--) later[i]!();
  return makeTree(spec, workDir, `${workDir}/${all.root.name}`);
}

type Entry = { kind: string; mode: number; size: bigint; mtime: bigint; content: string };
export type Remembered = Map<string, Entry>; // key: relative path, bytes as latin1

const libc = dlopen("libc.so.6", {
  lseek: { args: [FFIType.i32, FFIType.i64, FFIType.i32], returns: FFIType.i64 },
  __errno_location: { args: [], returns: FFIType.ptr },
});
const SEEK_DATA = 3;
const SEEK_HOLE = 4;
const ENXIO = 6;

/** lseek for data or a hole; -1 when there is none from offset on. */
function seek(fd: number, offset: number, whence: number): number {
  const at = Number(libc.symbols.lseek(fd, BigInt(offset), whence));
  if (at >= 0) return at;
  const errno = peek.i32(libc.symbols.__errno_location()!, 0);
  if (errno !== ENXIO) throw new Error(`lseek: errno ${errno}`);
  return -1;
}

const BLOCK = PIECE * 4;
// shared by every file: a new pair per file costs seconds over a large directory
const block = Buffer.alloc(BLOCK);
const zeros = Buffer.alloc(BLOCK);

/**
 * Hash of the content: the aligned blocks that are not all zeros, with their offsets. Holes read as
 * zeros and are not read, so a hole and written zeros give the same hash. The size is compared apart.
 */
function contentHash(path: Buffer): string {
  const hash = createHash("sha256");
  const fd = fs.openSync(path, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
  try {
    const size = fs.fstatSync(fd).size;
    let next = 0; // the first block that has not been read
    for (let at = 0; at < size;) {
      const data = seek(fd, at, SEEK_DATA);
      if (data < 0) break;
      const hole = seek(fd, data, SEEK_HOLE);
      if (hole <= data) throw new Error(`lseek: hole ${hole} after data ${data}`);
      for (let start = Math.max(next, data - (data % BLOCK)); start < hole && start < size; start += BLOCK) {
        const length = Math.min(BLOCK, size - start);
        for (let got = 0; got < length;) {
          const n = fs.readSync(fd, block, got, length - got, start + got);
          if (!n) throw new Error("content: the file became shorter while it was read");
          got += n;
        }
        const part = block.subarray(0, length);
        if (!part.equals(zeros.subarray(0, length))) hash.update(`@${start}:${length}:`).update(part);
        next = start + BLOCK;
      }
      at = hole;
    }
    return hash.digest("hex");
  } finally { fs.closeSync(fd); }
}

function scan(path: Buffer, rel: string, out: Remembered): void {
  const st = fs.lstatSync(path, { bigint: true });
  const mode = Number(st.mode & 0o7777n);
  const kind = st.isDirectory() ? "directory" : st.isFile() ? "file" : st.isSymbolicLink() ? "symlink"
    : st.isFIFO() ? "fifo" : st.isSocket() ? "socket" : "other";
  const entry: Entry = { kind, mode, size: kind === "directory" ? 0n : st.size, mtime: st.mtimeNs, content: "" };
  out.set(rel, entry);
  const need = kind === "directory" ? 0o500 : kind === "file" ? 0o400 : 0;
  const lifted = (mode & need) !== need;
  if (lifted) fs.chmodSync(path, mode | need);
  try {
    if (kind === "symlink") entry.content = fs.readlinkSync(path, { encoding: "buffer" }).toString("latin1");
    else if (kind === "file") entry.content = contentHash(path);
    else if (kind === "directory") {
      const fd = fs.openSync(path, DIR);
      try {
        const at = Buffer.from(`/proc/self/fd/${fd}`);
        // latin1 of the entries keeps their bytes
        for (const name of fs.readdirSync(at, { encoding: "buffer" })) {
          scan(join(at, name), rel ? `${rel}/${name.toString("latin1")}` : name.toString("latin1"), out);
        }
      } finally { fs.closeSync(fd); }
    }
  } finally {
    if (lifted) fs.chmodSync(path, mode);
  }
}

export function rememberTree(root: string): Remembered {
  const out: Remembered = new Map();
  scan(Buffer.from(root), "", out);
  return out;
}

export function compareTree(remembered: Remembered, root: string): Problem[] {
  const now = rememberTree(root);
  const show = (rel: string) => JSON.stringify(Buffer.from(rel, "latin1").toString()).slice(0, 200);
  const problems: Problem[] = [];
  for (const [rel, was] of remembered) {
    const is = now.get(rel);
    if (!is) { problems.push(`tree: ${show(rel)} is gone`); continue; }
    for (const k of ["kind", "mode", "size", "mtime", "content"] as const) {
      if (was[k] !== is[k]) problems.push(`tree: ${k} of ${show(rel)} changed`);
    }
  }
  for (const rel of now.keys()) if (!remembered.has(rel)) problems.push(`tree: ${show(rel)} is new`);
  return problems;
}

function removeEntry(path: Buffer): void {
  const st = fs.lstatSync(path);
  if (!st.isDirectory()) { fs.unlinkSync(path); return; }
  fs.chmodSync(path, 0o700);
  const fd = fs.openSync(path, DIR);
  try {
    const at = Buffer.from(`/proc/self/fd/${fd}`);
    for (const name of fs.readdirSync(at, { encoding: "buffer" })) removeEntry(join(at, name));
  } finally { fs.closeSync(fd); }
  fs.rmdirSync(path);
}

/** Removes the tree, its directory included; no error when it is not there. */
export function removeTree(path: string): void {
  if (!fs.existsSync(path)) return;
  removeEntry(Buffer.from(path));
}
