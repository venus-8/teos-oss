// Rules: process and settings, HTTP layer, OPTIONS.
package teos

let Fail = {process: "startup failure", sets: setting: input: "variable.name"}

rules: {
	"PR-1": {level: "MUST", observe: "process", form: {
		kind:   "formula"
		inputs: {environment: "environment", name: "setting.name"}
		outputs: value: "name in environment ? environment[name] : default(name)"
		examples: [
			{given: {environment: TEOS_LISTEN: "127.0.0.1:1", name: "TEOS_LISTEN"}, gives: value: "127.0.0.1:1"},
			{given: {environment: {}, name: "TEOS_LISTEN"}, gives: value: settings.TEOS_LISTEN.default},
		]
	}, explain: "The configuration comes from the environment only; a setting that is not set has its default."}
	"PR-15": {level: "MUST", observe: "process", form: {
		kind: "order"
		checks: [
			{id: "arguments", rules: ["PR-2"], ends: ["prints its version", "startup failure"]},
			{id: "variables", rules: ["PR-1", "PR-5"], ends: ["startup failure"]},
			{id: "root", rules: ["PR-7"], ends: ["startup failure"]},
			{id: "listener", rules: ["PR-10"], ends: ["startup failure"]},
		]
		passed: "the start": process: "listens"
	}, explain: "The start. --version is judged before the environment is looked at."}
	"PR-2": {level: "MUST", observe: "process", form: {
		kind: "table"
		rows: [
			{id: "none", when: arguments: [], then: goes_on: true, examples: [{arguments: []}]},
			{id: "version", when: arguments: ["--version"], then: process: "prints its version", examples: [{arguments: ["--version"]}]},
			{id: "other", when: {}, then: {process: "startup failure", sets: setting: null}, examples: [{arguments: ["--help"]}, {arguments: ["--version", "--version"]}, {arguments: [""]}]},
		]
	}, explain: "With --version alone the server prints the word teos and its version (grammar version_text) on standard output, exits with status 0 and opens no listener, whatever the environment holds."}
	"PR-4": {level: "MUST", observe: "process", form: {
		kind:   "timing"
		from:   ["start"]
		within: limits.startup_seconds.ref
		when: "start.result": "failure"
		then: ["log_startup_failure", "exit_failure"]
	}, explain: "What a startup failure is. Several at once give one line, for any one of them."}
	"PR-5": {level: "MUST", observe: "process", form: {
		kind:  "table"
		each:  "variable"
		stops: true
		usual: {"variable.numeric": true, "variable.family": true, "variable.defined": true, "variable.ignored": false, "variable.set": true, "variable.required": false, "variable.typed": true, "variable.number": 5, "variable.minimum": 1, "variable.maximum": 9}
		rows: [
			{id: "foreign", when: "variable.family": false, then: goes_on: true, examples: [{"variable.family": false}]},
			{id: "ignored", when: {"variable.defined": false, "variable.ignored": true}, then: goes_on: true, examples: [{"variable.defined": false, "variable.ignored": true}]},
			{id: "undefined", when: "variable.defined": false, then: {goes_on: true, sets: warning: input: "variable.name"}, examples: [{"variable.defined": false}]},
			{id: "required", when: {"variable.set": false, "variable.required": true}, then: Fail, examples: [{"variable.set": false, "variable.required": true}]},
			{id: "default", when: "variable.set": false, then: goes_on: true, examples: [{"variable.set": false}]},
			{id: "malformed", when: "variable.typed": false, then: Fail, examples: [{"variable.typed": false}]},
			{id: "text", when: "variable.numeric": false, then: goes_on: true, examples: [{"variable.numeric": false}]},
			{id: "below", when: "variable.number": below: input: "variable.minimum", then: Fail, examples: [{"variable.number": 0}]},
			{id: "above", when: "variable.number": above: input: "variable.maximum", then: Fail, examples: [{"variable.number": 10}]},
			{id: "good", when: {}, then: goes_on: true, examples: [{"variable.number": 1}, {"variable.number": 9}]},
		]
	}, explain: "An undefined name of the family is not used and gets a warning line, so that a misspelt one is noticed and the start still goes on; reserved prefixes are undefined names. The names a container platform adds for a service called teos are ignored without a line."}
	"PR-7": {level: "MUST", observe: "process", form: {
		kind:  "table"
		usual: {"root.kind": "directory", "root.readable": true, "root.searchable": true}
		let Root = {process: "startup failure", sets: setting: "TEOS_ROOT"}
		rows: [
			{id: "no_directory", when: "root.kind": not: "directory", then: Root, examples: [{"root.kind": "missing"}, {"root.kind": "other"}]},
			{id: "unreadable", when: "root.readable": false, then: Root, examples: [{"root.readable": false}]},
			{id: "unsearchable", when: "root.searchable": false, then: Root, examples: [{"root.searchable": false}]},
			{id: "good", when: {}, then: goes_on: true, examples: [{}]},
		]
	}, explain: "Symbolic links on the way to the root are followed."}
	"PR-8": {level: "MUST", observe: "process", form: {
		kind: "table"
		rows: [
			{id: "ipv6_wildcard", when: "listener.wildcard": "IPv6", then: sets: reached_by: ["every IPv6 address", "every IPv4 address"], examples: [{"listener.wildcard": "IPv6"}]},
			{id: "ipv4_wildcard", when: "listener.wildcard": "IPv4", then: sets: reached_by: ["every IPv4 address"], examples: [{"listener.wildcard": "IPv4"}]},
			{id: "one", when: {}, then: sets: reached_by: [{input: "listener.address"}], examples: [{"listener.wildcard": "none"}]},
		]
	}, explain: "[::] serves both families, however it is spelt."}
	"PR-10": {level: "MUST", observe: "process", form: {
		kind: "table"
		rows: [
			{id: "free", when: "listener.state": in: ["free", "left"], then: process: "listens", examples: [{"listener.state": "free"}, {"listener.state": "left"}]},
			{id: "not_free", when: {}, then: {process: "startup failure", sets: setting: "TEOS_LISTEN"}, examples: [{"listener.state": "taken"}, {"listener.state": "unusable"}]},
		]
	}, explain: "A restart on the same port works at once; two servers never share an address and port."}
	"PR-12": {level: "MUST", observe: "process", form: {
		kind:   "timing"
		from:   ["start"]
		within: limits.startup_seconds.ref
		until:  "stop_signal"
		when: "start.result": "good"
		then: ["log_listening", "accept"]
	}, explain: "A start that is no startup failure and does not print the version leads to one listening line; from that line on until the stop signal connections are accepted."}
	"PR-13": {level: "MUST", observe: "process", form: {kind: "invariant", over: "process", holds: stdout: ""}, explain: "Nothing is written to standard output but by --version."}
	"PR-14": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "requests", holds: reserved_paths: []}, explain: "No path is kept for status, metrics or control: later interfaces come on listeners of their own."}
}

