import { expect, test } from "bun:test";
import { checkLogLineAlways, checkReplyAlways, type ReplyCtx } from "./always";
import type { Reply } from "./types";

const spec = await Bun.file(new URL("../spec/gen/spec.json", import.meta.url)).json();
const now = Date.parse("2024-01-02T03:04:05.000Z");
const DATE = "Date: Tue, 02 Jan 2024 03:04:05 GMT";

function reply(status: number, lines: string[], body = "", method = "GET", line = `HTTP/1.1 ${status} X`): Reply {
  return {
    status, reason: "X", statusLine: line, headers: [], rawHead: Buffer.from([line, ...lines, "", ""].join("\r\n"), "latin1"),
    body: Buffer.from(body), bodyComplete: true, method, times: { sent: now, firstByte: now + 5, lastByte: now + 9 }, closed: "no", interim: [],
  };
}
const check = (r: Reply, more: Partial<ReplyCtx> = {}) => checkReplyAlways(r, { spec, ...more });
const ok = () => reply(200, [DATE, "Content-Length: 2"], "ab");

test("good responses", () => {
  expect(check(ok())).toEqual([]);
  expect(check(reply(206, [DATE, "Content-Length: 2", "Content-Range: bytes 1-2/9"], "ab"))).toEqual([]);
  expect(check(reply(304, [DATE]))).toEqual([]);
  expect(check(reply(404, [DATE, "Content-Length: 1", "Content-Type: text/plain; charset=utf-8"], "x"))).toEqual([]);
  expect(check(reply(405, [DATE, "Content-Length: 0", "Allow: OPTIONS"]))).toEqual([]);
  expect(check({ ...ok(), interim: [reply(100, [])] })).toEqual([]);
});

const secret = spec.fixtures.secret.text;
const planted: [string, Reply, Partial<ReplyCtx>?][] = [
  ["version", reply(200, [DATE, "Content-Length: 0"], "", "GET", "HTTP/1.0 200 X")],
  ["header grammar", reply(200, [DATE, "Content-Length: 0", "Bad : x"])],
  ["bare LF", reply(200, [DATE, "Content-Length: 0", "A: b\nC: d"])],
  ["status", reply(201, [DATE, "Content-Length: 0"])],
  ["no Date", reply(200, ["Content-Length: 0"])],
  ["weekday", reply(200, ["Date: Mon, 02 Jan 2024 03:04:05 GMT", "Content-Length: 0"])],
  ["old Date", reply(200, ["Date: Tue, 02 Jan 2024 03:03:05 GMT", "Content-Length: 0"])],
  ["late Date", reply(200, ["Date: Tue, 02 Jan 2024 03:05:05 GMT", "Content-Length: 0"])],
  ["twice", reply(200, [DATE, "Content-Length: 0", "A: 1", "a: 2"])],
  ["forbidden", reply(200, [DATE, "Content-Length: 0", "Location: /"])],
  ["prefix", reply(200, [DATE, "Content-Length: 0", "Access-Control-Allow-Origin: *"])],
  ["no length", reply(200, [DATE])],
  ["length form", reply(200, [DATE, "Content-Length: +0"])],
  ["short body", reply(200, [DATE, "Content-Length: 3"], "ab")],
  ["long body", reply(200, [DATE, "Content-Length: 1"], "ab"), { cut: true }],
  ["HEAD body", reply(200, [DATE, "Content-Length: 2"], "ab", "HEAD")],
  ["304 length", reply(304, [DATE, "Content-Length: 0"])],
  ["206 no range", reply(206, [DATE, "Content-Length: 2"], "ab")],
  ["206 length", reply(206, [DATE, "Content-Length: 2", "Content-Range: bytes 1-3/9"], "ab")],
  ["range on 200", reply(200, [DATE, "Content-Length: 0", "Content-Range: bytes */9"])],
  ["Allow", reply(200, [DATE, "Content-Length: 0", "Allow: GET"])],
  ["secret", reply(200, [DATE, `Content-Length: ${secret.length}`], secret)],
  ["error type", reply(404, [DATE, "Content-Length: 1"], "x")],
  ["error size", reply(404, [DATE, "Content-Length: 1025", "Content-Type: text/plain; charset=utf-8"], "x".repeat(1025))],
  ["HEAD error size", reply(404, [DATE, "Content-Length: 1025"], "", "HEAD")],
  ["100 length", { ...ok(), interim: [reply(100, ["Content-Length: 0"])] }],
  ["100 body", { ...ok(), interim: [reply(100, [], "x")] }, { received: 2 }],
  ["closed silently", ok(), { serverClosed: true }],
  ["close and stays", reply(200, [DATE, "Content-Length: 0", "Connection: close"]), { serverClosed: false }],
];
for (const [name, r, more] of planted) {
  test(`planted defect: ${name}`, () => expect(check(r, more).length).toBeGreaterThan(0));
}

const line = (o: object) => {
  const raw = JSON.stringify(o);
  return { raw, at: now + 10, json: o };
};
const request = {
  event: "request", time: "2024-01-02T03:04:05.001Z", client_address: "127.0.0.1", client_port: 5, method: "GET", target: "/",
  status: 206, body_bytes: 2, range: { first: 1, last: 2 }, duration_ms: 0, outcome: "completed", cut_reason: null, more: 1,
};

test("log lines", () => {
  const run = (o: object) => checkLogLineAlways(line(o), { spec, since: now });
  expect(run(request)).toEqual([]);
  const warning = { event: "unknown_variable", time: request.time };
  expect(run({ ...warning, variable: "TEOS_" })).toEqual([]);
  expect(run(warning).join()).toContain("field variable is not there");
  expect(run({ ...warning, variable: "OTHER" }).join()).toContain("field variable does not match");
  for (const planted of [
    { event: "other" }, { time: "2024-01-02T03:04:05Z" }, { time: "2024-02-30T03:04:05.000Z" }, { time: "2024-01-02T03:03:00.000Z" },
    { time: "2024-01-02T03:05:00.000Z" }, { client_port: 0 }, { client_port: "5" }, { status: 100 }, { method: 1 }, { range: [1, 2] },
    { outcome: "done" }, { outcome: null }, { client_address: "[::1]" }, { body_bytes: undefined },
  ]) expect([planted, run({ ...request, ...planted }).length > 0]).toEqual([planted, true]);
  expect(checkLogLineAlways({ raw: "{", at: now, json: null }, { spec }).length).toBe(1);
});
