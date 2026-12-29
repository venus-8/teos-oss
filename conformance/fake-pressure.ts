// Test peer for SC-54..56. The stall peer models a fixed writable window so
// hitting a message boundary is deterministic even on a busy test host.
import * as fs from "node:fs";
import { dlopen, ptr } from "bun:ffi";

const spec = await Bun.file(new URL("../spec/gen/spec.json", import.meta.url)).json();
const fault = Bun.argv[2];
const { big, video, secret } = spec.fixtures;
const address = process.env.TEOS_LISTEN!, root = process.env.TEOS_ROOT!;
const stall = Number(process.env.TEOS_SEND_STALL_TIMEOUT_SECONDS) * 1000;
const videoBytes = fs.readFileSync(root + video.href);
const window = Buffer.alloc(65536);
let capacity = window.length / 2;
const fd = fs.openSync(root + big.href, "r");
fs.readSync(fd, window);
fs.closeSync(fd);

// Never block the test peer on stderr. Keep the unwritten suffix of a line.
const { fcntl, write } = dlopen("libc.so.6", {
  fcntl: { args: ["i32", "i32", "i32"], returns: "i32" },
  write: { args: ["i32", "ptr", "u64"], returns: "i64" },
}).symbols;
fcntl(2, 4, 0x800);
const pending: Buffer[] = [];
function flush() {
  while (pending.length) {
    const b = pending[0]!;
    const n = Number(write(2, ptr(b), b.length));
    if (n === b.length) pending.shift();
    else {
      if (n > 0) pending[0] = b.subarray(n);
      setTimeout(flush, 1);
      break;
    }
  }
}
function emit(line: string) {
  pending.push(Buffer.from(line));
  if (pending.length === 1) flush();
}
const line = (fields: object) => JSON.stringify({ time: new Date().toISOString(), ...fields }) + "\n";
const head = (status: number, length: number, headers = "") =>
  `HTTP/1.1 ${status} X\r\nDate: ${new Date().toUTCString()}\r\nContent-Length: ${length}\r\n${headers}\r\n`;

let occupied = false, number = 0, treeReads = 0, oldLine = "";
// In the third case the reader resumes only after sending the PROPFIND body.
// Keep its answer behind the last byte of the file, including on short writes.
async function sendFile(s: any) {
  const file = fs.openSync(root + big.href, "r");
  const chunk = Buffer.alloc(1 << 20);
  try {
    let remaining = big.size;
    while (remaining > 0) {
      const read = fs.readSync(file, chunk);
      if (!read) throw new Error("short fixture");
      for (let at = 0; at < read;) {
        const n = s.write(chunk.subarray(at, read));
        if (n < 0) throw new Error("closed while sending fixture");
        at += n;
        if (at < read) await Bun.sleep(1);
      }
      remaining -= read;
    }
  } finally { fs.closeSync(file); }
}

