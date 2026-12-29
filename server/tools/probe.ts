// Wire probes of a built binary: bun tools/probe.ts <binary>. Run as a user that is not root, or the
// 403 probes fail. Exit status 0 when every probe passes.
import { chmodSync, closeSync, mkdirSync, mkdtempSync, openSync, readFileSync, rmSync, truncateSync, writeFileSync } from "node:fs";
import { connect, type Socket } from "node:net";

const binary = process.argv[2];
const work = mkdtempSync("/tmp/probe-");
const root = `${work}/root`;
mkdirSync(`${root}/dir/b`, { recursive: true });
writeFileSync(`${root}/a.bin`, "hello");
writeFileSync(`${root}/dir/z.mkv`, "1");
writeFileSync(`${root}/dir/A b.srt`, "22");
writeFileSync(`${root}/secret`, "x");
chmodSync(`${root}/secret`, 0o000);
mkdirSync(`${root}/closed/in`, { recursive: true });
chmodSync(`${root}/closed`, 0o000);
writeFileSync(`${root}/big`, "");
truncateSync(`${root}/big`, 100_000_000);
writeFileSync(`${root}/cut`, "");
truncateSync(`${root}/cut`, 100_000_000);
mkdirSync(`${root}/n2000`);
mkdirSync(`${root}/n50000`);
for (let i = 0; i < 2000; i++) writeFileSync(`${root}/n2000/f${i}.mkv`, "");
for (let i = 0; i < 50000; i++) writeFileSync(`${root}/n50000/f${i}.mkv`, "");

function serve(port: number, env: Record<string, string>, log: string | number) {
  return Bun.spawn([binary], {
    env: { TEOS_ROOT: root, TEOS_LISTEN: `127.0.0.1:${port}`, ...env },
    stderr: typeof log === "number" ? log : Bun.file(log),
  });
}

type Seen = { text: string; seconds: number; first: number };
function talk(port: number, send: string, halfClose = false, wait = 9000): Promise<Seen> {
  const start = Date.now();
  return new Promise((resolve) => {
    const parts: Buffer[] = [];
    let first = -1;
    const socket: Socket = connect({ port, host: "127.0.0.1", allowHalfOpen: true }, () => {
      if (send) socket.write(send);
      if (halfClose) socket.end();
    });
    const done = () => {
      clearTimeout(limit);
      socket.destroy();
      resolve({ text: Buffer.concat(parts).toString("latin1"), seconds: (Date.now() - start) / 1000, first });
    };
    const limit = setTimeout(done, wait);
    socket.on("data", (d) => {
      if (first < 0) first = (Date.now() - start) / 1000;
      parts.push(d);
    });
    socket.on("end", done);
    socket.on("error", done);
  });
}

let failed = 0;
function check(name: string, ok: boolean, seen = "") {
  if (!ok) failed++;
  console.log(`${ok ? "ok  " : "FAIL"} ${name}${ok ? "" : " " + JSON.stringify(seen.slice(0, 300))}`);
}
const req = (method: string, path: string, headers = "", body = "") =>
  `${method} ${path} HTTP/1.1\r\nHost: a\r\nConnection: close\r\n${headers}\r\n${body}`;
const status = (s: Seen) => Number(s.text.slice(9, 12));
const bodyOf = (s: Seen) => s.text.slice(s.text.indexOf("\r\n\r\n") + 4);
const header = (s: Seen, n: string) => s.text.match(new RegExp(`\r\n${n}: ([^\r]*)`))?.[1];
const whole = (s: Seen) => Number(header(s, "Content-Length")) === bodyOf(s).length;

// Connection rules.
const P = 9097;
let server = serve(P, { TEOS_HEADER_TIMEOUT_SECONDS: "2", TEOS_IDLE_TIMEOUT_SECONDS: "4", TEOS_MAX_CONNECTIONS: "2" }, `${work}/a.log`);
await Bun.sleep(300);
const get = "GET /a.bin HTTP/1.1\r\nHost: a\r\n\r\n";
const oks = (s: Seen) => s.text.split("200 OK").length - 1;
let s = await talk(P, "GET /a.bin HTTP/1.1\r\nHo");
check("CN-7 slow head 408", status(s) === 408 && s.seconds >= 1.99 && s.seconds < 4, s.text);
s = await talk(P, "");
check("CN-8 silent client", s.text === "" && s.seconds >= 3.99 && s.seconds < 6, s.text);
s = await talk(P, get + get, true);
check("CN-3 pipelined then half close", oks(s) === 2 && s.seconds < 2, s.text);
s = await talk(P, get.repeat(40), true);
check("CN-3 40 pipelined requests", oks(s) === 40 && s.seconds < 2, String(oks(s)));
s = await talk(P, "GET /a.bin HTTP/1.1\r\nHo", true);
check("CN-21 half close inside a head", s.text === "" && s.seconds < 2, s.text);
s = await talk(P, "GET /a.bin HTTP/1.0\r\n\r\n");
check("CN-1 HTTP/1.0 closes", oks(s) === 1 && s.text.includes("Connection: close"), s.text);
s = await talk(P, req("PUT", "/a.bin", "Content-Length: 3\r\n", "abc"), true);
check("HT-13 405 with Allow", status(s) === 405 && header(s, "Allow") === "OPTIONS, GET, HEAD, PROPFIND", s.text);
s = await talk(P, req("GET", "/a.bin", "X: " + "x".repeat(40000) + "\r\n"));
check("HT-7 431", status(s) === 431, s.text);
const hold = [talk(P, ""), talk(P, "")];
await Bun.sleep(200);
s = await talk(P, "");
check("CN-14 503 empty", status(s) === 503 && header(s, "Content-Length") === "0" && header(s, "Retry-After") === "1", s.text);
await Promise.all(hold);
server.kill("SIGTERM");
check("stop exits 0", (await server.exited) === 0);
let log = readFileSync(`${work}/a.log`, "utf8");
check("LG-6 408 and 431 carry the request line", /"target":"\/a.bin","status":408/.test(log) && /"target":"\/a.bin","status":431/.test(log), log);

