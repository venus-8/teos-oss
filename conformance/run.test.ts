// Fake servers with planted faults that the runner has to report, and coverage of the spec's step kinds.
// Run as a user other than root: bun test conformance/run.test.ts
import { afterAll, expect, test } from "bun:test";
import * as fs from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { bytesOf, matchValue } from "./match";
import { options, run, runScenario } from "./run";
import { removeTree, type Tree } from "./tree";
import { budget, STEP_KINDS } from "./steps";

const spec = JSON.parse(fs.readFileSync(join(import.meta.dir, "../spec/gen/spec.json"), "utf8"));

test("walk counts one response start per href including numbered files", () => {
  const steps = wireCase("SC-30", "the whole tree");
  const start = spec.limits.response_start_seconds.value;
  expect(budget(spec, steps)).toBe((steps[0].reaches.length + spec.fixtures.crowd.numbered) * start);
  const small = { ...spec, fixtures: { crowd: { href: "/crowd/", numbered: 3 } } };
  expect(budget(small, [{ do: "walk", reaches: ["/", "/crowd/"] }])).toBe(5 * start);
});

test("prefixes sends incomplete requests without waiting for any responses", () => {
  const prefixes = { do: "prefixes", bytes: ["GET / HTTP/1.1\r\nHost: x\r\n\r\n"], then: "reset" };
  expect(budget(spec, [prefixes])).toBe(0);
});

test("every step kind, response field and matcher of the scenarios is implemented", () => {
  const kinds = new Set<string>(), matchers = new Set<string>(), bodies = new Set<string>();
  const responseFields = new Set<string>(), endFields = new Set<string>();
  const match = (m: any) => { if (m && typeof m === "object") for (const k of Object.keys(m)) matchers.add(k); };
  const walk = (s: any) => {
    kinds.add(s.do);
    if (s.do === "request" || s.do === "receive") Object.keys(s.expect).forEach(k => responseFields.add(k));
    if (s.do === "end") Object.keys(s).forEach(k => endFields.add(k));
    const shape = s.expect?.shape ? spec.shapes[s.expect.shape] : {};
    for (const fields of [shape.headers, s.expect?.headers, s.fields]) Object.values(fields ?? {}).forEach(match);
    match(s.stdout);
    for (const entry of s.expect?.listing?.entries ?? []) Object.values(entry.found).forEach(match);
    for (const k of Object.keys(s.expect?.body ?? shape.body ?? {})) bodies.add(k);
    s.steps?.forEach(walk);
    s.tracks?.forEach((t: any[]) => t.forEach(walk));
  };
  const all: any[] = Object.values(spec.scenarios);
  expect(all.length).toBe(56);
  expect(all.flatMap(sc => sc.cases ?? [])).toHaveLength(783);
  for (const sc of all) for (const c of sc.cases ?? []) { c.steps.forEach(walk); expect(budget(spec, c.steps)).toBeGreaterThanOrEqual(0); }
  expect([...kinds].filter((k) => !(STEP_KINDS as readonly string[]).includes(k))).toEqual([]);
  expect([...responseFields].sort()).toEqual(["after", "body", "connection", "continue", "headers", "listing", "not_before", "read_only", "same_as", "save", "shape", "since", "status", "within"]);
  expect([...endFields].sort()).toEqual(["after", "do", "how", "not_before", "on", "since", "within"]);
  const source = fs.readFileSync(join(import.meta.dir, "steps.ts"), "utf8");
  for (const k of kinds) expect(source).toContain(`case "${k}"`);
  const saved = new Map([["one", { headers: [["ETag", '"a"']] } as any]]);
  for (const k of matchers) {
    const sample: any = { absent: true, pattern: "a", set: ["a"], equals: "one.ETag", differs: "one.ETag", between: [1, 2], same_as_header: "ETag", element: "{DAV:}collection" }[k];
    if (k === "element") continue; // listing properties only
    expect(matchValue({ [k]: sample }, "a", { spec, saved, headers: [] }).join()).not.toContain("unknown matcher");
  }
  expect([...bodies].filter((b) => !["empty", "text", "text_of_200", "file", "first", "last", "dav_error"].includes(b))).toEqual([]);
});

