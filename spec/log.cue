// The lines of the log: standard error, one JSON object in a line.
package teos

#LogField: {
	type!:    "string" | "integer" | "range"
	nullable: *false | true
	// RE2 pattern of a string.
	pattern?: string
	enum?:    [...string]
	min?:     int
	max?:     int
	meaning!: string & !=""
}

#LogKind: {
	meaning!: string & !=""
	fields: [string]: #LogField
	// In every kind.
	fields: time: {
		type:    "string"
		pattern: "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\\.[0-9]{3}Z$"
		meaning: "UTC, RFC 3339, with exactly three digits of fraction: a date and time that exist, those of the event."
	}
}

// The field `event` of a line holds the key of its kind.
log: [string]: #LogKind
log: {
	startup_failure: {
		meaning: "The server does not start."
		fields: {
			setting: {type: "string", nullable: true, meaning: "Name of the environment variable at fault; null when the cause is a command-line argument."}
			message: {type: "string", pattern: ".", meaning: "The cause, for a person."}
		}
	}
	unknown_variable: {
		meaning: "A warning: the environment holds a variable of the family that is no setting and is not ignored. The server does not use it, and the start goes on."
		fields: variable: {type: "string", pattern: "^TEOS_", meaning: "Name of the variable."}
	}
	listening: {
		meaning: "The listener is open."
		fields: {
			address: {type: "string", pattern: ".", meaning: "The value of TEOS_LISTEN, or its default."}
			version: {type: "string", pattern: "^[!-~]+$", meaning: "The version that --version prints."}
		}
	}
	request: {
		meaning: "One response has ended or was cut."
		fields: {
			client_address: {type: "string", pattern: "^[0-9a-f.:]+$", meaning: "IPv4 in dotted form, also when it arrived at an IPv6 listener; IPv6 without brackets, in the form of RFC 5952."}
			client_port:    {type: "integer", min: 1, max: 65535, meaning: "Port of the client."}
			method:         {type: "string", nullable: true, meaning: "The method as received, whole; null when no whole request line was matched."}
			target:         {type: "string", nullable: true, meaning: "The request target as received, whole, query included; null when no whole request line was matched."}
			status:         {type: "integer", min: 200, max: 599, meaning: "Status of the response."}
			body_bytes:     {type: "integer", min: 0, meaning: "Bytes of the response body handed over for sending; 0 for HEAD and 304."}
			range:          {type: "range", nullable: true, meaning: "Object with the integers first and last, the offsets of a 206; null for every other status."}
			duration_ms:    {type: "integer", min: 0, meaning: "Milliseconds from the first byte of the request, or for a 503 from the start of the connection, to the end or the cut, rounded down."}
			outcome:        {type: "string", enum: ["completed", "cut"], meaning: "Whether every byte of the header section and of the body was handed over."}
			cut_reason:     {type: "string", nullable: true, enum: ["client_closed", "send_stall", "shutdown", "file_shrunk", "read_error"], meaning: "Why a response was cut: the client closed or reset the connection; CN-10; CN-19; GE-22, the file has become shorter; GE-22, reading failed, or HT-27."}
		}
	}
	shutdown: {
		meaning: "The server has stopped after a signal."
		fields: signal: {type: "string", enum: ["SIGTERM", "SIGINT"], meaning: "The first stop signal."}
	}
	note: {
		meaning: "Anything else the server wants to say; never required."
		fields: message: {type: "string", pattern: ".", meaning: "Free text."}
	}
}