rules: {
	"HT-1": {level: "MUST", observe: "wire", form: {
		kind: "order"
		checks: [
			{id: "lines", rules: ["HT-4"], refuses: [400], connection: "close"},
			{id: "head_size", rules: ["HT-7"], refuses: [431, 414], connection: "close"},
			{id: "version", rules: ["HT-2"], refuses: [505], connection: "close"},
			{id: "host", rules: ["HT-8"], refuses: [400], connection: "close"},
			{id: "framing", rules: ["HT-10"], refuses: [400], connection: "close"},
			{id: "method", rules: ["HT-13"], refuses: [405], connection: "keep"},
			{id: "target", rules: ["HT-21", "PA-4"], refuses: [400], connection: "keep"},
			{id: "depth", rules: ["PF-2"], methods: ["PROPFIND"], refuses: [403, 400], connection: "keep"},
			{id: "body_transfer", rules: ["HT-15", "CN-9"], methods: ["PROPFIND"], refuses: [408, 413, 400], connection: "close"},
			{id: "body_content", rules: ["PF-4"], methods: ["PROPFIND"], refuses: [400], connection: "keep"},
			{id: "resource", rules: ["PA-7"], refuses: [404, 403], connection: "keep"},
			{id: "is_file", rules: ["GE-1"], methods: ["GET", "HEAD"], refuses: [405], connection: "keep"},
			{id: "conditions", rules: ["GE-18"], methods: ["GET", "HEAD"], refuses: [412, 304], connection: "keep"},
			{id: "range", rules: ["GE-10"], methods: ["GET"], refuses: [416], connection: "keep"},
		]
		passed: {
			OPTIONS: rule: "OP-1"
			GET: rule:     "GE-10"
			HEAD:     {rule: "GE-10", row: "absent"}
			PROPFIND: {status: 207, shape: "listing"}
		}
	}, explain: "The first check that refuses decides the answer; HT-36 leaves a choice in the first two."}
	"HT-2": {level: "MUST", observe: "wire", form: {
		kind: "table"
		rows: [
			{id: "served", when: version: matches: "served_version", then: goes_on: true, examples: [{version: "HTTP/1.1"}, {version: "HTTP/1.0"}]},
			{id: "other", when: {}, then: {status: 505, connection: "close"}, examples: [{version: "HTTP/1.2"}, {version: "HTTP/2.0"}]},
		]
	}, explain: "HTTP/1.1 and HTTP/1.0 are served."}
	"HT-3": {level: "MUST", observe: "wire", basis: "RFC 9112 sections 4, 5 and 6", form: {
		kind: "shape"
		of:   "messages"
		is:   {lines: [{grammar: "status_line"}, {grammar: "header_line", times: "any"}, {text: ""}], line_end: "\r\n", no_body_for_status: [100, 304], no_body_for_method: ["HEAD"]}
	}, explain: "What a response looks like on the wire."}
	"HT-4": {level: "MUST", observe: "wire", basis: "RFC 9112 sections 2.2, 3 and 5", form: {
		kind:  "table"
		tried: ["head_ends"]
		rows: [
			{id: "broken", when: "head.lines": "broken", then: {status: 400, connection: "close"}, examples: [{"head.lines": "broken"}]},
			{id: "valid", when: {}, then: goes_on: true, examples: [{"head.lines": "valid"}]},
		]
	}, explain: "The grammars request_line and header_line say what a line is. A line that ends with LF alone is broken, because no grammar allows LF."}
	"HT-7": {level: "MUST", observe: "wire", basis: "RFC 9112 section 3, RFC 6585 section 5", form: {
		kind:  "table"
		tried: ["byte_arrives"]
		usual: {"head.bytes": 100, "head.target_bytes": 1}
		let Max = limits.request_head_bytes
		let Target = limits.target_bytes
		rows: [
			{id: "long_target", when: "head.target_bytes": above: Target.ref, then: {status: 414, connection: "close"}, examples: [{"head.target_bytes": Target.value + 1}, {"head.target_bytes": Target.value + 1, "head.bytes": Max.value + 1}]},
			{id: "fits", when: "head.bytes": at_most: Max.ref, then: goes_on: true, examples: [{"head.bytes": Max.value, "head.target_bytes": Target.value}]},
			{id: "large", when: {}, then: {status: 431, connection: "close"}, examples: [{"head.bytes": Max.value + 1}]},
		]
	}, explain: "A head above the limit is refused without waiting for its end."}
	"HT-36": {level: "MUST", observe: "wire", form: {
		kind:      "table"
		tried:     ["byte_arrives", "head_time_over"]
		overrides: ["HT-1", "HT-4", "HT-7", "CN-7"]
		usual:     {"head.lines": "broken", "head.bytes": 100, "head.target_bytes": 1, "head.late": false}
		let Max = limits.request_head_bytes
		let Target = limits.target_bytes
		rows: [
			{id: "intact", when: "head.lines": in: ["valid", "incomplete"], then: goes_on: true, examples: [{"head.lines": "valid"}, {"head.lines": "incomplete", "head.late": true}]},
			{id: "long_target", when: "head.target_bytes": above: Target.ref, then: {status_any: [400, 414], connection: "close"}, examples: [{"head.target_bytes": Target.value + 1}]},
			{id: "large", when: "head.bytes": above: Max.ref, then: {status_any: [400, 431], connection: "close"}, examples: [{"head.bytes": Max.value + 1}, {"head.lines": "hopeless", "head.bytes": Max.value + 1}]},
			{id: "late", when: "head.late": true, then: {status_any: [400, 408], connection: "close"}, examples: [{"head.late": true}, {"head.lines": "hopeless", "head.late": true}]},
			{id: "early", when: {}, then: {goes_on: true, status_any: [400], connection: "close"}, examples: [{"head.bytes": Max.value, "head.target_bytes": Target.value}, {"head.lines": "hopeless"}]},
		]
	}, explain: "A server may judge a line when it arrives or the head when it is whole, so a malformed head that is also too large or too slow may get either answer."}
	"HT-8": {level: "MUST", observe: "wire", basis: "RFC 9112 section 3.2", form: {
		kind:  "table"
		usual: {version: "HTTP/1.1", "host.count": 1, "host.value": "a.test"}
		rows: [
			{id: "several", when: "host.count": above: 1, then: {status: 400, connection: "close"}, examples: [{"host.count": 2}, {"host.count": 2, version: "HTTP/1.0"}]},
			{id: "missing", when: {"host.count": 0, version: "HTTP/1.1"}, then: {status: 400, connection: "close"}, examples: [{"host.count": 0}]},
			{id: "missing_1_0", when: "host.count": 0, then: goes_on: true, examples: [{"host.count": 0, version: "HTTP/1.0"}]},
			{id: "invalid", when: "host.value": fails: "host", then: {status: 400, connection: "close"}, examples: [{"host.value": "a/b"}, {"host.value": "[::1"}]},
			{id: "valid", when: {}, then: goes_on: true, examples: [{}, {"host.value": ""}]},
		]
	}, explain: "A valid value changes no answer (HT-25)."}
	"HT-10": {level: "MUST", observe: "wire", basis: "RFC 9112 section 6", form: {
		kind:  "table"
		usual: {version: "HTTP/1.1", "length.count": 0, "length.value": "", "coding.count": 0, "coding.value": ""}
		let Bad = {status: 400, connection: "close"}
		rows: [
			{id: "both", when: {"length.count": above: 0, "coding.count": above: 0}, then: Bad, examples: [{"length.count": 1, "length.value": "3", "coding.count": 1, "coding.value": "chunked"}]},
			{id: "length_twice", when: "length.count": above: 1, then: Bad, examples: [{"length.count": 2, "length.value": "3"}]},
			{id: "coding_twice", when: "coding.count": above: 1, then: Bad, examples: [{"coding.count": 2, "coding.value": "chunked"}]},
			{id: "none", when: {"length.count": 0, "coding.count": 0}, then: {goes_on: true, sets: "body.length_from": "none"}, examples: [{}]},
			{id: "bad_length", when: {"length.count": 1, "length.value": fails: "digits"}, then: Bad, examples: [{"length.count": 1, "length.value": "+3"}, {"length.count": 1, "length.value": "3, 3"}]},
			{id: "length", when: "length.count": 1, then: {goes_on: true, sets: "body.length_from": "content_length"}, examples: [{"length.count": 1, "length.value": "3"}]},
			{id: "coding_1_0", when: version: "HTTP/1.0", then: Bad, examples: [{version: "HTTP/1.0", "coding.count": 1, "coding.value": "chunked"}]},
			{id: "other_coding", when: "coding.value": fails: "chunked", then: Bad, examples: [{"coding.count": 1, "coding.value": "gzip, chunked"}]},
			{id: "chunked", when: {}, then: {goes_on: true, sets: "body.length_from": "chunked"}, examples: [{"coding.count": 1, "coding.value": "CHUNKED"}]},
		]
	}, explain: "A length that is not clear is refused."}
	"HT-12": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "numbers", holds: {digits: "any number", arithmetic: "exact"}}, explain: "A number is never wrapped around."}
	"HT-13": {level: "MUST", observe: "wire", form: {
		kind: "table"
		rows: [
			{id: "served", when: method: in: ["OPTIONS", "GET", "HEAD", "PROPFIND"], then: goes_on: true, examples: [{method: "GET"}, {method: "HEAD"}, {method: "OPTIONS"}, {method: "PROPFIND"}]},
			{id: "refused", when: {}, then: {status: 405, shape: "method_refused", connection: "keep"}, examples: [{method: "PUT"}, {method: "get"}]},
		]
	}, explain: "The method is judged before the target is looked at, so a refused one costs nothing and reveals nothing."}
	"HT-14": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "requests", holds: tree: "unchanged"}, explain: "Read-only."}
	"HT-15": {level: "MUST", observe: "wire", basis: "RFC 9112 section 7.1", form: {
		kind:  "table"
		tried: ["transfer_begins", "body_byte_arrives"]
		usual: {"body.needed": true, "body.framing": "valid", "body.announced_bytes": 100, "body.framing_bytes": 0}
		let Max = limits.propfind_body_bytes
		let Frame = limits.request_head_bytes
		rows: [
			{id: "not_needed", when: "body.needed": false, then: goes_on: true, examples: [{"body.needed": false, "body.framing": "broken"}]},
			{id: "broken", when: "body.framing": "broken", then: {status: 400, connection: "close"}, examples: [{"body.framing": "broken"}]},
			{id: "large", when: "body.announced_bytes": above: Max.ref, then: {status: 413, connection: "close"}, examples: [{"body.announced_bytes": Max.value + 1}]},
			{id: "framing_large", when: "body.framing_bytes": above: Frame.ref, then: {status: 400, connection: "close"}, examples: [{"body.framing_bytes": Frame.value + 1}]},
			{id: "fits", when: {}, then: goes_on: true, examples: [{"body.announced_bytes": Max.value, "body.framing_bytes": Frame.value}]},
		]
	}, explain: "What comes first in the bytes decides, and nothing is waited for once a row refuses. Chunk extensions and trailers are ignored otherwise."}
	"HT-18": {level: "MUST", observe: "wire", basis: "RFC 9112 section 9.3", form: {
		kind:  "table"
		usual: {"body.needed": false, "body.finished": true}
		rows: [
			{id: "needed", when: "body.needed": true, then: sets: wait: true, examples: [{"body.needed": true}]},
			{id: "unread", when: "body.finished": false, then: {connection: "close", sets: wait: false}, examples: [{"body.finished": false}]},
			{id: "read", when: {}, then: {connection: "keep", sets: wait: false}, examples: [{}]},
		]
	}, explain: "A body that is not needed is not waited for, changes nothing but the connection, and is never taken for a next request."}
	"HT-21": {level: "MUST", observe: "wire", basis: "RFC 9112 section 3.2, RFC 9110 section 7.4", form: {
		kind:  "grammar"
		input: "target"
		alternatives: [
			{id: "server", grammar: "asterisk", when: method: "OPTIONS", then: {goes_on: true, sets: path: null}},
			{id: "origin", grammar: "origin_form", then: {goes_on: true, sets: path: part: "path"}},
			{id: "absolute", grammar: "absolute_form", then: {goes_on: true, sets: path: {part: "path", default: "/"}}},
		]
		otherwise: {status: 400, connection: "keep"}
	}, explain: "The query is not used. A number sign, * with another method, https, a user name and an empty host match nothing and are refused."}
	"HT-23": {level: "MUST", observe: "wire", basis: "RFC 9110 section 10.1.1", form: {
		kind:  "table"
		tried: ["transfer_begins"]
		usual: {version: "HTTP/1.1", "expect.members": ["100-continue"], "body.needed": true, "body.arrived": false}
		let No = {goes_on: true, sets: continue: "no"}
		rows: [
			{id: "not_asked", when: "expect.members": not: has: "continue_expected", then: No, examples: [{"expect.members": []}, {"expect.members": ["x"]}]},
			{id: "old_version", when: version: "HTTP/1.0", then: No, examples: [{version: "HTTP/1.0"}]},
			{id: "not_needed", when: "body.needed": false, then: No, examples: [{"body.needed": false}]},
			{id: "arrived", when: "body.arrived": true, then: {goes_on: true, sets: continue: "optional"}, examples: [{"body.arrived": true}]},
			{id: "asked", when: {}, then: {goes_on: true, sets: continue: "required"}, examples: [{}, {"expect.members": ["x", "100-Continue"]}]},
		]
	}, explain: "Other expectations change nothing. Drop an unstarted 100 at refusal or body end. Finish a started one before any final response."}
	"HT-38": {level: "MUST", observe: "wire", basis: "RFC 9110 section 10.1.1", form: {
		kind:   "timing"
		from:   ["head_ends", "previous_response_ends"]
		within: limits.response_start_seconds.ref
		when: continue: "required"
		then: ["send_continue"]
	}, explain: "Only time with room on this connection counts. CN-10 bounds a blocked 100."}
	"HT-25": {level: "MUST", observe: "wire", form: {
		kind: "invariant"
		over: "requests"
		holds: headers_read: {
			any:      ["Host", "Content-Length", "Transfer-Encoding", "Connection", "Expect"]
			PROPFIND: ["Depth"]
			GET:      ["If-Match", "If-None-Match", "If-Modified-Since", "If-Unmodified-Since", "If-Range", "Range"]
			HEAD:     ["If-Match", "If-None-Match", "If-Modified-Since", "If-Unmodified-Since"]
		}
	}, explain: "The list is closed: Authorization, Cookie, Origin, Accept, Accept-Encoding, If and all others change nothing."}
	"HT-26": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "messages", holds: statuses: [100, 200, 206, 207, 304, 400, 403, 404, 405, 408, 412, 413, 414, 416, 431, 500, 503, 505]}, explain: "Each only where a rule gives it."}
	"HT-27": {level: "MUST", observe: "wire", form: {
		kind:      "table"
		overrides: ["HT-1"]
		usual:     {"failure.kind": "host", "response.begun": false}
		rows: [
			{id: "none", when: "failure.kind": "none", then: goes_on: true, examples: [{"failure.kind": "none"}]},
			{id: "before", when: "response.begun": false, then: {status: 500, connection: "close"}, examples: [{}]},
			{id: "after", when: {}, then: {cut: "read_error"}, examples: [{"response.begun": true}]},
		]
	}, explain: "Only a host I/O error or lack of descriptors can give 500. A tree changing during lookup is judged segment by segment by PA-7 and PA-15. Memory exhaustion is outside this rule."}
	"HT-28": {level: "MUST", observe: "wire", basis: "RFC 9110 sections 5.6.7 and 6.6.1", form: {
		kind:  "invariant"
		over:  "responses"
		holds: {required_headers: Date: grammar: "date_imf", date_is: "host_clock", date_exact_to: limits.timing_tolerance_seconds.ref}
	}, explain: "Last-Modified has the same form."}
	"HT-29": {level: "MUST", observe: "wire", basis: "RFC 9110 section 8.6", form: {kind: "invariant", over: "messages", holds: header_absent_on: "Content-Length": [{status: 100}, {status: 304}]}, explain: "A listing is built whole before it is sent."}
	"HT-31": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "responses", holds: body: "declared"}, explain: "An error after the first byte ends the connection early and is reported in no other way."}
	"HT-32": {level: "MUST", observe: "wire", form: {
		kind: "invariant"
		over: "messages"
		holds: unique_headers:    true
		holds: forbidden_headers: ["Transfer-Encoding", "Content-Encoding", "WWW-Authenticate", "Location", "Set-Cookie", "Access-Control-*"]
	}, explain: "No coding, no credentials, no redirect, no cookie, no cross-origin header."}
	"HT-33": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "error_responses", holds: {max_bytes: limits.error_body_bytes.ref, content_type: limits.error_content_type.ref}}, explain: "The wording is free; the body may be empty."}
	"HT-34": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "traffic", except: ["CN-14", "CN-17", "CN-18", "CN-19", "CN-20"], holds: {process: "alive", other_connections: "unchanged"}}, explain: "Also for bytes that are no request, for a disconnection at any moment and for any state of the tree. This matters most: a fault in one request that ends the process ends every film being watched."}
	"HT-35": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "requests", except: ["CN-14"], holds: no_effect: ["client address", "number of requests", "rate of requests"]}, explain: "No limits on clients."}
}

rules: {
	"OP-1": {level: "MUST", observe: "wire", basis: "RFC 4918 section 10.1, RFC 9110 sections 9.3.7 and 10.2.1", form: {
		kind: "table"
		rows: [
			{id: "directory", when: "resource.kind": "directory", then: {status: 200, shape: "options_directory"}, examples: [{"resource.kind": "directory"}]},
			{id: "file", when: "resource.kind": "file", then: {status: 200, shape: "options_file"}, examples: [{"resource.kind": "file"}]},
			{id: "server", when: {}, then: {status: 200, shape: "options_file"}, examples: [{"resource.kind": "server"}]},
		]
	}, explain: "For OPTIONS. For * nothing is looked up in the tree."}
	"OP-3": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "responses", holds: header_only_on: {Allow: [{status: 405}, {status: 200, method: "OPTIONS"}], "Content-Range": [{status: 206}, {status: 416}]}}, explain: "The lists of Allow are in the shapes; their order is free."}
}
