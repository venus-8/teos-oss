// The form of a conformance scenario. A runner that knows these definitions executes every scenario
// without reading prose. The scenarios are in scenarios_*.cue.
package teos

// Bytes to send: the parts one after another. A string is sent as UTF-8.
#Bytes: [...(string | {hex!: =~"^([0-9a-f]{2})*$"} | {repeat!: string, count!: int & >=0} | {random!: int & >0})]

#Response: {
	shape?: or([for n, _ in shapes {n}])
	if shape != _|_ {status: shapes[shape].status}

	// One status, or any of a list.
	status!: #Status | [...#Status]
	headers?: [string]: #Match
	// Without it the body is only checked by SC-1.
	body?:    #Body
	listing?: #Listing
	// Status, headers other than Date, and body are those of the saved response of this name.
	same_as?: string
	// Remember the response under this name.
	save?: string
	// open: usable for a next request. closed: the server ends the connection after the response, in order.
	// Without it either is right, as Connection says.
	connection?: "open" | "closed"
	// 100 Continue comes first; the runner sends the held body after it. Without it 100 is an error, unless it is the status expected.
	// optional: it may come or not.
	continue: *false | true | "optional"
	// Read this much of the body and stop reading, for steps on the same connection to go on.
	read_only?: int & >=0
	// Seconds from the last byte sent, in a `receive` from the start of the step, to the first byte of the response.
	not_before: *0 | number
	within:     *limits.response_start_seconds.value | number
	// Anchor both bounds at the last byte of a preceding send on this connection.
	since?: "sent"
	// The first byte of the response comes after the latest step of this kind has acted (runner.conventions).
	after?: #After
}

#After: "send" | "signal" | "close"

// The multistatus document. Order counts, and nothing else is in it.
#Listing: {
	entries?: [...#Entry]
	// The number of responses, for a large directory: the directory and its numbered files in order.
	count?: int
	// RE2 pattern of the href of other files that may be listed among them, because a parallel step creates them.
	extra?: string
}

#Entry: {
	href!: string
	// Property in the form {namespace}name to its value: in the propstat with 200. "" is an empty element.
	found: [string]: #Match | {element!: string}
	// Names in the propstat with 404. Without any there is no such propstat.
	missing: [...string]
}

