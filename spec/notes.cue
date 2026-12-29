// What surrounds the rules: scope, terms, what is free, deviations from the standards, accepted limits,
// what is reserved for later, and the changes against the first draft. README.md is generated from it.
package teos

about: {
	summary: "teos is a read-only file server. It speaks HTTP/1.1 over plain TCP and the part of WebDAV that listing and reading need, on Linux, for one root directory. It serves what lies in that directory as it is."
	scope: [
		"In the alpha: listing (PROPFIND), reading whole files and single ranges (GET, HEAD), OPTIONS.",
		"Not in the alpha, and not to be added by an implementation: credentials of any kind, TLS, HTTP/2, compression, redirects, lists of allowed addresses or hosts, rate limits, cross-origin headers, cookies, writing.",
		"Anyone who can reach the listener can read every file under the root.",
	]
	reading: [
		"What binds is the form of a rule, which is data: a table, an order, a grammar, a formula, a shape, an invariant or a timing. How each is read stands below and binds too. It binds in the sense of RFC 2119 and RFC 8174 by the level of the rule.",
		"The names in a form are defined in the vocabulary, the patterns in the grammars, the shapes of answers in the shapes, the numbers in the settings and the limits; these definitions bind too, and so do the terms below.",
		"The text explain of a rule, reasons, and all other texts of this file do not bind. A server can be built, and tested, without them.",
		"Where a rule and a standard differ, the rule holds. The differences are listed under Deviations.",
		"Where an implementation and a rule differ, the implementation is wrong. A behaviour that matters and has no rule is a defect of this specification.",
	]
	terms: {
		"head":            "The request line and the header section of a request, up to and including the empty line that ends it."
		"tree":            "The directories and files under the root directory."
		"canonical":       "Of an address: the one spelling that PF-16 defines."
		"cut":             "Of a final response that has begun and is ended by closing the connection before every byte of its header section and body was handed over, by CN-10, CN-19, GE-22 or HT-27 or because the client went away. What was sent until then is the beginning of the message that would have been sent, and nothing else. The rules about lines, headers and bodies speak of that whole message."
		"header name":     "Two header names are the same when they differ at most in the case of the letters A to Z: in requests and responses, when headers are counted, looked up, required or forbidden."
		"in flight":       "Of a request at the moment of a stop signal: the oldest unanswered one of its connection, when its head is complete (CN-18)."
		"response":        "The final response to a request. 100 Continue is an interim one, and only a rule that names 100 speaks of it. If the connection ends during a 100, only a prefix of that message is sent. Its shape describes the whole message."
		"startup failure": "What PR-4 describes."
		"log":             "The standard error stream."
		"size":            "The number of bytes of a file."
	}
}

// Anything that no rule states is the choice of the implementer.
free: [
	"The programming language, libraries, threads or processes, buffering and system calls.",
	"How many resources the server uses, as long as the limits and the rules about time hold.",
	"What happens when the host has no memory left.",
	"The wording of error bodies, of message fields and of note lines, and the order of headers and of JSON fields.",
	"Which XML prefix a listing uses, white space between its elements, and the order of properties in a prop and of the two propstat elements.",
	"The composition of the entity tag.",
	"How early a refusal is sent, once it is certain which check fails first.",
	"What a second stop signal does.",
	"What happens when the root directory itself is removed or replaced while the server runs, as long as HT-34 holds.",
	"The form of the version, as long as it is visible ASCII without a space.",
]

#Deviation: {
	from!:   string & !=""
	rules!:  [_, ...] & [...#RuleId]
	what!:   string & !=""
	reason!: string & !=""
}

