// Evaluates the forms of rules: grammars, tables and formulas.

export type Grammar = { pattern?: string; abnf?: string; text: string; parts?: Record<string, string>; yes: string[]; no: string[]; basis?: string };
export type Given = Record<string, any>;
export type Row = { id: string; when: Record<string, any>; then: any; examples: Given[] };
export type Form = { kind: string; [k: string]: any };

const ipv6 = (t: string) => {
  try {
    return t.includes(":") && new URL(`http://[${t}]/`).hostname.length > 0;
  } catch {
    return false;
  }
};
const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
function dateExists(t: string) {
  const month = months.findIndex((m) => t.includes(m));
  const day = Number(/(?:, |[a-z] )([ 0-9][0-9])/.exec(t)?.[1]);
  const [h, m, s] = /([0-9]{2}):([0-9]{2}):([0-9]{2})/.exec(t)!.slice(1).map(Number);
  const year = Number(/([0-9]{4})(?: GMT)?$/.exec(t)?.[1] ?? 2000);
  return day >= 1 && day <= new Date(Date.UTC(year, month + 1, 0)).getUTCDate() && h < 24 && m < 60 && s <= 60;
}

export class Forms {
  constructor(private grammars: Record<string, Grammar>, private spec: { mime: { fallback: string; by_extension: Record<string, string> }; settings: Record<string, any> }) {}

  regexp(name: string): RegExp {
    let p = this.grammars[name].pattern!;
    let flags = "su";
    if (p.startsWith("(?i)")) [p, flags] = [p.slice(4), "siu"];
    // The dialects differ in the names of groups, in code points and in a flag for one group.
    p = p.replaceAll("(?P<", "(?<").replace(/\\x\{([0-9a-f]+)\}/g, "\\u{$1}").replace(/\(\?i:([a-z]+)\)/g, (_, w) => `(?:${[...w].map((c) => `[${c}${c.toUpperCase()}]`).join("")})`);
    return new RegExp(p, flags);
  }
  match(name: string, text: string): RegExpExecArray | null {
    const g = this.grammars[name];
    const m = this.regexp(name).exec(text);
    if (!m) return null;
    for (const [part, valid] of Object.entries(g.parts ?? {})) {
      const t = part === "whole" ? text : m.groups?.[part];
      if (t === undefined) continue;
      if (valid.startsWith("IPv6") ? !ipv6(t) : !dateExists(t)) return null;
    }
    return m;
  }

  number(n: any, given: Given): number {
    if (typeof n === "number") return n;
    if ("limit" in n) return n.value;
    if ("setting" in n) return Number(this.spec.settings[n.setting].default);
    return Number(given[n.input]);
  }
  holds(cond: any, value: any, given: Given): boolean {
    if (cond === null || typeof cond !== "object" || Array.isArray(cond)) return JSON.stringify(cond) === JSON.stringify(value);
    const [op, arg] = Object.entries(cond)[0] as [string, any];
    switch (op) {
      case "in": return arg.some((a: any) => JSON.stringify(a) === JSON.stringify(value));
      case "not": return !this.holds(arg, value, given);
      case "above": return value > this.number(arg, given);
      case "at_most": return value <= this.number(arg, given);
      case "below": return value < this.number(arg, given);
      case "at_least": return value >= this.number(arg, given);
      case "matches": return this.match(arg, value) !== null;
      case "fails": return this.match(arg, value) === null;
      case "has": return value.some((v: string) => this.match(arg, v) !== null);
    }
    throw new Error(`unknown condition ${op}`);
  }
  row(form: Form, given: Given): Row {
    const all = { ...form.usual, ...given };
    for (const r of form.rows as Row[]) {
      const ok = Object.entries(r.when).every(([input, cond]) => {
        if (!(input in all)) throw new Error(`the input ${input} is not given for row ${r.id}`);
        return this.holds(cond, all[input], all);
      });
      if (ok) return r;
    }
    throw new Error("no row holds");
  }

