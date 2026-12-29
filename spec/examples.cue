// Environments with their verdict. They test #Environment (the check tool runs `cue vet` on each) and
// are the start cases of the conformance scenarios SC-3 and SC-4.
//
// {root} stands for the absolute path of the served directory of the fixtures, {work} for the
// directory that holds it, {port} for a port that is free.
package teos

import (
	"strconv"
	"strings"
)

#Example: {
	env!: [string]: string
	// The names for which the start writes an unknown_variable line, one each (PR-5).
	warns: [for k, _ in env if strings.HasPrefix(k, reserved.family_prefix) if settings[k] == _|_ if k !~ _ignored_name {k}]
}

#InvalidExample: {
	env!: [string]: string
	// The variable the startup failure names.
	setting!: string
	// schema: #Environment rejects it. host: the definition accepts it, the state of the host does not.
	by!:     "schema" | "host"
	reason!: string & !=""
}

examples: {
	valid: [string]:   #Example
	invalid: [string]: #InvalidExample
}

let R = {TEOS_ROOT: "{root}"}

examples: valid: {
	"root only": env:                R
	"listen on IPv4": env:           R & {TEOS_LISTEN: "127.0.0.1:{port}"}
	"listen on IPv6": env:           R & {TEOS_LISTEN: "[::1]:{port}"}
	"names outside the family": env: R & {TEOS_LISTEN: "[::]:{port}", teos_lower: "1", XTEOS_A: "1", PORT: "1", TEOS: "1"}
	"names a container platform adds": env: R & {
		TEOS_LISTEN: "[::]:{port}"
		for k, i in ignored if k != "service_port" {(i.example): "tcp://10.0.0.11:9080"}
		TEOS_SERVICE_PORT:           ""
		TEOS_SERVICE_PORT_WEB_DAV_2: "9080"
		TEOS_PORT_9080_TCP_PROTO:    "tcp"
		TEOS_PORT_9080_TCP_PORT:     "9080"
		TEOS_PORT_65535_UDP:         "udp://10.0.0.11:65535"
		TEOS_PORT_1_SCTP_ADDR:       "10.0.0.11"
	}
	"every minimum": env: R & {TEOS_LISTEN: "[::]:{port}", for n, s in settings if s.type == "integer" {(n): "\(s.min)"}}
	"every maximum": env: R & {TEOS_LISTEN: "[::]:{port}", for n, s in settings if s.type == "integer" {(n): "\(s.max)"}}

	// Names of the family that nothing defines: the start goes on.
	"unknown name": env:      R & {TEOS_LISTEN: "[::]:{port}", TEOS_UNKNOWN: "1"}
	"two unknown names": env: R & {TEOS_LISTEN: "[::]:{port}", TEOS_UNKNOWN: "1", TEOS_OTHER: ""}
	for v in [
		"TEOS_SERVICE", "TEOS_SERVICE_HOSTS", "TEOS_SERVICE_PORT_", "TEOS_SERVICE_PORT_http", "TEOS_PORTS", "TEOS_PORT_9080",
		"TEOS_PORT_TCP", "TEOS_PORT_09080_TCP", "TEOS_PORT_9080_HTTP", "TEOS_PORT_9080_TCP_HOST", "TEOS_X_SERVICE_HOST",
	] {
		"nearly a platform name, \(v)": env: R & {TEOS_LISTEN: "[::]:{port}", (v): "1"}
	}
	"family prefix alone": env: R & {TEOS_LISTEN: "[::]:{port}", TEOS_: "1"}
	for p, _ in reserved.prefixes {
		"reserved \(p)": env: R & {TEOS_LISTEN: "[::]:{port}", "\(p)X": ""}
	}
}

examples: invalid: {
	"root not set":             {env: {}, setting: "TEOS_ROOT", by: "schema", reason: "required"}
	"root empty":               {env: {TEOS_ROOT: ""}, setting: "TEOS_ROOT", by: "schema", reason: "not absolute"}
	"root relative":            {env: {TEOS_ROOT: "root"}, setting: "TEOS_ROOT", by: "schema", reason: "not absolute"}
	"root missing":             {env: {TEOS_ROOT: "{work}/nowhere"}, setting: "TEOS_ROOT", by: "host", reason: "does not exist"}
	"root is a file":           {env: {TEOS_ROOT: "{work}/outside/secret.txt"}, setting: "TEOS_ROOT", by: "host", reason: "not a directory"}
	"root is closed":           {env: {TEOS_ROOT: "{root}/locked"}, setting: "TEOS_ROOT", by: "host", reason: "no permission"}
	"root may not be searched": {env: {TEOS_ROOT: "{root}/names-only"}, setting: "TEOS_ROOT", by: "host", reason: "no permission"}
	"root may not be read":     {env: {TEOS_ROOT: "{root}/search-only"}, setting: "TEOS_ROOT", by: "host", reason: "no permission"}

	for v, why in {
		"":                  "empty"
		"8080":              "no address"
		":8080":             "no address"
		"[::]":              "no port"
		"[::]:":             "no port"
		"[::]:0":            "port zero"
		"[::]:65536":        "port too large"
		"[::]:08080":        "leading zero"
		"::1:8080":          "no brackets"
		"localhost:8080":    "a name"
		"256.0.0.1:8080":    "octet too large"
		"1.2.3:8080":        "three octets"
		"01.2.3.4:8080":     "leading zero"
		"[::::]:8080":       "not an address"
		"[fe80::1%lo]:8080": "a zone"
		"[::]:8080 ":        "space"
	} {
		"listen \(strconv.Quote(v))": {env: R & {TEOS_LISTEN: v}, setting: "TEOS_LISTEN", by: "schema", reason: why}
	}

	for n, s in settings if s.type == "integer" for v, why in {
		"":                     "empty"
		"x":                    "not a number"
		"-1":                   "a sign"
		"+5":                   "a sign"
		"5s":                   "a unit"
		"05":                   "leading zero"
		" 5":                   "space"
		"5.0":                  "a fraction"
		"99999999999999999999": "too large"
		"\(s.max+1)":           "above the maximum"
		if s.min > 0 {"\(s.min-1)": "below the minimum"}
	} {
		"\(n) \(strconv.Quote(v))": {env: R & {(n): v}, setting: n, by: "schema", reason: why}
	}
}