// GET, HEAD, conditions, ranges, PROPFIND, access.
server = serve(P, {}, `${work}/b.log`);
await Bun.sleep(300);
s = await talk(P, req("GET", "/a.bin"));
const tag = header(s, "ETag") ?? "";
const modified = header(s, "Last-Modified") ?? "";
check("GET 200", status(s) === 200 && bodyOf(s) === "hello" && header(s, "Accept-Ranges") === "bytes", s.text);
for (const [name, headers, code, body] of [
  ["range part", "Range: bytes=1-3\r\n", 206, "ell"],
  ["range suffix", "Range: bytes=-2\r\n", 206, "lo"],
  ["range past end", "Range: bytes=10-\r\n", 416, null],
  ["If-Range match", `Range: bytes=0-0\r\nIf-Range: ${tag}\r\n`, 206, "h"],
  ["If-Range other", `Range: bytes=0-0\r\nIf-Range: "x"\r\n`, 200, "hello"],
  ["If-None-Match", `If-None-Match: ${tag}\r\n`, 304, ""],
  ["If-Modified-Since", `If-Modified-Since: ${modified}\r\n`, 304, ""],
  ["If-Match other", `If-Match: "x"\r\n`, 412, null],
  ["If-Unmodified-Since old", `If-Unmodified-Since: Thu, 01 Jan 1970 00:00:00 GMT\r\n`, 412, null],
] as const) {
  s = await talk(P, req("GET", "/a.bin", headers));
  check(`GE ${name}`, status(s) === code && (body === null || bodyOf(s) === body), s.text);
}
s = await talk(P, req("GET", "/a.bin", "Range: bytes=1-3\r\n"));
check("Content-Range", header(s, "Content-Range") === "bytes 1-3/5", s.text);
s = await talk(P, req("HEAD", "/a.bin", "Range: bytes=1-3\r\n"));
check("HEAD ignores Range", status(s) === 200 && header(s, "Content-Length") === "5" && bodyOf(s) === "", s.text);
s = await talk(P, req("HEAD", "/nothing"));
check("HEAD 404 has no body", status(s) === 404 && bodyOf(s) === "", s.text);
s = await talk(P, req("GET", "/%61.bin"));
check("percent decoding", bodyOf(s) === "hello", s.text);
s = await talk(P, req("GET", "/dir/%2e%2e/a.bin"));
check("PA-4 dot segment 400", status(s) === 400, s.text);
s = await talk(P, req("OPTIONS", "/dir"));
check("OPTIONS directory", header(s, "Allow") === "OPTIONS, PROPFIND" && header(s, "DAV") === "1", s.text);
s = await talk(P, req("GET", "/dir"));
check("GET directory 405", status(s) === 405 && header(s, "Allow") === "OPTIONS, PROPFIND", s.text);

