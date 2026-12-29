// Checks the specification and generates what is derived from it.
//
//   bun spec/tools/check.ts           check; exit 1 on any fault or stale generated file
//   bun spec/tools/check.ts --write   the same, but bring the generated files up to date first
//   bun spec/tools/check.ts --bare    print the rules without any text that does not bind
//
// Needs the `cue` command. The constraints that hold rules, values, fixtures and scenarios together are
// in the CUE files; this tool runs them, tests the settings against examples.cue, checks what CUE
// cannot (references inside text, values typed by hand, links), and renders.

import { existsSync, mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, normalize } from "node:path";
import { branches, edge, Forms } from "./forms";
import { conformance, readme, rulesDoc, settingsDoc } from "./render";
import type { Spec } from "./render";

const dir = join(import.meta.dir, "..");
const write = process.argv.includes("--write");
const faults: string[] = [];
const fault = (text: string) => void faults.push(text);

async function cue(...args: string[]) {
  const p = Bun.spawn(["cue", ...args], { cwd: dir, stdout: "pipe", stderr: "pipe" });
  const [out, err] = await Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text()]);
  return { ok: (await p.exited) === 0, out, err };
}

// A disjunction reports every branch that does not fit; the branches of another kind of step are noise.
const readable = (err: string) => {
  const lines = err.split("\n").filter((l) => l && !/^\s/.test(l) && !/\.do: conflicting values|errors in empty disjunction/.test(l));
  return (lines.length ? lines : err.split("\n")).slice(0, 25).join("\n  ");
};

function finish(): never {
  if (faults.length) {
    for (const f of faults) console.error(`FAULT ${f}`);
    console.error(`${faults.length} fault(s)`);
    process.exit(1);
  }
  process.exit(0);
}

// 1. The package itself: forms, ids, references, coverage.
const fmt = await cue("fmt", "--check", "--files", ".");
if (!fmt.ok || fmt.out.trim()) fault(`not formatted, run "cue fmt --files ." in spec/: ${(fmt.out + fmt.err).trim()}`);
const vet = await cue("vet", "-c", ".");
if (!vet.ok) {
  if (/^_unused_fixtures: incompatible/m.test(vet.err)) fault("a fixture is used by no scenario (_unused_fixtures in fixtures.cue)");
  fault(`cue vet:\n  ${readable(vet.err)}`);
  finish();
}
const exported = await cue("export", ".", "--out", "json");
if (!exported.ok) {
  fault(`cue export:\n  ${readable(exported.err)}`);
  finish();
}
const raw = JSON.parse(exported.out) as Spec;

// CUE keeps the order of files; the documents want areas in order and ids by number.
const byId = (areas: string[]) => (a: string, b: string) => {
  const [pa, na] = a.split("-");
  const [pb, nb] = b.split("-");
  return areas.indexOf(pa) - areas.indexOf(pb) || Number(na) - Number(nb);
};
const sorted = <T>(o: Record<string, T>, cmp: (a: string, b: string) => number) =>
  Object.fromEntries(Object.keys(o).sort(cmp).map((k) => [k, o[k]])) as Record<string, T>;
const spec: Spec = {
  ...raw,
  rules: sorted(raw.rules, byId(Object.keys(raw.areas))),
  scenarios: sorted(raw.scenarios, byId(["SC"])),
};

// 2. The settings against their examples.
const work = mkdtempSync(join(tmpdir(), "teos-spec-"));
const vars = (s: string) => s.replaceAll("{root}", "/srv/work/root").replaceAll("{work}", "/srv/work").replaceAll("{port}", "8081");
async function accepts(env: Record<string, string>, n: number) {
  const file = join(work, `${n}.json`);
  await Bun.write(file, JSON.stringify(Object.fromEntries(Object.entries(env).map(([k, v]) => [k, vars(v)]))));
  return cue("vet", "-c", "-d", "#Environment", "settings.cue", file);
}
let n = 0;
await Promise.all([
  ...Object.entries(spec.examples.valid).map(async ([name, e]) => {
    const r = await accepts(e.env, n++);
    if (!r.ok) fault(`valid example "${name}" is rejected:\n  ${readable(r.err)}`);
  }),
  ...Object.entries(spec.examples.invalid).map(async ([name, e]) => {
    const r = await accepts(e.env, n++);
    if (e.by === "host" && !r.ok) fault(`example "${name}" is by host, but the definition rejects it`);
    if (e.by === "schema" && r.ok) fault(`invalid example "${name}" is accepted`);
    // The address of a listener is checked in fields derived from the variable.
    if (e.by === "schema" && !r.ok && !r.err.includes(e.setting) && !(e.setting === "TEOS_LISTEN" && /_address|_port/.test(r.err)))
      fault(`invalid example "${name}" is rejected, but not for ${e.setting}`);
  }),
]);
rmSync(work, { recursive: true, force: true });

