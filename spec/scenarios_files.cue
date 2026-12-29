// Scenarios: paths and the file tree, PROPFIND, GET and HEAD.
package teos

import (
	"encoding/hex"
	"strings"
	"time"
)

_xml: "<?xml version=\"1.0\" encoding=\"utf-8\"?>"

// The time of the video and of its neighbours, one second before and after, for the condition headers.
_time: {
	at:     "2024-01-02T03:04:05.250Z"
	before: "2024-01-02T03:04:04.250Z"
	after:  "2024-01-02T03:04:06.250Z"
	at:     fixtures.video.mtime
}
_http_date: {for k, t in _time {(k): time.FormatString("Mon, 02 Jan 2006 15:04:05", t) + " GMT"}}

// A valid body in UTF-16, with its byte order mark.
_utf16: {
	little: "fffe" + strings.Join([for c in strings.Split(_allprop, "") {hex.Encode(c) + "00"}], "")
	big:    "feff" + strings.Join([for c in strings.Split(_allprop, "") {"00" + hex.Encode(c)}], "")
}

scenarios: {
	"SC-20": {
		title:  "Paths that are refused"
		proves: ["HT-1", "PA-1", "PA-4"]
		tree:   ["secret", "films", "bad_utf", "control_character", "noncharacter"]
		cases: [
			for p in [
				"/%", "/%2", "/%zz", "/films/%2", "/%%41",
				"//", "//films/", "/films//a.srt", "/films//",
				"/.", "/..", "/films/.", "/films/./a.srt", "/films/..", "/../outside/secret.txt",
				"/films/../../outside/secret.txt", "/%2e%2e/outside/secret.txt", "/%2E%2e%2foutside%2fsecret.txt",
				"/films%2Fa.srt", "/films/%00", "/video.mkv%00.txt", "/films/%0A", "/films/%7F",
				"/films/%C3", "/films/%ED%A0%80", "/films/%C0%AE%C0%AE/", "/films/bad%FF.mkv",
				fixtures.control_character.href, fixtures.noncharacter.href, "/films/%EF%BF%BE",
			] {
				{name: p, steps: [for m in _methods {
					{do: "request", on: "a", method: m, target: p, headers: ["Depth: 0"], expect: {status: 400, connection: "open"}}
				}]}
			},
		]
	}

	"SC-21": {
		title:  "Names match byte for byte"
		proves: ["PA-1", "PA-6", "PA-7", "PF-18"]
		tree:   ["upper", "composed", "decomposed", "special", "cyrillic", "hidden", "partial", "subtitle", "spaces"]
		cases: [
			for k in ["upper", "composed", "decomposed", "special", "cyrillic", "hidden", "partial", "subtitle", "spaces"] {
				{name: k, steps: [{do: "request", target: fixtures[k].href, expect: _whole[k]}]}
			},
			{name: "lower-case hexadecimal digits", steps: [{do: "request", target: strings.ToLower(fixtures.cyrillic.href), expect: _whole.cyrillic}]},
			{name: "letters that need no encoding", steps: [{do: "request", target: "/%66ilms/%61.srt", expect: _whole.subtitle}]},
			{name: "characters sent as themselves", steps: [{do: "request", target: "/films/a%20b%20&%20(c)%20[d]%20%25%23%3F+'\"<>\\;=%2541.mkv", expect: _whole.special}]},
			for p in ["/films/upper.mkv", "/Films/a.srt", "/films/a.srt/x", "/films/missing", "/films/\(strings.Repeat("a", 300))", "/films/a%20b%20&%20(c)%20[d]%20%25%23%3F+'\"<>\\;=%41.mkv"] {
				{name: "missing \(strings.SliceRunes(p, 0, 12))", steps: [for m in _methods {
					{do: "request", method: m, target: p, headers: ["Depth: 0"], expect: status: 404}
				}]}
			},
		]
	}

	"SC-22": {
		title:  "The trailing slash"
		proves: ["PA-1", "PA-7", "GE-1"]
		tree:   ["films", "video", "locked_file"]
		cases: [
			for p in ["/films", "/films/"] {
				{name: p, steps: [
					{do: "request", method: "PROPFIND", target: p, headers: ["Depth: 1"], expect: {shape: "listing", listing: entries: _listing.films}},
					{do: "request", method: "OPTIONS", target: p, expect: shape: "options_directory"},
					{do: "request", target: p, expect: shape: "directory_refused"},
				]}
			},
			for p in ["\(fixtures.video.href)/", "\(fixtures.locked_file.href)/"] {
				{name: p, steps: [for m in _methods {{do: "request", method: m, target: p, headers: ["Depth: 0"], expect: status: 404}}]}
			},
		]
	}

	"SC-23": {
		title:  "Links and special entries"
		proves: ["PA-7", "PF-18", "CN-15"]
		tree:   ["root", "films", "link_file", "link_out", "link_directory", "link_outside", "link_dangling", "fifo", "socket", "bad_utf", "control_character", "noncharacter"]
		cases: [
			for p in [
				for k in ["link_file", "link_out", "link_directory", "link_outside", "link_dangling", "fifo", "socket"] {fixtures[k].href},
				"/link-directory/", "/link-directory/a.srt", "/link-outside/secret.txt",
			] {
				{name: p, steps: [for m in _methods {{do: "request", method: m, target: p, headers: ["Depth: 0"], expect: status: 404}}]}
			},
			for k in ["root", "films"] {
				{name: "not listed in \(k)", steps: [{do: "request", method: "PROPFIND", target: fixtures[k].href, headers: ["Depth: 1"], expect: {shape: "listing", listing: entries: _listing[k]}}]}
			},
		]
	}

	"SC-24": {
		title:        "A link that takes the place of a directory while requests run"
		proves:       ["PA-7", "HT-34"]
		tree:         ["scratch", "outside", "secret"]
		changes_tree: true
		cases: [{name: "swap", steps: [
			{do: "directory", path: "scratch/inside"},
			{do: "write", path: "scratch/inside/secret.txt", text: "inside"},
			{do: "link", path: "scratch/link", to: "../../outside"},
			{do: "request", target: "/scratch/inside/secret.txt", expect: {status: 200, body: text: "inside"}},
			{do: "request", target: "/scratch/link/secret.txt", expect: status: 404},
			{do: "rename", path: "scratch/link", to: "scratch/d"},
			{do: "request", target: "/scratch/d/secret.txt", expect: status: 404},
			{do: "rename", path: "scratch/d", to: "scratch/link"},
			{do: "parallel", tracks: [
				[{do: "repeat", seconds: 10, steps: [
					{do: "rename", path: "scratch/inside", to: "scratch/d"},
					{do: "rename", path: "scratch/d", to: "scratch/inside"},
					{do: "rename", path: "scratch/link", to: "scratch/d"},
					{do: "rename", path: "scratch/d", to: "scratch/link"},
				]}],
				for i in [1, 2, 3, 4] {
					[{do: "repeat", seconds: 10, steps: [{do: "request", on: "r\(i)", target: "/scratch/d/secret.txt", expect: {status: [200, 404], body: text_of_200: "inside"}}]}]
				},
			]},
			{do: "rename", path: "scratch/inside", to: "scratch/d"},
			{do: "request", target: "/scratch/d/secret.txt", expect: {status: 200, body: text: "inside"}},
			{do: "survives"},
		]}]
	}

	"SC-56": {
		title:        "A directory becomes a link and its file becomes a directory"
		proves:       ["PA-7", "PA-15", "GE-1", "GE-24", "HT-27", "HT-34"]
		tree:         ["scratch", "outside", "secret", "video"]
		changes_tree: true
		let Target = "/scratch/d/secret.txt"
		let Inside = {do: "request", target: Target, expect: {status: 200, body: text: "inside"}}
		let Change = [
			{do: "rename", path: "scratch/d/secret.txt", to: "scratch/file"},
			{do: "rename", path: "scratch/dir", to: "scratch/d/secret.txt"},
			{do: "rename", path: "scratch/d", to: "scratch/parked"},
			{do: "rename", path: "scratch/link", to: "scratch/d"},
			{do: "rename", path: "scratch/d", to: "scratch/link"},
			{do: "rename", path: "scratch/parked", to: "scratch/d"},
			{do: "rename", path: "scratch/d/secret.txt", to: "scratch/dir"},
			{do: "rename", path: "scratch/file", to: "scratch/d/secret.txt"},
		]
		cases: [{name: "replace both segments during GET", steps: [
			{do: "directory", path: "scratch/d"},
			{do: "directory", path: "scratch/dir"},
			{do: "write", path: "scratch/d/secret.txt", text: "inside"},
			{do: "link", path: "scratch/link", to: "../../outside"},
			Inside,
			Change[0], Change[1],
			{do: "request", target: Target, expect: shape: "directory_refused"},
			Change[2], Change[3],
			{do: "request", target: Target, expect: status: 404},
			Change[4], Change[5], Change[6], Change[7],
			{do: "parallel", tracks: [
				[{do: "repeat", seconds: 10, steps: Change}],
				for i in [1, 2, 3, 4] {
					[{do: "repeat", seconds: 10, steps: [
						{do: "request", on: "reader\(i)", target: Target, expect: {status: [200, 404, 405], body: text_of_200: "inside", connection: "open"}},
					]}]
				},
			]},
			Inside,
			{do: "survives"},
		]}]
	}

	"SC-25": {
		title:  "Permissions"
		proves: ["HT-1", "PA-7", "PF-18"]
		tree:   ["root", "locked_file", "locked_directory", "locked_child", "search_only", "search_child", "names_only", "names_child"]
		cases: [
			for k in ["locked_file", "locked_directory", "locked_child", "search_only", "names_child"] {
				{name: k, steps: [for m in _methods {{do: "request", method: m, target: fixtures[k].href, headers: ["Depth: 1"], expect: status: 403}}]}
			},
			for p in ["/locked/missing", "/names-only/missing"] {
				{name: p, steps: [for m in _methods {{do: "request", method: m, target: p, headers: ["Depth: 1"], expect: status: 403}}]}
			},
			{name: "missing below a directory that may only be searched", steps: [{do: "request", target: "/search-only/missing", expect: status: 404}]},
			{name: "below a directory that may only be searched", steps: [
				{do: "request", target: fixtures.search_child.href, expect: _whole.search_child},
				{do: "request", method: "PROPFIND", target: fixtures.search_child.href, headers: ["Depth: 1"], expect: {shape: "listing", listing: entries: [_entry.search_child]}},
			]},
			{name: "a directory whose entries have no metadata", steps: [{do: "request", method: "PROPFIND", target: "/names-only/", headers: ["Depth: 1"], expect: {shape: "listing", listing: entries: [_entry.names_only]}}]},
			{name: "closed entries are listed", steps: [{do: "request", method: "PROPFIND", target: "/", headers: ["Depth: 1"], expect: {shape: "listing", listing: entries: _listing.root}}]},
		]
	}

	"SC-26": {
		title:        "The tree changes"
		proves:       ["PA-15", "PF-18", "GE-4", "GE-7", "HT-34"]
		tree:         ["scratch", "crowd", "video", "subtitle"]
		changes_tree: true
		let List = {do: "request", method: "PROPFIND", target: "/scratch/", headers: ["Depth: 1"]}
		let Dir = {href: "/scratch/", found: {"{DAV:}displayname": "scratch", "{DAV:}resourcetype": element: "{DAV:}collection", "{DAV:}getlastmodified": pattern: _date}}
		let File = {n: string, s: string, e: {href: "/scratch/\(n)", found: {"{DAV:}displayname": n, "{DAV:}resourcetype": "", "{DAV:}getcontentlength": s, "{DAV:}getlastmodified": pattern: _date, "{DAV:}getcontenttype": fixtures.video.type, "{DAV:}getetag": pattern: _etag}}}
		cases: [
			{name: "each step is seen", steps: [
				List & {expect: {shape: "listing", listing: entries: [Dir]}},
				{do: "write", path: "scratch/a.mkv", text: "12345"},
				List & {expect: {shape: "listing", listing: entries: [Dir, (File & {n: "a.mkv", s: "5"}).e]}},
				{do: "append", path: "scratch/a.mkv", bytes: 5},
				List & {expect: {shape: "listing", listing: entries: [Dir, (File & {n: "a.mkv", s: "10"}).e]}},
				{do: "request", method: "HEAD", target: "/scratch/a.mkv", expect: {shape: "file", headers: "Content-Length": "10"}},
				{do: "rename", path: "scratch/a.mkv", to: "scratch/b.mkv"},
				List & {expect: {shape: "listing", listing: entries: [Dir, (File & {n: "b.mkv", s: "10"}).e]}},
				{do: "request", method: "HEAD", target: "/scratch/a.mkv", expect: status: 404},
				{do: "remove", path: "scratch/b.mkv"},
				List & {expect: {shape: "listing", listing: entries: [Dir]}},
				{do: "request", method: "HEAD", target: "/scratch/b.mkv", expect: status: 404},
			]},
			{name: "the entity tag", steps: [
				{do: "write", path: "scratch/t.mkv", text: "12345", mtime: _time.at},
				{do: "request", method: "HEAD", target: "/scratch/t.mkv", expect: {shape: "file", save: "one"}},
				{do: "request", method: "HEAD", target: "/scratch/t.mkv", expect: {shape: "file", headers: ETag: equals: "one.ETag"}},
				{do: "set time", path: "scratch/t.mkv", mtime: "2024-01-02T03:04:05.251Z"},
				{do: "request", method: "HEAD", target: "/scratch/t.mkv", expect: {shape: "file", headers: "Last-Modified": equals: "one.Last-Modified"}},
				{do: "wait", seconds: 0.1},
				{do: "write", path: "scratch/t.mkv", text: "123456", mtime: _time.at},
				{do: "request", method: "HEAD", target: "/scratch/t.mkv", expect: {shape: "file", headers: ETag: differs: "one.ETag", save: "six"}},
				{do: "wait", seconds: 0.1},
				{do: "write", path: "scratch/t.mkv", text: "54321", mtime: _time.at},
				{do: "request", method: "HEAD", target: "/scratch/t.mkv", expect: {shape: "file", headers: ETag: differs: "six.ETag"}},
				{do: "request", method: "HEAD", target: "/scratch/t.mkv", expect: {shape: "file", headers: {"Content-Length": "5", ETag: differs: "one.ETag"}}},
				{do: "write", path: "scratch/u.mkv", text: "abcde", mtime: _time.at},
				{do: "request", method: "HEAD", target: "/scratch/t.mkv", expect: {shape: "file", save: "two"}},
				{do: "wait", seconds: 0.1},
				{do: "rename", path: "scratch/u.mkv", to: "scratch/t.mkv"},
				for n in ["one", "six", "two"] {{do: "request", method: "HEAD", target: "/scratch/t.mkv", expect: {shape: "file", headers: ETag: differs: "\(n).ETag"}}},
			]},
			{name: "a time before 1970", steps: [
				{do: "write", path: "scratch/old.txt", text: "1", mtime: "1969-12-31T23:59:58.500Z"},
				{do: "request", method: "HEAD", target: "/scratch/old.txt", expect: {shape: "file", headers: "Last-Modified": "Thu, 01 Jan 1970 00:00:00 GMT"}},
			]},
			{name: "a listing while entries come and go", steps: [
				{do: "parallel", tracks: [
					[{do: "repeat", seconds: 10, steps: [
						for n in ["1", "2", "3", "4", "5"] {{do: "write", path: "crowd/entry-0\(n).tmp", text: "x"}},
						for n in ["1", "2", "3", "4", "5"] {{do: "rename", path: "crowd/entry-0\(n).tmp", to: "crowd/entry-0\(n).new"}},
						for n in ["1", "2", "3", "4", "5"] {{do: "remove", path: "crowd/entry-0\(n).new"}},
					]}],
					for i in [1, 2] {
						[{do: "repeat", seconds: 10, steps: [{do: "request", on: "l\(i)", method: "PROPFIND", target: "/crowd/", headers: ["Depth: 1"], expect: {shape: "listing", within: 60, listing: {count: fixtures.crowd.numbered + 1, extra: "^/crowd/entry-0[1-5]\\.(tmp|new)$"}}}]}]
					},
				]},
				{do: "request", method: "PROPFIND", target: "/crowd/", headers: ["Depth: 1"], expect: {shape: "listing", listing: count: fixtures.crowd.numbered + 1}},
				{do: "survives"},
			]},
		]
	}

	"SC-28": {
		title:  "Depth"
		proves: ["HT-1", "PF-2", "PF-3", "PF-15"]
		tree:   ["films", "video", "empty_directory"]
		let F = {do: "request", method: "PROPFIND", target: "/films/"}
		cases: [
			{name: "0", steps: [F & {headers: ["Depth: 0"], expect: {shape: "listing", listing: entries: [_entry.films]}}]},
			{name: "1", steps: [F & {headers: ["Depth: 1"], expect: {shape: "listing", listing: entries: _listing.films}}]},
			for n, h in {"absent": [], "infinity": ["Depth: infinity"], "Infinity": ["Depth: Infinity"]} {
				{name: n, steps: [
					F & {headers: h, expect: {shape: "depth_refused", connection: "open"}},
					{do: "request", method: "PROPFIND", target: "/missing", headers: h, expect: shape: "depth_refused"},
				]}
			},
			for h in [["Depth: 2"], ["Depth: -1"], ["Depth: 00"], ["Depth: 1,noroot"], ["Depth:"], ["Depth: 1", "Depth: 1"], ["Depth: 1", "depth: 1"]] {
				{name: strings.Join(h, " and "), steps: [F & {headers: h, expect: {status: 400, connection: "open"}}]}
			},
			for d in ["0", "1"] {
				{name: "a file, \(d)", steps: [{do: "request", method: "PROPFIND", target: fixtures.video.href, headers: ["Depth: \(d)"], expect: {shape: "listing", listing: entries: [_entry.video]}}]}
			},
			{name: "an empty directory", steps: [{do: "request", method: "PROPFIND", target: fixtures.empty_directory.href, headers: ["Depth: 1"], expect: {shape: "listing", listing: entries: [_entry.empty_directory]}}]},
		]
	}

	"SC-29": {
		title:  "The document of a listing"
		proves: ["PF-8", "PF-12", "PF-13", "PF-15", "PF-16", "GE-4"]
		tree:   ["root", "films", "special_directory", "series"]
		cases: [
			for k in ["root", "films", "special_directory", "series"] {
				{name: k, steps: [{do: "request", method: "PROPFIND", target: fixtures[k].href, headers: ["Depth: 1"], expect: {shape: "listing", listing: entries: _listing[k]}}]}
			},
		]
	}

	"SC-30": {
		title:  "Addresses are canonical and lead back"
		proves: ["PF-14", "PF-16", "PF-17", "GE-5"]
		tree:   ["root", "films", "special_directory", "types", "video"]
		cases: [
			for t in ["/films/d%20%28%26%29/", "/films/d%20(&)/", "/films/d%20(%26)", "/%66ilms/d%20%28&%29/?q=1", "http://any.test/films/d%20(&)"] {
				{name: t, steps: [{do: "request", method: "PROPFIND", target: t, headers: ["Depth: 1"], expect: {shape: "listing", listing: entries: _listing.special_directory}}]}
			},
			{name: "a file", steps: [{do: "request", method: "PROPFIND", target: "/%76ideo.mkv", headers: ["Depth: 0"], expect: {shape: "listing", listing: entries: [_entry.video]}}]},
			{name: "the whole tree", steps: [{do:      "walk"
				from:    "/"
				closed:  [for k in ["locked_file", "locked_directory", "search_only"] {fixtures[k].href}]
				reaches: [for k, f in fixtures if f.href != _|_ if f.listed || k == "root" if f.in != "locked_directory" if f.in != "search_only" {f.href}]
			}]},
		]
	}

	"SC-31": {
		title:  "What a PROPFIND body asks for"
		proves: ["PF-6", "PF-8", "PF-12"]
		tree:   ["films", "subtitle"]
		let Ask = {do: "request", method: "PROPFIND", headers: [...string] | *["Depth: 0"]}
		let D = _entry.films
		let F = _entry.subtitle
		cases: [
			for n, b in {
				"no body":                                            []
				"allprop":                                            [_allprop]
				"declaration and default namespace":                  [_xml, "<propfind xmlns=\"DAV:\"><allprop/></propfind>"]
				"byte order mark":                                    [{hex: "efbbbf"}, _xml, _allprop]
				"another prefix, comments, a processing instruction": ["<!-- a --><x:propfind xmlns:x=\"DAV:\"><?p q?><x:allprop/><!-- b --></x:propfind>"]
				"selectors in places that do not count":              ["<D:propfind xmlns:D=\"DAV:\"><D:other><D:propname/><D:prop><D:nope/></D:prop></D:other><D:allprop><D:propname/></D:allprop></D:propfind>"]
				"elements and attributes that are not known":         ["<D:propfind xmlns:D=\"DAV:\" a=\"b\"><e xmlns=\"urn:x\"><f/></e><D:allprop z=\"1\"/><D:other/></D:propfind>"]
			} {
				{name: n, steps: [
					Ask & {target: "/films/", if len(b) > 0 {body: b}, expect: {shape: "listing", listing: entries: [D]}},
					Ask & {target: fixtures.subtitle.href, if len(b) > 0 {body: b}, expect: {shape: "listing", listing: entries: [F]}},
				]}
			},
			{name: "another Content-Type", steps: [Ask & {target: "/films/", headers: ["Depth: 0", "Content-Type: text/plain"], body: [_allprop], expect: {shape: "listing", listing: entries: [D]}}]},
			{name: "named properties", let B = [_xml, "\r\n<d:propfind xmlns:d=\"DAV:\">\r\n  <d:prop>\r\n    <d:displayname/>\r\n    <d:getcontentlength/>\r\n    <d:resourcetype/>\r\n  </d:prop>\r\n</d:propfind>"], steps: [
				for x in [
					{t: fixtures.subtitle.href, e: {href: F.href, found: {for p in ["{DAV:}displayname", "{DAV:}getcontentlength", "{DAV:}resourcetype"] {(p): F.found[p]}}}},
					{t: "/films/", e: {href: D.href, found: {for p in ["{DAV:}displayname", "{DAV:}resourcetype"] {(p): D.found[p]}}, missing: ["{DAV:}getcontentlength"]}},
				] {Ask & {target: x.t, body: B, expect: {shape: "listing", listing: entries: [x.e]}}},
			]},
			{name: "named properties of every entry", steps: [
				Ask & {target: "/films/", headers: ["Depth: 1"], body: ["<propfind xmlns=\"DAV:\"><prop><getetag/></prop></propfind>"], expect: {shape: "listing", listing: entries: [
					for e in _listing.films {
						href: e.href
						if e.found["{DAV:}getetag"] != _|_ {found: "{DAV:}getetag": e.found["{DAV:}getetag"]}
						if e.found["{DAV:}getetag"] == _|_ {missing: ["{DAV:}getetag"]}
					},
				]}},
			]},
			{name: "only properties that do not exist", steps: [
				Ask & {target: fixtures.subtitle.href, body: ["<D:propfind xmlns:D=\"DAV:\" xmlns:x=\"urn:x\"><D:prop><x:getetag/><D:creationdate/><D:lockdiscovery/><D:supportedlock/><D:quota-used-bytes/><plain/></D:prop></D:propfind>"], expect: {shape: "listing", listing: entries: [
					{href: F.href, missing: ["{urn:x}getetag", "{DAV:}creationdate", "{DAV:}lockdiscovery", "{DAV:}supportedlock", "{DAV:}quota-used-bytes", "{}plain"]},
				]}},
			]},
			{name: "a property named twice, with content", steps: [
				Ask & {target: fixtures.subtitle.href, body: ["<D:propfind xmlns:D=\"DAV:\"><D:prop><D:getetag/><D:getetag>x<D:a/></D:getetag><D:no/><D:no/></D:prop></D:propfind>"], expect: {shape: "listing", listing: entries: [
					{href: F.href, found: "{DAV:}getetag": F.found["{DAV:}getetag"], missing: ["{DAV:}no"]},
				]}},
			]},
			{name: "the root has no displayname", steps: [
				Ask & {target: "/", body: ["<D:propfind xmlns:D=\"DAV:\"><D:prop><D:displayname/></D:prop></D:propfind>"], expect: {shape: "listing", listing: entries: [{href: "/", missing: ["{DAV:}displayname"]}]}},
			]},
			{name: "prop that names nothing", steps: [
				Ask & {target: "/films/", body: ["<D:propfind xmlns:D=\"DAV:\"><D:prop/></D:propfind>"], expect: {shape: "listing", listing: entries: [{href: D.href, found: {}}]}},
			]},
			{name: "allprop with include", steps: [
				for b in ["<D:allprop/><D:include><D:displayname/><D:creationdate/></D:include>", "<D:include><D:displayname/><D:creationdate/></D:include><D:allprop/>"] {
					Ask & {target: "/films/", body: ["<D:propfind xmlns:D=\"DAV:\">\(b)</D:propfind>"], expect: {shape: "listing", listing: entries: [D & {missing: ["{DAV:}creationdate"]}]}}
				},
			]},
			{name: "propname", steps: [
				for x in [{t: "/films/", e: D}, {t: fixtures.subtitle.href, e: F}] {
					Ask & {target: x.t, body: ["<D:propfind xmlns:D=\"DAV:\"><D:propname/></D:propfind>"], expect: {shape: "listing", listing: entries: [{href: x.e.href, found: {for p, _ in x.e.found {(p): ""}}}]}}
				},
			]},
			{name: "the deepest nesting", steps: [
				Ask & {target: fixtures.subtitle.href, body: ["<D:propfind xmlns:D=\"DAV:\"><D:prop>", {repeat: "<a>", count: limits.xml_depth.value - 2}, {repeat: "</a>", count: limits.xml_depth.value - 2}, "</D:prop></D:propfind>"], expect: {shape: "listing", listing: entries: [{href: F.href, missing: ["{}a"]}]}},
			]},
		]
	}

	"SC-32": {
		title:  "PROPFIND bodies that are refused"
		proves: ["HT-1", "PF-4", "HT-34"]
		tree:   ["films", "video"]
		let P = "<D:propfind xmlns:D=\"DAV:\">"
		let Q = "</D:propfind>"
		cases: [
			for n, b in {
				"not XML":                                 ["hello"]
				"white space only":                        [" \r\n"]
				"cut short":                               [P, "<D:allprop/>"]
				"wrong end tag":                           [P, "<D:allprop></D:prop>", Q]
				"two roots":                               [_allprop, _allprop]
				"undeclared prefix":                       ["<D:propfind><D:allprop/></D:propfind>"]
				"no namespace":                            ["<propfind><allprop/></propfind>"]
				"another namespace":                       ["<D:propfind xmlns:D=\"DAV\"><D:allprop/></D:propfind>"]
				"another root":                            ["<D:prop xmlns:D=\"DAV:\"/>"]
				"root in another letter case":             ["<D:PropFind xmlns:D=\"DAV:\"><D:allprop/></D:PropFind>"]
				"nothing asked":                           [P, Q]
				"only unknown elements":                   [P, "<D:other/>", Q]
				"prop and allprop":                        [P, "<D:prop><D:getetag/></D:prop><D:allprop/>", Q]
				"propname twice":                          [P, "<D:propname/><D:propname/>", Q]
				"include without allprop":                 [P, "<D:propname/><D:include><D:getetag/></D:include>", Q]
				"include twice":                           [P, "<D:allprop/><D:include/><D:include/>", Q]
				"a malformed element that is ignored":     [P, "<D:allprop/><other a=1/>", Q]
				"include alone":                           [P, "<D:include><D:getetag/></D:include>", Q]
				"a document type for the root as written": ["<!DOCTYPE D:propfind>", _allprop]
				"a document type":                         ["<!DOCTYPE propfind>", _allprop]
				"entities that grow":                      ["<!DOCTYPE p [<!ENTITY a \"aaaaaaaaaa\"><!ENTITY b \"&a;&a;&a;&a;&a;&a;&a;&a;\"><!ENTITY c \"&b;&b;&b;&b;&b;&b;&b;&b;\">]>", P, "<D:prop><D:x>&c;</D:x></D:prop>", Q]
				"an external entity":                      ["<!DOCTYPE p [<!ENTITY a SYSTEM \"file:///etc/passwd\">]>", P, "<D:prop><D:x>&a;</D:x></D:prop>", Q]
				"an entity that is not defined":           [P, "<D:prop><D:x>&a;</D:x></D:prop>", Q]
				"another declared encoding":               ["<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?>", _allprop]
				"UTF-16, little endian":                   [{hex: _utf16.little}]
				"UTF-16, big endian":                      [{hex: _utf16.big}]
				"bytes that are not UTF-8":                [P, "<D:prop><D:x>", {hex: "ff"}, "</D:x></D:prop>", Q]
				"nested one level too deep":               [P, "<D:prop>", {repeat: "<a>", count: limits.xml_depth.value - 1}, {repeat: "</a>", count: limits.xml_depth.value - 1}, "</D:prop>", Q]
				"nested as deep as the size allows":       [P, "<D:prop>", {repeat: "<a>", count: 9000}, {repeat: "</a>", count: 9000}, "</D:prop>", Q]
			} {
				{name: n, steps: [for t in ["/films/", "/missing"] {
					{do: "request", on: "a", method: "PROPFIND", target: t, headers: ["Depth: 0"], body: b, expect: {status: 400, connection: "open"}}
				}]}
			},
			{name: "the server goes on", steps: [{do: "survives"}]},
		]
	}

	"SC-33": {
		title:  "A large listing"
		proves: ["PF-15", "CN-15", "HT-29"]
		tree:   ["crowd"]
		cases:  [{name: "crowd", steps: [{do: "request", method: "PROPFIND", target: "/crowd/", headers: ["Depth: 1"], expect: {shape: "listing", listing: count: fixtures.crowd.numbered + 1}}]}]
	}

	"SC-34": {
		title:  "Whole files"
		proves: ["GE-1", "GE-2", "GE-3", "GE-4", "GE-6"]
		tree:   ["root", "films", "video", "big", "empty", "epoch", "future"]
		cases: [
			for k in ["video", "big", "empty", "epoch", "future"] {
				{name: k, steps: [
					{do: "request", target: fixtures[k].href, expect: _whole[k]},
					{do: "request", method: "HEAD", target: fixtures[k].href, expect: _head[k] & {connection: "open"}},
				]}
			},
			for p in ["/", "/films", "/films/"] for m in ["GET", "HEAD"] {
				{name: "\(m) \(p)", steps: [{do: "request", method: m, target: p, expect: {shape: "directory_refused", connection: "open"}}]}
			},
			for r in ["bytes=5-9", "bytes=99999999-", "bytes=0-0,5-9"] {
				{name: "HEAD with \(r)", steps: [
					{do: "request", method: "HEAD", target: fixtures.video.href, headers: ["Range: \(r)"], expect: _head.video & {save: "v"}},
					{do: "request", method: "HEAD", target: fixtures.video.href, headers: ["Range: \(r)", "If-Range: {v.ETag}"], expect: _head.video},
				]}
			},
		]
	}

	"SC-35": {
		title:  "Content types"
		proves: ["GE-5"]
		tree:   ["types", "upper", "dot_only", "dot_last", "partial", "metrics", "markup"]
		cases: [
			for k, f in fixtures if f.type != _|_ if f.in == "types" || k == "upper" || k == "dot_only" || k == "dot_last" || k == "partial" || k == "metrics" || k == "markup" {
				{name: k, steps: [{do: "request", method: "HEAD", target: f.href, expect: _head[k]}]}
			},
		]
	}

	"SC-36": {
		title:  "Ranges"
		proves: ["HT-12", "GE-8", "GE-10"]
		tree:   ["video", "empty"]
		let N = fixtures.video.size
		let V = fixtures.video.href
		cases: [
			for r, b in {
				"bytes=0-0":                    [0, 0]
				"bytes=0-":                     [0, N - 1]
				"bytes=5-9":                    [5, 9]
				"bytes=1000-1999":              [1000, 1999]
				"BYTES=5-9":                    [5, 9]
				"bytes=005-0009":               [5, 9]
				"bytes=0-\(N-1)":               [0, N - 1]
				"bytes=0-\(N)":                 [0, N - 1]
				"bytes=\(N-1)-":                [N - 1, N - 1]
				"bytes=\(N-1)-\(N-1)":          [N - 1, N - 1]
				"bytes=5-99999999999999999999": [5, N - 1]
				"bytes=5-18446744073709551615": [5, N - 1]
				"bytes=-1":                     [N - 1, N - 1]
				"bytes=-500":                   [N - 500, N - 1]
				"bytes=-\(N)":                  [0, N - 1]
				"bytes=-\(N+1)":                [0, N - 1]
				"bytes=-99999999999999999999":  [0, N - 1]
			} {
				{name: r, steps: [
					{do: "request", target: V, headers: ["Range: \(r)"], expect: {
						shape:      "range"
						headers:    {"Content-Range": "bytes \(b[0])-\(b[1])/\(N)", "Content-Length": "\(b[1]-b[0]+1)", "Content-Type": fixtures.video.type, "Last-Modified": fixtures.video.modified}
						body:       {file: "video", first: b[0], last: b[1]}
						connection: "open"
					}},
				]}
			},
			for r in ["bytes=\(N)-", "bytes=\(N)-\(N+5)", "bytes=99999999999999999999-", "bytes=18446744073709551616-", "bytes=-0", "bytes=-000"] {
				{name: r, steps: [{do: "request", target: V, headers: ["Range: \(r)"], expect: {shape: "range_refused", headers: "Content-Range": "bytes */\(N)", connection: "open"}}]}
			},
			for r in ["bytes=9-5", "bytes=6-5", "bytes=\(N+9)-\(N+5)", "bytes=", "bytes=-", "bytes=a-b", "bytes=0-0,5-9", "bytes=0-0,", "bytes=0- 5", "bytes= 0-5", "bytes = 0-5", "bytes 0-5", "items=0-5", "0-5", "bytes=+1-5", "bytes=0x0-5", "bytes=--5", ""] {
				{name: "ignored \(r)", steps: [{do: "request", target: V, headers: ["Range: \(r)"], expect: _whole.video}]}
			},
			{name: "two headers", steps: [{do: "request", target: V, headers: ["Range: bytes=0-0", "Range: bytes=0-0"], expect: _whole.video}]},
			for r in ["bytes=0-", "bytes=0-0", "bytes=-5", "bytes=-0"] {
				{name: "empty file, \(r)", steps: [{do: "request", target: fixtures.empty.href, headers: ["Range: \(r)"], expect: {shape: "range_refused", headers: "Content-Range": "bytes */0"}}]}
			},
			for h in [["Range: bytes=0-0,1-1"], ["Range: bytes=5-2"], ["Range: bytes="], ["Range: items=0-0"], ["Range: bytes=a-"], ["Range: bytes=0-", "Range: bytes=0-"]] {
				{name: "empty file, ignored \(strings.Join(h, " and "))", steps: [{do: "request", target: fixtures.empty.href, headers: h, expect: _whole.empty}]}
			},
		]
	}

	"SC-37": {
		title:  "Beyond 4 GiB"
		proves: ["GE-10", "GE-14", "CN-15"]
		tree:   ["huge"]
		let N = fixtures.huge.size
		let H = fixtures.huge.href
		cases: [
			{name: "HEAD", steps: [{do: "request", method: "HEAD", target: H, expect: _head.huge}]},
			for m in fixtures.huge.markers {
				{name: m.text, steps: [
					{do: "request", target: H, headers: ["Range: bytes=\(m.offset)-\(m.offset+len(m.text)-1)"], expect: {shape: "range", headers: {"Content-Range": "bytes \(m.offset)-\(m.offset+len(m.text)-1)/\(N)", "Content-Length": "\(len(m.text))"}, body: text: m.text}},
					{do: "request", target: H, headers: ["Range: bytes=\(m.offset-100)-\(m.offset-1+len(m.text))"], expect: {shape: "range", body: {file: "huge", first: m.offset - 100, last: m.offset - 1 + len(m.text)}}},
				]}
			},
			{name: "an open end from 2^32", steps: [
				{do: "request", on: "a", target: H, headers: ["Range: bytes=4294967296-"], expect: {shape: "range", headers: {"Content-Range": "bytes 4294967296-\(N-1)/\(N)", "Content-Length": "\(N-4294967296)"}, body: {file: "huge", first: 4294967296}, read_only: 1000}},
				{do: "close", on: "a"},
			]},
			{name: "a suffix longer than 4 GiB", steps: [
				{do: "request", on: "a", target: H, headers: ["Range: bytes=-4294967304"], expect: {shape: "range", headers: {"Content-Range": "bytes \(N-4294967304)-\(N-1)/\(N)", "Content-Length": "4294967304"}, body: {file: "huge", first: N - 4294967304}, read_only: 1000}},
				{do: "close", on: "a"},
			]},
			{name: "the last bytes", steps: [{do: "request", target: H, headers: ["Range: bytes=-16"], expect: {shape: "range", body: text: "teos-end-of-file"}}]},
			{name: "past the end", steps: [{do: "request", target: H, headers: ["Range: bytes=\(N)-"], expect: {shape: "range_refused", headers: "Content-Range": "bytes */\(N)"}}]},
		]
	}

	"SC-38": {
		title:  "If-Range"
		proves: ["GE-15"]
		tree:   ["video"]
		let V = fixtures.video.href
		let First = {do: "request", method: "HEAD", target: V, expect: _head.video & {save: "v"}}
		cases: [
			for n, h in {"the tag": ["If-Range: {v.ETag}"], "the date": ["If-Range: {v.Last-Modified}"]} {
				{name: n, steps: [First, {do: "request", target: V, headers: ["Range: bytes=5-9", for x in h {x}], expect: {shape: "range", body: {file: "video", first: 5, last: 9}}}]}
			},
			for n, h in {
				"another tag":     ["If-Range: {!v.ETag}"]
				"a weak tag":      ["If-Range: W/{v.ETag}"]
				"no tag at all":   ["If-Range: x"]
				"an earlier date": ["If-Range: \(_http_date.before)"]
				"a later date":    ["If-Range: \(_http_date.after)"]
				"the tag twice":   ["If-Range: {v.ETag}", "If-Range: {v.ETag}"]
			} {
				{name: n, steps: [First, {do: "request", target: V, headers: ["Range: bytes=5-9", for x in h {x}], expect: _whole.video}]}
			},
			{name: "another tag and a range past the end", steps: [First, {do: "request", target: V, headers: ["Range: bytes=99999999-", "If-Range: {!v.ETag}"], expect: _whole.video}]},
			{name: "without Range", steps: [First, {do: "request", target: V, headers: ["If-Range: {v.ETag}"], expect: _whole.video}]},
		]
	}

	"SC-39": {
		title:  "Conditions"
		proves: ["HT-1", "HT-29", "GE-6", "GE-16", "GE-17", "GE-18", "GE-26", "HT-25"]
		tree:   ["video", "films", "locked_file"]
		let V = fixtures.video.href
		let T = _http_date
		let Rfc850 = "Monday, 02-Jan-06 15:04:05"
		let Asctime = "Mon Jan _2 15:04:05 2006"
		let Table = [
			{h: ["If-Match: {v.ETag}"], s: 200},
			{h: ["If-Match: *"], s: 200},
			{h: ["If-Match: {!v.ETag}, {v.ETag}"], s: 200},
			{h: ["If-Match: ,\"a,b\" ,, {v.ETag},"], s: 200},
			{h: ["If-Match: {!v.ETag}", "If-Match: {v.ETag}"], s: 200},
			{h: ["If-Match: junk, {v.ETag}"], s: 412},
			{h: ["If-Match: {v.ETag}, junk"], s: 200},
			{h: ["If-Match: \"x,{v.ETag}"], s: 412},
			{h: ["If-Match: \"a\\\", {v.ETag}"], s: 200},
			{h: ["If-Match: *, {v.ETag}"], s: 412},
			{h: ["If-Match: {!v.ETag}"], s: 412},
			{h: ["If-Match: W/{v.ETag}"], s: 412},
			{h: ["If-Match: junk"], s: 412},
			{h: ["If-Unmodified-Since: \(T.at)"], s: 200},
			{h: ["If-Unmodified-Since: \(T.after)"], s: 200},
			{h: ["If-Unmodified-Since: \(T.before)"], s: 412},
			{h: ["If-Unmodified-Since: \(time.FormatString(Rfc850, _time.before)) GMT"], s: 412},
			{h: ["If-Unmodified-Since: \(time.FormatString(Asctime, _time.before))"], s: 412},
			{h: ["If-Unmodified-Since: yesterday"], s: 200},
			{h: ["If-Unmodified-Since: Wed, 31 Dec 1969 23:59:59 GMT"], s: 412},
			{h: ["If-Unmodified-Since: \(T.before)", "If-None-Match: {v.ETag}"], s: 412},
			{h: ["If-Unmodified-Since: \(T.before)", "If-Unmodified-Since: \(T.before)"], s: 200},
			{h: ["If-Match: {v.ETag}", "If-Unmodified-Since: \(T.before)"], s: 200},
			{h: ["If-None-Match: {v.ETag}"], s: 304},
			{h: ["If-None-Match: W/{v.ETag}"], s: 304},
			{h: ["If-None-Match: *"], s: 304},
			{h: ["If-None-Match: {!v.ETag}, {v.ETag}"], s: 304},
			{h: ["If-None-Match: {!v.ETag}", "If-None-Match: {v.ETag}"], s: 304},
			{h: ["If-None-Match: {!v.ETag}"], s: 200},
			{h: ["If-None-Match: junk"], s: 200},
			{h: ["If-None-Match: {!v.ETag}", "If-Modified-Since: \(T.at)"], s: 200},
			{h: ["If-Modified-Since: \(T.at)"], s: 304},
			{h: ["If-Modified-Since: \(T.after)"], s: 304},
			{h: ["If-Modified-Since: \(T.before)"], s: 200},
			{h: ["If-Modified-Since: \(time.FormatString(Rfc850, _time.at)) GMT"], s: 304},
			{h: ["If-Modified-Since: \(time.FormatString(Asctime, _time.at))"], s: 304},
			{h: ["If-Modified-Since: yesterday"], s: 200},
			{h: ["If-Modified-Since: Wed, 31 Dec 1969 23:59:59 GMT"], s: 200},
			{h: ["If-Modified-Since: Sun, 02 Jan 2024 03:04:05 GMT"], s: 304},
			{h: ["If-Modified-Since: {+49y}"], s: 304},
			{h: ["If-Modified-Since: {+51y}"], s: 200},
			{h: ["If-Modified-Since: \(T.at)", "If-Modified-Since: \(T.at)"], s: 200},
			{h: ["If-Match: {!v.ETag}", "If-None-Match: {v.ETag}"], s: 412},
			{h: ["If-Match: {!v.ETag}", "Range: bytes=99999999-"], s: 412},
			{h: ["If-None-Match: {v.ETag}", "Range: bytes=0-0"], s: 304},
		]
		cases: [
			for t, s in {"/missing": 404, (fixtures.locked_file.href): 403, "/films/": 405} for h in ["If-None-Match: *", "If-Match: \"x\"", "Range: bytes=0-0"] {
				{name: "\(t) with \(h)", steps: [{do: "request", target: t, headers: [h], expect: status: s}]}
			},
			{name: "the validators", steps: [{do: "request", method: "HEAD", target: V, expect: _head.video & {save: "v"}}]},
			for r in Table {
				{name: strings.Join(r.h, " and "), steps: [
					for m in ["GET", "HEAD"] {
						{do: "request", on: "a", method: m, target: V, headers: r.h, expect: {
							connection: "open"
							if r.s == 200 {shape: "file", headers: "Content-Length": "\(fixtures.video.size)"}
							if r.s == 304 {shape: "not_modified", headers: {ETag: equals: "v.ETag", "Last-Modified": equals: "v.Last-Modified"}}
							if r.s == 412 {shape: "precondition_failed"}
						}}
					},
					{do: "request", on: "a", method: "PROPFIND", target: V, headers: ["Depth: 0", for x in r.h {x}], expect: {shape: "listing", listing: entries: [_entry.video]}},
					{do: "request", on: "a", method: "OPTIONS", target: V, headers: r.h, expect: shape: "options_file"},
				]}
			},
		]
	}

	"SC-40": {
		title:        "The file changes under a response"
		proves:       ["GE-22", "GE-24", "GE-25", "HT-31", "LG-7"]
		tree:         ["big", "huge", "video", "scratch"]
		changes_tree: true
		let Begin = [
			{do: "write", path: "scratch/c.mkv", copy_of: "big"},
			{do: "request", method: "HEAD", target: "/scratch/c.mkv", expect: {shape: "file", save: "one"}},
			{do: "request", on: "a", target: "/scratch/c.mkv", expect: {shape: "file", headers: {"Content-Length": "\(fixtures.big.size)", ETag: equals: "one.ETag", "Last-Modified": equals: "one.Last-Modified"}, body: {file: "big"}, read_only: 1000}},
			{do: "wait", seconds: 0.1},
		]
		let New = {do: "request", method: "HEAD", target: "/scratch/c.mkv", expect: {shape: "file", headers: ETag: differs: "one.ETag"}}
		cases: [
			for n, change in {
				"bytes are appended":          [{do: "append", path: "scratch/c.mkv", bytes: 1000}, New]
				"another file takes the name": [{do: "write", path: "scratch/other", copy_of: "video"}, {do: "rename", path: "scratch/other", to: "scratch/c.mkv"}, New]
				"the file is removed":         [{do: "remove", path: "scratch/c.mkv"}, {do: "request", method: "HEAD", target: "/scratch/c.mkv", expect: status: 404}]
			} {
				{name: n, steps: [for b in Begin {b}, for c in change {c}, {do: "read", on: "a", file: "big", expect: "complete"}]}
			},
			{name: "the file becomes shorter", steps: [
				// A hole of zeros. huge holds zeros too, up to its first marker just below 2 GiB, far beyond what GE-25 and the socket buffers let a server read ahead.
				{do: "write", path: "scratch/z.mkv", text: ""},
				{do: "truncate", path: "scratch/z.mkv", size: fixtures.huge.size},
				{do: "request", method: "HEAD", target: "/scratch/z.mkv", expect: {shape: "file", save: "z"}},
				{do: "request", on: "a", target: "/scratch/z.mkv", expect: {shape: "file", headers: {"Content-Length": "\(fixtures.huge.size)", ETag: equals: "z.ETag", "Last-Modified": equals: "z.Last-Modified"}, body: {file: "huge"}, read_only: 1000}},
				{do: "wait", seconds: 0.1},
				{do: "truncate", path: "scratch/z.mkv", size: 2000},
				{do: "read", on: "a", file: "huge", expect: "cut"},
				{do: "wait", seconds: limits.timing_tolerance_seconds.value},
				{do: "log", event: "request", on: "a", fields: {status: 200, outcome: "cut", cut_reason: "file_shrunk", body_bytes: between: [1000, 3 * limits.buffered_bytes.value]}},
				{do: "survives"},
			]},
		]
	}

	"SC-52": {
		title:        "Long paths, and percent signs in names"
		proves:       ["PA-7", "PF-16", "PF-17", "PF-18"]
		tree:         ["scratch"]
		changes_tree: true
		let Deep = strings.Repeat("\(strings.Repeat("d", 250))/", 20)

		// & needs no encoding in a target and three bytes in an href.
		let Wide = strings.Repeat("\(strings.Repeat("&", 250))/", 44)
		let Long = "/scratch/\(strings.Replace(Wide, "&", "%26", -1))"
		cases: [{name: "percent signs in names", steps: [
			{do: "directory", path: "scratch/p"},
			for n in ["%zz", "100%", "a%2Fb"] {{do: "write", path: "scratch/p/\(n)", text: n}},
			{do: "request", method: "PROPFIND", target: "/scratch/p/", headers: ["Depth: 1"], body: ["<propfind xmlns=\"DAV:\"><prop><displayname/></prop></propfind>"], expect: {shape: "listing", listing: entries: [
				{href: "/scratch/p/", found: "{DAV:}displayname": "p"},
				for n in ["%zz", "100%", "a%2Fb"] {{href: "/scratch/p/\(strings.Replace(n, "%", "%25", -1))", found: "{DAV:}displayname": n}},
			]}},
			for n in ["%zz", "100%", "a%2Fb"] {{do: "request", target: "/scratch/p/\(strings.Replace(n, "%", "%25", -1))", expect: {shape: "file", body: text: n}}},
		]}, {name: "deep", steps: [
			{do: "directory", path: "scratch/\(Deep)"},
			{do: "write", path: "scratch/\(Deep)end.mkv", text: "deep"},
			{do: "request", target: "/scratch/\(Deep)end.mkv", expect: {shape: "file", body: text: "deep"}},
			{do: "request", method: "PROPFIND", target: "/scratch/\(Deep)", headers: ["Depth: 1"], body: ["<propfind xmlns=\"DAV:\"><prop><displayname/></prop></propfind>"], expect: {shape: "listing", listing: entries: [
				{href: "/scratch/\(Deep)", found: "{DAV:}displayname": strings.Repeat("d", 250)},
				{href: "/scratch/\(Deep)end.mkv", found: "{DAV:}displayname": "end.mkv"},
			]}},
			{do: "request", target: "/scratch/\(Deep)missing", expect: status: 404},
		]},
		{name: "an address longer than a target may be", steps: [
			{do: "directory", path: "scratch/\(Wide)"},
			{do: "write", path: "scratch/\(Wide)end.mkv", text: "wide"},
			{do: "request", method: "PROPFIND", target: "/scratch/\(Wide)", headers: ["Depth: 1"], body: ["<propfind xmlns=\"DAV:\"><prop><displayname/></prop></propfind>"], expect: {shape: "listing", listing: entries: [
				{href: Long, found: "{DAV:}displayname": strings.Repeat("&", 250)},
				{href: "\(Long)end.mkv", found: "{DAV:}displayname": "end.mkv"},
			]}},
			{do: "request", target: "/scratch/\(Wide)end.mkv", expect: {shape: "file", body: text: "wide"}},
			{do: "request", target: "\(Long)end.mkv", expect: {status: 414, connection: "closed"}},
		]}]
	}
}