// The fake answers file requests or follows a wire script. Each reply waits for a byte count.
const fake = `
const fault = process.env.FAULT ?? Bun.argv[2];
const now = () => new Date().toISOString();
const log = (o) => process.stderr.write(JSON.stringify({ time: now(), ...o }) + "\\n");
const warn = variable => log({ event: "unknown_variable", variable });
if (Bun.argv[3] === "--version") {
  if (fault === "version-warning" && process.env.TEOS_UNKNOWN) warn("TEOS_UNKNOWN");
  console.log("teos 0");
  process.exit(0);
}
const settings = ${JSON.stringify(Object.keys(spec.settings))};
const ignored = ${JSON.stringify(Object.values<any>(spec.ignored).map(i => i.pattern))}.map(p => new RegExp(p));
for (const name of Object.keys(process.env)) {
  if (!name.startsWith("TEOS_") || settings.includes(name) || ignored.some(p => p.test(name))) continue;
  if (fault !== "missing-warning") warn(fault === "wrong-warning" ? "TEOS_OTHER" : name);
}
if (fault === "ignored-warning") warn("TEOS_SERVICE_PORT");
const address = process.env.TEOS_LISTEN ?? ${JSON.stringify(spec.settings.TEOS_LISTEN.default)};
const port = Number(address.split(":").pop());
const script = fault === "script" ? require("fs").readFileSync(Bun.argv[3], "utf8") : null;
let active;
process.on("SIGINT", () => setTimeout(() => active?.end(), script ? JSON.parse(script)[0]?.signalDelay ?? 0 : 0));
Bun.listen({ hostname: "::", port, socket: {
  open(s) {
    if (!script || !JSON.parse(script)[0]?.reset) return;
    const { dlopen, ptr } = require("bun:ffi");
    const { setsockopt } = dlopen("libc.so.6", { setsockopt: { args: ["i32", "i32", "i32", "ptr", "u32"], returns: "i32" } }).symbols;
    const linger = new Int32Array([1, 0]);
    if (setsockopt(s.fd, 1, 13, ptr(linger), 8)) throw new Error("SO_LINGER");
    s.terminate();
  },
  end(s) { s.end(); },
  data(s, d) {
    if (script) {
      active = s;
      const state = s.data ??= { replies: JSON.parse(script), bytes: 0 };
      state.bytes += d.length;
      const next = () => {
        const r = state.replies[0];
        if (!r || state.bytes < r.wait) return;
        state.bytes -= r.wait;
        state.replies.shift();
        if (r.end) { s.end(); return; }
        if (r.raw) { s.end(r.raw); return; }
        const { method, target, status, headers = "" } = r;
        const body = r.file ? require("fs").readFileSync(process.env.TEOS_ROOT + target) : r.body ?? "";
        const size = Buffer.byteLength(body);
        s.write("HTTP/1.1 " + status + " X\\r\\n" + headers + (status === 100 ? "" :
          "Date: " + new Date().toUTCString() + "\\r\\nContent-Length: " + size + "\\r\\n") + "\\r\\n");
        if (method !== "HEAD" && size) s.write(body);
        if (status !== 100) log({ event: "request", client_address: "127.0.0.1", client_port: s.remotePort,
          method, target, status, body_bytes: method === "HEAD" ? 0 : size, range: null, duration_ms: 1, outcome: "completed", cut_reason: null });
        if (r.close) s.end();
        if (state.replies[0]?.wait === 0) r.pipeline ? next() : setTimeout(next, 30);
      };
      next();
      return;
    }
    const [method, target] = d.toString().split(" ");
    const known = target === "/metrics" || target === ${JSON.stringify(spec.fixtures.video.href)};
    const body = known ? require("fs").readFileSync(process.env.TEOS_ROOT + target) : Buffer.from("no\\n");
    const status = fault === "status" ? 403 : known ? 200 : 404;
    const length = fault === "length" ? body.length + 1 : body.length;
    const head = "HTTP/1.1 " + status + " X\\r\\nDate: " + new Date().toUTCString() + "\\r\\nContent-Length: " + length + "\\r\\n" +
      (known ? "Content-Type: application/octet-stream\\r\\nAccept-Ranges: bytes\\r\\nLast-Modified: Tue, 02 Jan 2024 03:04:05 GMT\\r\\nETag: \\"e\\"\\r\\n" : "Content-Type: text/plain; charset=utf-8\\r\\n") + "\\r\\n";
    const send = () => {
      s.write(Buffer.concat([Buffer.from(head), fault === "short" ? body.subarray(0, 1) : body, Buffer.from(fault === "extra" ? "zz" : "")]));
      if (fault === "short") s.end();
      log({ event: "request", client_address: "127.0.0.1", client_port: s.remotePort, method, target, status, body_bytes: body.length, range: null, duration_ms: 1, outcome: "completed", cut_reason: null });
    };
    fault === "late" ? setTimeout(send, 3000) : send();
  },
} });
log({ event: "listening", address, version: "0" });
process.on("SIGTERM", () => {
  if (fault === "extra-warning") warn("TEOS_EXTRA");
  log({ event: "shutdown", signal: "SIGTERM" });
  process.exit(0);
});
`;

