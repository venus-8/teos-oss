// bun conformance/run.ts --server '<command>' [--only SC-9,SC-36] [--case <name>] [--slow] [--jobs N] [--seed N] [--json <file>]
import * as fs from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { checkLogLineAlways } from "./always";
import { now } from "./client";
import { exitStatus, scenarioText, summary, type CaseReport, type ScenarioReport } from "./report";
import { freePort, Server } from "./server";
import { runCase, type Scenario } from "./steps";
import { buildTree, removeTree, type Tree } from "./tree";

export type Options = { server: string; only?: string[]; case?: string; slow: boolean; jobs: number; seed: number; json?: string };

export function options(argv: string[]): Options {
  const o: Options = { server: "", slow: false, jobs: 4, seed: Math.floor(Math.random() * 2 ** 31) };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]!;
    const value = () => { const v = argv[++i]; if (v === undefined) throw new Error(`${a} needs a value`); return v; };
    if (a === "--server") o.server = value();
    else if (a === "--only") o.only = value().split(",");
    else if (a === "--case") o.case = value();
    else if (a === "--slow") o.slow = true;
    else if (a === "--jobs") o.jobs = Number(value());
    else if (a === "--seed") o.seed = Number(value());
    else if (a === "--json") o.json = value();
    else throw new Error(`unknown argument ${a}`);
  }
  if (!o.server) throw new Error("--server '<command>' is required");
  return o;
}

/** Timing and load scenarios run alone, at the end. */
export const ALONE = new Set(["SC-4", "SC-19", "SC-33", "SC-37", "SC-40", "SC-43", "SC-44", "SC-45", "SC-46", "SC-47", "SC-48", "SC-49", "SC-50", "SC-51", "SC-53", "SC-54", "SC-55"]);
/** Building and hashing a tree hold the event loop: nothing timed may run beside them. */
const alone = (def: any) => ALONE.has(def.id) || def.changes_tree || JSON.stringify(def.cases).includes('"remember tree"');
const RUNS = 3;

async function newTree(spec: any): Promise<Tree> {
  const dir = fs.mkdtempSync(join(tmpdir(), "teos-conf-"));
  fs.chmodSync(dir, 0o755);
  return buildTree(spec, join(dir, "work"));
}

/** What --version prints after the name; undefined when the command does not say. */
async function versionOf(command: string): Promise<string | undefined> {
  const p = new Server(command, ["--version"], {});
  await p.waitExit(now() + 5000);
  await p.stop();
  return /^teos ([!-~]+)\n$/.exec(p.stdout)?.[1];
}

