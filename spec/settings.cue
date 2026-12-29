// The settings: every environment variable, its type, bounds and default. The values here are the
// only copy; rules, scenarios and generated documents refer to them.
package teos

import (
	"net"
	"strconv"
	"strings"
)

#Setting: {
	name!: =~"^TEOS_[A-Z]+(_[A-Z]+)*$"
	type!: "directory" | "listen" | "integer"
	unit!: "path" | "port" | "connections" | "seconds"
	// Either required, or with a default and bounds. The bounds of a listen address are those of its port.
	required: *false | true
	if !required {
		default!: string | int
		min!:     int
		max!:     int
	}
	meaning!: string & !=""
	// How a rule refers to it.
	ref: setting: name
}

settings: [string]~(Name,_): #Setting & {name: Name}

settings: {
	TEOS_ROOT: {
		type:     "directory"
		unit:     "path"
		required: true
		meaning:  "Absolute path of the directory whose tree is served."
	}
	TEOS_LISTEN: {
		type:    "listen"
		unit:    "port"
		default: "[::]:9080"
		min:     1
		max:     65535
		meaning: "Address and port of the listener, `address:port`, an IPv6 address in square brackets."
	}
	TEOS_MAX_CONNECTIONS: {
		type:    "integer"
		unit:    "connections"
		default: 64
		min:     1
		max:     4096
		meaning: "Connections served at the same time; one more is refused with 503."
	}
	TEOS_HEADER_TIMEOUT_SECONDS: {
		type:    "integer"
		unit:    "seconds"
		default: 10
		min:     1
		max:     3600
		meaning: "Longest time from the first byte of a request to the end of its header section."
	}
	TEOS_BODY_TIMEOUT_SECONDS: {
		type:    "integer"
		unit:    "seconds"
		default: 30
		min:     1
		max:     3600
		meaning: "Longest time from the end of the header section to the end of the request body."
	}
	TEOS_IDLE_TIMEOUT_SECONDS: {
		type:    "integer"
		unit:    "seconds"
		default: 60
		min:     1
		max:     86400
		meaning: "Longest time a connection stays open without a byte of a next request."
	}
	TEOS_SEND_STALL_TIMEOUT_SECONDS: {
		type:    "integer"
		unit:    "seconds"
		default: 3600
		min:     1
		max:     86400
		meaning: "Longest continuous wait for room to send any byte, including the first and those of 100 Continue. The default allows a paused player to resume on the same connection."
	}
	TEOS_SHUTDOWN_GRACE_SECONDS: {
		type:    "integer"
		unit:    "seconds"
		default: 5
		min:     0
		max:     3600
		meaning: "Time that responses in flight get to finish after a stop signal."
	}
}

// Names kept for later versions. No setting of this version starts with one of them.
reserved: {
	family_prefix: "TEOS_"
	prefixes: [string]: string & !=""
	prefixes: {
		TEOS_CONTROL_:   "management interface on its own listener"
		TEOS_TELEMETRY_: "telemetry on its own port"
		TEOS_AUTH_:      "authentication"
		TEOS_TLS_:       "HTTPS"
	}
}

_reserved_used: [for p, _ in reserved.prefixes for n, _ in settings if strings.HasPrefix(n, p) {n}]
_reserved_used: []

// Names of the family that are ignored. A container platform gives a process variables that are named
// after its services; these are the ones that a service called teos makes.
ignored: [string]: {
	// RE2 pattern of the whole name.
	pattern!: =~"^\\^TEOS_.*\\$$"
	example!: =~pattern
	meaning!: string & !=""
}
ignored: {
	service_host:       {pattern: "^TEOS_SERVICE_HOST$", example: "TEOS_SERVICE_HOST", meaning: "Address of the service."}
	service_port:       {pattern: "^TEOS_SERVICE_PORT$", example: "TEOS_SERVICE_PORT", meaning: "Its first port."}
	service_named_port: {pattern: "^TEOS_SERVICE_PORT_[A-Z0-9]([A-Z0-9_]*[A-Z0-9])?$", example: "TEOS_SERVICE_PORT_HTTP", meaning: "A port that has a name, the name in upper case and with _ in place of -."}
	link:               {pattern: "^TEOS_PORT$", example: "TEOS_PORT", meaning: "Protocol, address and first port as one URL."}
	link_port:          {pattern: "^TEOS_PORT_[1-9][0-9]{0,4}_(TCP|UDP|SCTP)$", example: "TEOS_PORT_9080_TCP", meaning: "The same for each port."}
	link_part:          {pattern: "^TEOS_PORT_[1-9][0-9]{0,4}_(TCP|UDP|SCTP)_(PROTO|PORT|ADDR)$", example: "TEOS_PORT_9080_TCP_ADDR", meaning: "One part of that URL."}
}