const dir = fs.mkdtempSync(join(tmpdir(), "teos-fake-"));
fs.writeFileSync(join(dir, "fake.js"), fake);

// The fake never changes the tree.
const trees: Tree[] = [];

async function scripted(steps: any[], replies: any[], input = spec) {
  const path = join(dir, "replies.json");
  fs.writeFileSync(path, JSON.stringify(replies));
  const o = options(["--server", `${process.execPath} ${join(dir, "fake.js")} script ${path}`]);
  const def = { ...input.scenarios["SC-30"], cases: [{ name: "wire", steps }] };
  const report = await runScenario(input, def, o, trees, "0");
  expect(report.error).toBeUndefined();
  return report.cases[0]!;
}

const wireCase = (id: string, name: string) => spec.scenarios[id].cases.find((c: any) => c.name === name).steps;
for (const [id, name] of [["SC-10", "much more"], ["SC-13", "extensions that are too long"], ["SC-13", "trailers that are too long"]] as const) {
  test(`${id} reads a prompt error during ${name}`, async () => {
    const steps = wireCase(id, name);
    const bytes = bytesOf(steps[0].bytes);
    const [method, target] = bytes.toString().split(" ");
    const response = { wait: bytes.length, method, target, status: steps[1].expect.status, headers: "Connection: close\r\n", close: true };
    expect(await scripted(steps, [response])).toMatchObject({ verdict: "passed" });
    expect((await scripted(steps, [{ ...response, target: "/wrong" }])).message).toContain("log target");
  }, 60000);
}

const receive = { do: "receive", on: "a", method: "GET", expect: { status: 200, within: 2, not_before: 0 } };
const send = { do: "send", on: "a", bytes: ["GET /one HTTP/1.1\r\nHost: x\r\n"] };
const finish = { ...send, bytes: ["\r\n"] };
const wait = { do: "wait", seconds: 0.1 };
const answer = { wait: send.bytes[0]!.length, method: "GET", target: "/one", status: 200 };
const complete = { ...answer, wait: answer.wait + 2 };
const end = { do: "end", on: "a", within: 2, not_before: 0, how: "in order" };
const halfClose = { do: "close", on: "a", how: "sending side" };
const signal = { do: "signal", name: "SIGINT" };

const pipeline = wireCase("SC-42", "two requests before the sending side closes");
// Let both responses and the FIN reach the reactor before the first receive.
const queued = [...pipeline.slice(0, 2), wait, ...pipeline.slice(2)];
const video = spec.fixtures.video;
const getVideo = {
  wait: bytesOf(pipeline[0].bytes).length, method: "GET", target: video.href, status: 200, file: true, pipeline: true,
  headers: `Content-Type: ${video.type}\r\nLast-Modified: ${video.modified}\r\nAccept-Ranges: bytes\r\nETag: "e"\r\n`,
};

test("SC-42 a FIN behind the whole HEAD response does not close the GET", async () => {
  const head = { ...getVideo, wait: 0, method: "HEAD", close: true };
  const result = await scripted(queued, [getVideo, head]);
  expect([result.verdict, result.message]).toEqual(["passed", undefined]);
}, 30000);

test("SC-42 a FIN inside the HEAD response still fails", async () => {
  const early = await scripted(queued, [{ ...getVideo, close: true }]);
  expect(early).toMatchObject({ verdict: "failed", step: "step 4 receive on a" });
  expect(early.message).toContain("the connection has to stay open");
  const result = await scripted(queued, [getVideo, { wait: 0, raw: "HTTP/1.1 200 OK\r\nDate: " }]);
  expect(result).toMatchObject({ verdict: "failed", step: "step 5 receive on a" });
  expect(result.message).toContain("connection ended (fin) inside a header section");
}, 30000);

