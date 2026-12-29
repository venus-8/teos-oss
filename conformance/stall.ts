// SC-54: only after admission has been probed can this socket be read.
import { checkReplyAlways } from "./always";
import { Conn, Ended, LOOKAHEAD, readBody, readHead } from "./client";
import { bytesOf, header, re2 } from "./match";
import type { Exchange } from "./steps";
import type { Tree } from "./tree";

export class StallFailure extends Error {}

/** A prefix must still admit a completion under the status and header grammars. */
export function checkPrefix(spec: any, status: number, bytes: Uint8Array) {
  const text = Buffer.from(bytes).toString("latin1");
  const lead = `${spec.scenarios["SC-1"].always.version_line} ${status} `;
  if (text.length < lead.length && lead.startsWith(text)) return;
  const lines = text.split("\r\n");
  const first = lines.shift()!;
  const unfinished = !lines.length && first.endsWith("\r") ? first.slice(0, -1) : first;
  if (!unfinished.startsWith(lead) || !re2(spec.grammars.status_line.pattern).test(unfinished))
    throw new StallFailure(`bad prefix of status ${status}`);
  const grammar = re2(spec.grammars.header_line.pattern);
  const always = spec.scenarios["SC-1"].always;
  const seen = new Set<string>();
  for (const [i, line] of lines.entries()) {
    const last = i === lines.length - 1;
    if (last && (line === "" || line === "\r")) break;
    const field = last && line.endsWith("\r") ? line.slice(0, -1) : line;
    if (last && !line.includes(":") && !line.endsWith("\r") && grammar.test(field + ":")
      && !always.forbidden_prefixes.some((f: string) => field.toLowerCase().startsWith(f.toLowerCase()))) break;
    const name = grammar.exec(field)?.groups?.name?.toLowerCase();
    if (!name) throw new StallFailure(`invalid header prefix on ${status}`);
    if (seen.has(name) || (status === 100 && name === "content-length")
      || always.forbidden.some((f: string) => f.toLowerCase() === name)
      || always.forbidden_prefixes.some((f: string) => name.startsWith(f.toLowerCase())))
      throw new StallFailure(`duplicate or forbidden header ${name} on ${status}`);
    seen.add(name);
  }
}

export async function drainTrial(conn: Conn, spec: any, tree: Tree, step: any, n: number, deadline: number) {
  const exchanges: Exchange[] = [];
  const file = step.file, size = tree.fileSize(file);
  const range = { first: 0, last: n - 1 };
  const [nextMethod, nextTarget] = Buffer.from(bytesOf(step.next)).toString("latin1").split(" ");
  let following = 0, wholeContinue = false;
  conn.cap = LOOKAHEAD;

  async function message(status: number): Promise<boolean> {
    const method = status === 206 ? "GET" : nextMethod!;
    const target = status === 206 ? spec.fixtures[file].href : nextTarget!;
    const ex: Exchange = {
      status, method, target, range: status === 206 ? range : null, declared: status === 206 ? n : status === 200 ? size : 0,
      received: 0, left: false, lastByte: 0,
    };
    let head;
    try { head = await readHead(conn, method, conn.lastSentAt, deadline); }
    catch (e) {
      if (!(e instanceof Ended)) throw e;
      if (!e.got && status !== 206) return false;
      if (status === 206 && !e.got && e.how !== "reset") throw new StallFailure("missing 206");
      checkPrefix(spec, status, e.prefix);
      if (status !== 206) following += e.got;
      // With the pipelined input still unread a reset can discard part of
      // the range, even the header. Its logged count then sets the next N.
      if (status !== 100) exchanges.push({ ...ex, headCut: status !== 206 || e.how !== "reset" });
      return false;
    }
    const { reply, length } = head;
    if (reply.status !== status) throw new StallFailure(`expected ${status}, got ${reply.status}`);
    if (length === null || (status !== 408 && length !== ex.declared)) throw new StallFailure(`wrong length for ${status}: ${length}`);
    if (status === 206 && header(reply.headers, "Content-Range")[0] !== `bytes 0-${n - 1}/${size}`)
      throw new StallFailure("wrong Content-Range on 206");
    ex.declared = length;
    const body: Uint8Array[] = [];
    const got = await readBody(conn, length, chunk => {
      if (status === 408) body.push(chunk);
      else if (!tree.compareFile(file, ex.received, chunk)) throw new StallFailure(`${status} differs from ${file} near ${ex.received}`);
      ex.received += chunk.length;
    }, () => deadline);
    ex.lastByte = got.lastAt || reply.times.lastByte;
    reply.body = Buffer.concat(body);
    reply.bodyComplete = !got.ended;
    const problems = checkReplyAlways(reply, { spec, tree, cut: got.ended, received: ex.received, serverClosed: status === 408 });
    if (problems.length) throw new StallFailure(problems.join("; "));
    if (status !== 206) following += reply.rawHead.length + ex.received;
    if (status !== 100) exchanges.push(ex);
    return !got.ended;
  }

  if (await message(206)) {
    if (await message(step.blocked) && step.blocked === 100) {
      wholeContinue = true;
      await message(408);
    }
    if (await conn.take(1, deadline)) throw new StallFailure("unexpected bytes after pipeline");
    if (conn.end?.how !== "fin") throw new StallFailure("reset after a completed range");
  }
  return { exchanges, following, wholeContinue };
}
