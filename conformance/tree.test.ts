import { expect, test } from "bun:test";
import fs from "node:fs";
import { buildTree, compareTree, rememberTree, removeTree, shortPath } from "./tree";

const spec = await Bun.file(new URL("../spec/gen/spec.json", import.meta.url)).json();

test("a hole and written zeros are equal by content, any other byte is not", () => {
  const work = fs.mkdtempSync("/tmp/teos-holes-");
  try {
    const file = `${work}/f`;
    const size = 24 * 1048576 + 5;
    const stamp = new Date("2024-01-02T03:04:05Z");
    const settle = () => { fs.utimesSync(file, stamp, stamp); fs.utimesSync(work, stamp, stamp); };
    const put = (bytes: Buffer, at: number) => {
      const fd = fs.openSync(file, "r+");
      fs.writeSync(fd, bytes, 0, bytes.length, at);
      fs.closeSync(fd);
      settle();
    };
    fs.writeFileSync(file, "");
    fs.truncateSync(file, size);
    put(Buffer.from("marker"), 9 * 1048576 + 3);
    put(Buffer.from("end"), size - 3);
    const sparse = rememberTree(work);
    expect(fs.statSync(file).blocks * 512).toBeLessThan(1048576);

    put(Buffer.alloc(9 * 1048576), 0);
    expect(fs.statSync(file).blocks * 512).toBeGreaterThan(8 * 1048576);
    expect(compareTree(sparse, work)).toEqual([]);

    const changed = ['tree: content of "f" changed'];
    for (const at of [0, 5 * 1048576, 9 * 1048576 + 3, 20 * 1048576, size - 1]) {
      const was = Buffer.alloc(1);
      const fd = fs.openSync(file, "r");
      fs.readSync(fd, was, 0, 1, at);
      fs.closeSync(fd);
      put(Buffer.from([was[0]! ^ 1]), at);
      expect([at, compareTree(sparse, work)]).toEqual([at, changed]);
      put(was, at);
    }
    put(Buffer.alloc(6), 9 * 1048576 + 3); // data turned into zeros
    expect(compareTree(sparse, work)).toEqual(changed);
  } finally {
    removeTree(work);
  }
});

test("build, compare, planted changes, remove", async () => {
  const work = fs.mkdtempSync("/tmp/teos-tree-");
  try {
    const tree = await buildTree(spec, work);
    const at = (p: string) => `${tree.root}/${p}`;
    expect(fs.statSync(at("huge.mkv")).size).toBe(5368709120);
    expect(fs.statSync(at("huge.mkv")).blocks * 512).toBeLessThan(1 << 20);
    expect(fs.statSync(at("locked.mkv")).mode & 0o777).toBe(0);
    expect(fs.statSync(at("epoch.txt")).mtimeMs).toBe(0);
    expect(fs.statSync(at("future.txt")).mtimeMs).toBe(4102444800000);
    expect(fs.statSync(at("video.mkv")).mtimeMs).toBe(Date.parse("2024-01-02T03:04:05.250Z"));
    expect(fs.statSync(at("films")).mtimeMs).toBe(Date.parse("2024-01-02T03:04:05.250Z"));
    expect(fs.statSync(at("pipe")).isFIFO()).toBe(true);
    expect(fs.statSync(at("socket")).isSocket()).toBe(true);
    expect(fs.existsSync(Buffer.from(at("films/bad\xff.mkv"), "latin1"))).toBe(true);
    expect(fs.readdirSync(at("crowd")).length).toBe(spec.fixtures.crowd.numbered);
    expect(fs.readlinkSync(`${work}/root-link`)).toBe("root");

    expect([...tree.fileBytes("video", 250, 252)]).toEqual([250, 0, 1]);
    expect(tree.fileBytes("huge", 5368709104).toString()).toBe("teos-end-of-file");
    expect([...tree.fileBytes("video.mkv", 0, 2)]).toEqual([0, 1, 2]);
    expect(tree.compareFile("video", 0, fs.readFileSync(at("video.mkv")))).toBe(true);
    expect(tree.compareFile("video", 1, new Uint8Array([1, 2, 4]))).toBe(false);
    expect(tree.compareFile("video", 1048575, new Uint8Array([0, 0]))).toBe(false);

    const before = rememberTree(tree.root);
    expect(before.size).toBeGreaterThan(spec.fixtures.crowd.numbered);
    expect(compareTree(before, tree.root)).toEqual([]);
    expect(fs.statSync(at("locked.mkv")).mode & 0o777).toBe(0);

    fs.chmodSync(at("video.mkv"), 0o600);
    fs.writeFileSync(at("scratch/new"), "x");
    fs.rmSync(at("metrics"));
    const problems = compareTree(before, tree.root).join("\n");
    expect(problems).toContain('mode of "video.mkv"');
    expect(problems).toContain('"scratch/new" is new');
    expect(problems).toContain('"metrics" is gone');

    // longer than PATH_MAX, and a name that is not UTF-8
    let rel = "scratch";
    for (let i = 0; i < 30; i++) {
      rel += "/" + "d".repeat(200);
      const s = shortPath(tree.root, rel);
      fs.mkdirSync(s.path);
      s.close();
    }
    const s = shortPath(tree.root, Buffer.concat([Buffer.from(rel + "/f"), Buffer.from([0xff])]));
    fs.writeFileSync(s.path, "deep");
    s.close();
    expect(rel.length).toBeGreaterThan(6000);
    const deep = rememberTree(tree.root);
    expect(compareTree(deep, tree.root)).toEqual([]);
    const t = shortPath(tree.root, Buffer.concat([Buffer.from(rel + "/f"), Buffer.from([0xff])]));
    fs.writeFileSync(t.path, "DEEP");
    t.close();
    expect(compareTree(deep, tree.root).join()).toContain("content");
  } finally {
    removeTree(work);
  }
  expect(fs.existsSync(work)).toBe(false);
}, 120000);