test("a buffered response or FIN counts as zero, still below a positive minimum", async () => {
  const steps = [send, finish, wait];
  const early = { ...complete, close: true, headers: "Connection: close\r\n" };
  expect(await scripted([...steps, receive, end], [early])).toMatchObject({ verdict: "passed" });
  const later = { ...receive, expect: { ...receive.expect, not_before: 1 } };
  expect((await scripted([...steps, later], [early])).message).toContain("response after 0.00 s, not before 1");
  expect((await scripted([...steps, receive, { ...end, not_before: 1 }], [early])).message).toContain("ended after 0.00 s, not before 1");
}, 30000);

test("after send compares the final response with the latest send, skipping 100", async () => {
  const reply = { ...receive, expect: { ...receive.expect, after: "send", continue: "optional" } };
  const steps = [send, wait, finish, reply];
  expect((await scripted(steps, [answer])).message).toContain("response before send");
  expect(await scripted(steps, [complete])).toMatchObject({ verdict: "passed" });
  expect(await scripted(steps, [{ wait: answer.wait, status: 100 }, { ...answer, wait: 2 }])).toMatchObject({ verdict: "passed" });
}, 30000);

for (const action of [halfClose, signal]) {
  test(`after ${action.do} compares the original FIN stamp across a wait`, async () => {
    const check = { ...end, after: action.do };
    const steps = [send, wait, action, { do: "parallel", tracks: [[check], [wait]] }];
    expect((await scripted(steps, [{ wait: 1, end: true }])).message).toContain("ended before " + action.do);
    expect(await scripted(steps, [])).toMatchObject({ verdict: "passed" });
  }, 30000);
}

test("FIN behind a queued body is stamped during a wait", async () => {
  const early = { ...complete, body: "x".repeat(40000), close: true, headers: "Connection: close\r\n" };
  const steps = [send, finish, wait, halfClose, receive, { ...end, after: "close" }];
  expect((await scripted(steps, [early])).message).toContain("ended before close");
}, 30000);

test("read_only keeps the FIN beyond the allowed lookahead unread during a wait", async () => {
  const early = { ...complete, body: "x".repeat(80000), close: true };
  const partial = { ...receive, expect: { ...receive.expect, read_only: 0, connection: "open" } };
  expect(await scripted([send, finish, wait, partial], [early])).toMatchObject({ verdict: "passed" });
}, 30000);

test("a reset during a wait precedes the close and still fails an orderly end", async () => {
  const steps = [{ do: "open", on: "a" }, wait];
  const reset = [{ reset: true }];
  expect((await scripted([...steps, end], reset)).message).toContain("ended by a reset");
  expect((await scripted([...steps, halfClose, { ...end, how: "any", after: "close" }], reset)).message).toContain("ended before close");
}, 30000);

test("request counts an already buffered response as zero without treating its write as a send step", async () => {
  const request = { do: "request", on: "a", method: "GET", target: "/one", version: "HTTP/1.1", host: "x", headers: [],
    expect: { ...receive.expect, after: "send" } };
  expect(await scripted([send, wait, request], [answer])).toMatchObject({ verdict: "passed" });
  const later = { ...request, expect: { ...request.expect, not_before: 1 } };
  expect((await scripted([send, wait, later], [answer])).message).toContain("response after 0.00 s, not before 1");
}, 30000);

test("a sibling send becomes visible only after parallel joins", async () => {
  const reply = { ...receive, expect: { ...receive.expect, after: "send" } };
  const parallel = { do: "parallel", tracks: [[finish], [wait, reply]] };
  expect(await scripted([send, wait, parallel], [answer])).toMatchObject({ verdict: "passed" });
  const joined = { ...parallel, tracks: [[finish], [wait]] };
  expect((await scripted([send, wait, joined, reply], [answer])).message).toContain("response before send");
}, 30000);

const earlyError = { wait: 1, method: null, target: null, status: 414, headers: "Connection: close\r\n", close: true };

test("SC-10 a target over the limit permits either complete log pair", async () => {
  for (const name of ["a long target", "a target one byte above its limit, malformed later", "empty lines, a target one byte above its limit"]) {
    expect(await scripted(wireCase("SC-10", name), [earlyError])).toMatchObject({ verdict: "passed" });
  }
  const steps = wireCase("SC-10", "a target one byte above its limit");
  const [method, target] = bytesOf(steps[0].bytes).toString().split(" ");
  expect(await scripted(steps, [earlyError])).toMatchObject({ verdict: "passed" });
  expect(await scripted(steps, [{ ...earlyError, method, target }])).toMatchObject({ verdict: "passed" });
  expect((await scripted(steps, [{ ...earlyError, method }])).message).toContain("log target");
  expect((await scripted(steps, [{ ...earlyError, target }])).message).toContain("log method");
  expect((await scripted(steps, [{ ...earlyError, method, target: "/wrong" }])).message).toContain("log target");
}, 30000);

