// The shapes of responses, and the matchers that shapes and scenarios use.
package teos

// A string is the exact value. Header names are compared without regard to letter case.
#Match: string | int | null |
	{absent!: true} |
	{
		// RE2 pattern.
		pattern!: string
	} |
	{
		// A comma-separated list with these members, in any order.
		set!: [...string]
	} |
	{
		// The value of a header of a saved response, as "name.Header"; or any other value than it.
		equals!: string
	} |
	{differs!: string} |
	{
		// An integer from the first to the second, both included.
		between!: [int, int]
	} |
	{
		// The value of another header of the same response.
		same_as_header!: string
	}

#Body:
	{empty!: true} |
		{text!: string} |
		{
			// The text of a response with 200; the body of another status is only checked by SC-1.
			text_of_200!: string
		} |
		{
			// The bytes of a fixture from offset first up to and including last; the whole file without them.
			file!:  string
			first?: int
			last?:  int
		} |
		{
			// An XML document equal to the body of PF-3.
			dav_error!: string
		}

#Shape: {
	status!:  #Status
	meaning!: string & !=""
	headers: [string]: #Match
	body?: #Body
}

_date:     "^(Mon|Tue|Wed|Thu|Fri|Sat|Sun), [0-9]{2} (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) [0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2} GMT$"
_etag:     "^\"[!#-~]{1,\(limits.etag_bytes.value-2)}\"$"
_fileList: ["OPTIONS", "GET", "HEAD", "PROPFIND"]
_dirList:  ["OPTIONS", "PROPFIND"]

_validators: {
	"Last-Modified": pattern: _date
	ETag: pattern:            _etag
}
_representation: {
	_validators
	"Content-Type": pattern: "^[a-z]+/"
	"Accept-Ranges": "bytes"
}

shapes: [string]: #Shape
shapes: {
	options_file:        {status: 200, meaning: "OPTIONS on a file or on *", headers: {DAV: "1", Allow: set: _fileList, "Content-Length": "0"}, body: empty: true}
	options_directory:   {status: 200, meaning: "OPTIONS on a directory", headers: {DAV: "1", Allow: set: _dirList, "Content-Length": "0"}, body: empty: true}
	file:                {status: 200, meaning: "The whole file", headers: {_representation, "Content-Range": absent: true}}
	range:               {status: 206, meaning: "One range of a file", headers: {_representation, "Content-Range": pattern: "^bytes [0-9]+-[0-9]+/[0-9]+$"}}
	range_refused:       {status: 416, meaning: "No byte selected", headers: "Content-Range": pattern: "^bytes \\*/[0-9]+$"}
	not_modified:        {status: 304, meaning: "A condition says that the client has the file", headers: {_validators, "Content-Length": absent: true}, body: empty: true}
	precondition_failed: {status: 412, meaning: "A condition of the client does not hold", headers: {}}
	listing:             {status: 207, meaning: "The answer to PROPFIND", headers: "Content-Type": limits.listing_content_type.value}
	depth_refused:       {status: 403, meaning: "Depth infinity, named or by absence", headers: "Content-Type": limits.listing_content_type.value, body: dav_error: "propfind-finite-depth"}
	method_refused:      {status: 405, meaning: "A method that is not served", headers: Allow: set: _fileList}
	directory_refused:   {status: 405, meaning: "GET or HEAD on a directory", headers: Allow: set: _dirList}
	overload:            {status: 503, meaning: "A connection above the ceiling", headers: {"Retry-After": "\(limits.retry_after_seconds.value)", "Content-Length": "0", Connection: "close"}, body: empty: true}
}