deviations: [...#Deviation]
deviations: [
	{from: "RFC 4918 section 9.1", rules: ["PF-2"], what: "Depth: infinity, which a server should support, is refused.", reason: "The answer would grow with the whole tree; the RFC defines the refusal."},
	{from: "RFC 4918 sections 9 and 18.1", rules: ["OP-1", "HT-13"], what: "The server announces compliance class 1 and answers 405 to the methods of that class that write.", reason: "It is read-only, and class 1 is the way to say that PROPFIND is served."},
	{from: "RFC 4918 sections 15.1 and 15.2", rules: ["PF-13"], what: "creationdate is not a property of any resource, and the root has no displayname.", reason: "Linux file systems do not reliably keep a creation time, and the name of the root directory is a matter of the host."},
	{from: "RFC 4918 section 8.2 and XML 1.0 section 4.3.3", rules: ["PF-4"], what: "A request body in UTF-16 or with a document type declaration is refused.", reason: "RFC 4918 itself writes UTF-8; one encoding and no document types leave nothing to expand, to fetch or to guess."},
	{from: "RFC 9110 section 2.5", rules: ["HT-2"], what: "A request of version HTTP/1.2 or higher within HTTP/1 gets 505.", reason: "No such version exists; a refusal is simpler than a guess."},
	{from: "RFC 9110 section 9.1", rules: ["HT-13"], what: "An unknown method gets 405, not 501.", reason: "One answer for every method that is not served."},
	{from: "RFC 9110 section 10.2.1", rules: ["HT-13", "OP-1"], what: "The 405 for a method that is not served lists all four methods, also when the target is a directory or does not exist.", reason: "The method is judged before the target is looked up."},
	{from: "RFC 9112 section 6.1", rules: ["HT-10"], what: "A transfer coding other than chunked gets 400, not 501.", reason: "The length of such a body is not clear; the answer is that of every unclear length."},
	{from: "RFC 3986 sections 2.1 and 3.4", rules: ["HT-21"], what: "A query that is malformed by the URI grammar is accepted.", reason: "The query is not used."},
	{from: "RFC 4918 section 10.4", rules: ["HT-25"], what: "The If header is not evaluated, so a request whose If condition is false is served.", reason: "It carries lock tokens and guards changes; the server has no locks and changes nothing."},
	{from: "RFC 4918 section 8.3", rules: ["PF-16"], what: "An href spells a reserved character such as & in its percent-encoded form also when the request did not, so the addresses in a listing may differ in spelling from the request target.", reason: "One resource has one address, whoever asks; both spellings lead to the same resource."},
	{from: "RFC 9110 sections 13.1 and 13.2.1", rules: ["HT-25"], what: "The condition headers count for GET and HEAD only; PROPFIND does not look at them.", reason: "A listing has no representation of its own that a client could hold, and nothing is changed that a condition could guard."},
	{from: "RFC 9112 section 9.2", rules: ["CN-14"], what: "The 503 above the ceiling is sent without waiting for a request, and a client may take data without a request for no valid response.", reason: "A connection above the ceiling is not kept, not even to wait for a request."},
	{from: "RFC 9110 section 8.8.1", rules: ["GE-6", "GE-7"], what: "Two changes of a file within one time step of the file system may leave the same strong entity tag.", reason: "Only reading the whole content would tell them apart."},
	{from: "RFC 9110 section 8.8.1", rules: ["GE-22", "GE-24"], what: "A file that is changed in place while a response runs can arrive as a mixture of states under the strong entity tag of the first.", reason: "Its length and tag are sent before its bytes. The tag of the next response is another one, so a client that asks again with If-Range or a condition gets the new state."},
	{from: "RFC 9110 section 9.1 and RFC 6585 section 5", rules: ["HT-7"], what: "A head that is too large gets 431 also when a long method or empty lines before the request line fill it.", reason: "One limit for the whole head; no method of that length exists."},
	{from: "RFC 9110 section 5.6.1", rules: ["HT-10"], what: "Transfer-Encoding with empty list members, such as chunked followed by a comma, gets 400.", reason: "Framing is the one place where nothing is guessed."},
	{from: "RFC 9112 section 3", rules: ["HT-4", "PA-1"], what: "A visible ASCII character that a URI does not allow, for example a square bracket, is accepted in a target and stands for itself.", reason: "Its meaning is clear."},
	{from: "RFC 9110 section 14.1.2", rules: ["GE-10"], what: "A suffix range on an empty file gets 416, although it counts as satisfiable.", reason: "Content-Range cannot express an empty range."},
	{from: "RFC 9110 section 13.1.5", rules: ["GE-15"], what: "A date in If-Range is accepted when it equals Last-Modified, without proof that the file changed only once within that second.", reason: "A client that wants certainty has the entity tag."},
]

// How the forms are read. This binds.
about: forms: {
	table:     "The rows are tried from the first, and the first whose conditions (when) all hold decides; a row without conditions always holds. With each, the table is tried for every one of these in order; stops true: the first for which a row does not give goes_on decides the whole matter, and the rest is not looked at, while a row with goes_on stops nothing, also when it sets outputs; stops false: each gets an outcome of its own. With tried, it is tried at every such event, with the inputs as they are then, and a row that gives something else than goes_on decides at once. overrides: where a row gives something else than goes_on, it holds in place of what those rules say of the same matter. usual and examples are for tests: an example gives the inputs that differ from usual."
	order:     "The checks are made in this order for the methods named; the first that refuses decides the answer; when none does, passed says what the answer is. What a check looks at is in its rules. keep yields to HT-18 and CN-1."
	grammar:   "The first alternative whose grammar the input matches and whose conditions hold decides; when none does, otherwise."
	formula:   "Each output is computed from the inputs. The expressions are in the common subset of CEL and JavaScript with the functions of the vocabulary; numbers are exact at any size."
	shape:     "Every member of the set has this structure."
	invariant: "Every member of the set, at every moment, has these properties; except names rules that may differ."
	timing:    "The time starts at the latest event of from, for the same request where one is named. Events already present count. The condition in when must hold up to the deadline or earlier action. For after, an unless event before the deadline prevents the action in then. Otherwise the action is due under CN-12. An unless event counts at the host when it occurs. For input this is arrival, even if the server reads it later. From the deadline until the action, an unless event may prevent the action or the server may still take it. Once taken, the action is final. CN-12 bounds this window. A late event cannot extend it. When two deadlines fall within timing_tolerance_seconds of each other either action may come if they conflict. Independent times still run. For within, then is due by the deadline with no added tolerance. Only begin_response and send_continue exclude time with no room on their own connection. An until event ends the obligation. Overrides apply as in a table on that connection. A close by the server or reset by the client cancels its times except those triggered by an end (CN-13 and LG-5). A request skipped by CN-1 or CN-18 loses its times too."
	judged:    "Only a person can judge it; verified_by says how."
}
about: outcomes: {
	goes_on:    "The matter is not decided here: the next check follows, or nothing happens."
	status:     "The answer has this status and, with shape, the headers and body of that shape."
	status_any: "The answer has any of these; with goes_on, or the matter goes on."
	connection: "Of the connection after the answer. close: the server closes it, and CN-1 says whether the answer carries Connection: close. keep: it stays, unless HT-18 or CN-1 closes it."
	cut:        "The response that has begun is ended by closing the connection, with this cause in the log."
	process:    "listens: it accepts connections (PR-12). startup failure: PR-4. prints its version: it writes the text of the grammar version_text to standard output, exits with status 0, opens no listener and writes nothing to the log but notes."
	sets:       "Gives outputs their values. input: the value of that input. expr: an expression as in a formula, which may use other outputs of the same row. part: a named part of the text that the grammar matched, or default when it is not there. rule and output: the output of that rule, written by the grammar named. any_of: any of these. A plain value stands for itself."
}
about: conditions: {
	"a plain value": "The input equals it."
	in:              "It equals one of them."
	not:             "The condition does not hold."
	above:           "It is greater; at_most, below and at_least likewise. The number is typed, a limit, a setting, or another input."
	matches:         "The grammar matches it; fails: it does not."
	has:             "The input is a list, and the grammar matches a member of it."
}

// What a reader has to know about how this specification is delivered. The check tool adds the counts, the
// gaps and the judged rules.
delivery: {
	machine_readable: [
		"Settings, limits, content types, ignored and reserved names, log lines, shapes of answers, grammars, the vocabulary, every rule, the fixtures and every scenario: gen/spec.json holds all of it.",
		"The wire behaviour is in these forms and not in OpenAPI, which has no way to describe PROPFIND, byte ranges and the life of a connection.",
	]
	checked: [
		"Every reference between rules, settings, limits, grammars, vocabulary, shapes, fixtures and scenarios exists, and every name of the vocabulary, every grammar, limit and setting is used.",
		"The tables, formulas and grammars are evaluated: each example of a row leads to that row and to no earlier one, each example of a formula gives its result, each grammar takes its yes and refuses its no texts.",
		"The scenarios for ranges and for Depth, and the addresses and types of all fixtures, are computed a second time from the rules and compared.",
		"Every row, check and alternative of a form, and both sides of every number that a condition of a row compares with a setting, a limit or another input, has a case in which a correct server comes there, or is listed as a gap; every rule has a scenario.",
		"The settings are tried with every example environment. The generated files are fresh.",
	]
	limits: [
		"The names of the vocabulary are defined in words. A tool checks that they exist and are used, not that a server measures them right; the scenarios do that.",
		"Shapes, invariants and timings are data that no tool here evaluates; the scenarios prove them.",
		"SC-53 waits for the default of TEOS_SEND_STALL_TIMEOUT_SECONDS, which is an hour, and runs only on request.",
		"That --version opens no listener is seen by its work beside a server on the same port; that a process never opened one for an instant cannot be seen from outside.",
		"A case shows what can be seen from outside. Where a rule leaves the server a choice or depends on what it has read so far (HT-36, the row arrived of HT-23 while the body is still incomplete, half_closed of CN-1, metadata of GE-7), the case takes every answer that is allowed and does not show which way the server went.",
		"Numbers inside invariants, such as the 32 MiB of GE-25 and the log backlog of LG-10, are checked with room and not at their exact edge. Sizes are tried up to 5 GiB, not up to the largest of GE-14.",
		"Not tried: two connections that compete for the last place at the same moment (CN-14); a file that is overwritten in place, or cut and grown again, far behind the place that a response has reached (GE-22); a stop signal during the start; a second of 60 and 29 February in a date.",
		"The runner cannot tell whether a byte that is overwritten in place while a response runs was read before or after.",
		"SC-54 can observe the release of a connection only to within the time of CN-13. If the socket fills inside a message on every attempt, the first-byte case remains unproven.",
	]
}

// Ids of earlier versions, and the rule that says it now.
retired: {
	"PR-3":  "PR-2"
	"PR-6":  "PR-5"
	"PR-9":  "PR-8"
	"PR-11": "PR-10"
	"HT-5":  "HT-4"
	"HT-6":  "HT-7"
	"HT-9":  "HT-25"
	"HT-11": "HT-10"
	"HT-16": "HT-15"
	"HT-17": "HT-15"
	"HT-19": "HT-18"
	"HT-20": "HT-21"
	"HT-22": "HT-21"
	"HT-24": "HT-23"
	"HT-30": "HT-32"
	"HT-37": "HT-3"
	"PA-2":  "PA-1"
	"PA-3":  "PA-4"
	"PA-5":  "PA-4"
	"PA-8":  "PA-7"
	"PA-9":  "PA-7"
	"PA-10": "PA-7"
	"PA-11": "PA-7"
	"PA-12": "PF-18"
	"PA-13": "PA-7"
	"PA-14": "PA-7"
	"PA-16": "PF-18"
	"OP-2":  "OP-1"
	"OP-4":  "OP-1"
	"PF-1":  "PF-2"
	"PF-5":  "PF-4"
	"PF-7":  "PF-8"
	"PF-9":  "PF-8"
	"PF-10": "PF-8"
	"PF-11": "PF-12"
	"PF-19": "PF-18"
	"PF-20": "PF-2"
	"GE-9":  "GE-10"
	"GE-11": "GE-10"
	"GE-12": "GE-10"
	"GE-13": "GE-10"
	"GE-19": "GE-18"
	"GE-20": "GE-18"
	"GE-21": "HT-25"
	"GE-23": "GE-22"
	"CN-2":  "CN-1"
	"CN-4":  "CN-1"
	"CN-6":  "CN-1"
	"CN-16": "CN-15"
	"LG-2":  "LG-1"
	"LG-3":  "PR-4"
	"LG-4":  "PR-12"
	"LG-8":  "CN-20"
}
retired: [string]: #RuleId

accepted_limits: [
	"A file that is unverified or unfinished is served as it lies; a hole in a sparse file reads as zeros.",
	"A host that runs out of memory may end the process. HT-7, HT-15 and GE-25 bound the head, body and file data held for one request. A listing is built whole before it is sent because its Content-Length comes first. Memory grows with the directory.",
	"Symbolic links are not followed, names that are not UTF-8 or hold a control character are invisible.",
	"The behaviour of the default address on a host without IPv6 is not specified.",
	"What the server does when the host fails (HT-27) is not proven by a scenario; that 500 does not occur otherwise is.",
	"A file that is overwritten in place while it is sent can arrive as a mixture of both states (GE-22).",
	"The number of connections may be set higher than the host has descriptors for; the operator sees to that.",
	"ARM is not tested yet.",
]

later: {
	planned: [
		"Authentication and HTTPS.",
		"Writing.",
		"A management interface for any user interface and any torrent client, on a listener of its own. One of its uses: a downloader that shares the directory says which bytes of a file may be sent yet.",
		"A telemetry port that scripts read.",
	]
	consequences: [
		"The listener serves only the tree and reserves no path (PR-14), so these interfaces come on listeners of their own.",
		"The prefixes under Reserved names are defined by no setting, and a variable that uses one gets a warning line and is not used (PR-5).",
		"An implementation should keep the decision whether given bytes of a file may be sent in one place. In the alpha it is always yes for a regular file.",
	]
}

changes: [...{what!: string, rules!: [...#RuleId], reason!: string}]
changes: [
	{what: "An unreadable file is 403 and listed with the properties of its metadata; it was 404 and listed with the properties of a GET it could not answer.", rules: ["PA-7", "PF-14", "PF-18"], reason: "contradiction"},
	{what: "The number of connections is a ceiling, and below it nobody is refused; it was a floor and a ceiling at once.", rules: ["CN-13", "CN-14"], reason: "contradiction"},
	{what: "OPTIONS answers 404, 403 or 400 like every method; it was 200 for any path beside 400 and 404 for bad ones.", rules: ["OP-1", "HT-1"], reason: "contradiction"},
	{what: "One table fixes the order of all checks.", rules: ["HT-1"], reason: "405 and 400, 411, 413 had no precedence"},
	{what: "The leading slash is removed before a path is split.", rules: ["PA-1"], reason: "read literally, every path had an empty first segment and was 404"},
	{what: "Every address in a listing is canonical.", rules: ["PF-16"], reason: "one resource had two addresses"},
	{what: "A malformed or multiple range on an empty file is ignored, any other gets 416.", rules: ["GE-10"], reason: "contradiction"},
	{what: "No figure for memory, and no demand on how the program is linked.", rules: ["CN-15"], reason: "the scenarios demanded what no rule said"},
	{what: "The address of the listener has an exact form, and every bad one is a startup failure.", rules: ["PR-5", "PR-10"], reason: "the pattern accepted addresses that do not exist"},
	{what: "A PROPFIND body means what RFC 4918 says, and a request without Depth means infinity.", rules: ["PF-2", "PF-4", "PF-8"], reason: "the draft ignored the body and guessed the depth"},
	{what: "Conditions on GET and HEAD are evaluated.", rules: ["GE-16", "GE-17", "GE-18"], reason: "the draft ignored all but If-Range"},
	{what: "Chunked request bodies are read.", rules: ["HT-10", "HT-15"], reason: "RFC 9112 requires it; the draft answered 411"},
	{what: "100-continue, a time limit for the body, the meaning of malformed, the exact forms of dates and entity tags, and the extension of a name are defined.", rules: ["HT-23", "CN-9", "HT-4", "HT-28", "GE-5", "GE-6"], reason: "gaps"},
	{what: "An entry that disappears during a listing is left out.", rules: ["PF-18"], reason: "gap"},
	{what: "The log is defined, with one line for each response.", rules: ["LG-1", "LG-5"], reason: "gap"},
	{what: "An unknown variable of the family is reported by a log line of a defined form and ignored, and the names that a container platform adds are ignored without one; all of them were reported and ignored.", rules: ["PR-5", "LG-1"], reason: "a misspelt name must not pass unnoticed"},
]
