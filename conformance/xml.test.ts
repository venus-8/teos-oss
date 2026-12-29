import { expect, test } from "bun:test";
import { parseXml } from "./xml";

const parse = (s: string | Buffer) => parseXml(Buffer.from(s as string));

test("good document", () => {
  const r = parse('<?xml version="1.0" encoding="utf-8"?>\n<D:a xmlns:D="DAV:"><!-- c --><D:b x="&lt;">&amp;&#x41;<![CDATA[<]]></D:b><c xmlns="urn:x"/></D:a>\n');
  expect(r.problems).toEqual([]);
  const b = r.root!.children[0] as any;
  expect([b.ns, b.local, b.children.join("")]).toEqual(["DAV:", "b", "&A<"]);
  expect((r.root!.children[1] as any).ns).toBe("urn:x");
});

test.each([
  "<a><b></a></b>", "<a>", "<a/><a/>", "<a/>x", "<D:a/>", "<a x=1/>", '<a x="1" x="2"/>', '<a x="<"/>', "<a>&nbsp;</a>",
  "<a>&</a>", "<a>]]></a>", "<a>\u0001</a>", "<a>\uffff</a>", "<a>&#1;</a>", "<a><!-- -- --></a>", " <?xml version=\"1.0\"?><a/>",
  '<?xml version="1.0" encoding="latin-1"?><a/>', "<!DOCTYPE a><a/>", '<a xmlns:p=""/>', '<a xmlns:p="u" xmlns:q="u" p:x="1" q:x="2"/>', "<1a/>", "",
])("planted defect %p", (s) => {
  expect(parse(s).problems.length).toBe(1);
});

test("bytes that are not UTF-8", () => {
  expect(parse(Buffer.from([0x3c, 0x61, 0x3e, 0xff, 0x3c, 0x2f, 0x61, 0x3e])).problems).toEqual(["xml: not UTF-8"]);
});
