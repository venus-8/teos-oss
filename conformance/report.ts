// One line per scenario, the failed cases under it, and the counts.
import type { CaseResult } from "./steps";

export type CaseReport = CaseResult & { name: string; runs: number };
export type ScenarioReport = { id: string; title: string; cases: CaseReport[]; error?: string };

export function counts(reports: ScenarioReport[]) {
  const n = { passed: 0, failed: 0, "not counted": 0, "too slow": 0, inconclusive: 0, errors: 0 };
  for (const r of reports) {
    if (r.error) n.errors++;
    for (const c of r.cases) n[c.verdict]++;
  }
  return n;
}

export function scenarioText(r: ScenarioReport): string {
  const n = counts([r]);
  const bad = n.failed + n.errors;
  const extra = [n.failed && `${n.failed} failed`, n.inconclusive && `${n.inconclusive} inconclusive`, n["not counted"] && `${n["not counted"]} not counted`, n["too slow"] && `${n["too slow"]} too slow`].filter(Boolean).join(", ");
  const lines = [`${bad ? "FAIL" : n.inconclusive || n["not counted"] || n["too slow"] ? "????" : "ok  "} ${r.id} ${r.title}: ${n.passed}/${r.cases.length} passed${extra ? `, ${extra}` : ""}`];
  if (r.error) lines.push(`     runner error: ${r.error}`);
  for (const c of r.cases.filter((c) => c.verdict !== "passed")) {
    lines.push(`     [${c.verdict}] ${c.name}${c.step ? ` | ${c.step}` : ""}${c.message ? ` | ${c.message.slice(0, 500)}` : ""}`);
  }
  return lines.join("\n");
}

/** 0 only when every counted case passed and something was counted. */
export function exitStatus(reports: ScenarioReport[]): number {
  const n = counts(reports);
  return n.failed || n.errors || n.inconclusive || !n.passed ? 1 : 0;
}

export function summary(reports: ScenarioReport[]): string {
  const n = counts(reports);
  return `passed ${n.passed}, failed ${n.failed}, inconclusive ${n.inconclusive}, not counted ${n["not counted"]}, too slow ${n["too slow"]}, runner errors ${n.errors}`;
}
