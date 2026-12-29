// Fixed constants and content types. The values here are the only copy.
package teos

#Limit: {
	name!:    =~"^[a-z]+(_[a-z]+)*$"
	value!:   int | string
	unit!:    "bytes" | "seconds" | "levels" | "entries" | "media type"
	meaning!: string & !=""
	// How a rule refers to it.
	ref: {limit: name, "value": value}
}

limits: [string]~(Name,_): #Limit & {name: Name}

limits: {
	request_head_bytes:       {value: 32768, unit: "bytes", meaning: "Largest head of a request: request line and header section with every line end."}
	target_bytes:             {value: 32000, unit: "bytes", meaning: "Longest request target."}
	buffered_bytes:           {value: 33554432, unit: "bytes", meaning: "Most bytes of a response that the server has read from the file and not yet handed to the system."}
	log_pending_bytes:        {value: 16777216, unit: "bytes", meaning: "Most bytes of unwritten log lines held by the server across all connections."}
	propfind_body_bytes:      {value: 65536, unit: "bytes", meaning: "Largest body of a PROPFIND request, without chunk framing."}
	xml_depth:                {value: 64, unit: "levels", meaning: "Deepest nesting of elements in a PROPFIND body, the root element being level 1."}
	etag_bytes:               {value: 128, unit: "bytes", meaning: "Longest entity tag with its quotes, so that a client can send it back in a condition."}
	error_body_bytes:         {value: 1024, unit: "bytes", meaning: "Largest body of a response with a status of 400 or above, except the XML document of PF-3."}
	discard_bytes:            {value: 262144, unit: "bytes", meaning: "Unused bytes a client may have sent and still read the last response of a connection whole."}
	discard_seconds:          {value: 2, unit: "seconds", meaning: "Time a client has to close its side and still have read the last response of a connection whole."}
	slow_reader_bytes:        {value: 4194304, unit: "bytes", meaning: "Bytes a slow client reads in each half of the stall limit to be sure not to be cut; larger than usual socket buffers, so that the server notices the reading."}
	retry_after_seconds:      {value: 1, unit: "seconds", meaning: "Value of Retry-After in a 503."}
	startup_seconds:          {value: 5, unit: "seconds", meaning: "Longest time from the start of the process to its listening line or to its exit."}
	response_start_seconds:   {value: 2, unit: "seconds", meaning: "Time to start an answer or send 100 Continue while the connection has room."}
	prompt_listing_entries:   {value: 2000, unit: "entries", meaning: "Children of a directory up to which a listing starts within response_start_seconds."}
	timing_tolerance_seconds: {value: 2, unit: "seconds", meaning: "How much later than the stated time an event may be seen."}
	listing_content_type:     {value: "application/xml; charset=utf-8", unit: "media type", meaning: "Content-Type of a listing and of an XML error body."}
	error_content_type:       {value: "text/plain; charset=utf-8", unit: "media type", meaning: "Content-Type of any other error body."}
}

#MediaType: =~"^[a-z]+/[a-z0-9.+-]+(; charset=utf-8)?$"

// Content type by file name extension, in lower case and without the dot.
mime: {
	fallback: #MediaType
	by_extension: [=~"^[a-z0-9]+$"]: #MediaType
}

mime: {
	fallback: "application/octet-stream"
	by_extension: {
		mkv:  "video/x-matroska"
		mp4:  "video/mp4"
		m4v:  "video/mp4"
		mov:  "video/quicktime"
		avi:  "video/x-msvideo"
		webm: "video/webm"
		m2ts: "video/mp2t"
		mts:  "video/mp2t"
		ts:   "video/mp2t"
		wmv:  "video/x-ms-wmv"
		flv:  "video/x-flv"
		mpg:  "video/mpeg"
		mpeg: "video/mpeg"

		mka:  "audio/x-matroska"
		m4a:  "audio/mp4"
		aac:  "audio/aac"
		mp3:  "audio/mpeg"
		flac: "audio/flac"
		ac3:  "audio/ac3"
		eac3: "audio/eac3"
		dts:  "audio/vnd.dts"
		opus: "audio/ogg"
		ogg:  "audio/ogg"
		wav:  "audio/wav"
		aif:  "audio/aiff"
		aiff: "audio/aiff"

		ass: "text/x-ssa"
		ssa: "text/x-ssa"
		srt: "application/x-subrip"
		vtt: "text/vtt"
		sub: "application/octet-stream"
		idx: "text/plain"
		sup: "application/octet-stream"

		jpg:  "image/jpeg"
		jpeg: "image/jpeg"
		png:  "image/png"
		gif:  "image/gif"
		webp: "image/webp"
		avif: "image/avif"
		bmp:  "image/bmp"
		svg:  "image/svg+xml"

		txt:  "text/plain; charset=utf-8"
		nfo:  "text/plain"
		md:   "text/markdown; charset=utf-8"
		csv:  "text/csv"
		json: "application/json"
		xml:  "application/xml"
		html: "text/html"
		htm:  "text/html"
		pdf:  "application/pdf"
	}
}
