// Scenarios: connections and shutdown.
package teos

import (
	"list"
	"strings"
)

_tolerance: limits.timing_tolerance_seconds.value

_get_big_unread: {do: "request", target: fixtures.big.href, expect: _head.big & {read_only: 0}}

scenarios: {
	"SC-41": {
		title:  "Persistence and pipelining"
		proves: ["HT-7", "CN-1", "CN-3"]
		tree:   ["video", "films"]
		let V = fixtures.video.href
		let Seq = [
			{m: "GET", t: V, h: "", e: _whole.video},
			{m: "HEAD", t: V, h: "", e: _head.video},
			{m: "PROPFIND", t: "/films/", h: "Depth: 0\r\nContent-Length: \(len(_allprop))\r\n", b: _allprop, e: _films0},
			{m: "GET", t: "/missing", h: "", e: status: 404},
			{m: "PUT", t: V, h: "", e: shape: "method_refused"},
			{m: "GET", t: "/%zz", h: "", e: status: 400},
			{m: "GET", t: V, h: "Range: bytes=99999999-\r\n", e: shape: "range_refused"},
			{m: "GET", t: V, h: "If-None-Match: *\r\n", e: shape: "not_modified"},
			{m: "GET", t: V, h: "Range: bytes=7-8\r\n", e: {shape: "range", body: {file: "video", first: 7, last: 8}}},
		]
		let Wire = [for s in Seq {"\(s.m) \(s.t) HTTP/1.1\r\n\(_host)\(s.h)\r\n" + [if s.b != _|_ {s.b}, ""][0]}]
		cases: [
			{name: "one after another", steps: [for i, s in Seq for x in [
				{do: "send", on: "a", bytes: [Wire[i]]},
				{do: "receive", on: "a", method: s.m, expect: s.e & {connection: "open"}},
			] {x}]},
			{name: "all in one write, with an empty line between", steps: [
				{do: "send", on: "a", bytes: [for i, w in Wire for p in [if i == 2 {"\r\n"}, w] {p}]},
				for s in Seq {{do: "receive", on: "a", method: s.m, expect: s.e & {connection: "open"}}},
			]},
			for h in ["close", "Keep-Alive, CLOSE", "close, x", "close\r\nConnection: x", "x\r\nConnection: close"] {
				{name: "Connection: \(strings.Replace(h, "\r\n", " and ", -1))", steps: [
					{do: "send", on: "a", bytes: ["GET \(V) HTTP/1.1\r\n\(_host)Connection: \(h)\r\n\r\n", Wire[0]], tolerate_reset: true},
					{do: "receive", on: "a", expect: _whole.video & {connection: "closed"}},
				]}
			},
			for h in ["", "Connection: keep-alive\r\n"] {
				{name: "HTTP/1.0 \(len(h))", steps: [
					{do: "send", on: "a", bytes: ["GET \(V) HTTP/1.0\r\n\(h)\r\n"]},
					{do: "receive", on: "a", expect: _whole.video & {connection: "closed"}},
				]}
			},
		]
	}

	"SC-42": {
		title:  "The last response arrives whole"
		proves: ["CN-5", "CN-1", "CN-3", "CN-21", "HT-18"]
		tree:   ["video"]
		cases: [
			{name: "an unused body", steps: [
				{do: "send", on: "a", bytes: ["GET \(fixtures.video.href) HTTP/1.1\r\n\(_host)Content-Length: \(2*limits.discard_bytes.value)\r\n\r\n", {repeat: "x", count: limits.discard_bytes.value}]},
				{do: "close", on: "a", how: "sending side"},
				{do: "wait", seconds: limits.discard_seconds.value / 2},
				{do: "receive", on: "a", expect: _whole.video & {connection: "closed"}},
			]},
			{name: "a head that is too large", steps: [
				{do: "send", on: "a", bytes: [_before, {repeat: "a", count: _head_fill + 1 + limits.discard_bytes.value/2}]},
				{do: "close", on: "a", how: "sending side"},
				{do: "wait", seconds: limits.discard_seconds.value / 2},
				{do: "receive", on: "a", expect: {status: 431, connection: "closed"}},
			]},
			{name: "a client that closes its sending side", steps: [
				{do: "send", on: "a", bytes: ["GET \(fixtures.video.href) HTTP/1.1\r\n\(_host)\r\n"]},
				{do: "close", on: "a", how: "sending side"},
				{do: "receive", on: "a", expect: _whole.video},
			]},
			{name: "two requests before the sending side closes", steps: [
				{do: "send", on: "a", bytes: ["GET \(fixtures.video.href) HTTP/1.1\r\n\(_host)\r\nHEAD \(fixtures.video.href) HTTP/1.1\r\n\(_host)\r\n"]},
				{do: "close", on: "a", how: "sending side"},
				{do: "receive", on: "a", expect: _whole.video & {connection: "open"}},
				{do: "receive", on: "a", method: "HEAD", expect: _head.video},
				{do: "end", on: "a"},
			]},
			for n, b in {
				"nothing":                  ""
				"a part of a head":         "GET / HTTP/1.1\r\nHost"
				"a part of a body":         "PROPFIND / HTTP/1.1\r\n\(_host)Depth: 0\r\nContent-Length: 9\r\n\r\n<D"
				"a part of a chunked body": "PROPFIND / HTTP/1.1\r\n\(_host)Depth: 0\r\nTransfer-Encoding: chunked\r\n\r\n9\r\n<D"
			} {
				{name: "\(n) and then the end", steps: [
					{do: "open", on: "a"},
					{do: "send", on: "a", bytes: [b]},
					// The wait lets an end that does not wait for the client arrive before the client closes.
					{do: "wait", seconds: 1},
					{do: "close", on: "a", how: "sending side"},
					{do: "end", on: "a", after: "close"},
				]}
			},
		]
	}

	"SC-43": {
		title:  "Slow and silent clients"
		proves: ["CN-7", "CN-8", "CN-9", "CN-12", "HT-7"]
		tree:   ["films", "big", "video"]
		server: settings: {TEOS_HEADER_TIMEOUT_SECONDS: "3", TEOS_BODY_TIMEOUT_SECONDS: "5", TEOS_IDLE_TIMEOUT_SECONDS: "8"}
		cases: [
			for n, b in {"one byte": ["G"], "an empty line": ["\r\n"], "no last line": ["GET / HTTP/1.1\r\n\(_host)"]} {
				{name: n, steps: [
					{do: "send", on: "a", bytes: b},
					{do: "receive", on: "a", expect: {status: 408, not_before: 3 - 0.1, within: 3 + _tolerance, connection: "closed"}},
					{do: "log", event: "request", on: "a", fields: {status: 408, duration_ms: between: [2900, 5500]}},
				]}
			},
			{name: "a head byte by byte", steps: [{do: "open", on: "a"}, {do: "parallel", tracks: [
				[{do: "send", on: "a", bytes: ["GET / HTTP/1.1\r\n"], every_seconds: 1, tolerate_reset: true}],
				[{do: "receive", on: "a", expect: {status: 408, not_before: 3 - 0.1, within: 3 + _tolerance}}],
			]}]},
			{name: "a body byte by byte", steps: [
				{do: "send", on: "a", bytes: ["PROPFIND /films/ HTTP/1.1\r\n\(_host)Depth: 0\r\nContent-Length: 20\r\n\r\n"]},
				{do: "parallel", tracks: [
					[{do: "send", on: "a", bytes: [{repeat: " ", count: 10}], every_seconds: 1, tolerate_reset: true}],
					[{do: "receive", on: "a", method: "PROPFIND", expect: {status: 408, since: "sent", not_before: 5, within: 5 + _tolerance}}],
				]},
				{do: "log", event: "request", on: "a", fields: {status: 408, duration_ms: between: [4900, 7500]}},
			]},
			{name: "nothing at all", steps: [
				{do: "open", on: "a"},
				{do: "end", on: "a", not_before: 8 - 0.1, within: 8 + _tolerance},
			]},
			{name: "nothing after a response", steps: [
				{do: "request", on: "a", method: "HEAD", target: fixtures.video.href, expect: _head.video},
				{do: "end", on: "a", not_before: 8 - 0.1, within: 8 + _tolerance},
			]},
			{name: "a body behind a long response", steps: [
				_get_big_unread & {on: "a"},
				{do: "send", on: "a", bytes: ["PROPFIND /films/ HTTP/1.1\r\n\(_host)Depth: 0\r\nContent-Length: \(len(_allprop))\r\n\r\n"]},
				{do: "wait", seconds: 7},
				{do: "read", on: "a", file: "big"},
				// The wait lets an answer that does not wait for the body arrive before the body is sent.
				{do: "wait", seconds: 1},
				{do: "send", on: "a", bytes: [_allprop]},
				{do: "receive", on: "a", method: "PROPFIND", expect: _films0 & {connection: "open", after: "send"}},
			]},
			{name: "a next request that began under a long response", steps: [
				_get_big_unread & {on: "a"},
				{do: "send", on: "a", bytes: ["GET \(fixtures.video.href) HTTP/1.1\r\n"]},
				{do: "wait", seconds: 6},
				{do: "read", on: "a", file: "big"},
				// Leave the tolerance and room for the gaps between steps before CN-7.
				{do: "wait", seconds: 0.5},
				{do: "send", on: "a", bytes: [_host, "\r\n"]},
				{do: "receive", on: "a", expect: _whole.video & {connection: "open", after: "send"}},
			]},
		]
	}

	"SC-44": {
		title:  "Clients that do not read, or read slowly"
		proves: ["CN-10", "CN-11", "CN-12", "LG-7"]
		tree:   ["huge", "big"]
		server: settings: TEOS_SEND_STALL_TIMEOUT_SECONDS: "4"
		let Start = {do: "request", target: fixtures.huge.href, expect: _head.huge & {read_only: 0}}
		cases: [
			{name: "no reading", steps: [
				Start & {on: "a"},
				{do: "wait", seconds: 3.5},
				{do: "log", event: "request", on: "a", count: 0},
				// 4 seconds, one for the socket buffers to fill, and the tolerance for the cut; the next step waits for the log line. The time in the log may also hold the 2 seconds in which a response has to start.
				{do: "wait", seconds: 1.5 + _tolerance},
				{do: "log", event: "request", on: "a", fields: {status: 200, outcome: "cut", cut_reason: "send_stall", duration_ms: between: [3900, 9500]}},
				{do: "read", on: "a", file: "huge", expect: "cut"},
			]},
			{name: "a pause below the limit", steps: [
				_get_big_unread & {on: "a"},
				{do: "wait", seconds: 3.5},
				{do: "read", on: "a", file: "big"},
			]},
			{name: "slow reading", steps: [
				Start & {on: "a"},
				{do: "read", on: "a", file: "huge", each: {bytes: limits.slow_reader_bytes.value, every_seconds: 1.5, for_seconds: 15}, expect: "more"},
				{do: "close", on: "a"},
			]},
		]
	}

	"SC-45": {
		title:  "A long pause with the default settings"
		proves: ["CN-8", "CN-10"]
		tree:   ["big"]
		cases: [{name: "pause", steps: [
			_get_big_unread & {on: "a"},
			{do: "wait", seconds: settings.TEOS_IDLE_TIMEOUT_SECONDS.default + 10},
			{do: "read", on: "a", file: "big"},
			{do: "request", on: "a", method: "HEAD", target: fixtures.big.href, expect: _head.big},
			{do: "end", on: "a", not_before: settings.TEOS_IDLE_TIMEOUT_SECONDS.default - 0.1, within: settings.TEOS_IDLE_TIMEOUT_SECONDS.default + _tolerance},
		]}, {name: "a silent connection", steps: [
			{do: "open", on: "a"},
			{do: "end", on: "a", not_before: settings.TEOS_IDLE_TIMEOUT_SECONDS.default - 0.1, within: settings.TEOS_IDLE_TIMEOUT_SECONDS.default + _tolerance},
		]}]
	}

	"SC-53": {
		title:  "The default time for a client that does not read"
		proves: ["CN-10"]
		tree:   ["huge"]
		slow:   true
		let T = settings.TEOS_SEND_STALL_TIMEOUT_SECONDS.default
		cases: [{name: "no reading", steps: [
			{do: "request", on: "a", target: fixtures.huge.href, expect: _head.huge & {read_only: 0}},
			{do: "wait", seconds: T - 10},
			{do: "log", event: "request", on: "a", count: 0},
			{do: "wait", seconds: 11 + _tolerance},
			{do: "log", event: "request", on: "a", fields: {status: 200, outcome: "cut", cut_reason: "send_stall", duration_ms: between: [T*1000 - 100, T*1000 + 5500]}},
			{do: "read", on: "a", file: "huge", expect: "cut"},
		]}]
	}

	"SC-54": {
		title:  "Pipelined requests without a single read"
		tree:   ["big", "films", "video"]
		proves: ["CN-3", "CN-10", "CN-12", "CN-13", "CN-14", "CN-15", "CN-22", "HT-23", "HT-38", "LG-5", "LG-7"]
		let Stall = 5
		server: settings: {
			TEOS_MAX_CONNECTIONS:            "1"
			TEOS_SEND_STALL_TIMEOUT_SECONDS: "\(Stall)"
			// If a whole 100 fits, a 408 cannot free this slot before the early probe.
			TEOS_BODY_TIMEOUT_SECONDS: "9"
		}
		let Expect = "PROPFIND /films/ HTTP/1.1\r\n\(_host)Depth: 0\r\nExpect: 100-continue\r\nContent-Length: \(len(_allprop))\r\n\r\n"
		cases: [
			for tail in [
				{name: "the first byte of a final response", status: 200, head: "GET \(fixtures.big.href) HTTP/1.1\r\n\(_host)\r\n"},
				{name: "the first byte of 100 Continue", status: 100, head: Expect},
			] {
				{name: tail.name, steps: [{
					do:          "stall trial"
					file:        "big"
					range_bytes: 2 * limits.buffered_bytes.value
					next:        [tail.head]
					blocked:     tail.status
					attempts:    6
					// Before expiry, then after the time to start, stall, act and uncount.
					probe: {before: Stall - 0.5, after: limits.response_start_seconds.value + Stall + 2*_tolerance + 0.5}
				}]}
			},
			{name: "the body ends while the previous response blocks", steps: [
				_get_big_unread & {on: "a"},
				{do: "send", on: "a", bytes: [Expect]},
				{do: "wait", seconds: 1},
				{do: "send", on: "a", bytes: [_allprop]},
				{do: "read", on: "a", file: "big"},
				{do: "receive", on: "a", method: "PROPFIND", expect: _films0 & {connection: "open"}},
				{do: "log", on: "a", event: "request", count: 2, fields: outcome: "completed"},
			]},
		]
	}

	"SC-46": {
		title:  "The ceiling of connections"
		proves: ["CN-13", "CN-14", "CN-22", "CN-5", "LG-6"]
		tree:   ["video", "big"]
		server: settings: {TEOS_MAX_CONNECTIONS: "3", TEOS_HEADER_TIMEOUT_SECONDS: "300", TEOS_IDLE_TIMEOUT_SECONDS: "300"}
		cases: [{name: "three connections", steps: [
			{do: "open", on: "idle"},
			{do: "send", on: "half", bytes: ["GET \(fixtures.video.href) HTTP/1.1\r\n"]},
			_get_big_unread & {on: "unread"},
			// It still counts while its response runs.
			{do: "close", on: "unread", how: "sending side"},
			{do: "open", on: "fourth"},
			{do: "receive", on: "fourth", expect: shape: "overload"},
			{do: "repeat", times: 50, steps: [{do: "request", target: fixtures.video.href, expect: {shape: "overload", connection: "closed"}}]},
			{do: "log", event: "request", count: 51, fields: {status: 503, method: null, target: null}},
			{do: "send", on: "half", bytes: [_host, "\r\n"]},
			{do: "receive", on: "half", expect: _whole.video & {connection: "open", after: "send"}},
			_get_video & {on: "half"},
			{do: "close", on: "idle"},
			{do: "wait", seconds: _tolerance + 0.5},
			_get_video & {on: "next"},
		]}]
	}

	"SC-47": {
		title:  "Requests do not wait for each other"
		proves: ["CN-13", "CN-15", "HT-35"]
		tree:   ["big", "huge", "films", "video"]
		let Third = list.Range(0, div(settings.TEOS_MAX_CONNECTIONS.default-4, 3), 1)
		let Piece = 1048576
		cases: [{name: "beside idle, slow and stalled connections", steps: [
			for i in Third {{do: "open", on: "idle\(i)"}},
			for i in Third {_get_big_unread & {on: "unread\(i)"}},
			for i in Third {{do: "send", on: "half\(i)", bytes: ["GET / HTTP/1.1\r\n"]}},
			{do: "parallel", tracks: [
				[{do: "repeat", times: 20, steps: [{do: "request", on: "list", method: "PROPFIND", target: "/films/", headers: ["Depth: 1"], expect: {shape: "listing", listing: entries: _listing.films}}]}],
				[{do: "repeat", times: 20, steps: [_get_video & {on: "video"}]}],
				for t in [0, 1] {
					[for i in list.Range(0, 50, 1) {
						let A = (2*i + t) * Piece
						{do: "request", on: "range\(t)", target: fixtures.big.href, headers: ["Range: bytes=\(A)-\(A+Piece-1)"], expect: {shape: "range", body: {file: "big", first: A, last: A + Piece - 1}}}
					}]
				},
			]},
			for i in Third {{do: "read", on: "unread\(i)", file: "big"}},
		]}]
	}

	"SC-48": {
		title:  "Stop with responses in flight"
		proves: ["CN-12", "CN-17", "CN-18", "CN-19", "CN-20", "LG-7"]
		tree:   ["big", "huge", "video", "films"]
		server: null
		cases: [{name: "SIGTERM", steps: [
			{do: "start", env: _env & {TEOS_SHUTDOWN_GRACE_SECONDS: "6", TEOS_HEADER_TIMEOUT_SECONDS: "300", TEOS_BODY_TIMEOUT_SECONDS: "300"}, expect: "listening"},
			{do: "open", on: "idle"},
			{do: "send", on: "half", bytes: ["GET / HTTP/1.1\r\n"]},
			{do: "send", on: "a", bytes: ["GET \(fixtures.big.href) HTTP/1.1\r\n\(_host)\r\nGET \(fixtures.video.href) HTTP/1.1\r\n\(_host)\r\n"]},
			{do: "receive", on: "a", expect: _head.big & {read_only: 0}},
			{do: "request", on: "b", target: fixtures.huge.href, expect: _head.huge & {read_only: 0}},
			// What is left is more than the socket buffers hold and little enough to be read in the grace.
			{do: "read", on: "a", bytes: fixtures.big.size - 2*limits.buffered_bytes.value, file: "big", expect: "more"},
			for n in ["c", "d"] {{do: "send", on: n, bytes: ["PROPFIND /films/ HTTP/1.1\r\n\(_host)Depth: 0\r\nExpect: 100-continue\r\nContent-Length: \(len(_allprop))\r\n\r\n"]}},
			// The 100 shows that the server has the whole head.
			for n in ["c", "d"] {{do: "receive", on: n, method: "PROPFIND", expect: status: 100}},
			// The wait lets an end that does not wait for the signal arrive before the signal.
			{do: "wait", seconds: 1},
			{do: "signal", name: "SIGTERM"},
			{do: "parallel", tracks: [
				[{do: "end", on: "idle", after: "signal"}],
				[{do: "end", on: "half", after: "signal"}],
				[{do: "wait", seconds: _tolerance + 0.5}, {do: "open", on: "new", expect: "refused"}, {do: "wait", seconds: 2}, {do: "open", on: "later", expect: "refused"}],
				[{do: "wait", seconds: 1}, {do: "read", on: "a", file: "big"}, {do: "end", on: "a"}],
				[{do: "wait", seconds: 1}, {do: "send", on: "c", bytes: [_allprop]}, {do: "receive", on: "c", method: "PROPFIND", expect: _films0 & {connection: "closed", after: "send"}}],
				[{do: "end", on: "d", since: "signal", not_before: 6, within: 6 + _tolerance}],
				[{do: "exit", not_before: 6, within: 6 + _tolerance}],
			]},
			{do: "read", on: "b", file: "huge", expect: "cut"},
			{do: "log", event: "request", on: "a", fields: {status: 200, outcome: "completed"}},
			{do: "log", event: "request", on: "b", fields: {status: 200, outcome: "cut", cut_reason: "shutdown", duration_ms: between: [5900, 60000]}},
			{do: "log", event: "shutdown", fields: signal: "SIGTERM", last: true},
		]}]
	}

	"SC-49": {
		title:  "Stop with nothing to wait for"
		proves: ["CN-17", "CN-19", "CN-20"]
		tree:   ["big", "video"]
		server: null
		cases: [
			{name: "SIGINT and an idle connection", steps: [
				{do: "start", env: _env, expect: "listening"},
				_get_video & {on: "idle"},
				// The wait lets an end that does not wait for the signal arrive before the signal.
				{do: "wait", seconds: 1},
				{do: "signal", name: "SIGINT"},
				{do: "exit"},
				{do: "end", on: "idle", after: "signal"},
				{do: "log", event: "shutdown", fields: signal: "SIGINT", last: true},
			]},
			{name: "no grace", steps: [
				{do: "start", env: _env & {TEOS_SHUTDOWN_GRACE_SECONDS: "0"}, expect: "listening"},
				_get_big_unread & {on: "a"},
				{do: "signal", name: "SIGTERM"},
				{do: "exit"},
				{do: "read", on: "a", file: "big", expect: "cut"},
			]},
		]
	}
}