s = await talk(P, req("PROPFIND", "/dir/", "Depth: 1\r\n"));
const hrefs = [...s.text.matchAll(/<D:href>([^<]*)/g)].map((m) => m[1]);
check("PROPFIND depth 1", status(s) === 207 && whole(s) && hrefs.join(" ") === "/dir/ /dir/A%20b.srt /dir/b/ /dir/z.mkv", s.text);
s = await talk(P, req("PROPFIND", "/a.bin", "Depth: 0\r\n"));
check("PF-14 listing says what GET says", s.text.includes(modified) && s.text.includes(tag) && whole(s), s.text);
s = await talk(P, req("PROPFIND", "/"));
check("no Depth 403", status(s) === 403 && s.text.includes("propfind-finite-depth"), s.text);
s = await talk(P, req("PROPFIND", "/", "Depth: Infinity\r\n"));
check("Depth infinity 403", status(s) === 403, s.text);
s = await talk(P, req("PROPFIND", "/", "Depth: 2\r\n"));
check("Depth 2 400", status(s) === 400, s.text);
const ask = `<?xml version="1.0"?><propfind xmlns="DAV:"><prop><getcontentlength/><nope xmlns="urn:x"/></prop></propfind>`;
s = await talk(P, req("PROPFIND", "/a.bin", `Depth: 0\r\nContent-Length: ${ask.length}\r\n`, ask));
check("unknown property 404 propstat", status(s) === 207 && whole(s) && s.text.includes("404 Not Found") && s.text.includes("nope"), s.text);
const chunked = `${ask.length.toString(16)}\r\n${ask}\r\n0\r\n\r\n`;
s = await talk(P, req("PROPFIND", "/a.bin", "Depth: 0\r\nTransfer-Encoding: chunked\r\n", chunked));
check("chunked PROPFIND", status(s) === 207 && s.text.includes("nope"), s.text);
s = await talk(P, req("PROPFIND", "/a.bin", "Depth: 0\r\nContent-Length: 3\r\n", "<a>"));
check("broken XML 400", status(s) === 400, s.text);
s = await talk(P, req("PROPFIND", "/a.bin", "Depth: 0\r\nContent-Length: 70000\r\n"));
check("large body 413", status(s) === 413, s.text);
s = await talk(P, `PROPFIND /a.bin HTTP/1.1\r\nHost: a\r\nConnection: close\r\nDepth: 0\r\nExpect: 100-continue\r\nContent-Length: ${ask.length}\r\n\r\n`, false, 1000);
check("HT-23 100 Continue", s.text.startsWith("HTTP/1.1 100"), s.text);
const many = `<?xml version="1.0"?><propfind xmlns="DAV:"><prop>${Array.from({ length: 3000 }, (_, i) => `<p${i}/>`).join("")}</prop></propfind>`;
s = await talk(P, req("PROPFIND", "/dir/", `Depth: 1\r\nContent-Length: ${many.length}\r\n`, many));
check("many unknown names: length matches", status(s) === 207 && whole(s) && bodyOf(s).endsWith("</D:multistatus>\n"), s.text);

for (const path of ["/secret", "/closed", "/closed/in"]) {
  s = await talk(P, req("GET", path));
  check(`403 ${path}`, status(s) === 403, s.text);
}

for (const n of [2000, 50000]) {
  const listing = talk(P, req("PROPFIND", `/n${n}/`, "Depth: 1\r\n"), false, 30000);
  await Bun.sleep(5);
  const other = await talk(P, req("GET", "/a.bin"));
  const l = await listing;
  check(`listing of ${n}: first byte ${l.first}s, whole ${l.seconds}s, other GET ${other.seconds}s`, status(l) === 207 && whole(l) && l.first < 2 && other.seconds < 2, l.text);
}
server.kill("SIGTERM");
await server.exited;

// Cuts.
server = serve(P, { TEOS_SEND_STALL_TIMEOUT_SECONDS: "2" }, `${work}/c.log`);
await Bun.sleep(300);
function reader(path: string): Promise<Socket> {
  return new Promise((resolve) => {
    const socket: Socket = connect({ port: P, host: "127.0.0.1" }, () => {
      socket.write(req("GET", path));
      socket.pause();
      resolve(socket);
    });
    socket.on("error", () => {});
  });
}
const stalled = await reader("/big");
const gone = await reader("/big?gone");
const shrunk = await reader("/cut");
await Bun.sleep(500);
gone.destroy();
truncateSync(`${root}/cut`, 10);
shrunk.on("data", () => {});
shrunk.resume();
await Bun.sleep(5000);
stalled.destroy();
shrunk.destroy();
log = readFileSync(`${work}/c.log`, "utf8");
for (const [target, why] of [["/big", "send_stall"], ["/big?gone", "client_closed"], ["/cut", "file_shrunk"]]) {
  check(`cut ${why}`, log.includes(`"target":"${target}"`) && new RegExp(`"target":"${target.replace("?", "\\?")}",.*"cut_reason":"${why}"`).test(log), log);
}
server.kill("SIGTERM");
await server.exited;

// A log nobody reads.
const fifo = `${work}/fifo`;
Bun.spawnSync(["mkfifo", fifo]);
const held = openSync(fifo, "r+");
server = serve(P, {}, held);
await Bun.sleep(300);
let answered = 0;
for (let i = 0; i < 100; i++) if (status(await talk(P, req("GET", `/a.bin?${"q".repeat(3000)}`), false, 2000)) === 200) answered++;
check("LG-9 stalled log reader", answered === 100, String(answered));
server.kill("SIGTERM");
const code = await Promise.race([server.exited, Bun.sleep(5000).then(() => "running")]);
check("LG-9 exit with a stalled reader", code === 0, String(code));
server.kill(9);
closeSync(held);

chmodSync(`${root}/closed`, 0o700);
rmSync(work, { recursive: true, force: true });
console.log(`failed ${failed}`);
process.exit(failed ? 1 : 0);
