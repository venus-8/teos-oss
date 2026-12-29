// Scenarios: HTTP layer, OPTIONS.
package teos

import (
	"strconv"
	"strings"
)

// For scenarios that open connections faster than a server has to notice that the last ones are closed (CN-13).
_many: "\(settings.TEOS_MAX_CONNECTIONS.max)"

_host:    "Host: conformance.test\r\n"
_allprop: "<D:propfind xmlns:D=\"DAV:\"><D:allprop/></D:propfind>"
_methods: ["GET", "HEAD", "OPTIONS", "PROPFIND"]

// A valid propfind document of exactly n bytes is Open, spaces, Shut.
_open: "<D:propfind xmlns:D=\"DAV:\"><D:allprop/>"
_shut: "</D:propfind>"
_fill: limits.propfind_body_bytes.value - len(_open) - len(_shut)

_films0: {shape: "listing", listing: entries: [_entry.films]}

// The head of a GET for the video, filled to n bytes: Before, the letter a, After.
_before:    "GET \(fixtures.video.href) HTTP/1.1\r\n\(_host)X-Fill: "
_after:     "\r\n\r\n"
_head_fill: limits.request_head_bytes.value - len(_before) - len(_after)

scenarios: {
	"SC-9": {
		title:  "Malformed heads and versions"
		proves: ["HT-1", "HT-2", "HT-3", "HT-4", "HT-34", "CN-5"]
		tree:   ["video"]
		let V = fixtures.video.href
		cases: [
			for n, b in {
				"no target and version":                 ["GET\r\n\r\n"]
				"no version":                            ["GET \(V)\r\n\r\n"]
				"two spaces":                            ["GET  \(V) HTTP/1.1\r\n\(_host)\r\n"]
				"space at the end":                      ["GET \(V) HTTP/1.1 \r\n\(_host)\r\n"]
				"space at the start":                    [" GET \(V) HTTP/1.1\r\n\(_host)\r\n"]
				"space in the target":                   ["GET /a b HTTP/1.1\r\n\(_host)\r\n"]
				"version in lower case":                 ["GET \(V) http/1.1\r\n\(_host)\r\n"]
				"version without a dot":                 ["GET \(V) HTTP/11\r\n\(_host)\r\n"]
				"version with two digits":               ["GET \(V) HTTP/1.10\r\n\(_host)\r\n"]
				"method that is no token":               ["G(T \(V) HTTP/1.1\r\n\(_host)\r\n"]
				"byte above ASCII in the target":        ["GET /", {hex: "d0"}, " HTTP/1.1\r\n\(_host)\r\n"]
				"control byte in the target":            ["GET /\u0001 HTTP/1.1\r\n\(_host)\r\n"]
				"header without a colon":                ["GET \(V) HTTP/1.1\r\n\(_host)NoColon\r\n\r\n"]
				"space before the colon":                ["GET \(V) HTTP/1.1\r\n\(_host)Name : x\r\n\r\n"]
				"folded header":                         ["GET \(V) HTTP/1.1\r\n\(_host)Name: x\r\n folded\r\n\r\n"]
				"space before the first header":         ["GET \(V) HTTP/1.1\r\n \(_host)\r\n"]
				"header without a name":                 ["GET \(V) HTTP/1.1\r\n\(_host): x\r\n\r\n"]
				"header name that is no token":          ["GET \(V) HTTP/1.1\r\n\(_host)N(me: x\r\n\r\n"]
				"zero byte in a value":                  ["GET \(V) HTTP/1.1\r\n\(_host)Name: a\u0000b\r\n\r\n"]
				"control byte in a value":               ["GET \(V) HTTP/1.1\r\n\(_host)Name: a\u000bb\r\n\r\n"]
				"0x7F in a value":                       ["GET \(V) HTTP/1.1\r\n\(_host)Name: a\u007fb\r\n\r\n"]
				"CR in a value":                         ["GET \(V) HTTP/1.1\r\n\(_host)Name: a\rb\r\n\r\n"]
				"lines that end with LF":                ["GET \(V) HTTP/1.1\nHost: x\n\n\r\n\r\n"]
				"random bytes":                          [{hex: "80"}, {random: 100}, "\r\n\r\n"]
				"malformed line before a wrong version": ["GET \(V) HTTP/2.0\r\nNoColon\r\n\r\n"]
			} {
				{name: n, steps: [
					{do: "send", on: "a", bytes: b, tolerate_reset: true},
					{do: "receive", on: "a", expect: {status: 400, connection: "closed"}},
				]}
			},
			for v in ["HTTP/1.2", "HTTP/2.0", "HTTP/0.9", "HTTP/3.0"] {
				{name: v, steps: [{do: "request", target: V, version: v, host: null, expect: {status: 505, connection: "closed"}}]}
			},
			{name: "a TLS hello", steps: [
				{do: "send", on: "a", bytes: [{hex: "16030100c8010000c40303"}, {hex: "00112233445566778899aabbccddeeff"}]},
				{do: "receive", on: "a", expect: {status: [400, 408], connection: "closed", within: settings.TEOS_HEADER_TIMEOUT_SECONDS.default + limits.timing_tolerance_seconds.value}},
			]},
			{name: "values that are allowed", steps: [
				{do: "send", on: "a", bytes: ["GET \(V) HTTP/1.1\r\nhOST:conformance.test\r\nX-A: \t a\tb \t\r\nX-B:\r\nX-C: ", {hex: "d0b8ff80"}, "\r\n\r\n"]},
				{do: "receive", on: "a", expect: _whole.video},
			]},
			{name: "the server goes on", steps: [{do: "survives"}]},
		]
	}

	"SC-10": {
		title:  "Size of the head"
		proves: ["HT-1", "HT-7", "HT-36", "CN-5"]
		tree:   ["video"]
		cases: [
			for n, c in {
				"exactly the limit":                                   {bytes: [_before, {repeat: "a", count: _head_fill}, _after], ok: true}
				"one byte more":                                       {bytes: [_before, {repeat: "a", count: _head_fill + 1}, _after], ok: false}
				"much more":                                           {bytes: [_before, {repeat: "a", count: _head_fill + 100000}, _after], ok: false}
				"many short headers":                                  {bytes: ["GET / HTTP/1.1\r\n", {repeat: "A: b\r\n", count: 8000}, "\r\n"], ok: false}
				"a long target":                                       {bytes: ["GET /", {repeat: "a", count: limits.request_head_bytes.value}, " HTTP/1.1\r\n\(_host)\r\n"], ok: false, s: 414}
				"a long method":                                       {bytes: [{repeat: "A", count: limits.request_head_bytes.value + 1}, " / HTTP/1.1\r\n\(_host)\r\n"], ok: false}
				"a target one byte above its limit":                   {bytes: ["GET /", {repeat: "a", count: limits.target_bytes.value}, " HTTP/1.1\r\n\(_host)\r\n"], ok: false, s: 414}
				"malformed, a target of its limit":                    {bytes: ["GET /", {repeat: "a", count: limits.target_bytes.value - 1}, " HTTP/1.1\r\nNoColon\r\n\r\n"], ok: false, s: 400}
				"a target one byte above its limit, malformed later":  {bytes: ["GET /", {repeat: "a", count: limits.target_bytes.value}, " HTTP/1.1\r\nNoColon\r\n\r\n"], ok: false, s: 414}
				"empty lines, a target one byte above its limit":      {bytes: ["\r\n\r\nGET /", {repeat: "a", count: limits.target_bytes.value}, " HTTP/1.1\r\n\(_host)\r\n"], ok: false, s: 414}
				"malformed method, a target of its limit":             {bytes: ["G(T /", {repeat: "a", count: limits.target_bytes.value - 1}, " HTTP/1.1\r\n\(_host)\r\n"], ok: false, s: 400}
				"malformed method, a target one byte above its limit": {bytes: ["G(T /", {repeat: "a", count: limits.target_bytes.value}, " HTTP/1.1\r\n\(_host)\r\n"], ok: false, s: [400, 414]}
				"too large and a wrong version":                       {bytes: [strings.Replace(_before, "HTTP/1.1", "HTTP/2.0", 1), {repeat: "a", count: _head_fill + 1}, _after], ok: false}
				"malformed, of the limit":                             {bytes: [_before, {repeat: "a", count: _head_fill - 9}, "\r\nNoColon", _after], ok: false, s: 400}
				"malformed, one byte above the limit":                 {bytes: [_before, {repeat: "a", count: _head_fill - 8}, "\r\nNoColon", _after], ok: false, s: [400, 431]}
				"too large and malformed":                             {bytes: ["GET / HTTP/1.1\r\nNoColon\r\n", _before, {repeat: "a", count: _head_fill}, _after], ok: false, s: [400, 431]}
				"empty lines within the limit":                        {bytes: ["\r\n\r\n", _before, {repeat: "a", count: _head_fill - 4}, _after], ok: true}
				"empty lines above the limit":                         {bytes: ["\r\n\r\n", _before, {repeat: "a", count: _head_fill - 3}, _after], ok: false}
			} {
				{name: n, steps: [
					{do: "send", on: "a", bytes: c.bytes, tolerate_reset: true},
					if c.ok {{do: "receive", on: "a", expect: _whole.video & {connection: "open"}}},
					if !c.ok {{do: "receive", on: "a", expect: {status: [if c.s != _|_ {c.s}, 431][0], connection: "closed"}}},
				]}
			},
			{name: "a target of its limit", steps: [{do: "request", target: "/\(strings.Repeat("a", limits.target_bytes.value-1))", expect: {status: 404, connection: "open"}}]},
		]
	}

	"SC-11": {
		title:  "Host"
		proves: ["HT-8", "HT-25"]
		tree:   ["video"]
		let V = fixtures.video.href
		cases: [
			{name: "none", steps: [{do: "request", target: V, host: null, expect: {status: 400, connection: "closed"}}]},
			{name: "two", steps: [{do: "request", target: V, headers: ["Host: conformance.test"], expect: {status: 400, connection: "closed"}}]},
			{name: "two in HTTP/1.0", steps: [{do: "request", target: V, version: "HTTP/1.0", headers: ["Host: conformance.test"], expect: {status: 400, connection: "closed"}}]},
			{name: "none in HTTP/1.0", steps: [{do: "request", target: V, version: "HTTP/1.0", host: null, expect: _whole.video}]},
			for h in ["", "other.test", "[::1]:1", "192.0.2.1", "a.test:", "a%20b!$&'()*+,;=~_"] {
				{name: "value \(h)", steps: [{do: "request", target: V, host: h, expect: _whole.video}]}
			},
			for h in ["bad host", "a/b", "a%2", "[::1", "::1", "[::::]", "[::1]x", "a:b", "a:1:2", "user@a.test", "a.test, b.test"] {
				{name: "invalid value \(h)", steps: [{do: "request", target: V, host: h, expect: {status: 400, connection: "closed"}}]}
			},
		]
	}

	"SC-12": {
		title:  "Body framing"
		proves: ["HT-1", "HT-10", "HT-34"]
		tree:   ["films"]
		let Bad = {
			"both headers":                    ["Content-Length: 3", "Transfer-Encoding: chunked"]
			"length twice":                    ["Content-Length: 3", "Content-Length: 3"]
			"length twice, other letter case": ["Content-Length: 3", "content-length: 3"]
			"length as a list":                ["Content-Length: 3, 3"]
			"length with a sign":              ["Content-Length: +3"]
			"negative length":                 ["Content-Length: -1"]
			"length with a letter":            ["Content-Length: 3x"]
			"hexadecimal length":              ["Content-Length: 0x3"]
			"empty length":                    ["Content-Length:"]
			"gzip":                            ["Transfer-Encoding: gzip"]
			"gzip and chunked":                ["Transfer-Encoding: gzip, chunked"]
			"identity":                        ["Transfer-Encoding: identity"]
			"chunked twice":                   ["Transfer-Encoding: chunked", "Transfer-Encoding: chunked"]
		}
		cases: [
			for n, h in Bad for m in ["PROPFIND", "GET", "FOO"] {
				{name: "\(m), \(n)", steps: [{do: "request", method: m, target: "/films/", headers: ["Depth: 0", for x in h {x}], expect: {status: 400, connection: "closed"}}]}
			},
			{name: "chunked in HTTP/1.0", steps: [{do: "request", method: "PROPFIND", version: "HTTP/1.0", target: "/films/", headers: ["Depth: 0", "Transfer-Encoding: chunked"], expect: {status: 400, connection: "closed"}}]},
			{name: "chunked in upper case", steps: [
				{do: "send", on: "a", bytes: ["PROPFIND /films/ HTTP/1.1\r\n\(_host)Depth: 0\r\nTransfer-Encoding: CHUNKED\r\n\r\n\(strconv.FormatInt(len(_allprop), 16))\r\n\(_allprop)\r\n0\r\n\r\n"]},
				{do: "receive", on: "a", method: "PROPFIND", expect: _films0 & {connection: "open"}},
			]},
			{name: "the server goes on", steps: [{do: "survives"}]},
		]
	}

	"SC-13": {
		title:  "Size and framing of a PROPFIND body"
		proves: ["HT-1", "HT-12", "HT-15", "HT-34", "CN-1", "CN-5"]
		tree:   ["films", "video"]
		let Chunked = "PROPFIND /films/ HTTP/1.1\r\n\(_host)Depth: 0\r\nTransfer-Encoding: chunked\r\n\r\n"
		let Limit = limits.propfind_body_bytes.value
		let Half = div(limits.request_head_bytes.value, 2)
		cases: [
			{name: "no byte", steps: [
				{do: "request", on: "a", method: "PROPFIND", target: "/films/", headers: ["Depth: 0", "Content-Length: 0"], expect: _films0 & {connection: "open"}},
				_get_video & {on: "a"},
			]},
			{name: "exactly the limit", steps: [
				{do: "request", on: "a", method: "PROPFIND", target: "/films/", headers: ["Depth: 0"], body: [_open, {repeat: " ", count: _fill}, _shut], expect: _films0 & {connection: "open"}},
				_get_video & {on: "a"},
			]},
			{name: "exactly the limit, chunked with extensions and a trailer", steps: [
				{do: "send", on: "a", bytes: [Chunked,
					"\(strconv.FormatInt(len(_open), 16));a=b\r\n\(_open)\r\n",
					"\(strconv.FormatInt(_fill, 16)) ; c=\"d\"\r\n", {repeat: " ", count: _fill}, "\r\n",
					"000\(strconv.FormatInt(len(_shut), 16))\r\n\(_shut)\r\n0\r\nX-Trailer: 1\r\n\r\n",
				]},
				{do: "receive", on: "a", method: "PROPFIND", expect: _films0 & {connection: "open"}},
				_get_video & {on: "a"},
			]},
			for n, l in {"one byte more, announced": "\(Limit+1)", "a length of 23 digits": "99999999999999999999999"} for t in ["/films/", "/missing"] {
				{name: "\(n), \(t)", steps: [{do: "request", method: "PROPFIND", target: t, headers: ["Depth: 0", "Content-Length: \(l)"], withhold: true, expect: {status: 413, connection: "closed"}}]}
			},
			{name: "too large, with a Depth that is refused first", steps: [{do: "request", method: "PROPFIND", target: "/films/", headers: ["Depth: 7", "Content-Length: \(Limit+1)"], withhold: true, expect: {status: 400, connection: "closed"}}]},
			{name: "one byte more, chunked and without an end", steps: [
				{do: "send", on: "a", bytes: [Chunked, "\(strconv.FormatInt(Limit+1, 16))\r\n", _open, {repeat: " ", count: Limit + 1 - len(_open)}], tolerate_reset: true},
				{do: "receive", on: "a", method: "PROPFIND", expect: {status: 413, connection: "closed"}},
			]},
			{name: "one byte more, in a chunk size that has not ended", steps: [
				{do: "send", on: "a", bytes: [Chunked, strconv.FormatInt(Limit+1, 16)]},
				{do: "receive", on: "a", method: "PROPFIND", expect: {status: 413, connection: "closed"}},
			]},
			{name: "the end of a chunked body, late and with a next request", steps: [
				{do: "send", on: "a", bytes: [Chunked, "\(strconv.FormatInt(len(_allprop), 16))\r\n\(_allprop)\r\n0\r\nX: 1\r\n"]},
				{do: "wait", seconds: 1},
				{do: "send", on: "a", bytes: ["\r\nGET \(fixtures.video.href) HTTP/1.1\r\n\(_host)\r\n"]},
				{do: "receive", on: "a", method: "PROPFIND", expect: _films0 & {connection: "open", after: "send"}},
				{do: "receive", on: "a", expect: _whole.video & {connection: "open"}},
			]},
			{name: "one byte more, announced by a chunk", steps: [
				{do: "send", on: "a", bytes: [Chunked, "\(strconv.FormatInt(Limit+1, 16))\r\n"]},
				{do: "receive", on: "a", method: "PROPFIND", expect: {status: 413, connection: "closed"}},
			]},
			for n, more in {"at the limit": 0, "one byte above it": 1} {
				{name: "extensions and trailers together, \(n)", steps: [
					{do: "send", on: "a", bytes: [Chunked,
						"\(strconv.FormatInt(len(_allprop), 16));a=", {repeat: "b", count: Half - 3}, "\r\n\(_allprop)\r\n",
						"0\r\nA: ", {repeat: "b", count: Half - 5 + more}, "\r\n\r\n",
					], tolerate_reset: true},
					{do: "receive", on: "a", method: "PROPFIND", expect: [if more == 0 {_films0 & {connection: "open"}}, {status: 400, connection: "closed"}][0]},
				]}
			},
			for n, b in {
				"a chunk size that is no number": "zz\r\nab\r\n0\r\n\r\n"
				"an empty chunk size":            "\r\nab\r\n0\r\n\r\n"
				"a negative chunk size":          "-1\r\nab\r\n0\r\n\r\n"
				"a chunk longer than its size":   "2\r\nabcd\r\n0\r\n\r\n"
				"extensions that are too long":   "2;a=\(strings.Repeat("b", 2*limits.request_head_bytes.value))\r\nab\r\n0\r\n\r\n"
				"trailers that are too long":     "0\r\nA: \(strings.Repeat("b", 2*limits.request_head_bytes.value))\r\n\r\n"
			} {
				{name: n, steps: [
					{do: "send", on: "a", bytes: [Chunked, b], tolerate_reset: true},
					{do: "receive", on: "a", method: "PROPFIND", expect: {status: 400, connection: "closed"}},
				]}
			},
			{name: "the server goes on", steps: [{do: "survives"}]},
		]
	}

	"SC-14": {
		title:  "Bodies that are not used"
		proves: ["HT-1", "HT-18", "CN-15"]
		tree:   ["video", "films"]
		let Inner = "GET /films/ HTTP/1.1\r\nHost: x\r\n\r\n"
		let Next = "GET \(fixtures.video.href) HTTP/1.1\r\n\(_host)Range: bytes=0-0\r\n\r\n"
		let Uses = [
			{m: "GET", t: fixtures.video.href, d: "", e: _whole.video},
			{m: "HEAD", t: fixtures.video.href, d: "", e: _head.video},
			{m: "OPTIONS", t: fixtures.video.href, d: "", e: shape: "options_file"},
			{m: "PUT", t: fixtures.video.href, d: "", e: shape: "method_refused"},
			{m: "PROPFIND", t: "/films/", d: "Depth: 7\r\n", e: status: 400},
		]
		cases: [
			for u in Uses {
				{name: "\(u.m) with a body that looks like a request", steps: [
					{do: "send", on: "a", bytes: ["\(u.m) \(u.t) HTTP/1.1\r\n\(_host)\(u.d)Content-Length: \(len(Inner))\r\n\r\n\(Inner)\(Next)"], tolerate_reset: true},
					{do: "receive", on: "a", method: u.m, expect: u.e},
					{do: "receive", on: "a", if_open: true, expect: {shape: "range", body: {file: "video", first: 0, last: 0}}},
				]}
			},
			{name: "GET with a chunked body", steps: [
				{do: "send", on: "a", bytes: ["GET \(fixtures.video.href) HTTP/1.1\r\n\(_host)Transfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n0\r\n\r\n\(Next)"], tolerate_reset: true},
				{do: "receive", on: "a", expect: _whole.video},
				{do: "receive", on: "a", if_open: true, expect: {shape: "range", body: {file: "video", first: 0, last: 0}}},
			]},
			{name: "GET with broken chunks", steps: [
				{do: "send", on: "a", bytes: ["GET \(fixtures.video.href) HTTP/1.1\r\n\(_host)Transfer-Encoding: chunked\r\n\r\nzz\r\n\(Next)"], tolerate_reset: true},
				{do: "receive", on: "a", expect: _whole.video & {connection: "closed"}},
			]},
			for u in Uses {
				{name: "\(u.m) with a body that never comes", steps: [
					{do: "send", on: "a", bytes: ["\(u.m) \(u.t) HTTP/1.1\r\n\(_host)\(u.d)Content-Length: 1000000\r\n\r\n"]},
					{do: "receive", on: "a", method: u.m, expect: u.e & {connection: "closed"}},
				]}
			},
		]
	}

	"SC-15": {
		title:  "Expect"
		proves: ["HT-23", "HT-38", "CN-3"]
		tree:   ["films", "video", "big"]
		let E = "Expect: 100-continue"
		let Name = "<D:propfind xmlns:D=\"DAV:\"><D:prop><D:displayname/></D:prop></D:propfind>"
		let Named = {shape: "listing", listing: entries: [{href: _entry.films.href, found: "{DAV:}displayname": "films"}]}
		cases: [
			{name: "PROPFIND", steps: [{do: "request", method: "PROPFIND", target: "/films/", headers: ["Depth: 0", E], body: [_allprop], hold: "until continue", expect: _films0 & {continue: true}}]},
			{name: "PROPFIND, chunked, other letter case", steps: [
				{do: "send", on: "a", bytes: ["PROPFIND /films/ HTTP/1.1\r\n\(_host)Depth: 0\r\nexpect: 100-Continue\r\nTransfer-Encoding: chunked\r\n\r\n"]},
				{do: "receive", on: "a", method: "PROPFIND", expect: status: 100},
				// The wait lets an answer that does not wait for the body arrive before the body is sent.
				{do: "wait", seconds: 1},
				{do: "send", on: "a", bytes: ["\(strconv.FormatInt(len(_allprop), 16))\r\n\(_allprop)\r\n0\r\n\r\n"]},
				{do: "receive", on: "a", method: "PROPFIND", expect: _films0 & {after: "send"}},
			]},
			for n, h in {"in a list": ["Expect: x, 100-continue"], "in a second header": ["Expect: x", E]} {
				{name: "PROPFIND, \(n)", steps: [{do: "request", method: "PROPFIND", target: "/films/", headers: ["Depth: 0", for x in h {x}], body: [_allprop], hold: "until continue", expect: _films0 & {continue: true}}]}
			},
			{name: "PROPFIND with an empty body", steps: [{do: "request", method: "PROPFIND", target: "/films/", headers: ["Depth: 0", E, "Content-Length: 0"], expect: _films0}]},
			{name: "a late body without Expect", steps: [{do: "request", method: "PROPFIND", target: "/films/", headers: ["Depth: 0"], body: [Name], hold: 3, expect: Named}]},
			{name: "a part of the body with the head", steps: [
				{do: "send", on: "a", bytes: ["PROPFIND /films/ HTTP/1.1\r\n\(_host)Depth: 0\r\n\(E)\r\nContent-Length: \(len(Name))\r\n\r\n\(strings.SliceRunes(Name, 0, 10))"]},
				{do: "wait", seconds: 1},
				{do: "send", on: "a", bytes: [strings.SliceRunes(Name, 10, len(Name))]},
				{do: "receive", on: "a", method: "PROPFIND", expect: Named & {continue: "optional", after: "send"}},
			]},
			{name: "behind a response that still runs", steps: [
				_get_big_unread & {on: "a"},
				{do: "send", on: "a", bytes: ["PROPFIND /films/ HTTP/1.1\r\n\(_host)Depth: 0\r\n\(E)\r\nContent-Length: \(len(Name))\r\n\r\n"]},
				{do: "wait", seconds: 1},
				{do: "read", on: "a", file: "big"},
				{do: "receive", on: "a", method: "PROPFIND", expect: status: 100},
				{do: "wait", seconds: 1},
				{do: "send", on: "a", bytes: [Name]},
				{do: "receive", on: "a", method: "PROPFIND", expect: Named & {after: "send"}},
			]},
			{name: "the largest body", steps: [{do: "request", method: "PROPFIND", target: "/films/", headers: ["Depth: 0", E], body: [_open, {repeat: " ", count: _fill}, _shut], hold: "until continue", expect: _films0 & {continue: true}}]},
			{name: "PROPFIND without a body", steps: [{do: "request", method: "PROPFIND", target: "/films/", headers: ["Depth: 0", E], expect: _films0}]},
			for n, c in {
				"refused Depth": {m: "PROPFIND", t: "/films/", h: ["Depth: infinity", E, "Content-Length: 5"], e: shape: "depth_refused"}
				"too large":     {m: "PROPFIND", t: "/films/", h: ["Depth: 0", E, "Content-Length: \(limits.propfind_body_bytes.value+1)"], e: status: 413}
				"GET":           {m: "GET", t: fixtures.video.href, h: [E, "Content-Length: 5"], e: _whole.video}
				"PUT":           {m: "PUT", t: fixtures.video.href, h: [E, "Content-Length: 5"], e: shape: "method_refused"}
			} {
				{name: n, steps: [{do: "request", method: c.m, target: c.t, headers: c.h, withhold: true, expect: c.e & {connection: "closed"}}]}
			},
			{name: "HTTP/1.0", steps: [{do: "request", method: "PROPFIND", version: "HTTP/1.0", target: "/films/", headers: ["Depth: 0", E], body: [Name], hold: 1, expect: Named}]},
			{name: "another expectation", steps: [_get_video & {headers: ["Expect: something"]}]},
		]
	}

	"SC-16": {
		title:  "Methods that are not served"
		proves: ["HT-1", "HT-13", "HT-14", "OP-3"]
		tree:   ["video", "films", "scratch"]
		cases: [
			{name: "before", steps: [{do: "remember tree"}]},
			for m in ["PUT", "POST", "PATCH", "DELETE", "MKCOL", "MOVE", "COPY", "PROPPATCH", "LOCK", "UNLOCK", "SEARCH", "REPORT", "TRACE", "CONNECT", "FOO", "get", "Propfind"] {
				{name: m, steps: [
					for t in [fixtures.video.href, "/films/", "/missing", "/scratch/new", "/%zz", "*"] {
						{do: "request", on: "a", method: m, target: t, headers: ["Destination: /scratch/x", "Overwrite: T"], expect: {shape: "method_refused", connection: "open"}}
					},
				]}
			},
			{name: "authority form", steps: [{do: "request", method: "CONNECT", target: "host.test:1", expect: shape: "method_refused"}]},
			for c in [
				{m: "PUT", t: fixtures.video.href, b: "other"},
				{m: "PUT", t: "/scratch/new", b: "new"},
				{m: "PROPPATCH", t: fixtures.video.href, b: "<D:propertyupdate xmlns:D=\"DAV:\"><D:set><D:prop><D:displayname>x</D:displayname></D:prop></D:set></D:propertyupdate>"},
			] {
				{name: "\(c.m) \(c.t) with content", steps: [{do: "request", method: c.m, target: c.t, body: [c.b], expect: shape: "method_refused"}, {do: "compare tree"}]}
			},
			{name: "after", steps: [{do: "compare tree"}]},
		]
	}

	"SC-17": {
		title:  "Forms of the target, and the query"
		proves: ["HT-1", "HT-21", "PF-16"]
		tree:   ["video", "root"]
		let V = fixtures.video.href
		cases: [
			for t in ["http://any.test\(V)", "HTTP://any.test:1\(V)?x", "http://[::1]:9\(V)", "http://any.test:\(V)", "\(V)?a=b&c=%zz", "\(V)?/../x", "\(V)?", "\(V)??"] {
				{name: t, steps: [{do: "request", target: t, expect: _whole.video}]}
			},
			for t in ["http://any.test", "http://any.test?q", "http://any.test/", "/?q"] {
				{name: "PROPFIND \(t)", steps: [{do: "request", method: "PROPFIND", target: t, headers: ["Depth: 0"], expect: {shape: "listing", listing: entries: [_entry.root]}}]}
			},
			for t in ["video.mkv", "*", "any.test:80", "ftp://any.test\(V)", "http:\(V)", "http://\(V)", "http://:80\(V)", "http://user@any.test\(V)", "http://any.test:x\(V)", "http://[::1\(V)", "http://a%2\(V)", "https://any.test\(V)", "\(V)#x", "\(V)?a#b"] {
				{name: "refused \(t)", steps: [{do: "request", target: t, expect: {status: 400, connection: "open"}}]}
			},
			{name: "PROPFIND *", steps: [{do: "request", method: "PROPFIND", target: "*", headers: ["Depth: 0"], expect: {status: 400, connection: "open"}}]},
		]
	}

	"SC-18": {
		title: "Headers and clients that change nothing"
		server: settings: TEOS_MAX_CONNECTIONS: _many
		proves: ["HT-25", "HT-32", "HT-35"]
		tree:   ["video", "films"]
		cases: [
			{name: "plain", steps: [
				_get_video & {expect: save: "file"},
				{do: "request", method: "PROPFIND", target: "/films/", headers: ["Depth: 1"], expect: {shape: "listing", save: "films"}},
			]},
			for h in ["Authorization: Basic eDp5", "Authorization: Digest", "Cookie: a=b", "Origin: http://other.test", "Referer: http://other.test/", "Accept: image/png", "Accept-Encoding: gzip, br", "TE: trailers, chunked", "Upgrade: h2c", "If: (<urn:x>)", "X-Forwarded-For: 192.0.2.1", "User-Agent:", "Cache-Control: no-cache"] {
				{name: h, steps: [
					{do: "request", target: fixtures.video.href, headers: [h], expect: {status: 200, same_as: "file"}},
					{do: "request", method: "PROPFIND", target: "/films/", headers: ["Depth: 1", h], expect: {status: 207, same_as: "films"}},
				]}
			},
			{name: "many requests from one address", steps: [{do: "repeat", times: 2000, steps: [{do: "request", method: "HEAD", target: fixtures.video.href, expect: _head.video}]}]},
		]
	}

	"SC-19": {
		title: "Hostile clients beside a download"
		server: settings: TEOS_MAX_CONNECTIONS: _many
		proves: ["HT-12", "HT-27", "HT-31", "HT-34", "PA-7", "LG-5", "LG-7"]
		tree:   ["video", "big", "films", "crowd"]
		let Get = "GET \(fixtures.video.href) HTTP/1.1\r\n\(_host)\r\n"
		let Find = "PROPFIND /films/ HTTP/1.1\r\n\(_host)Depth: 1\r\nContent-Length: \(len(_allprop))\r\n\r\n\(_allprop)"
		cases: [
			{name: "attacks", steps: [
				{do: "request", on: "film", target: fixtures.big.href, expect: _head.big & {read_only: 0}},
				{do: "parallel", tracks: [
					[{do: "read", on: "film", file: "big", each: {bytes: 1048576, every_seconds: 0.1}}],
					[
						for b in [Get, Find] for t in ["close", "reset"] {{do: "prefixes", bytes: [b], then: t}},
						{do: "repeat", times: 1000, steps: [{do: "open", on: "x"}, {do: "close", on: "x"}]},
						{do: "repeat", times: 200, steps: [
							{do: "request", on: "x", target: fixtures.big.href, expect: _head.big & {read_only: 1}},
							{do: "close", on: "x", how: "reset"},
							{do: "send", on: "y", bytes: ["PROPFIND /crowd/ HTTP/1.1\r\n\(_host)Depth: 1\r\n\r\n"]},
							{do: "close", on: "y", how: "reset"},
						]},
						{do: "repeat", times: 50, steps: [{do: "send", on: "r", bytes: [{random: 5000}], tolerate_reset: true}, {do: "close", on: "r"}]},
					],
				]},
				{do: "survives"},
			]},
			{name: "a cut is logged", steps: [
				{do: "request", on: "x", target: fixtures.big.href, expect: _head.big & {read_only: 1}},
				{do: "close", on: "x", how: "reset"},
				{do: "wait", seconds: limits.timing_tolerance_seconds.value},
				{do: "log", event: "request", on: "x", fields: {outcome: "cut", cut_reason: "client_closed", status: 200}},
			]},
			{name: "long and deep paths", steps: [
				{do: "request", target: "/\(strings.Repeat("a", 30000))", expect: status: 404},
				{do: "request", target: strings.Repeat("/a", 10000), expect: status: 404},
				{do: "request", target: strings.Repeat("/films", 5000), expect: status: 404},
			]},
			{name: "the server goes on", steps: [{do: "survives"}]},
		]
	}

	"SC-27": {
		title:  "OPTIONS"
		proves: ["OP-1", "OP-3"]
		tree:   ["video", "films", "root", "locked_file"]
		cases: [
			for t, s in {(fixtures.video.href): "options_file", "/films/": "options_directory", "/films": "options_directory", "/": "options_directory", "*": "options_file"} {
				{name: t, steps: [{do: "request", method: "OPTIONS", target: t, expect: {shape: s, connection: "open"}}]}
			},
			{name: "missing", steps: [{do: "request", method: "OPTIONS", target: "/missing", expect: status: 404}]},
			{name: "closed", steps: [{do: "request", method: "OPTIONS", target: fixtures.locked_file.href, expect: status: 403}]},
		]
	}
}