test("SC-52 a structured request can also exceed the target limit before CRLF", async () => {
  const request = wireCase("SC-52", "an address longer than a target may be").at(-1);
  expect(await scripted([request], [earlyError])).toMatchObject({ verdict: "passed" });
}, 30000);

test("SC-10 a 431 permits nulls only if the head exceeds its limit before the request line ends", async () => {
  const error = { ...earlyError, status: 431 };
  const steps = wireCase("SC-10", "a long method");
  expect(await scripted(steps, [error])).toMatchObject({ verdict: "passed" });
  const prefix = "\r\n", suffix = " / HTTP/1.1\r";
  const check = (beforeLF: number) => scripted([{ ...steps[0], bytes: [
    prefix, "A".repeat(beforeLF - prefix.length - suffix.length), suffix, "\nHost: x\r\n\r\n",
  ] }, steps[1]], [error]);
  const max = spec.limits.request_head_bytes.value;
  expect(await check(max + 1)).toMatchObject({ verdict: "passed" });
  expect((await check(max)).message).toContain("log method");
  expect((await scripted(wireCase("SC-10", "one byte more"), [error])).message).toContain("log target");
}, 30000);

test("HT-7 the first limit crossed determines which refusal permits nulls", async () => {
  const [send, receive] = wireCase("SC-10", "a long target");
  const tie = spec.limits.request_head_bytes.value - spec.limits.target_bytes.value - 1;
  const check = (methodBytes: number, status: number) => scripted([
    { ...send, bytes: ["A".repeat(methodBytes), " /", ...send.bytes.slice(1)] },
    { ...receive, expect: { ...receive.expect, status } },
  ], [{ ...earlyError, status }]);
  expect(await check(tie, 414)).toMatchObject({ verdict: "passed" });
  expect((await check(tie, 431)).message).toContain("log method");
  expect(await check(tie + 1, 431)).toMatchObject({ verdict: "passed" });
  expect((await check(tie + 1, 414)).message).toContain("log method");
}, 30000);

test("SC-10 a valid line with a target at the limit requires both fields on 400 and 404", async () => {
  const bad = wireCase("SC-10", "malformed, a target of its limit");
  expect((await scripted(bad, [{ ...earlyError, status: 400 }])).message).toContain("log method");
  const missing = wireCase("SC-10", "a target of its limit");
  expect((await scripted(missing, [{ wait: 1, status: 404, method: null, target: null }])).message).toContain("log target");
}, 30000);

test("SC-1 only a missing or invalid request line permits nulls on 408", async () => {
  const receive408 = { ...receive, expect: { ...receive.expect, status: 408 } };
  const error = { ...answer, status: 408, method: null, target: null };
  expect((await scripted([send, receive408], [error])).message).toContain("log method");
  const fragment = { ...send, bytes: ["GET /one"] };
  expect(await scripted([fragment, receive408], [{ ...error, wait: 1 }])).toMatchObject({ verdict: "passed" });
  expect((await scripted([fragment, receive408], [{ ...answer, wait: 1, status: 408 }])).message).toContain("log target");
}, 30000);

test("SC-43 since sent anchors both bounds before a sibling sends", async () => {
  const anchored = (not_before: number, within: number) => ({
    ...receive, expect: { ...receive.expect, since: "sent", not_before, within },
  });
  const steps = (reply: any, delay: number) => [send, { do: "parallel", tracks: [
    [{ do: "wait", seconds: delay }, finish], [reply],
  ] }];
  expect(await scripted(steps(anchored(0.05, 1), 0.1), [complete])).toMatchObject({ verdict: "passed" });
  expect((await scripted(steps(anchored(0.5, 1), 0.1), [complete])).message).toContain("not before 0.5");
  expect((await scripted(steps(anchored(0, 0.01), 0.65), [complete])).message).toContain("within 0.01");
}, 30000);

