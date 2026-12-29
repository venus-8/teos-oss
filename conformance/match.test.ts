import { expect, test } from "bun:test";
import { bytesOf, checkBody, checkHeaders, makeRandom, matchValue, re2, substitute, yearsOn, type Ctx } from "./match";
import type { Reply } from "./types";

const spec = await Bun.file(new URL("../spec/gen/spec.json", import.meta.url)).json();
const reply = (body: string, status = 200, headers: [string, string][] = []): Reply => ({
  status, reason: "", statusLine: "", headers, rawHead: new Uint8Array(), body: Buffer.from(body), bodyComplete: true,
  method: "GET", times: { sent: 0, firstByte: 0, lastByte: 0 }, closed: "no", interim: [],
});
const ctx: Ctx = { spec, port: 8080, saved: new Map([["v", reply("", 200, [["ETag", '"abc"']])]]), headers: [["Date", "D"]] };

test.each([
  ["a", "a", "b"], [3, 3, 4], [null, null, "x"], [{ absent: true }, undefined, ""], [{ pattern: "^[a-z]+/" }, "a/b", "1/b"],
  [{ set: ["GET", "HEAD"] }, "HEAD, GET", "GET"], [{ equals: "v.ETag" }, '"abc"', '"abd"'], [{ differs: "v.ETag" }, '"abd"', '"abc"'],
  [{ between: [1, 3] }, 3, 4], [{ same_as_header: "Date" }, "D", "E"],
] as [any, any, any][])("matcher %p", (m, good, bad) => {
  expect(matchValue(m, good, ctx)).toEqual([]);
  expect(matchValue(m, bad, ctx).length).toBe(1);
});

test("headers", () => {
  expect(checkHeaders({ DAV: "1" }, [["dav", "1"]], ctx)).toEqual([]);
  expect(checkHeaders({ DAV: "1" }, [["DAV", "1"], ["DAV", "1"]], ctx).length).toBe(1);
});

test("bodies", () => {
  const error = '<?xml version="1.0"?><D:error xmlns:D="DAV:"><D:propfind-finite-depth/></D:error>';
  const tree: any = { fileSize: () => 4, compareFile: (_: string, o: number, c: Uint8Array) => Buffer.from("abcd").subarray(o, o + c.length).equals(c) };
  const cases: [any, Reply, Reply, boolean?][] = [
    [{ empty: true }, reply(""), reply("x")],
    [{ text: "a{port}" }, reply("a8080"), reply("a")],
    [{ text_of_200: "a" }, reply("zzz", 404), reply("zzz", 200)],
    [{ file: "f", first: 1, last: 2 }, reply("bc", 206, [["Content-Range", "bytes 1-2/4"]]), reply("bc", 206, [["Content-Range", "bytes 1-2/5"]])],
    [{ file: "f" }, reply("abcd"), reply("abc")],
    [{ file: "f" }, reply("ab"), reply("ax"), true],
    [{ dav_error: "propfind-finite-depth" }, reply(error, 403), reply(error.replace("finite", "infinite"), 403)],
  ];
  for (const [body, good, bad, partial] of cases) {
    expect(checkBody(body, good, { ...ctx, tree }, partial)).toEqual([]);
    expect(checkBody(body, bad, { ...ctx, tree }, partial).length).toBeGreaterThan(0);
  }
});

test("bytes", () => {
  expect([...bytesOf(["é", { hex: "00ff" }, { repeat: "ab", count: 2 }])]).toEqual([0xc3, 0xa9, 0, 255, 97, 98, 97, 98]);
  expect(bytesOf({ random: 20 }, makeRandom(5))).toEqual(bytesOf({ random: 20 }, makeRandom(5)));
  expect(bytesOf({ random: 20 }, makeRandom(5))).not.toEqual(bytesOf({ random: 20 }, makeRandom(6)));
});

test("substitute", () => {
  expect(substitute("{port} {v.ETag} {!v.ETag} {DAV:}", ctx)).toBe('8080 "abc" "abx" {DAV:}');
  expect(yearsOn(49, new Date("2024-02-29T01:02:03Z"))).toBe("Tuesday, 28-Feb-73 01:02:03 GMT");
  expect(() => substitute("{w.ETag}", ctx)).toThrow();
});

test("every RE2 pattern in spec.json converts and has a matching example", () => {
  const patterns = new Set<string>();
  const visit = (node: any) => {
    // runner.matchers.pattern describes the matcher in prose.
    if (!node || typeof node !== "object" || node === spec.runner.matchers) return;
    if (typeof node.pattern === "string") patterns.add(node.pattern);
    if (typeof node.extra === "string") patterns.add(node.extra);
    Object.values(node).forEach(visit);
  };
  visit(spec);

  const { log, shapes, scenarios } = spec;
  const examples = new Map<string, [string, string]>([
    [log.startup_failure.fields.message.pattern, ["message", "\n"]],
    [log.unknown_variable.fields.variable.pattern, ["TEOS_X", "XTEOS_X"]],
    [log.listening.fields.version.pattern, ["0.1", "two words"]],
    [log.request.fields.client_address.pattern, ["2001:db8::1", "host"]],
    [log.request.fields.time.pattern, ["2024-01-02T03:04:05.000Z", "2024-01-02T03:04:05Z"]],
    [shapes.file.headers["Content-Type"].pattern, ["video/mp4", "video"]],
    [shapes.file.headers["Last-Modified"].pattern, ["Tue, 02 Jan 2024 03:04:05 GMT", "yesterday"]],
    [shapes.range.headers["Content-Range"].pattern, ["bytes 0-1/2", "bytes */2"]],
    [shapes.range_refused.headers["Content-Range"].pattern, ["bytes */2", "bytes 0-1/2"]],
    [scenarios["SC-2"].cases[0].steps[0].stdout.pattern, ["teos 0\n", "teos 0"]],
    ["^/crowd/entry-0[1-5]\\.(tmp|new)$", ["/crowd/entry-05.new", "/crowd/entry-06.new"]],
  ]);
  for (const { pattern, example } of Object.values<any>(spec.ignored)) examples.set(pattern, [example, "TEOS_X"]);
  const grammars = new Set(Object.values<any>(spec.grammars).map(g => g.pattern));
  for (const pattern of patterns) {
    const r = re2(pattern);
    if (grammars.has(pattern)) continue; // all grammar examples are checked below
    const sample = examples.get(pattern);
    expect(sample, pattern).toBeDefined();
    expect(r.test(sample![0]), pattern).toBe(true);
    expect(r.test(sample![1]), pattern).toBe(false);
  }
});

test("every pattern of the grammars converts and keeps its examples", () => {
  const failed: string[] = [];
  for (const [name, g] of Object.entries<any>(spec.grammars)) {
    if (!g.pattern) continue;
    try {
      const r = re2(g.pattern);
      const text = (s: string) => (g.text === "bytes" ? Buffer.from(s).toString("latin1") : s);
      // grammars with parts have conditions beside the pattern
      for (const yes of g.yes ?? []) if (!r.test(text(yes))) failed.push(`${name} yes ${JSON.stringify(yes)}`);
      if (!g.parts) for (const no of g.no ?? []) if (r.test(text(no))) failed.push(`${name} no ${JSON.stringify(no)}`);
    } catch (e) { failed.push(`${name}: ${(e as Error).message}`); }
  }
  expect(failed).toEqual([]);
  expect(() => re2("a(?i)b")).toThrow();
  expect(() => re2("[[:alpha:]]")).toThrow();
  expect(re2("^(?i:ab)c$").test("ABc")).toBe(true);
  expect(re2("^(?i:ab)c$").test("abC")).toBe(false);
});
