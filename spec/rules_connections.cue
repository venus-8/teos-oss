// Rules: connections and shutdown, logging.
package teos

rules: {
	"CN-1": {level: "MUST", observe: "wire", basis: "RFC 9112 sections 9.3 and 9.6", form: {
		kind:  "table"
		tried: ["response_begins"]
		usual: {"closed.by_rule": false, version: "HTTP/1.1", "connection.members": [], "stop.before": false, "client.half_closed": false}
		let Close = {connection: "close", sets: {header_connection_close: "yes", serves: false}}
		rows: [
			{id: "by_rule", when: "closed.by_rule": true, then: Close, examples: [{"closed.by_rule": true}]},
			{id: "version_1_0", when: version: "HTTP/1.0", then: Close, examples: [{version: "HTTP/1.0"}, {version: "HTTP/1.0", "connection.members": ["keep-alive"]}]},
			{id: "asked", when: "connection.members": has: "close_option", then: Close, examples: [{"connection.members": ["CLOSE"]}, {"connection.members": ["x", "close"]}]},
			{id: "stopping", when: "stop.before": true, then: Close, examples: [{"stop.before": true}]},
			{id: "half_closed", when: "client.half_closed": true, then: {connection: "close", sets: {header_connection_close: "either", serves: false}}, examples: [{"client.half_closed": true}]},
			{id: "open", when: {}, then: {connection: "keep", sets: {header_connection_close: "no", serves: true}}, examples: [{}, {"connection.members": ["keep-alive"]}]},
		]
	}, explain: "Decided for every response when its header section is sent. A stop signal or a cut that comes later closes the connection without the header."}
	"CN-3": {level: "MUST", observe: "wire", basis: "RFC 9112 section 9.3.2", form: {kind: "invariant", over: "connections", holds: order: "as_requested"}, explain: "Requests may arrive before the previous one is answered."}
	"CN-5": {level: "MUST", observe: "wire", basis: "RFC 9112 section 9.6", form: {kind: "invariant", over: "connections", holds: can_read: {unused_bytes: limits.discard_bytes.ref, closes_within: limits.discard_seconds.ref}}, explain: "Closing a connection on which unread bytes wait resets it, and the reset destroys a response the client has not read yet. A response that is cut is not meant."}
	"CN-7": {level: "MUST", observe: "time", form: {
		kind:   "timing"
		from:   ["head_begins", "previous_response_ends"]
		after:  settings.TEOS_HEADER_TIMEOUT_SECONDS.ref
		unless: "head_ends_or_is_refused"
		then:   ["answer_408"]
	}, explain: "A slow head."}
	"CN-8": {level: "MUST", observe: "time", form: {
		kind:   "timing"
		from:   ["connected", "previous_response_ends"]
		after:  settings.TEOS_IDLE_TIMEOUT_SECONDS.ref
		unless: "next_request_begins"
		then:   ["close_silently"]
	}, explain: "A silent client."}
	"CN-9": {level: "MUST", observe: "time", form: {
		kind:   "timing"
		from:   ["body_may_come", "previous_response_ends"]
		after:  settings.TEOS_BODY_TIMEOUT_SECONDS.ref
		unless: "body_ends_or_is_refused"
		when: "body.needed": true
		then: ["answer_408"]
	}, explain: "A blocked output does not suspend an input time. A 408 can wait for room under CN-10."}
	"CN-10": {level: "MUST", observe: "time", form: {
		kind:   "timing"
		from:   ["output_blocks"]
		after:  settings.TEOS_SEND_STALL_TIMEOUT_SECONDS.ref
		unless: "byte_handed_over"
		then:   ["cut_send_stall"]
	}, explain: "One stall time covers a 100 and every final byte, including the first. Progress ends it. Expiry cuts only a begun final response and otherwise closes without a request line."}
	"CN-11": {level: "MUST", observe: "time", form: {kind: "invariant", over: "connections", holds: not_cut_when_reads: {bytes: limits.slow_reader_bytes.ref, of_setting: settings.TEOS_SEND_STALL_TIMEOUT_SECONDS.ref, part: 0.5}}, explain: "Reading of this size is noticed through any usual socket buffer."}
	"CN-12": {level: "MUST", observe: "time", form: {kind: "invariant", over: "timers", holds: {early_seconds: 0, late: limits.timing_tolerance_seconds.ref}}, explain: "No early action. During the late allowance an arriving unless event can still prevent an action that has not happened."}
	"CN-13": {level: "MUST", observe: "wire", form: {
		kind:   "timing"
		from:   ["connection_ends"]
		within: limits.timing_tolerance_seconds.ref
		then:   ["uncount"]
	}, explain: "A client that closed only its sending side still counts while its response runs."}
	"CN-14": {level: "MUST", observe: "wire", form: {
		kind:  "table"
		tried: ["connected"]
		rows: [
			{id: "below", when: open_connections: below: settings.TEOS_MAX_CONNECTIONS.ref, then: goes_on: true, examples: [{open_connections: settings.TEOS_MAX_CONNECTIONS.default - 1}]},
			{id: "full", when: {}, then: {status: 503, shape: "overload", connection: "close"}, examples: [{open_connections: settings.TEOS_MAX_CONNECTIONS.default}]},
		]
	}, explain: "One connection after the other, in the order of their acceptance."}
	"CN-22": {level: "MUST", observe: "wire", form: {
		kind:   "timing"
		from:   ["connected"]
		within: limits.response_start_seconds.ref
		when: "connection.admitted": false
		then: ["begin_response"]
	}, explain: "The 503 of CN-14 does not wait for a request. The same room exception as in CN-15 applies."}
	"CN-21": {level: "MUST", observe: "wire", basis: "RFC 9112 section 8", form: {
		kind:   "timing"
		from:   ["client_ends_sending", "previous_response_ends"]
		within: limits.timing_tolerance_seconds.ref
		when: "request.whole": false
		then:      ["close_silently"]
		overrides: ["CN-7", "CN-8", "CN-9"]
	}, explain: "The rest of the head or body can no longer come. A timeout action already taken stands."}
	"CN-15": {level: "MUST", observe: "time", form: {
		kind:   "timing"
		from:   ["last_byte_needed", "previous_response_ends"]
		within: limits.response_start_seconds.ref
		then:   ["begin_response"]
	}, explain: "Time without room on this connection is excluded. Other connections get their full service."}
	"CN-17": {level: "MUST", observe: "process", form: {
		kind:      "timing"
		from:      ["stop_signal"]
		within:    limits.timing_tolerance_seconds.ref
		then:      ["refuse_connections"]
		overrides: ["CN-14", "CN-22"]
	}, explain: "The listener closes at once."}
	"CN-18": {level: "MUST", observe: "process", form: {
		kind:  "table"
		each:  "connection"
		stops: false
		tried: ["stop_signal"]
		rows: [
			{id: "owes", when: "connection.owes": "response", then: sets: {serves: false, at_stop: "answer_then_close"}, examples: [{"connection.owes": "response"}]},
			{id: "silent", when: {}, then: sets: {serves: false, at_stop: "close_silently"}, examples: [{"connection.owes": "nothing"}, {"connection.owes": "head"}]},
		]
	}, explain: "At the stop signal. The oldest unanswered request with a complete head is answered, and then the connection closes; every other connection closes at once without a byte."}
	"CN-19": {level: "MUST", observe: "process", form: {
		kind:   "timing"
		from:   ["stop_signal"]
		after:  settings.TEOS_SHUTDOWN_GRACE_SECONDS.ref
		unless: "nothing_owed"
		then:   ["cut_shutdown"]
	}, explain: "The time that responses in flight get."}
	"CN-20": {level: "MUST", observe: "process", form: {
		kind:   "timing"
		from:   ["stop_signal", "nothing_owed"]
		within: limits.timing_tolerance_seconds.ref
		then:   ["log_shutdown", "exit_success"]
	}, explain: "The process ends as soon as nothing is in flight, and at the latest when the grace is over."}
}