test("SC-48 a FIN buffered across a wait is measured from the signal", async () => {
  const measured = { ...end, since: "signal", after: "signal", not_before: 0.05 };
  const tracks = [[wait, wait, measured], [wait]];
  const steps = [send, wait, signal, { do: "parallel", tracks }];
  expect(await scripted(steps, [{ signalDelay: 100, wait: 999 }])).toMatchObject({ verdict: "passed" });
  expect((await scripted(steps, [])).message).toContain("not before 0.05");
}, 30000);

test("parallel does not count a case when the second track starts over 100 ms late", async () => {
  // Block the first track synchronously before it yields to the second.
  const slow = { do: "wait", get seconds() { Bun.sleepSync(125); return 0; } };
  const result = await scripted([{ do: "parallel", tracks: [[slow], [{ do: "wait", seconds: 0 }]] }], []);
  expect(result).toMatchObject({ verdict: "not counted", runs: 3 });
  expect(result.message).toContain("parallel");
}, 30000);

test("SC-14 pairs the second response with the request after the 33-byte body", async () => {
  const [send] = wireCase("SC-14", "GET with a body that looks like a request");
  const steps = [send, receive, receive];
  const first = { wait: bytesOf(send.bytes).length, method: "GET", target: "/video.mkv", status: 200 };
  const second = { ...first, wait: 0 };
  expect(await scripted(steps, [first, second])).toMatchObject({ verdict: "passed" });
  expect((await scripted(steps, [first, { ...second, target: "/films/" }])).message).toContain("log target");
}, 30000);

test("SC-14 skips chunk data, extensions and trailers before the next request", async () => {
  const data = "GET /inside HTTP/1.1\r\n\r\né";
  const bytes = ["GET /one HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: Chunked\r\n\r\n",
    Buffer.byteLength(data).toString(16) + ";a=b\r\n", data, "\r\n0\r\nX: y\r\n\r\n\r\nGET /two HTTP/1.1\r\nHost: x\r\n\r\n"];
  const steps = [{ do: "send", on: "a", bytes }, receive, receive];
  const first = { wait: bytesOf(bytes).length, method: "GET", target: "/one", status: 200 };
  const second = { ...first, wait: 0, target: "/two" };
  expect(await scripted(steps, [first, second])).toMatchObject({ verdict: "passed" });
  expect((await scripted(steps, [first, { ...second, target: "/inside" }])).message).toContain("log target");
}, 30000);

const entry = (href: string, props: string) => `<response><href>${href}</href><propstat><prop>${props}</prop><status>HTTP/1.1 200 OK</status></propstat></response>`;
const listing = (target: string, entries: string) => ({
  wait: 1, method: "PROPFIND", target, status: 207, headers: "Content-Type: application/xml; charset=utf-8\r\n",
  body: `<?xml version="1.0" encoding="utf-8"?><multistatus xmlns="DAV:">${entries}</multistatus>`,
});

test("same_as ignores property and propstat order but keeps text and response order", async () => {
  const target = "/films/";
  const bytes = ["PROPFIND /films/ HTTP/1.1\r\nHost: x\r\n\r\n"];
  const ask = { ...send, bytes };
  const check = (fields: object) => ({ ...receive, method: "PROPFIND", expect: { ...receive.expect, status: 207, ...fields } });
  const steps = [ask, check({ save: "films" }), ask, check({ same_as: "films" })];
  const name = "<displayname>films</displayname>", type = "<resourcetype><collection/></resourcetype>";
  const missing = "<propstat><prop><a/><b/></prop><status>HTTP/1.1 404 Not Found</status></propstat>";
  const first = entry(target, name + type).replace("</response>", missing + "</response>");
  const second = entry(target, type + name).replace("</href>", "</href>" + missing.replace("<a/><b/>", "<b/><a/>"));
  const child = entry("/films/a", "<displayname>a</displayname>");
  const compare = (other: string) => scripted(steps, [listing(target, first + child), listing(target, other)]);
  expect(await compare(second + child)).toMatchObject({ verdict: "passed" });
  expect((await compare(second.replace(">films<", "> films<") + child)).message).toContain("documents differ");
  expect((await compare(child + second)).message).toContain("documents differ");
}, 30000);

test("SC-15 only the final response carries XML", async () => {
  const steps = wireCase("SC-15", "PROPFIND");
  const interim = { wait: 1, status: 100 };
  const final = listing("/films/", entry("/films/", "<displayname>films</displayname><resourcetype><collection/></resourcetype><getlastmodified>Tue, 02 Jan 2024 03:04:05 GMT</getlastmodified>"));
  expect(await scripted(steps, [interim, final])).toMatchObject({ verdict: "passed" });
  expect((await scripted(steps, [{ ...interim, headers: "Content-Length: 0\r\n" }, final])).message).toContain("Content-Length on 100");
}, 30000);

