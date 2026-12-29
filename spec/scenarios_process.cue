// Scenarios: every response, process and settings, logging.
package teos

import "strings"

// What a request for a whole fixture gives, by GET and by HEAD.
_head: {
	for k, f in fixtures if f.kind == "file" if f.href != _|_ {
		(k): {shape: "file", headers: {"Content-Length": "\(f.size)", "Content-Type": f.type, "Last-Modified": f.modified}}
	}
}
_whole: {for k, h in _head {(k): h & {body: file: k}}}

_env: {TEOS_ROOT: "{root}", TEOS_LISTEN: "[::]:{port}"}

_get_video: {do: "request", target: fixtures.video.href, expect: _whole.video}
_stop:      [{do: "signal", name: "SIGTERM"}, {do: "exit"}]

scenarios: {
	"SC-1": {
		title:  "What holds for every response and every log line of all scenarios"
		proves: ["HT-3", "HT-26", "HT-27", "HT-28", "HT-29", "HT-32", "HT-31", "HT-33", "CN-1", "CN-12", "OP-3", "PR-13", "LG-1", "LG-5", "LG-6"]
		server: null
		always: {
			version_line: "HTTP/1.1"
			// 500 is for a failing host, which no scenario has.
			statuses: [100, 200, 206, 207, 304, 400, 403, 404, 405, 408, 412, 413, 414, 416, 431, 503, 505]
			required: Date: pattern: _date
			content_length_except: [100, 304]
			allow_only_on:         "405, and 200 to OPTIONS"
			forbidden:             ["Transfer-Encoding", "Content-Encoding", "WWW-Authenticate", "Location", "Set-Cookie"]
			forbidden_prefixes:    ["Access-Control-"]
			error_body:            {max_bytes: limits.error_body_bytes.value, type: limits.error_content_type.value, except_shape: "depth_refused"}
			checks: [
				"Of a response 100 the status line, the grammar of its header lines and the forbidden headers are checked, that no header occurs twice, and that it has neither Content-Length nor a body; check a dropped 100 up to its last received byte. The other response checks are for final responses.",
				"The status line and every header line follow the grammar of RFC 9112 sections 4 and 5, byte by byte.",
				"Date is a date that exists, with the right day of the week, not earlier than the first byte of its request was sent, or than the connection for a 503, and not later than the first byte of the response, give or take the tolerance.",
				"In a 206, Content-Length is last - first + 1 of Content-Range.",
				"No body holds the text of the fixture secret.",
				"The body has the declared length, or none for HEAD and 304, unless the step expects a cut; nothing follows it but a next response.",
				"No header occurs twice in a response.",
				"Content-Length is a number in decimal digits. In the answer to HEAD with a status of 400 or above it is at most the largest error body.",
				"Content-Range is in every 206 and 416 and in no other response.",
				"Connection: close is present exactly when the server ends the connection after the response, subject to CN-1. A later stall on the next message cannot change that header.",
				"Every line of the log is valid against `log`, unknown fields allowed; its time exists and lies, give or take the tolerance, between the beginning of its connection, or of the process for a line of another kind, and the moment at which the runner read it.",
				"Apply LG-9 and the log steps first. Otherwise require one request line per begun final response, in order by client address and port, and none for any other message. It must arrive by the tolerance after the last byte received or, for a cut, after either side ends the connection. Check the observed status and range (the expected ones for a cut header), body_bytes by the conventions, and method and target as sent or null for a missing or invalid request line or a 503.",
				"Standard output stays empty, except for --version.",
				"The version in every listening line is the one that --version prints.",
			]
		}
	}

	"SC-2": {
		title:  "Version and arguments"
		proves: ["PR-2", "PR-4"]
		tree:   ["root"]
		server: null
		cases: [
			{name: "version, empty environment", steps: [{do: "start", args: ["--version"], expect: "exit", stdout: pattern: "^teos [!-~]+\n$"}]},
			{name: "version, invalid environment", steps: [
				{do: "start", args: ["--version"], env: {TEOS_ROOT: "relative", TEOS_UNKNOWN: "1"}, expect: "exit", stdout: pattern: "^teos [!-~]+\n$"},
				// The environment is not looked at, so the undefined name gets no line.
				{do: "log", event: "unknown_variable", count: 0},
			]},
			{name: "version beside a running server", steps: [
				{do: "start", env: _env, expect: "listening"},
				{do: "start", as: "second", args: ["--version"], env: _env, expect: "exit", stdout: pattern: "^teos [!-~]+\n$"},
				_stop[0], _stop[1],
			]},
			for a in [["--help"], ["serve"], [""], ["--version", "x"], ["--version", "--version"], ["-version"]] {
				{name: "arguments \(strings.Join(a, " ")), \(len(a))", steps: [{do: "start", args: a, env: _env, expect: "failure", setting: null}]}
			},
		]
	}

	"SC-3": {
		title:  "Refused environments"
		proves: ["PR-4", "PR-5", "PR-7"]
		tree:   ["root", "secret", "locked_directory", "names_only", "search_only"]
		server: null
		cases: [for n, e in examples.invalid {
			{name: n, steps: [{do: "start", env: e.env, expect: "failure", setting: e.setting}]}
		}]
	}

	"SC-4": {
		title:  "Accepted environments"
		proves: ["PR-1", "PR-5", "PR-12"]
		tree:   ["root", "video"]
		server: null
		cases: [
			for n, e in examples.valid if n != "listen on IPv6" {
				{name: n, steps: [
					{do: "start", env: e.env, expect: "listening"},
					if e.env.TEOS_LISTEN == _|_ {{do: "log", event: "listening", fields: address: settings.TEOS_LISTEN.default}},
					{do: "survives"},
					_stop[0],
					{do: "exit"},
					// Counted over the whole run, as no rule says when a line is written: one for each name of
					// warns and no other, so none for a setting, an ignored name or a name outside the family.
					for v in e.warns {{do: "log", event: "unknown_variable", fields: variable: v}},
					{do: "log", event: "unknown_variable", count: len(e.warns)},
				]}
			},
		]
	}

	"SC-5": {
		title:  "A root that is a symbolic link"
		proves: ["PR-7"]
		tree:   ["root_link", "video", "films"]
		server: null
		cases: [{name: "link", steps: [
			{do: "start", env: {TEOS_ROOT: "{work}/root-link", TEOS_LISTEN: "[::]:{port}"}, expect: "listening"},
			_get_video,
			{do: "request", method: "PROPFIND", target: "/films/", headers: ["Depth: 1"], expect: {shape: "listing", listing: entries: _listing.films}},
			_stop[0], _stop[1],
		]}]
	}

	"SC-6": {
		title:  "Addresses of the listener"
		proves: ["PR-8", "PR-10", "PR-12"]
		tree:   ["video"]
		server: null
		cases: [
			for l, reach in {
				"[::]:{port}":      {"127.0.0.1": "accepted", "127.0.0.2": "accepted", "::1": "accepted"}
				"[0:0::0]:{port}":  {"127.0.0.1": "accepted", "127.0.0.2": "accepted", "::1": "accepted"}
				"0.0.0.0:{port}":   {"127.0.0.1": "accepted", "127.0.0.2": "accepted", "::1": "refused"}
				"127.0.0.1:{port}": {"127.0.0.1": "accepted", "127.0.0.2": "refused", "::1": "refused"}
				"[::1]:{port}":     {"127.0.0.1": "refused", "127.0.0.2": "refused", "::1": "accepted"}
			} {
				{name: l, steps: [
					{do: "start", env: {TEOS_ROOT: "{root}", TEOS_LISTEN: l}, expect: "listening"},
					{do: "log", event: "listening", fields: address: l},
					for a, r in reach {{do: "open", on: a, to: a, expect: r}},
					for a, r in reach if r == "accepted" {_get_video & {on: a}},
					for a, r in reach if r == "accepted" {{do: "log", event: "request", on: a, fields: client_address: a}},
					_stop[0], _stop[1],
				]}
			},
			{name: "a port that is taken on every address", steps: [
				{do: "start", env: _env, expect: "listening"},
				{do: "start", as: "second", env: {TEOS_ROOT: "{root}", TEOS_LISTEN: "127.0.0.1:{port}"}, expect: "failure", setting: "TEOS_LISTEN"},
				{do: "survives"},
				_stop[0], _stop[1],
			]},
			{name: "a port that is taken on one address", steps: [
				{do: "start", env: {TEOS_ROOT: "{root}", TEOS_LISTEN: "127.0.0.1:{port}"}, expect: "listening"},
				{do: "start", as: "second", env: _env, expect: "failure", setting: "TEOS_LISTEN"},
				{do: "survives"},
				_stop[0], _stop[1],
			]},
			{name: "a port that is taken", steps: [
				{do: "start", env: _env, expect: "listening"},
				{do: "start", as: "second", env: _env, expect: "failure", setting: "TEOS_LISTEN"},
				{do: "survives"},
				_stop[0], _stop[1],
			]},
		]
	}

	"SC-7": {
		title:  "Restart on the same port"
		proves: ["PR-10", "CN-20"]
		tree:   ["video", "big"]
		server: null
		cases: [{name: "restart", steps: [
			{do: "start", env: _env & {TEOS_SHUTDOWN_GRACE_SECONDS: "0"}, expect: "listening"},
			{do: "repeat", times: 10, steps: [_get_video & {headers: ["Connection: close"]}]},
			{do: "request", on: "a", target: fixtures.big.href, expect: _head.big & {read_only: 0}},
			_stop[0], _stop[1],
			{do: "start", env: _env, expect: "listening"},
			_get_video,
			_stop[0], _stop[1],
		]}]
	}

	"SC-8": {
		title:  "No name is reserved"
		proves: ["PR-14", "PA-7"]
		tree:   ["metrics"]
		cases: [
			{name: "a file with such a name", steps: [{do: "request", target: "/metrics", expect: _whole.metrics}]},
			for t in ["/status", "/health", "/healthz", "/api", "/control", "/favicon.ico", "/index.html", "/.well-known/x", "/robots.txt"] {
				{name: t, steps: [{do: "request", target: t, expect: status: 404}]}
			},
		]
	}

	"SC-50": {
		title: "The log under load"
		server: settings: TEOS_MAX_CONNECTIONS: _many
		proves: ["LG-1", "LG-5", "LG-7"]
		tree:   ["video", "films"]
		cases: [{name: "20 clients", steps: [
			{do: "parallel", tracks: [for c in _twenty {
				[{do: "repeat", times: 50, steps: [
					{do: "request", target: fixtures.video.href, headers: ["Range: bytes=\(c)-\(c+99)"], expect: {shape: "range", body: {file: "video", first: c, last: c + 99}}},
					{do: "request", method: "HEAD", target: fixtures.video.href, expect: _head.video},
					{do: "request", method: "PROPFIND", target: "/films/", headers: ["Depth: 0"], expect: {shape: "listing", listing: entries: [_entry.films]}},
					{do: "request", target: "/missing-\(c)?\(_long)", expect: status: 404},
				]}]
			}]},
			{do: "log", event: "request", count: 4000, fields: {outcome: "completed", cut_reason: null}},
		]}]
	}

	"SC-55": {
		title:  "A paused log reader catches up"
		proves: ["LG-1", "LG-5", "LG-7", "LG-9", "LG-10", "CN-15"]
		tree:   ["video"]
		let Limit = limits.log_pending_bytes.value
		let Payload = strings.Repeat("x", 24000)
		cases: [{name: "pause and drain", steps: [
			{do: "request", on: "a", method: "HEAD", target: fixtures.video.href, expect: _head.video},
			{do: "log", event: "request", on: "a", count: 1},
			{do: "leave log", check: true},
			// Unique targets alone account for more than twice the pending limit.
			{do: "repeat", times: div(2*Limit, len(Payload)) + 1, steps: [
				{do: "request", on: "a", method: "HEAD", target: "\(fixtures.video.href)?{iteration}-\(Payload)", expect: _head.video & {connection: "open"}},
			]},
			{do: "wait", seconds: _tolerance + 0.5},
			// Room for the pipe and for measurement at line boundaries.
			{do: "read log", backlog: {on: "a", max_bytes: Limit + 1048576}},
			{do: "request", on: "a", method: "HEAD", target: "\(fixtures.video.href)?resumed", expect: _head.video},
			{do: "log", event: "request", on: "a", fields: {target: "\(fixtures.video.href)?resumed", outcome: "completed"}},
		]}]
	}

	"SC-51": {
		title:  "Nobody reads the log"
		proves: ["LG-9", "HT-34"]
		tree:   ["video"]
		server: null
		cases: [{name: "a log that is read again", steps: [
			{do: "start", env: _env & {TEOS_MAX_CONNECTIONS: _many}, expect: "listening"},
			{do: "leave log"},
			{do: "repeat", times: 5000, steps: [{do: "request", method: "HEAD", target: fixtures.video.href, expect: _head.video}]},
			{do: "read log"},
			{do: "request", on: "late", method: "HEAD", target: fixtures.video.href, expect: _head.video},
			{do: "log", event: "request", on: "late", fields: {method: "HEAD", status: 200, outcome: "completed"}},
			_stop[0], _stop[1],
			{do: "log", event: "shutdown", fields: signal: "SIGTERM", last: true},
		]}, for n, s in {"closed log": "close log", "a log that is not read": "leave log"} {name: n, steps: [
			{do: "start", env: _env & {TEOS_MAX_CONNECTIONS: _many}, expect: "listening"},
			{do: s},
			// Their lines are many times what the pipe holds.
			{do: "repeat", times: 5000, steps: [{do: "request", method: "HEAD", target: fixtures.video.href, expect: _head.video}]},
			{do: "survives"},
			_stop[0], _stop[1],
		]}]
	}
}

_twenty: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19]
// Longer than what a pipe takes in one piece.
_long: "a=" + strings.Repeat("0123456789", 800)