// 3. References inside text.
const ruleIds = new Set(Object.keys(spec.rules));
const scenarioIds = new Set(Object.keys(spec.scenarios));
const names = new Set([
  ...Object.keys(spec), ...Object.keys(spec.settings), ...Object.keys(spec.limits), ...Object.keys(spec.reserved.prefixes),
]);
function texts(node: unknown, path: string, visit: (text: string, path: string) => void) {
  if (typeof node === "string") visit(node, path);
  else if (node && typeof node === "object") for (const [k, v] of Object.entries(node)) texts(v, `${path}.${k}`, visit);
}
const prose = { rules: spec.rules, vocabulary: spec.vocabulary, delivery: spec.delivery, about: spec.about, free: spec.free, deviations: spec.deviations, accepted_limits: spec.accepted_limits, later: spec.later, changes: spec.changes, runner: spec.runner, log: spec.log, settings: spec.settings, limits: spec.limits };
texts(prose, "", (text, path) => {
  for (const [id] of text.matchAll(/\b(?:PR|HT|PA|OP|PF|GE|CN|LG|SC)-[0-9]+\b/g))
    if (!ruleIds.has(id) && !scenarioIds.has(id)) fault(`${path.slice(1)} names ${id}, which does not exist`);
});
texts({ about: spec.about }, "", (text, path) => {
  for (const [, name] of text.matchAll(/`([^`]+)`/g)) if (!names.has(name)) fault(`${path.slice(1)} cites \`${name}\`, which is no setting, limit or table`);
});

