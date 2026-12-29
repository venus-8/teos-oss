import { expect, test } from "bun:test";
import { checkListing, parseListing } from "./listing";
import { numberedName } from "./tree";
import type { Reply } from "./types";

const spec = await Bun.file(new URL("../spec/gen/spec.json", import.meta.url)).json();
const reply = (xml: string): Reply => ({
  status: 207, reason: "Multi-Status", statusLine: "HTTP/1.1 207 Multi-Status",
  headers: [["Content-Type", "application/xml; charset=utf-8"], ["Date", "Tue, 02 Jan 2024 03:04:05 GMT"]],
  rawHead: new Uint8Array(), body: Buffer.from(xml), bodyComplete: true, method: "PROPFIND",
  times: { sent: 0, firstByte: 0, lastByte: 0 }, closed: "no", interim: [],
});
const doc = (inner: string) => `<?xml version="1.0"?><D:multistatus xmlns:D="DAV:">\n ${inner}</D:multistatus>`;
const response = (href: string, found: string, missing = "") =>
  `<D:response><D:href>${href}</D:href><D:propstat><D:prop>${found}</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>` +
  (missing ? `<D:propstat><D:prop>${missing}</D:prop><D:status>HTTP/1.1 404 Not Found</D:status></D:propstat>` : "") + "</D:response>\n";

const expected = { entries: [{ href: "/films/", found: { "{DAV:}resourcetype": { element: "{DAV:}collection" }, "{DAV:}displayname": "films" }, missing: ["{}plain"] }] };
const good = response("/films/", "<D:resourcetype> <D:collection/> </D:resourcetype><D:displayname>films</D:displayname>", "<plain/>");

test("entries", () => {
  expect(checkListing(reply(doc(good)), expected, { spec })).toEqual([]);
  expect(parseListing(reply(doc(good))).entries[0]!.href).toBe("/films/");
});

test.each([
  ["href after propstat", /(<D:href>[^<]*<\/D:href>)(<D:propstat>.*?<\/D:propstat>)/, "href is not the first"],
  ["status before prop", /(<D:prop>.*?<\/D:prop>)(<D:status>[^<]*<\/D:status>)/, "status stands before prop"],
] as [string, RegExp, string][])("order: %s", (_, pair, problem) => {
  const moved = good.replace(pair, "$2$1");
  expect(moved).not.toBe(good);
  expect(checkListing(reply(doc(moved)), expected, { spec }).join()).toContain(problem);
});

test("the two propstat in either order", () => {
  const swapped = good.replace(/(<D:propstat>.*?<\/D:propstat>)(<D:propstat>.*?<\/D:propstat>)/, "$2$1");
  expect(swapped).not.toBe(good);
  expect(checkListing(reply(doc(swapped)), expected, { spec })).toEqual([]);
});

test.each([
  good.replace(">films<", "> films<"),good.replace("<D:collection/>", ""), good.replace("<D:collection/>", "<D:collection/><D:x/>"),
  good.replace("<plain/>", "<plain>1</plain>"), good.replace("<plain/>", "<plain/><other/>"), good.replace("</D:displayname>", "</D:displayname><D:getetag/>"),
  good.replace("200 OK", "200 Ok"), good.replace("<D:href>/films/", "<D:href>/films"), good + good, "", "junk" + good,
  good.replace("<D:href>", "<D:responsedescription/><D:href>"),
])("planted defect %#", (inner) => {
  expect(checkListing(reply(doc(inner)), expected, { spec }).length).toBeGreaterThan(0);
});

const dir = response("/crowd/", "");
const file = (n: number) => response("/crowd/" + numberedName(n), "");
const extra = (length: string, type = "application/octet-stream") => response("/crowd/entry-01.tmp",
  `<D:displayname>entry-01.tmp</D:displayname><D:resourcetype/><D:getcontentlength>${length}</D:getcontentlength><D:getlastmodified>Tue, 02 Jan 2024 03:04:05 GMT</D:getlastmodified><D:getcontenttype>${type}</D:getcontenttype><D:getetag>"a"</D:getetag>`);
const many = { count: 3, extra: "^/crowd/entry-0[1-5]\\.(tmp|new)$" };
const run = (inner: string, more = {}) => checkListing(reply(doc(inner)), many, { spec, target: "/crowd/", ...more });

test("count and extra", () => {
  expect(run(dir + file(0) + file(1))).toEqual([]);
  // entry-00001.txt < entry-01.tmp by bytes
  expect(run(dir + file(0) + file(1) + extra("1"))).toEqual([]);
  expect(run(dir + file(0))).not.toEqual([]);
  expect(run(dir + file(1) + file(0))).not.toEqual([]);
  expect(run(dir + extra("1") + file(0) + file(1))).not.toEqual([]);
  expect(run(dir + file(0) + file(1) + extra("1") + extra("1"))).not.toEqual([]);
  expect(run(dir + file(0) + file(1) + extra("2"))).not.toEqual([]);
  expect(run(dir + file(0) + file(1) + extra("1", "text/plain"))).not.toEqual([]);
  expect(run(dir + file(0) + file(1) + extra("0"), { extraOk: () => false })).not.toEqual([]);
});