_ignored_name: strings.Join([for _, i in ignored {i.pattern}], "|")

// No setting and no reserved prefix is ignored.
_ignored_used:     [for _, i in ignored for n, _ in settings if n =~ i.pattern {n}]
_ignored_used:     []
_ignored_reserved: [for _, i in ignored for p, _ in reserved.prefixes if strings.HasPrefix(i.example, p) {p}]
_ignored_reserved: []

// RE2 patterns of the types.
formats: {
	directory: "^/"
	// ASCII digits, no sign, no space, no leading zero.
	integer: "^(0|[1-9][0-9]*)$"
	// An IPv4 address, or an IPv6 address in square brackets without a zone, then a colon and a port. The
	// text in brackets is also a valid address by RFC 4291.
	listen: "^(\(_ipv4)|\\[[0-9A-Fa-f:.]*:[0-9A-Fa-f:.]*\\]):[1-9][0-9]{0,4}$"
}
#Integer: =~formats.integer
#Listen:  =~formats.listen

_octet: "(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])"
_ipv4:  "(\(_octet)\\.){3}\(_octet)"

// The environment of the server. A value that this definition accepts is refused only for a reason
// that lies in the host: see `by` in examples.cue.
#Environment: {
	TEOS_ROOT!:                      =~formats.directory
	TEOS_LISTEN:                     *settings.TEOS_LISTEN.default | #Listen
	TEOS_MAX_CONNECTIONS:            *"\(settings.TEOS_MAX_CONNECTIONS.default)" | #Integer
	TEOS_HEADER_TIMEOUT_SECONDS:     *"\(settings.TEOS_HEADER_TIMEOUT_SECONDS.default)" | #Integer
	TEOS_BODY_TIMEOUT_SECONDS:       *"\(settings.TEOS_BODY_TIMEOUT_SECONDS.default)" | #Integer
	TEOS_IDLE_TIMEOUT_SECONDS:       *"\(settings.TEOS_IDLE_TIMEOUT_SECONDS.default)" | #Integer
	TEOS_SEND_STALL_TIMEOUT_SECONDS: *"\(settings.TEOS_SEND_STALL_TIMEOUT_SECONDS.default)" | #Integer
	TEOS_SHUTDOWN_GRACE_SECONDS:     *"\(settings.TEOS_SHUTDOWN_GRACE_SECONDS.default)" | #Integer

	// Any other name is accepted: PR-5 tells which of them get a warning line.
	{[string]: string}

	let L = strings.Split(TEOS_LISTEN, ":")
	_port:    strconv.Atoi(L[len(L)-1]) & >=settings.TEOS_LISTEN.min & <=settings.TEOS_LISTEN.max
	_address: strings.Trim(strings.Join(L[:len(L)-1], ":"), "[]") & net.IP

	let Given = {
		"TEOS_MAX_CONNECTIONS":            TEOS_MAX_CONNECTIONS
		"TEOS_HEADER_TIMEOUT_SECONDS":     TEOS_HEADER_TIMEOUT_SECONDS
		"TEOS_BODY_TIMEOUT_SECONDS":       TEOS_BODY_TIMEOUT_SECONDS
		"TEOS_IDLE_TIMEOUT_SECONDS":       TEOS_IDLE_TIMEOUT_SECONDS
		"TEOS_SEND_STALL_TIMEOUT_SECONDS": TEOS_SEND_STALL_TIMEOUT_SECONDS
		"TEOS_SHUTDOWN_GRACE_SECONDS":     TEOS_SHUTDOWN_GRACE_SECONDS
	}
	_numbers: {for n, s in settings if s.type == "integer" {(n): strconv.Atoi(Given[n]) & >=s.min & <=s.max}}
}

// The definition and the table name the same settings.
_defined: {for n, _ in settings {(n): #Environment[n]}}