// 4. The forms: every name is defined and used, examples lead where they say.
const forms = new Forms(spec.grammars, spec);
const used = { inputs: new Set<string>(), outputs: new Set<string>(), events: new Set<string>(), actions: new Set<string>(), sets: new Set<string>(), properties: new Set<string>(), items: new Set<string>(), grammars: new Set<string>(), limits: new Set<string>(), settings: new Set<string>(), shapes: new Set<string>(), structure: new Set<string>() };
const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);
const attempt = (where: string, f: () => void) => {
  try {
    f();
  } catch (e) {
    fault(`${where}: ${(e as Error).message}`);
  }
};
function walk(node: any, visit: (key: string, value: any, node: any) => void) {
  if (node && typeof node === "object") for (const [k, v] of Object.entries(node)) { visit(k, v, node); walk(v, visit); }
}
for (const [name, g] of Object.entries(spec.grammars)) {
  if ((g.pattern === undefined) === (g.abnf === undefined)) fault(`grammar ${name} needs either a pattern or abnf`);
  if (!g.pattern) continue;
  if (!g.yes.length || !g.no.length) fault(`grammar ${name} has no example for yes or for no`);
  attempt(`grammar ${name}`, () => {
    for (const t of g.yes) if (!forms.match(name, t)) fault(`grammar ${name} refuses ${JSON.stringify(t)}`);
    for (const t of g.no) if (forms.match(name, t)) fault(`grammar ${name} takes ${JSON.stringify(t)}`);
  });
}
for (const { id, form } of Object.values(spec.rules)) {
  walk(form, (k, v, node) => {
    if (["matches", "fails", "has", "grammar", "time_of"].includes(k) && typeof v === "string") {
      if (spec.grammars[v]) used.grammars.add(v);
      else fault(`${id} names the grammar ${v}, which does not exist`);
    }
    if (k === "limit") used.limits.add(v);
    if (k === "setting" && typeof v === "string") used.settings.add(v);
    if (k === "shape") used.shapes.add(v);
    if (k === "input" && typeof v === "string") {
      if (v in spec.vocabulary.inputs) used.inputs.add(v);
      else fault(`${id} names the input ${v}, which does not exist`);
    }
    if (k === "rule" || k === "children_by") {
      if (!spec.rules[v]) fault(`${id} refers to ${v}, which does not exist`);
      else if (node.output && !(node.output in (spec.rules[v].form.outputs ?? {})) && !(spec.rules[v].form.rows ?? []).some((r: any) => node.output in (r.then.sets ?? {}))) fault(`${id} takes ${node.output} from ${v}, which does not give it`);
    }
    if (k === "overrides") for (const r of v) if (!spec.rules[r]) fault(`${id} overrides ${r}, which does not exist`);
    if (k === "sets") for (const o of Object.keys(v)) used.outputs.add(o);
    if (k === "when" || k === "when_any" || k === "usual") for (const w of [v].flat()) for (const i of Object.keys(w)) (i in spec.vocabulary.inputs ? used.inputs.add(i) : fault(`${id} names the input ${i}, which does not exist`));
  });
  if (form.each) used.items.add(form.each);
  if (form.of) used.sets.add(form.of);
  if (form.over) used.sets.add(form.over);
  if (form.kind === "invariant") for (const p of Object.keys(form.holds)) used.properties.add(p);
  if (form.kind === "timing") for (const e of [...form.from, form.unless, form.until].filter(Boolean)) used.events.add(e);
  for (const e of form.tried ?? []) used.events.add(e);
  if (form.kind === "timing") for (const a of form.then) used.actions.add(a);
  if (form.kind === "table") {
    const ids = new Set<string>();
    for (const r of form.rows) {
      if (ids.has(r.id)) fault(`${id} has two rows ${r.id}`);
      ids.add(r.id);
      for (const e of r.examples)
        attempt(`${id}/${r.id}`, () => {
          const hit = forms.row(form as any, e);
          if (hit.id !== r.id) fault(`${id}: the example ${JSON.stringify(e)} of row ${r.id} leads to ${hit.id}`);
        });
    }
    const all = form.rows.flatMap((r: any) => r.examples.map((e: any) => ({ ...form.usual, ...e })));
    for (const b of branches(id, form as any))
      if (b.side && !all.some((g: any) => g[b.input!] === edge(b.op!, b.side!, forms.number(b.ref, g)))) fault(`${b.id}: no example has ${b.input} at this side of the boundary`);
  }
  if (form.kind === "formula") {
    for (const [o] of Object.entries(form.outputs)) used.outputs.add(o);
    for (const i of Object.values(form.inputs) as string[]) used.inputs.add(i);
    for (const e of form.examples)
      for (const [o, want] of Object.entries(e.gives))
        attempt(`${id} ${o}`, () => {
          const got = forms.evaluate(form.outputs[o], e.given);
          if (!same(got, want)) fault(`${id}: ${JSON.stringify(e.given)} gives ${o} ${JSON.stringify(got)}, not ${JSON.stringify(want)}`);
        });
  }
  if (form.kind === "order")
    for (const p of Object.values(form.passed) as any[]) if (p.row && !spec.rules[p.rule].form.rows.some((r: any) => r.id === p.row)) fault(`${id} names the row ${p.row} of ${p.rule}, which does not exist`);
  if (form.kind === "shape")
    walk(form.is, (k, _, node) => {
      if (/^[a-z_]+$/.test(k) && !["rule", "output", "is", "input", "limit", "expr", "children_by", "above", "file", "directory"].includes(k)) (k in spec.vocabulary.structure ? used.structure.add(k) : fault(`${id} uses the key ${k}, which the vocabulary does not define`));
    });
  for (const [, quoted] of JSON.stringify([form.outputs, form.rows]).matchAll(/\\"([a-z_0-9]+)\\"/g)) if (spec.grammars[quoted]) used.grammars.add(quoted);
  if (form.kind === "judged" && !form.verified_by) fault(`${id} is judged and does not say how`);
}
for (const l of Object.values(spec.vocabulary)) for (const text of Object.values(l)) for (const n of Object.keys(spec.vocabulary.inputs)) if (n.includes(".") && text.includes(n)) used.inputs.add(n);
for (const l of Object.values(spec.vocabulary)) for (const text of Object.values(l)) for (const n of [...Object.keys(spec.grammars)]) if (new RegExp(`\\b${n}\\b`).test(text)) used.grammars.add(n);
for (const l of Object.values(spec.vocabulary)) for (const text of Object.values(l)) for (const n of Object.keys(spec.limits)) if (text.includes(n)) used.limits.add(n);
for (const [, n] of (await Bun.file(join(dir, "responses.cue")).text()).matchAll(/limits\.([a-z_]+)/g)) used.limits.add(n);
for (const [kind, table] of [["inputs", spec.vocabulary.inputs], ["outputs", spec.vocabulary.outputs], ["items", spec.vocabulary.items], ["sets", spec.vocabulary.sets], ["properties", spec.vocabulary.properties], ["events", spec.vocabulary.events], ["actions", spec.vocabulary.actions], ["grammars", spec.grammars], ["limits", spec.limits], ["shapes", spec.shapes], ["structure", spec.vocabulary.structure]] as const)
  for (const n of Object.keys(table)) if (!used[kind].has(n) && !(kind === "grammars" && n === "version_text")) fault(`${kind}: ${n} is used by no rule`);