test("SC-30 walk requires numbered files even when tree omits crowd", async () => {
  const input = { ...spec, fixtures: { ...spec.fixtures, crowd: { ...spec.fixtures.crowd, numbered: 1 } } };
  const steps = [{ do: "walk", from: "/crowd/", reaches: ["/crowd/"], closed: [] }];
  const dir = entry("/crowd/", "<resourcetype><collection/></resourcetype>");
  const target = "/crowd/entry-00000.txt";
  const file = entry(target, "<getcontentlength>1</getcontentlength>");
  const head = { wait: 1, method: "HEAD", target, status: 200, body: "x" };
  expect(await scripted(steps, [listing("/crowd/", dir + file), head], input)).toMatchObject({ verdict: "passed" });
  expect((await scripted(steps, [listing("/crowd/", dir)], input)).message).toContain("hrefs missing " + target);
  const extra = "/crowd/entry-00001.txt";
  expect((await scripted(steps, [listing("/crowd/", dir + file + file.replace(target, extra)), head,
    { ...head, target: extra }], input)).message).toContain("not expected " + extra);
}, 30000);

afterAll(() => {
  for (const tree of trees) removeTree(join(tree.workDir, ".."));
  removeTree(dir);
});
async function processCases(id: string, fault: string, name?: string) {
  const o = options(["--server", `${process.execPath} ${join(dir, "fake.js")} ${fault}`]);
  const r = await runScenario(spec, spec.scenarios[id], { ...o, case: name }, trees, "0");
  expect(r.error).toBeUndefined();
  expect(r.cases.length).toBe(name ? 1 : spec.scenarios[id].cases.length);
  return r.cases;
}

test("PR-5: accepted environments warn once per unknown name", async () => {
  const cases = await processCases("SC-4", "none");
  expect(cases.filter(c => c.verdict !== "passed")).toEqual([]);
}, 40000);

test("PR-5: --version ignores the environment", async () => {
  const cases = await processCases("SC-2", "none", "version, invalid environment");
  expect(cases.filter(c => c.verdict !== "passed")).toEqual([]);
}, 30000);

for (const [id, name, fault, says] of [
  ["SC-4", "unknown name", "missing-warning", '1 unknown_variable lines with {"variable":"TEOS_UNKNOWN"} expected, got 0'],
  ["SC-4", "unknown name", "wrong-warning", '1 unknown_variable lines with {"variable":"TEOS_UNKNOWN"} expected, got 0'],
  ["SC-4", "unknown name", "extra-warning", "1 unknown_variable lines with {} expected, got 2"],
  ["SC-4", "names a container platform adds", "ignored-warning", "0 unknown_variable lines with {} expected, got 1"],
  ["SC-2", "version, invalid environment", "version-warning", "0 unknown_variable lines with {} expected, got 1"],
] as const) {
  test(`PR-5 planted fault: ${fault}`, async () => {
    const [c] = await processCases(id, fault, name);
    expect(c!.verdict).toBe("failed");
    expect(c!.message).toContain(says);
  }, 30000);
}

async function runFake(fault: string) {
  const o = options(["--server", `${process.execPath} ${join(dir, "fake.js")} ${fault}`, "--only", "SC-8", "--case", fault === "none404" ? "/status" : "a file with such a name"]);
  // a server with a scenario takes no arguments from a step, so the fault is part of the command
  const [report] = await run(o, spec, () => {});
  return report!;
}

test("a right answer passes", async () => {
  for (const name of ["none", "none404"]) {
    const r = await runFake(name);
    expect(r.error).toBeUndefined();
    expect(r.cases.map((c) => [c.verdict, c.message])).toEqual([["passed", undefined]]);
  }
}, 30000);

for (const [fault, says] of [
  ["status", "got HTTP/1.1 403"], ["length", "body"], ["short", "connection ended after 1 of"],
  ["extra", "after the"], ["late", "no response within"],
] as const) {
  test(`planted fault: ${fault}`, async () => {
    const r = await runFake(fault);
    expect(r.error).toBeUndefined();
    expect(r.cases[0]!.verdict).toBe("failed");
    expect(r.cases[0]!.message).toContain(says);
  }, 40000);
}
