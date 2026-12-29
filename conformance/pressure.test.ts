import { afterAll, expect, test } from "bun:test";
import { join } from "node:path";
import { exitStatus } from "./report";
import { options, runScenario } from "./run";
import { checkPrefix } from "./stall";
import { removeTree, type Tree } from "./tree";

const spec = await Bun.file(new URL("../spec/gen/spec.json", import.meta.url)).json();
const trees: Tree[] = [];
afterAll(() => { for (const tree of trees) removeTree(join(tree.workDir, "..")); });

async function pressure(id: string, fault: string, index = 0) {
  const def = structuredClone(spec.scenarios[id]);
  def.cases = [def.cases[index]];
  const steps = def.cases[0].steps;
  // Short clocks for the simulated writable window and planted faults.
  if (steps[0].do === "stall trial") {
    def.server.settings.TEOS_SEND_STALL_TIMEOUT_SECONDS = "0.3";
    def.server.settings.TEOS_BODY_TIMEOUT_SECONDS = "0.5";
    steps[0].probe = { before: 0.1, after: 0.55 };
    steps[0].attempts = fault === "partial-final" || fault === "whole-100" ? 2 : 1;
  }
  if (id === "SC-55" && fault !== "good") {
    steps[3].times = 5;
    steps[4].seconds = 0.05;
    steps[5].backlog.max_bytes = 80000;
  }
  if (id === "SC-56" && fault !== "good")
    for (const track of steps.find((s: any) => s.do === "parallel").tracks) track[0].seconds = 0.3;
  const o = options(["--server", `${process.execPath} ${join(import.meta.dir, "fake-pressure.ts")} ${fault}`]);
  const report = await runScenario(spec, def, o, trees, "0");
  expect(report.error).toBeUndefined();
  return report;
}

for (const [id, index] of [["SC-54", 0], ["SC-54", 1], ["SC-54", 2], ["SC-55", 0], ["SC-56", 0]] as const) {
  test(`${id} accepts ${spec.scenarios[id].cases[index].name}`, async () => {
    const report = await pressure(id, "good", index);
    expect(report.cases.map(c => [c.verdict, c.message])).toEqual([["passed", undefined]]);
  }, 60000);
}

for (const [id, fault, message, index] of [
  ["SC-54", "never-close", "got HTTP/1.1 503", 0],
  ["SC-54", "bad-prefix", "bad prefix", 1],
  ["SC-54", "extra-line", "lines for 1 begun", 0],
  ["SC-54", "late-100", "unexpected 100 Continue", 2],
  ["SC-55", "torn", "not one JSON value", 0],
  ["SC-55", "overflow", "log backlog", 0],
  ["SC-55", "duplicate", "log target", 0],
  ["SC-55", "torn-exit", "incomplete log line", 0],
  ["SC-55", "old-exit", "unpaired request line", 0],
  ["SC-56", "tree-500", "got HTTP/1.1 500", 0],
  ["SC-56", "outside", "body holds the secret", 0],
] as const) {
  test(`${id} rejects ${fault}`, async () => {
    const report = await pressure(id, fault, index);
    expect(report.cases.some(c => c.verdict === "failed")).toBe(true);
    expect(report.cases.map(c => c.message).join()).toContain(message);
  }, 60000);
}

test("SC-54 an intact prefix of a 100 does not prove a first-byte stall", async () => {
  const report = await pressure("SC-54", "partial-100", 1);
  expect(report.cases[0]?.verdict).toBe("inconclusive");
  expect(exitStatus([{ ...report, cases: [...report.cases, { verdict: "passed", name: "other", runs: 1 }] }])).toBe(1);
}, 30000);

for (const [mode, index] of [["partial-final", 0], ["whole-100", 1]] as const) {
  test(`SC-54 adjusts the range after ${mode} and checks the next boundary`, async () => {
    const report = await pressure("SC-54", mode, index);
    expect(report.cases.map(c => [c.verdict, c.message])).toEqual([["passed", undefined]]);
  }, 30000);
}

test("SC-54 validates even the last byte of a dropped interim header", () => {
  const head = "HTTP/1.1 100 Continue\r\nX-Field: value\r\n\r\n";
  for (let n = 1; n < head.length; n++) checkPrefix(spec, 100, Buffer.from(head.slice(0, n)));
  for (const bad of ["Bad Name", "A: x\rZ", "Content-Length:", "X: 1\r\nx:", "Transfer-Encoding:", "Access-Control-"])
    expect(() => checkPrefix(spec, 100, Buffer.from("HTTP/1.1 100 Continue\r\n" + bad))).toThrow();
});