#Step:
	// Send a request and check the response. Without `on` it has a connection of its own, which the runner
	// closes afterwards. The runner writes the request line, `Host: conformance.test` unless `host` says
	// otherwise (null: none), `headers` as they stand, and Content-Length when `body` is given and
	// no header names a length. {name.Header} in a header stands for that header of a saved response.
	{
		do!:     "request"
		on?:     string
		method:  *"GET" | string
		target!: string
		version: *"HTTP/1.1" | string
		host:    *"conformance.test" | string | null
		headers: [...string]
		body?:   #Bytes
		// Send the body only after 100 Continue, or after this many seconds.
		hold?: "until continue" | number
		// The body is announced and never sent.
		withhold?: true
		expect!:   #Response
	} |
		{
			// Open a named connection.
			do!:    "open"
			on!:    string
			to:     *"127.0.0.1" | "127.0.0.2" | "::1"
			expect: *"accepted" | "refused"
		} |
		{
			// Send bytes on a named connection, opening it if there is none. With `every_seconds` one byte at a time.
			// `tolerate_reset`: the server may end the connection meanwhile.
			do!:            "send"
			on!:            string
			bytes!:         #Bytes
			every_seconds?: number
			tolerate_reset: *false | true
		} |
		{
			// Read the next response on a named connection. `method` is that of the request, HEAD having no body.
			// Seconds count from the start of the step. `if_open`: skip it when the server has closed the connection
			// after the previous response, as Connection: close said.
			do!:      "receive"
			on!:      string
			method:   *"GET" | string
			if_open?: true
			expect!:  #Response
		} |
		{
			// Go on reading a body that `read_only` left: `bytes` of it, or all. `each` reads at a pace.
			// complete: the declared length arrives. cut: the connection ends before. more: there is more to come.
			do!:    "read"
			on!:    string
			bytes?: int
			each?:  {bytes!: int, every_seconds!: number, for_seconds?: number}
			file!:  string
			expect: *"complete" | "cut" | "more"
		} |
		{
			// The server ends the connection without a further byte. Seconds count from the start of the step.
			do!:        "end"
			on!:        string
			not_before: *0 | number
			within:     *limits.timing_tolerance_seconds.value | number
			since?:     "signal"
			// The end comes after the latest step of this kind has acted.
			after?: #After
			how:    *"in order" | "any"
		} |
		{do!: "close", on!: string, how: *"close" | "reset" | "sending side"} |
		{do!: "wait", seconds!: number} |
		{
			// Start a server. `env` is the whole environment. `as` names a process beside the one of the scenario.
			do!:  "start"
			as?:  string
			args: [...string]
			env: [string]: string
			// listening: the line of PR-12. failure: PR-4. exit: status 0.
			expect!:  "listening" | "failure" | "exit"
			setting?: string | null
			stdout?:  #Match
		} |
		{do!: "signal", name!: "SIGTERM" | "SIGINT"} |
		{
			// The process ends. Seconds count from the signal.
			do!:        "exit"
			status:     *0 | int
			not_before: *0 | number
			within:     *limits.timing_tolerance_seconds.value | number
		} |
		{
			// Exactly `count` lines of this kind, with these fields, were written since the case began. `on` limits
			// them to the client port of a named connection.
			do!:    "log"
			event!: or([for k, _ in log {k}])
			on?:    string
			count:  *1 | int
			fields: [string]: #Match
			last: *false | true
		} |
		{do!: "close log"} |
		{do!: "leave log", check?: true} |
		{do!: "read log", backlog?: {on!: string, max_bytes!: int & >0}} |
		{
			// Measure how much of a range fits without reading. Move its end to that
			// boundary and require a trial in which no byte of the next message fits.
			do!:          "stall trial"
			file!:        string
			range_bytes!: int & >0
			next!:        #Bytes
			blocked!:     100 | 200
			attempts!:    int & >0
			probe!:       {before!: number & >0, after!: number & >0}
		} |
		{
			// Change the tree. Paths are relative to the served directory and in plain text.
			do!:      "write"
			path!:    string
			text?:    string
			copy_of?: string
			mtime?:   string
		} |
		{do!: "append", path!: string, bytes!: int} |
		{do!: "truncate", path!: string, size!: int} |
		{do!: "rename", path!: string, to!: string} |
		{do!: "remove", path!: string} |
		{do!: "directory", path!: string} |
		{do!: "link", path!: string, to!: string} |
		{do!: "set time", path!: string, mtime!: string} |
		{
			// Remember names, sizes, contents, permissions and times of the tree; compare with it.
			do!: "remember tree"
		} |
		{do!: "compare tree"} |
		{do!: "repeat", times?: int, seconds?: number, steps!: [...#Step]} |
		{
			// The tracks run at the same time; the step ends when all have ended.
			do!:     "parallel"
			tracks!: [...[...#Step]]
		} |
		{
			// For every proper prefix of the bytes, the empty one included: open, send it, then close or reset.
			do!:    "prefixes"
			bytes!: #Bytes
			then!:  "close" | "reset"
		} |
		{
			// From `from` on: PROPFIND with Depth 1 on every directory href and HEAD on every file href, as the
			// listings give them. Those in `closed` answer 403. The hrefs met are exactly `reaches`. For every
			// open file PF-14 holds.
			do!:     "walk"
			from!:   string
			closed:  [...string]
			reaches: [...string]
		} |
		{
			// The process is the one that was started, and the file `video` is served right.
			do!: "survives"
		}

#Case: {
	name!:  string & !=""
	steps!: [_, ...] & [...#Step]
}

#Scenario: {
	id!:     =~"^SC-[1-9][0-9]*$"
	title!:  string & !=""
	proves!: [_, ...] & [...#RuleId]
	// The entries it uses.
	tree: [...or([for f, _ in _fixture_keys {f}])]
	// The server of the scenario, started before the first case with these settings beside TEOS_ROOT and a
	// free port in TEOS_LISTEN, and stopped after the last one with SIGTERM. null: the cases start their own.
	server: *{settings: [string]: string} | null
	// The runner builds the tree anew after it.
	changes_tree: *false | true
	// It takes more than an hour and is run on request only.
	slow:  *false | true
	cases: [...#Case]
	// Checks on every response and every log line of all scenarios.
	always?: #Always
}

_fixture_keys: {for f, _ in fixtures {(f): true}}

#Always: {
	version_line!: string
	statuses!:     [...#Status]
	required!: [string]: #Match
	content_length_except!: [...#Status]
	allow_only_on!:         string
	forbidden!:             [...string]
	forbidden_prefixes!:    [...string]
	error_body!:            {max_bytes!: int, type!: string, except_shape!: string}
	// Statements that a runner implements once.
	checks!: [...string]
}

scenarios: [string]~(Id,_): #Scenario & {id: Id}