rules: {
	"LG-1": {level: "MUST", observe: "log", form: {
		kind: "shape"
		of:   "log"
		is:   {lines: "one JSON object in UTF-8", line_end: "\n", mixed: false, kinds: "log", required_kinds: ["startup_failure", "unknown_variable", "listening", "request", "shutdown"], free_kinds: ["note"], other_fields: "allowed"}
	}, explain: "The kinds and their fields are the table log. Notes and additional fields are free. Their bytes count toward LG-10."}
	"LG-5": {level: "MUST", observe: "log", form: {
		kind:   "timing"
		from:   ["response_ends"]
		within: limits.timing_tolerance_seconds.ref
		then:   ["log_request"]
	}, explain: "A film that stops after a seek and leaves nothing in the log cannot be diagnosed. Neither a 100 nor a final response dropped before its first byte gives a line. LG-9 governs a slow or missing reader."}
	"LG-6": {level: "MUST", observe: "log", form: {
		kind: "table"
		rows: [
			{id: "none", when: "request.line": false, then: sets: fields: {method: null, target: null}, examples: [{"request.line": false}]},
			{id: "known", when: {}, then: sets: fields: {method: input: "method", target: input: "target"}, examples: [{"request.line": true}]},
		]
	}, explain: "The fields method and target."}
	"LG-7": {level: "MUST", observe: "log", form: {
		kind: "table"
		rows: [
			{id: "completed", when: "response.ended_by": "completed", then: sets: fields: {outcome: "completed", body_bytes: input: "response.body_bytes", cut_reason: null}, examples: [{"response.ended_by": "completed"}]},
			{id: "cut", when: {}, then: sets: fields: {outcome: "cut", body_bytes: input: "response.body_bytes", cut_reason: input: "response.ended_by"}, examples: [for r in log.request.fields.cut_reason.enum {{"response.ended_by": r}}]},
		]
	}, explain: "The fields outcome, body_bytes and cut_reason."}
	"LG-9": {level: "MUST", observe: "log", form: {
		kind:      "table"
		overrides: ["PR-4", "PR-12", "LG-1", "LG-5", "CN-20"]
		rows: [
			{id: "reads", when: "log.reader": "reads", then: sets: lines: "written", examples: [{"log.reader": "reads"}]},
			{id: "slow", when: "log.reader": "slow", then: sets: lines: {any_of: ["written", "lost"]}, examples: [{"log.reader": "slow"}]},
			{id: "lost", when: {}, then: sets: lines: "lost", examples: [{"log.reader": "gone"}, {"log.reader": "stalled"}]},
		]
	}, explain: "A slow reader can lose whole lines. It never delays answers or exit."}
	"LG-10": {level: "MUST", observe: "log", form: {
		kind: "invariant"
		over: "log"
		holds: {
			pending_bytes: limits.log_pending_bytes.ref
			on_overflow:   "lose_whole"
			drain:         "in_order"
		}
	}, explain: "The backlog is shared by all connections. Resume with the oldest unwritten byte."}
}