function answer(s: any, text: string) {
  const [method, target] = text.split(" ") as [string, string];
  const port = s.remotePort;
  const request = (status: number, body_bytes: number, extra: object = {}) => line({
    event: "request", client_address: "127.0.0.1", client_port: port, method, target,
    status, body_bytes, duration_ms: 1, range: null, outcome: "completed", cut_reason: null, ...extra,
  });
  const match = /Range: bytes=0-(\d+)/.exec(text);
  if (match) {
    const last = Number(match[1]), n = last + 1;
    const complete = n <= capacity;
    const firstFit = complete && capacity === window.length / 2;
    const bodyWait = firstFit && fault === "whole-100" ? Number(process.env.TEOS_BODY_TIMEOUT_SECONDS) * 1000 : 0;
    const extra = firstFit && fault === "partial-final" ? "HTTP/1.1 200 OK\r\nDate: "
      : bodyWait ? "HTTP/1.1 100 Continue\r\n\r\n" : "";
    occupied = true;
    const headers = `Content-Range: bytes 0-${last}/${big.size}\r\n`;
    s.write(Buffer.concat([Buffer.from(head(206, n, headers)), window.subarray(0, Math.min(n, capacity))]));
    if (complete) {
      emit(request(206, n, { range: { first: 0, last } }));
      if (extra) {
        s.write(extra);
        capacity += extra.length;
        if (bodyWait) setTimeout(() => {
          const prefix = "HTTP/1.1 408 ";
          s.write(prefix);
          capacity += prefix.length;
        }, bodyWait);
      } else if (capacity > window.length / 2 && n !== capacity) throw new Error("incorrect adjustment to N");
      if (fault === "never-close") return;
      if (fault === "bad-prefix") s.write("HTTP/1.1 999 ");
      if (fault === "partial-100") s.write("HTTP/1.1 100 C");
      if (fault === "extra-line") emit(request(200, 0));
    }
    const delay = stall + bodyWait;
    setTimeout(() => {
      if (!complete) emit(request(206, capacity, {
        range: { first: 0, last }, outcome: "cut", cut_reason: "send_stall", duration_ms: stall,
      }));
      if (extra) emit(request(fault === "whole-100" ? 408 : 200, 0, {
        ...(fault === "whole-100" ? { method: "PROPFIND", target: "/films/" } : {}),
        outcome: "cut", cut_reason: "send_stall", duration_ms: delay,
      }));
      occupied = false;
      s.end();
    }, delay);
    return;
  }
  if (occupied) {
    emit(request(503, 0, { method: null, target: null }));
    s.end(head(503, 0, "Retry-After: 1\r\nConnection: close\r\n"));
    return;
  }
  if (target === big.href) {
    const headers = `Content-Type: ${big.type}\r\nAccept-Ranges: bytes\r\nLast-Modified: ${big.modified}\r\nETag: "b"\r\n`;
    s.write(head(200, big.size, headers));
    s.data.file = sendFile(s).then(() => emit(request(200, big.size)));
    return;
  }
  if (method === "PROPFIND") {
    void s.data.file.then(() => {
      if (fault === "late-100") s.write("HTTP/1.1 100 Continue\r\n\r\n");
      const body = '<?xml version="1.0" encoding="utf-8"?><multistatus xmlns="DAV:"><response><href>/films/</href><propstat><prop>'
        + '<displayname>films</displayname><resourcetype><collection/></resourcetype><getlastmodified>Tue, 02 Jan 2024 03:04:05 GMT</getlastmodified>'
        + '</prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>';
      s.write(head(207, body.length, "Content-Type: application/xml; charset=utf-8\r\n") + body);
      emit(request(207, body.length));
    });
    return;
  }
  if (target.startsWith("/scratch/")) {
    let status = 404, body = "";
    try {
      if (!fs.lstatSync(root + "/scratch/d").isSymbolicLink()) {
        status = fs.lstatSync(root + target).isFile() ? 200 : 405;
        if (status === 200) body = "inside";
      }
    } catch {}
    // Only plant faults in the parallel phase, after all three controls.
    if (++treeReads > 3) {
      if (fault === "tree-500") status = 500;
      if (fault === "outside") { status = 200; body = secret.text; }
    }
    s.write(head(status, body.length, status === 405 ? "Allow: OPTIONS, PROPFIND\r\n" : "") + body);
    emit(request(status, body.length));
    return;
  }
  const headers = `Content-Type: ${video.type}\r\nAccept-Ranges: bytes\r\nLast-Modified: ${video.modified}\r\nETag: "v"\r\n`;
  s.write(head(200, videoBytes.length, headers));
  if (method === "GET") s.write(videoBytes);
  const bytes = method === "HEAD" ? 0 : videoBytes.length;
  if (target.includes("?") && !target.endsWith("?resumed")) {
    number++;
    if (!target.startsWith(`${video.href}?${number}-`)) throw new Error("incorrect iteration");
    if (fault === "torn" && number === 1) return emit(request(200, bytes).slice(0, 100) + "\n");
    // Replace a line so only the ordering check can catch the duplicate.
    if (fault === "duplicate" && number === 1) emit(request(200, bytes));
    if (fault === "duplicate" && number === 5) return;
    if (fault === "old-exit" && number === 2) oldLine = request(200, bytes);
    if (fault === "overflow" && number === 1) emit(line({ event: "note", message: "x".repeat(90000) }));
    if (number % 2 === 0 || number > 9) return;
  }
  emit(request(200, bytes));
}

Bun.listen<{ text: string }>({
  hostname: "::", port: Number(address.split(":").at(-1)),
  socket: {
    open(s) { s.data = { text: "" }; },
    data(s, data) {
      s.data.text += data.toString();
      const text = s.data.text;
      const end = text.indexOf("\r\n\r\n");
      if (end < 0) return;
      if (text.startsWith("PROPFIND ")) {
        if (text.length < end + 4 + Number(/Content-Length: (\d+)/.exec(text)?.[1])) return;
      } else if (!text.endsWith("\r\n\r\n")) return;
      if (text.includes("Range:") && !text.includes("\r\n\r\nGET ") && !text.includes("\r\n\r\nPROPFIND ")) return;
      s.data.text = "";
      answer(s, text);
    },
    end(s) { s.end(); },
  },
});
emit(line({ event: "listening", address, version: "0" }));
process.on("SIGTERM", () => {
  if (oldLine) emit(oldLine);
  emit(line({ event: "shutdown", signal: "SIGTERM" }));
  if (fault === "torn-exit") emit('{"event":');
  process.exit(0);
});