export async function runScenario(spec: any, def: any, o: Options, trees: Tree[], version?: string): Promise<ScenarioReport> {
  const report: ScenarioReport = { id: def.id, title: def.title, cases: [] };
  let tree: Tree | undefined;
  let server: Server | null = null;
  try {
    const cases = (def.cases ?? []).filter((c: any) => !o.case || c.name === o.case);
    if (!cases.length) return report;
    // trees are reused; one that a scenario changed is built anew
    tree = trees.pop();
    tree ??= await newTree(spec);
    const max = def.server?.settings.TEOS_MAX_CONNECTIONS;
    const sc: Scenario = {
      spec, def, tree, command: o.server, seed: o.seed, server: null, port: 0, saved: new Map(),
      usedPorts: new Set(), ended: [], open: 0, maxConnections: Number(max ?? spec.settings.TEOS_MAX_CONNECTIONS.default), history: new Map(), linesChecked: 0, version,
    };
    const startServer = async () => {
      sc.linesChecked = 0;
      sc.port = freePort();
      server = sc.server = new Server(o.server, [], { TEOS_ROOT: tree!.root, TEOS_LISTEN: `[::]:${sc.port}`, ...def.server.settings });
      const upper = now() + (spec.limits.startup_seconds.value + 0.5) * 1000;
      while (!server.lines.some((l) => l.json?.event === "listening")) {
        if (server.exit || now() > upper) {
          throw new Error(`the server did not start: ${server.exit ? `exit ${server.exit.code ?? server.exit.signal}` : "no listening line"} ${server.lines.map((l) => l.raw).join(" ").slice(0, 300)}`);
        }
        await Bun.sleep(2);
      }
    };
    if (def.server) await startServer();
    for (const c of cases) {
      let result: CaseReport | undefined;
      for (let run = 1; run <= RUNS; run++) {
        if (server && (server as Server).exit) { await (server as Server).stop(); await startServer(); }
        result = { ...(await runCase(sc, c)), name: c.name, runs: run };
        if (result.verdict !== "not counted") break;
      }
      report.cases.push(result!);
    }
    if (server) {
      const s = server as Server;
      const grace = Number(def.server.settings.TEOS_SHUTDOWN_GRACE_SECONDS ?? spec.settings.TEOS_SHUTDOWN_GRACE_SECONDS.default);
      s.signal("SIGTERM");
      // SC-1 for what the cases have not seen: standard output and the lines of the stop
      const rest = () => {
        const problems = s.lines.slice(sc.linesChecked).flatMap((l) => {
          const request = l.json?.event === "request";
          const since = request ? s.clients.get(l.json.client_port)?.openedAt : s.startedAt;
          const errors = checkLogLineAlways(l, { spec, tree, version, since });
          if (request) errors.push(...s.checkLate(l.json.client_port));
          return errors;
        });
        if (s.stdout) problems.push(`standard output is not empty: ${JSON.stringify(s.stdout.slice(0, 120))}`);
        if (problems.length) report.cases.push({ name: "SC-1 after the cases", runs: 1, verdict: "failed", message: problems.slice(0, 6).join("; ") });
      };
      if (!(await s.waitExit(now() + (grace + 2.5) * 1000))) report.error = "the server did not stop on SIGTERM";
      else if (s.exit!.code !== 0) report.cases.push({ name: "stop", runs: 1, verdict: "failed", message: `exit ${s.exit!.code ?? s.exit!.signal} after SIGTERM` });
      rest();
    }
  } catch (e: any) {
    report.error = String(e?.stack ?? e).slice(0, 800);
  } finally {
    if (server) await (server as Server).stop();
    if (tree) {
      if (def.changes_tree) removeTree(join(tree.workDir, ".."));
      else trees.push(tree);
    }
  }
  return report;
}

export async function run(o: Options, spec: any, print: (s: string) => void = console.log): Promise<ScenarioReport[]> {
  if (process.getuid?.() === 0) throw new Error("the runner does not run as root");
  const all: any[] = Object.values(spec.scenarios);
  for (const id of o.only ?? []) if (!spec.scenarios[id]) throw new Error(`no scenario ${id}`);
  const chosen = all.filter((s) => s.cases?.length && (!o.only || o.only.includes(s.id)) && (!s.slow || o.slow || o.only?.includes(s.id)));
  print(`seed ${o.seed}, ${chosen.length} scenarios`);
  const trees: Tree[] = [];
  const reports: ScenarioReport[] = [];
  const one = async (def: any) => {
    const r = await runScenario(spec, def, o, trees, version);
    reports.push(r);
    print(scenarioText(r));
  };
  const queue = chosen.filter((s) => !alone(s));
  const version = await versionOf(o.server);
  try {
    // built before anything is timed: building holds the event loop
    for (let i = 0; i < Math.max(1, Math.min(o.jobs, queue.length)); i++) trees.push(await newTree(spec));
    await Promise.all(Array.from({ length: Math.max(1, o.jobs) }, async () => { for (let d; (d = queue.shift()); ) await one(d); }));
    for (const def of chosen.filter(alone)) await one(def);
  } finally {
    for (const t of trees) removeTree(join(t.workDir, ".."));
  }
  return reports;
}

if (import.meta.main) {
  const o = options(process.argv.slice(2));
  const spec = JSON.parse(fs.readFileSync(join(import.meta.dir, "../spec/gen/spec.json"), "utf8"));
  const reports = await run(o, spec);
  console.log(summary(reports));
  if (o.json) fs.writeFileSync(o.json, JSON.stringify({ seed: o.seed, scenarios: reports }, null, 1));
  process.exit(exitStatus(reports));
}
