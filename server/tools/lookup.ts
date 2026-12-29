// Filesystem probes of a running server. Run as an unprivileged user.
import assert from "node:assert/strict";
import { chmodSync, linkSync, mkdirSync, mkdtempSync, renameSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";

const binary = process.argv[2];
assert(binary, "usage: bun tools/lookup.ts <server>");
assert(process.getuid?.() !== 0, "root bypasses search permission");
const work = mkdtempSync("/tmp/teos-lookup-");
const root = `${work}/root`;
mkdirSync(root);
const address = "127.0.0.1:9098";
const log = `${work}/server.log`;
const server = Bun.spawn([binary], {
  env: { TEOS_ROOT: root, TEOS_LISTEN: address },
  stderr: Bun.file(log),
});

function request(path: string, init?: RequestInit) {
  return fetch(`http://${address}${path}`, { ...init, signal: AbortSignal.timeout(3000) });
}

async function replacements() {
  // Give a second walk enough time to observe another inode. Every rename
  // replaces a readable file atomically, so only 200 is possible.
  const dir = "/d".repeat(32);
  const name = `${dir}/film`;
  mkdirSync(root + dir, { recursive: true });
  const versions = Array.from({ length: 32 }, (_, i) => {
    const path = `${work}/v${i}`;
    const body = "x".repeat(i + 1);
    writeFileSync(path, body);
    return { path, body, ino: statSync(path, { bigint: true }).ino.toString(16) };
  });
  let count = 0;
  function replace() {
    linkSync(versions[count++ % versions.length].path, `${root}/next`);
    renameSync(`${root}/next`, root + name);
  }
  replace();
  const writer = setInterval(() => {
    for (let i = 0; i < 128; i++) replace();
  }, 1);
  try {
    for (let i = 0; i < 64; i++) {
      const response = await request(name);
      const body = await response.text();
      assert.equal(response.status, 200, `GET during rename returned ${response.status}`);
      const ino = response.headers.get("etag")?.split("-")[1];
      const version = versions.find(v => v.ino === ino);
      assert(version);
      assert.equal(response.headers.get("content-length"), String(version.body.length));
      assert.equal(body, version.body);
    }
    assert(count > 1);
  } finally {
    clearInterval(writer);
  }
  symlinkSync(versions[0].path, `${root}/next`);
  renameSync(`${root}/next`, root + name);
  const link = await request(name);
  assert.equal(link.status, 404);
  await link.text();
  renameSync(root + dir, `${root}/saved`);
  writeFileSync(`${work}/film`, "outside");
  symlinkSync(work, root + dir);
  const parent = await request(name);
  assert.equal(parent.status, 404);
  await parent.text();
  console.log("ok PA-7 PA-15 HT-27 atomic replacements and links outside the root");
}

async function rootWithoutSearch() {
  writeFileSync(`${root}/child`, "reachable");
  // PR-7 requires search at startup. PA-7 checks current permissions.
  chmodSync(root, 0o400);
  try {
    const options = await request("/", { method: "OPTIONS" });
    assert.equal(options.status, 200);
    assert.equal(options.headers.get("allow"), "OPTIONS, PROPFIND");
    await options.text();
    for (const depth of ["0", "1"]) {
      const listing = await request("/", { method: "PROPFIND", headers: { Depth: depth } });
      assert.equal(listing.status, 207);
      const xml = await listing.text();
      assert.deepEqual([...xml.matchAll(/<D:href>([^<]*)<\/D:href>/g)].map(m => m[1]), ["/"]);
    }
    const directory = await request("/");
    assert.equal(directory.status, 405);
    await directory.text();
    const child = await request("/child");
    assert.equal(child.status, 403);
    await child.text();
  } finally {
    chmodSync(root, 0o700);
  }
  // No restart. The borrowed descriptor must still name the same root.
  const again = await request("/child");
  assert.equal(again.status, 200);
  assert.equal(await again.text(), "reachable");
  console.log("ok PA-7 PF-18 root mode 0400 and reuse after restoring search");
}

try {
  const until = Date.now() + 3000;
  while (!(await Bun.file(log).text()).includes('"event":"listening"')) {
    assert(server.exitCode === null && Date.now() < until, "server did not start");
    await Bun.sleep(10);
  }
  await replacements();
  await rootWithoutSearch();
} finally {
  server.kill("SIGTERM");
  const timer = setTimeout(() => server.kill("SIGKILL"), 3000);
  await server.exited;
  clearTimeout(timer);
  rmSync(work, { recursive: true, force: true });
}
