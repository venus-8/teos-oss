// How a runner executes the scenarios: the meaning of everything that #Scenario allows. A runner is
// written from this file and scenarios.cue, or from the same data in gen/spec.json, and from nothing else.
package teos

runner: {
	input: "One command that starts the server."
	means: [
		"It uses only the arguments, environment, signals, standard output, log and exit status of the process it starts, TCP connections to the listener, and the file tree.",
		"It does not run as root, and neither does the server: permissions do not bind root.",
		"The host is not overloaded, and its clock is the one the server reads. Loopback carries, and the runner takes, at least 200 MB in a second. The socket buffers of the host are those Linux has by default: at most 40 MiB for both ends of a connection.",
		"A server that hands less than 20 MB in a second to a client that takes everything is reported as too slow for these scenarios, which is neither passed nor failed: no rule names a rate.",
		"The log is read through a pipe of 65536 bytes.",
	]
	conventions: [
		"It builds the tree of `fixtures` in an empty working directory on a local file system that keeps sparse files, times from 1969 to 2100, modification times to the millisecond and the time of a change to 10 milliseconds, and builds it anew after a scenario with changes_tree. When a scenario changes a file, the runner makes sure that the file system has recorded another time of change, and prepares the step again when it has not. Names, modes and times are exactly those given, except that a symbolic link has neither mode nor time to set; modes and times are set last, entries before their directory.",
		"In env and in expected log fields {root} is the absolute path of the fixture root, {work} that of the working directory, {port} a port that is free. {name.Header} in a request header is that header of the response saved as name, and {!name.ETag} another valid entity tag, made from that one by replacing its last character before the quote; saved responses last for the scenario. {+49y} and {+51y} in a request header are the present date and time that many years on, in the form of date_rfc850, the 28th instead of a 29 February.",
		"Every server is started with an environment that holds nothing but env. For a scenario whose server is not null it is TEOS_ROOT={root}, TEOS_LISTEN=[::]:{port} and the settings given; it serves all cases, one after another, and is stopped with SIGTERM.",
		"SC-4 starts a server on the default port, which has to be free on the host.",
		"Steps run in order. Without `to` a connection goes to 127.0.0.1; its source is the address it goes to. No two connections of a scenario have the same source address and port. A named connection lives until it is closed by either side or its case ends; its name can then be used again.",
		"Where no other time is given, a response starts within the time of CN-15. A connection is read from its opening on, and every byte is stamped with the time of its arrival. In a stall trial the runner defers reading and checks the probes in place of arrival times on the unread socket. The other exception is a response with read_only: from its header section on nothing is taken from the socket beyond that many bytes and at most 65536 more, until a later step reads on. A time that not_before and within measure to an arrival is never below 0: when the first byte of a response in `request` or `receive`, or the end of the connection in `end`, arrived before the moment from which that time counts, it counts as time 0. A step begins within 0.05 seconds after the end of the one before; when the host does not manage that, the case does not count and is run again. For the times of the rules a byte has arrived at the server when the runner has sent it, a connection is established when the runner's attempt succeeds, and a response that is read without a pause ends when its last byte is received. To every upper bound the runner adds 0.5 seconds for what lies between the server and itself.",
		"`after`, in the expectation of a response and in `end`, names a kind of step: `send`, `signal` or `close`. It means the latest step of that kind that was run before this one, for send and close on this connection; inside parallel, one of the same track or one before the parallel. The arrival (of the first byte of the response that is expected, not of a 100 ahead of it, or of the end of the connection) is stamped not earlier than the moment at which the runner began what that step does: to hand its first byte to the system, to send the signal, to close. The runner takes that moment before it does so, so that no answer to the action can be stamped earlier. The two stamps are compared as they are, without the floor of time 0 and without tolerance.",
		"With since, take both time bounds from the named event, even inside parallel. Use the same preceding-step selection as for after. For sent use the instant just before handing the last byte of that send to the system. For signal use the instant just before sending it. A send in another track cannot change this clock.",
		"A case fails when it takes longer than 30 seconds and the sum over its steps: the seconds that a step names, once for each time it waits them; for each request and each response the time it may take to start; one second for each 20 MB that are read. A repeat counts its steps as often as it does them, a walk as often as it sends a request; of parallel tracks the longest counts. A send that the server does not take is part of that time.",
		"The tracks of parallel begin within 0.1 seconds of one another. A repeat with seconds ends the round it has begun.",
		"A scenario with slow runs only on request.",
		"It opens a connection only when, counting those that ended less than the time of CN-13 ago, fewer than TEOS_MAX_CONNECTIONS are open; otherwise it waits. SC-46 and the probes in a stall trial go above the ceiling on purpose.",
		"A response that the runner leaves before its end, by closing or resetting the connection or by ending the case, is checked up to the last byte received; its log line may say completed or cut with client_closed unless the step says which.",
		"body_bytes of a log line: for completed, the number of bytes the response has to carry, whether the runner took them or not; for cut, at least as many as the runner received and fewer than the response has to carry; 0 when the header section was cut.",
		"A connection that the runner left before it received a byte of a response may have a request line for that response or none.",
		"same_as compares the status, every header but Date, and the body byte for byte; for a listing the parsed document in place of the body, each getlastmodified being what GE-4 gives for the Date of its response, and Content-Length not at all.",
		"A body of a response that has read_only is checked over what is read, and `read` goes on from there.",
		"What SC-1 lists is checked in every scenario, for every response and every log line.",
		"Use a fresh connection per stall trial and leave its sending side open. In one write pipeline a GET of file (HTTP/1.1, usual Host, Range for the first N bytes) and the bytes of next. Send nothing else. Read no byte, including headers, until after probing. Read the log continuously. Calibrate first with N = range_bytes, larger than the socket buffers. This 206 must be cut by send_stall and the next request must have no line.",
		"Probe admission by GET of the fixture video on fresh connections, closing each after its answer. At probe.before seconds from sending require 503. If the 206 completes, also require 503 at probe.before seconds from its end (time in its log line), then 200 at probe.after seconds from that end. For a cut range require 200 at probe.after seconds from sending plus three seconds to fill the buffers. The log must account for the range by then. Never start draining to free the only place. Allow for CN-13 before reusing a place.",
		"For blocked 100 only, a late probe that gets 503 after a completed range can mean a whole 100 fit and a 408 is pending. Probe again one body timeout plus the tolerance after receiving that 503 and require 200 before draining. Require that whole 100 on the wire in this case.",
		"Drain to the server's close. Require the 206 for offsets 0 through N minus one before any byte of the message with status blocked. Compare all received file bytes to their offsets in file. After a whole 100 allow only a 408, a prefix of one or no further byte. Check every complete header by SC-1. For a cut header check the prefix against the expected status and header grammar as far as present. A reset can hide bytes of a cut range with unread input. Check one log line per begun final response, completed for a whole one and cut with send_stall for a partial one. Check that duration_ms of any cut covers at least the stall time. No line for any 100 or any unstarted final response.",
		"After calibration try up to attempts times. Set N to the preceding cut range's logged body_bytes. If the range completed and some following bytes fit, increase N by the number of those bytes received. If N would be zero or reach range_bytes, calibrate again within the attempt count. Require a completed range followed by zero bytes, a server close and exactly the completed 206 line for that client. An earlier cut or a later block does not prove this boundary. Report exhaustion as inconclusive, never passed. A failed check is a failure, never a retry. Count the trial waits and probes in the case budget for calibration and each attempt.",
	]
	bytes: {
		"a string": "Its characters in UTF-8."
		hex:        "The bytes written in hexadecimal."
		repeat:     "The string, count times."
		random:     "That many random bytes; the runner prints the seed."
	}
	matchers: {
		"a string, a number or null": "Exactly this value."
		absent:                       "The header is not there."
		pattern:                      "An RE2 pattern matches the value."
		set:                          "A comma-separated list with exactly these members, in any order."
		equals:                       "The value of a header of a saved response, name.Header."
		differs:                      "Any value but that one."
		between:                      "An integer from the first to the second, both included."
		same_as_header:               "The value of this header of the same response."
		element:                      "Of a property: it holds exactly one element, an empty one with this name."
	}
	bodies: {
		empty:       "No byte."
		text:        "Exactly this text."
		text_of_200: "Exactly this text when the status is 200; the body of another status is checked by SC-1 only."
		file:        "The bytes of this fixture from offset first up to and including last; from 0 and to the end without them. With status 206 Content-Range names the same first and last and the size of the fixture."
		dav_error:   "An XML document: error in the namespace DAV: that holds one empty element of this name in the same namespace."
	}
	listing: [
		"The document is parsed with namespaces; prefixes, the order of propstat elements and of properties, and white space where only elements stand (in multistatus, response, propstat, prop, and beside a collection) do not count. All other text is compared exactly, and an empty property has none.",
		"entries: exactly these responses in this order. found: exactly these properties, in one propstat with the status HTTP/1.1 200 OK; without any, that propstat is there with an empty prop when missing is empty too, and is not there otherwise. missing: exactly these names, as empty elements in one propstat with the status HTTP/1.1 404 Not Found, which is not there when the list is empty.",
		"count: the requested directory and then its numbered files in order make up this many responses. extra: files whose href matches this pattern, may stand among them, each once and in its place in the order, with exactly the properties of a file, displayname and getcontenttype by their name and a getcontentlength of 0 or 1. The runner notes when it creates, renames and removes them: each has to have been there at a moment between the request and the end of the response, and one that was renamed after it was written has the length 1.",
	]
	steps: {
		request:         "Send a request and check the response. Without `on` it has a connection of its own, which the runner closes afterwards. Sent are the request line, Host as `host` says (null: none), the headers as they stand, and Content-Length when body is given and no header is a Content-Length or Transfer-Encoding. With `on` a connection of that name is opened if there is none. hold: the body is sent only after 100 Continue, or after that many seconds; until it is sent no byte of a final response may come. withhold: an announced body is never sent."
		open:            "Open a named connection, which is accepted or refused."
		send:            "Send bytes on a named connection, opening it if there is none. every_seconds: one byte at a time. tolerate_reset: the server may end the connection meanwhile."
		receive:         "The next response on a named connection. Its times count from the start of the step unless since is given. method is that of the request, GET when it is not named, because HEAD has no body in its answer. if_open: skip the step when the previous response said Connection: close."
		read:            "Go on reading the body that read_only left, `bytes` of it or all, or at the pace of `each`, and compare it with the file. complete: the declared length arrives. cut: the connection ends before that. For send_stall with nothing sent after the request, require an orderly close, except in SC-53, where the system itself may reset the connection after so long a stall. Otherwise accept an orderly close or a reset. more: neither; there is more to come."
		end:             "The server ends the connection and sends no further byte, between not_before and within seconds after the start of the step unless since is given. in order: without a reset; a reset is accepted on a connection on which the runner has sent bytes since the last response, because the server may not have read them."
		close:           "The client closes the connection, resets it, or closes its sending side only."
		wait:            "Do nothing for that many seconds."
		start:           "Start a server with these arguments and this whole environment. listening: PR-12 holds, and a connection attempt right after the line was read is accepted. failure: PR-4 holds, with this setting. exit: it ends with status 0 and this standard output. as: a second process; the later steps do not mean it."
		signal:          "Send the signal to the server."
		exit:            "The server ends with this status, between not_before and within seconds from the instant just before the runner sends the signal."
		log:             "Exactly count lines of this kind whose fields match were written since the case began, of this connection only when `on` is given; name it also after its end. A request line belongs to the case that opened its connection, also when it comes late. For a count above 0 the runner waits up to the time of LG-5 for the lines. last: it is the last line of the log."
		"leave log":     "Keep the reading end open. Without check, stop reading and checking the log. With check, arm the pause and return immediately. As the next byte comes, read and retain that one byte. Take no more until read log. Continue checking every wire response and its time."
		"read log":      "Resume continuous reading. Without backlog discard through a line boundary followed by one second of silence, then check new lines as usual. With backlog require the retained byte and include it, check every line through exit as one complete LG-1 object and allow only whole missing lines for requests during the pause. For backlog.on match their targets and all SC-1 fields to a strictly increasing subsequence of those requests, counting raw bytes including LF against max_bytes. Allow delayed delivery for those lines only. At a line boundary after one second without a request line, proceed to the next step. Require the resumed request line on time and no older line after it."
		"close log":     "Close the reading end of the log; the log is not checked from then on."
		"stall trial":   "Calibrate a range and pipeline next without reading, as in the conventions. Check the early and late admission probes, drain and compare the log on every trial. Require a block before the first byte of blocked."
		write:           "Create a file, or overwrite it in place, with this text or with the content of a fixture. Paths are relative to the root and in plain text, and may be longer than the system takes in one call."
		append:          "Add that many bytes, each the letter x."
		truncate:        "Set the size of a file; what is added is a hole."
		rename:          "Rename an entry, replacing what has the new name."
		remove:          "Remove a file."
		directory:       "Create a directory, and those above it that are missing."
		link:            "Create a symbolic link at path with the text of to."
		"set time":      "Set the modification time."
		"remember tree": "Record kind, name, size, permissions and modification time of every entry, the content of every regular file and the text of every link. Where permissions bar the runner it lifts them for the moment and sets them back; no entity tag is compared across this step. A fifo or socket is never opened."
		"compare tree":  "The tree is as it was recorded."
		repeat:          "Do the steps that many times, or again and again for that many seconds. In a request target replace {iteration} by the one-based decimal round of the innermost repeat."
		parallel:        "Do the tracks at the same time; the step ends when all have ended."
		prefixes:        "For every proper prefix of the bytes, the empty one included: open a connection, send the prefix, close or reset."
		walk:            "PROPFIND with Depth: 1 the directory `from`, then in the same way every directory that is a child in a listing met, and HEAD every file that is, by the href as written, each once and all on one connection. Those in closed answer 403. No href is met twice as a child, and the first response of each listing is the directory itself. The hrefs met are exactly reaches and those of all numbered files. For every other file PF-14 holds."
		survives:        "The process is the one that was started, and GET of the fixture video gives 200 and the right bytes."
	}
}