  // The functions of vocabulary.functions. Texts are UTF-8 here; percent_encode_each works on their bytes.
  functions = {
    min: Math.min, max: Math.max, floor: Math.floor,
    text: (x: number) => String(x),
    drop_prefix: (t: string, p: string) => (t.startsWith(p) ? t.slice(p.length) : t),
    drop_suffix: (t: string, p: string) => (t.endsWith(p) ? t.slice(0, -p.length) : t),
    ends_with: (t: string, p: string) => t.endsWith(p),
    split: (t: string, p: string) => t.split(p),
    strong_member: (l: string[], t: string) => Array.isArray(l) && !t.startsWith("W/") && l.includes(t),
    weak_member: (l: string[], t: string) => Array.isArray(l) && l.some((m) => m.replace(/^W\//, "") === t.replace(/^W\//, "")),
    percent_decode: (t: string) => decodeURIComponent(t),
    percent_encode_each: (l: string[], keep: string) =>
      l.map((t) => [...new TextEncoder().encode(t)].map((b) => (new RegExp(`^${keep}$`).test(String.fromCharCode(b)) ? String.fromCharCode(b) : `%${b.toString(16).toUpperCase().padStart(2, "0")}`)).join("")),
    sort_bytes: (l: string[]) => [...l].sort((a, b) => Buffer.compare(Buffer.from(a), Buffer.from(b))),
    join: (l: string[], p: string) => l.join(p),
    count: (l: unknown[]) => l.length,
    lower: (t: string | null) => t && t.replace(/[A-Z]/g, (c) => c.toLowerCase()),
    part: (t: string, g: string, p: string) => this.match(g, t)?.groups?.[p] ?? null,
    mime: (e: string | null) => this.spec.mime.by_extension[e ?? ""] ?? this.spec.mime.fallback,
    default: (s: string) => this.spec.settings[s].default ?? null,
    list_members: (t: string) => (t.match(/(?:"[^"]*"|[^,"]|"(?=[^"]*$))+/g) ?? []).map((m) => m.replace(/^[ \t]+|[ \t]+$/g, "")).filter(Boolean),
    while_matches: (l: string[], g: string) => { const i = l.findIndex((m) => !this.match(g, m)); return i < 0 ? l : l.slice(0, i); },
  };
  evaluate(expr: string, given: Given): any {
    const names = Object.keys(this.functions).map((n) => (n === "default" ? "default_" : n));
    const body = expr.replace(/\bdefault\(/g, "default_(");
    return new Function(...names, ...Object.keys(given), `return (${body});`)(...Object.values(this.functions), ...Object.values(given));
  }
}

// The branches of a rule that a case has to prove, and for a comparison with a reference the two numbers
// next to it, one on each side.
export function branches(id: string, form: Form): { id: string; row: string; input?: string; op?: string; ref?: any; side?: "in" | "out" }[] {
  if (form.kind === "order") return form.checks.map((c: any) => ({ id: `${id}/${c.id}`, row: c.id }));
  if (form.kind === "grammar") return [...form.alternatives.map((a: any) => ({ id: `${id}/${a.id}`, row: a.id })), { id: `${id}/otherwise`, row: "otherwise" }];
  if (form.kind !== "table") return [];
  return (form.rows as Row[]).flatMap((r) => [
    { id: `${id}/${r.id}`, row: r.id },
    ...Object.entries(r.when).flatMap(([input, cond]) => {
      const [op, ref] = cond && typeof cond === "object" && !Array.isArray(cond) ? (Object.entries(cond)[0] as [string, any]) : ["", null];
      if (!["above", "at_most", "below", "at_least"].includes(op) || typeof ref !== "object") return [];
      return (["in", "out"] as const).map((side) => ({ id: `${id}/${r.id}/${side}`, row: r.id, input, op, ref, side }));
    }),
  ]);
}
export const edge = (op: string, side: "in" | "out", n: number) =>
  ({ above: { in: n + 1, out: n }, at_most: { in: n, out: n + 1 }, below: { in: n - 1, out: n }, at_least: { in: n, out: n - 1 } })[op]![side];