// PR-5 stands for every setting, so only the ones that a rule has to name are asked for.
for (const s of Object.values(spec.settings)) if (s.type === "integer" && !used.settings.has(s.name)) fault(`the setting ${s.name} is used by no rule`);

// 5. Scenarios: what CUE does not tie together.
const definitions = await Bun.file(join(dir, "scenarios.cue")).text();
const kinds = new Set([...definitions.matchAll(/\bdo!:\s+"([^"]+)"/g)].map((m) => m[1]));
for (const k of kinds) if (!(k in spec.runner.steps)) fault(`runner.cue does not explain the step "${k}"`);
for (const k of Object.keys(spec.runner.steps)) if (!kinds.has(k)) fault(`runner.cue explains the step "${k}", which no definition has`);
const usedKinds = new Set<string>();
for (const s of Object.values(spec.scenarios)) {
  if (!s.cases.length && !s.always) fault(`${s.id} has no case`);
  const seen = new Set<string>();
  for (const c of s.cases) if (seen.size === seen.add(c.name).size) fault(`${s.id} has two cases named "${c.name}"`);
  const saved = new Set<string>();
  const visit = (node: any, path: string) => {
    if (!node || typeof node !== "object") return;
    if (typeof node.do === "string") usedKinds.add(node.do);
    for (const h of Array.isArray(node.headers) ? node.headers : [])
      for (const [, name] of h.matchAll(/\{!?([a-z]+)\.[A-Za-z-]+\}/g)) if (!saved.has(name)) fault(`${path} uses the response "${name}" before it is saved`);
    if (typeof node.save === "string") saved.add(node.save);
    for (const k of ["same_as", "equals", "differs"])
      if (typeof node[k] === "string" && !saved.has(node[k].split(".")[0])) fault(`${path} compares with the response "${node[k]}" before it is saved`);
    for (const k of ["file", "copy_of"])
      if (typeof node[k] === "string" && spec.fixtures[node[k]]?.kind !== "file") fault(`${path} names "${node[k]}", which is no file fixture`);
    for (const [k, v] of Object.entries(node)) visit(v, `${path}.${k}`);
  };
  visit(s.cases, s.id);
}
for (const k of kinds) if (!usedKinds.has(k)) fault(`no scenario uses the step "${k}"`);

// 6. Coverage: every branch by a case, every rule by a scenario; and the scenarios against the rules.
const wanted = new Set(Object.values(spec.rules).flatMap((r) => branches(r.id, r.form as any).map((b) => b.id)));
const proven = new Set<string>();
for (const [s, map] of Object.entries(spec.coverage))
  for (const [branch, name] of Object.entries(map)) {
    const c = spec.scenarios[s].cases.find((x) => x.name === name);
    if (!wanted.has(branch)) fault(`coverage: ${s} names the branch ${branch}, which does not exist`);
    if (!c) fault(`coverage: ${s} has no case "${name}"`);
    else (c.branches ??= []).push(branch);
    const rule = branch.split("/")[0];
    if (!spec.scenarios[s].proves.includes(rule)) spec.scenarios[s].proves.push(rule);
    proven.add(branch);
  }
for (const g of Object.keys(spec.gaps)) if (!wanted.has(g)) fault(`gaps: the branch ${g} does not exist`);
for (const b of wanted) if (proven.has(b) === b in spec.gaps) fault(`${b} is ${proven.has(b) ? "proven and listed as a gap" : "proven by no case and is no gap"}`);
for (const id of ruleIds) if (!Object.values(spec.scenarios).some((s) => s.proves.includes(id))) fault(`${id} is proven by no scenario`);
const covered = proven.size;

const byHref = Object.fromEntries(Object.values(spec.fixtures).filter((f) => f.href).map((f) => [f.href, f]));
const one = (headers: string[], name: string) => headers.filter((h) => h.toLowerCase().startsWith(`${name.toLowerCase()}:`)).map((h) => h.slice(name.length + 1).trim());
for (const s of Object.values(spec.scenarios))
  for (const c of s.cases)
    for (const step of c.steps) {
      if (step.do !== "request" || !step.expect) continue;
      const file = byHref[step.target];
      const ranges = one(step.headers, "Range");
      if (step.method === "GET" && file?.kind === "file" && ranges.length && !step.headers.some((h: string) => /^If-/i.test(h)) && [200, 206, 416].includes(step.expect.status))
        attempt(`${s.id} "${c.name}"`, () => {
          const given: Record<string, any> = { "range.count": ranges.length, "range.applies": true, "range.form": "ignored", a: 0, b: 0, n: 0, size: file.size };
          for (const alt of spec.rules["GE-8"].form.alternatives) {
            const m = forms.match(alt.grammar, ranges[0]);
            if (!m) continue;
            given["range.form"] = alt.id;
            for (const [k, v] of Object.entries(m.groups ?? {})) given[k] = Number(v);
            break;
          }
          const row = forms.row(spec.rules["GE-10"].form as any, given);
          if (row.then.status !== step.expect.status) fault(`${s.id} "${c.name}" expects ${step.expect.status}, GE-10/${row.id} gives ${row.then.status}`);
          const scope: Record<string, any> = Object.fromEntries(["a", "b", "n", "size"].map((k) => [k, given[k]]));
          for (const k of ["first", "last", "content_length", "content_range"]) if (row.then.sets?.[k] !== undefined) scope[k] = typeof row.then.sets[k] === "object" ? forms.evaluate(row.then.sets[k].expr, scope) : row.then.sets[k];
          const want = step.expect.headers?.["Content-Range"];
          if (typeof want === "string" && want !== scope.content_range) fault(`${s.id} "${c.name}" expects ${want}, GE-10/${row.id} gives ${scope.content_range}`);
        });
      if (step.method === "PROPFIND" && s.id === "SC-28")
        attempt(`${s.id} "${c.name}"`, () => {
          const depth = one(step.headers, "Depth");
          const row = forms.row(spec.rules["PF-2"].form as any, { "depth.count": depth.length, "depth.value": depth[0] ?? "" });
          const status = row.then.status ?? 207;
          if (status !== step.expect.status) fault(`${s.id} "${c.name}" expects ${step.expect.status}, PF-2/${row.id} gives ${status}`);
        });
    }
for (const f of Object.values(spec.fixtures)) {
  if (!f.href) continue;
  const names: string[] = [];
  for (let x = f; x.key !== "root"; x = spec.fixtures[x.in]) names.unshift(x.name);
  const href = forms.evaluate(spec.rules["PF-16"].form.outputs.href, { names, directory: f.kind === "directory" });
  if (href !== f.href) fault(`fixture ${f.key} has the address ${f.href}, PF-16 gives ${href}`);
  if (f.kind === "file" && forms.evaluate(spec.rules["GE-5"].form.outputs.content_type, { name: f.name }) !== f.type) fault(`fixture ${f.key} has another type than GE-5 gives`);
}

// 7. Generated files.
if (process.argv.includes("--bare")) {
  await Bun.write(Bun.stdout, rulesDoc(spec, true));
  finish();
}
const generated: Record<string, string> = {
  "gen/spec.json": `${JSON.stringify(spec, null, 1)}\n`,
  "gen/rules.md": rulesDoc(spec),
  "gen/settings.md": settingsDoc(spec),
  "gen/conformance.md": conformance(spec),
  "README.md": readme(spec),
};
mkdirSync(join(dir, "gen"), { recursive: true });
for (const [name, text] of Object.entries(generated)) {
  const file = Bun.file(join(dir, name));
  if ((await file.exists()) && (await file.text()) === text) continue;
  if (write && !faults.length) await Bun.write(file, text);
  else fault(`${name} is stale; run the tool with --write`);
}
for (const [name, text] of Object.entries(generated)) {
  if (!name.endsWith(".md")) continue;
  // A pattern in a code span can look like a link.
  for (const [, target] of text.replace(/`[^`\n]*`/g, "").matchAll(/\]\(([^)#\s]+)(?:#[^)]*)?\)/g))
    if (!/^[a-z]+:/.test(target) && !existsSync(normalize(join(dir, dirname(name), target)))) fault(`${name} links to ${target}, which does not exist`);
}

if (!faults.length) {
  const cases = Object.values(spec.scenarios).reduce((sum, s) => sum + s.cases.length, 0);
  console.log(`ok: ${ruleIds.size} rules with ${covered} proven branches and ${Object.keys(spec.gaps).length} gaps, ${scenarioIds.size} scenarios with ${cases} cases, ${Object.keys(spec.settings).length} settings, ${Object.keys(spec.limits).length} limits, ${n} example environments`);
}
finish();
