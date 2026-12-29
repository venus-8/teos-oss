// The syntax of every input that has one. A pattern is RE2 and is searched for in the text; ^ and $ bind it
// to the whole. The text is taken as bytes, one character for each byte, unless `text` says UTF-8. Named
// groups give the parts.
package teos

import "strings"

#GrammarName: or([for n, _ in grammars {n}])

grammars: [string]: {
	// One of the two. ABNF is that of RFC 5234, with the names of the RFC that is cited.
	pattern?: string
	abnf?:    string
	text:     *"bytes" | "UTF-8"
	// A part that has to be valid beyond its pattern.
	parts?: [string]: "IPv6 address of RFC 4291" | "date that exists; its day of the week is not compared"
	basis?: string
	// Texts that match and that do not; the check tool tries them.
	yes: [...string]
	no:  [...string]
}

_tchar: "[!#$%&'*+.^_`|~0-9A-Za-z-]"
_value: "[\\t\\x20-\\x7e\\x80-\\xff]"
_ends:  "[\\x21-\\x7e\\x80-\\xff]"
_name:  "(?:[0-9A-Za-z._~!$&'()*+,;=-]|%[0-9A-Fa-f]{2})"
_ip:    "\\[(?:(?P<ipv6>[0-9A-Fa-f:.]*:[0-9A-Fa-f:.]*)|[vV][0-9A-Fa-f]+\\.[0-9A-Za-z._~!$&'()*+,;=:-]+)\\]"
_day:   "(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun)"
_month: "(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)"
_clock: "[0-9]{2}:[0-9]{2}:[0-9]{2}"

grammars: {
	head: {
		abnf:  "head = *CRLF request-line CRLF *( header-line CRLF ) CRLF"
		basis: "RFC 9112 sections 2.1 and 2.2"
	}
	request_line: {
		pattern: "^(?P<method>\(_tchar)+) (?P<target>[\\x21-\\x7e]+) (?P<version>HTTP/[0-9]\\.[0-9])$"
		basis:   "RFC 9112 section 3"
		yes:     ["GET / HTTP/1.1", "x!y /[a] HTTP/9.9"]
		no:      ["GET  / HTTP/1.1", "GET / HTTP/1.1 ", " GET / HTTP/1.1", "GET / http/1.1", "GET / HTTP/1.10", "G(T / HTTP/1.1", "GET /\u00d0 HTTP/1.1", "GET /", "GET /\r HTTP/1.1"]
	}
	header_line: {
		pattern: "^(?P<name>\(_tchar)+):[ \\t]*(?P<value>(?:\(_ends)(?:\(_value)*\(_ends))?)?)[ \\t]*$"
		basis:   "RFC 9112 section 5, RFC 9110 section 5.5"
		yes:     ["Host: a", "X:", "X: \t a\tb \t", "X:\u00d0\u00ff"]
		no:      ["Host : a", " Host: a", ": a", "NoColon", "X: a\u0000b", "X: a\u007fb", "X: a\rb"]
	}
	served_version: {pattern: "^HTTP/1\\.[01]$", yes: ["HTTP/1.0", "HTTP/1.1"], no: ["HTTP/1.2", "HTTP/2.0"]}
	host: {
		pattern: "^(?:\(_ip)|\(_name)*)(?::[0-9]*)?$"
		parts: ipv6: "IPv6 address of RFC 4291"
		basis: "RFC 9110 section 7.2, RFC 3986 section 3.2.2"
		yes:   ["", "a.test", "a.test:", "a%20b", "[::1]:80", "[v1.x]", "192.0.2.1:1"]
		no:    ["a b", "a/b", "a%2", "[::1", "::1", "[::::]", "[::1]x", "a:b", "a:1:2", "u@a", "a[b]"]
	}
	digits:  {pattern: "^[0-9]+$", yes: ["0", "007"], no: ["", "+1", "1,1", "0x1"]}
	chunked: {pattern: "(?i)^chunked$", yes: ["chunked", "CHUNKED"], no: ["gzip, chunked", "identity", ""]}
	chunked_body: {
		abnf: """
			chunked-body = *chunk last-chunk trailer-section CRLF
			chunk = chunk-size [ chunk-ext ] CRLF chunk-data CRLF
			chunk-size = 1*HEXDIG
			last-chunk = 1*"0" [ chunk-ext ] CRLF
			chunk-data = 1*OCTET ; as many as chunk-size says
			chunk-ext = *( BWS ";" BWS token [ BWS "=" BWS ( token / quoted-string ) ] )
			trailer-section = *( header-line CRLF ) ; header-line is the grammar header_line
			; BWS, token and quoted-string are those of RFC 9110 sections 5.6.2 to 5.6.4
			"""
		basis: "RFC 9112 section 7.1"
	}
	continue_expected: {pattern: "(?i)^100-continue$", yes: ["100-Continue"], no: ["100", "x"]}
	close_option:      {pattern: "(?i)^close$", yes: ["close", "CLOSE"], no: ["keep-alive"]}
	asterisk:          {pattern: "^\\*$", yes: ["*"], no: ["/*"]}
	origin_form: {
		pattern: "^(?P<path>/[^?#]*)(?:\\?(?P<query>[^#]*))?$"
		basis:   "RFC 9112 section 3.2.1"
		yes:     ["/", "/a?b?c", "/a?%zz"]
		no:      ["a", "", "*"]
	}
	absolute_form: {
		pattern: "^(?i:http)://(?:\(_ip)|\(_name)+)(?::[0-9]*)?(?P<path>/[^?#]*)?(?:\\?(?P<query>[^#]*))?$"
		parts: ipv6: "IPv6 address of RFC 4291"
		basis: "RFC 9112 section 3.2.2, RFC 9110 section 4.2.1"
		yes:   ["http://a.test", "HTTP://a.test:1/x?y", "http://[::1]:/x", "http://a.test?q"]
		no:    ["https://a.test/", "http:///x", "http://:80/x", "http://u@a.test/", "http://a.test:x/", "http://[::1/", "http://a%2/", "ftp://a.test/", "http:/x"]
	}

	percent_broken: {pattern: "%(?:$|[^0-9A-Fa-f]|[0-9A-Fa-f](?:$|[^0-9A-Fa-f]))", yes: ["%", "a%2", "%zz", "%%41"], no: ["%41", "a", "%2F"]}
	dot_segment:    {pattern: "^\\.\\.?$", yes: [".", ".."], no: ["...", ".a", ""]}
	forbidden_character: {
		text:    "UTF-8"
		pattern: "[/\\x{0}-\\x{1f}\\x{7f}\\x{fffe}\\x{ffff}]"
		yes:     ["a/b", "a\u0000", "\t", "\u007f", "\ufffe", "\uffff"]
		no:      ["a b", "\u0080", "\ufffd", "имя", ".a\\"]
	}
	extension: {pattern: "^.*\\.(?P<extension>[^.]*)$", text: "UTF-8", yes: ["a.mkv", ".mkv", "a.b."], no: ["mkv", ""]}

	depth_0:        {pattern: "^0$", yes: ["0"], no: ["00", ""]}
	depth_1:        {pattern: "^1$", yes: ["1"], no: ["1,noroot"]}
	depth_infinity: {pattern: "(?i)^infinity$", basis: "RFC 4918 section 10.2", yes: ["infinity", "Infinity"], no: ["inf"]}
	propfind_root:  {pattern: "^\\{DAV:\\}propfind$", yes: ["{DAV:}propfind"], no: ["{}propfind", "{DAV}propfind", "{DAV:}PropFind"]}

	range_first_last: {pattern: "^(?i:bytes)=(?P<a>[0-9]+)-(?P<b>[0-9]+)$", yes: ["bytes=0-0", "BYTES=005-9"], no: ["bytes=0-0,1-1", "bytes= 0-5", "bytes=0- 5", "items=0-5", "bytes=+1-5"]}
	range_first:      {pattern: "^(?i:bytes)=(?P<a>[0-9]+)-$", yes: ["bytes=7-"], no: ["bytes=-", "bytes=a-"]}
	range_suffix:     {pattern: "^(?i:bytes)=-(?P<n>[0-9]+)$", yes: ["bytes=-0"], no: ["bytes=--5", "bytes=-"]}

	entity_tag:     {pattern: "^(?:W/)?\"[\\x21\\x23-\\x7e\\x80-\\xff]*\"$", basis: "RFC 9110 section 8.8.3", yes: ["\"\"", "W/\"a,b\""], no: ["a", "w/\"a\"", "\"a b\"", "*"]}
	own_entity_tag: {pattern: _etag, yes: ["\"\(strings.Repeat("a", limits.etag_bytes.value-2))\""], no: ["\"\"", "W/\"a\"", "\"\(strings.Repeat("a", limits.etag_bytes.value-1))\""]}
	date_imf: {
		pattern: "^\(_day), [0-9]{2} \(_month) [0-9]{4} \(_clock) GMT$"
		parts: whole: "date that exists; its day of the week is not compared"
		basis: "RFC 9110 section 5.6.7"
		yes:   ["Sun, 06 Nov 1994 08:49:37 GMT"]
		no:    ["yesterday", "Sun, 6 Nov 1994 08:49:37 GMT", "Sun, 06 Nov 1994 08:49:37 UTC"]
	}
	date_rfc850: {
		pattern: "^(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday), [0-9]{2}-\(_month)-[0-9]{2} \(_clock) GMT$"
		parts: whole: "date that exists; its day of the week is not compared"
		yes: ["Sunday, 06-Nov-94 08:49:37 GMT"]
		no:  ["Sun, 06-Nov-94 08:49:37 GMT"]
	}
	date_asctime: {
		pattern: "^\(_day) \(_month) [ 0-9][0-9] \(_clock) [0-9]{4}$"
		parts: whole: "date that exists; its day of the week is not compared"
		yes: ["Sun Nov  6 08:49:37 1994"]
		no:  ["Sun Nov 6 08:49:37 1994"]
	}

	status_line:  {pattern: "^HTTP/1\\.1 [1-5][0-9]{2} \(_value)*$", basis: "RFC 9112 section 4", yes: ["HTTP/1.1 200 OK", "HTTP/1.1 200 "], no: ["HTTP/1.0 200 OK", "HTTP/1.1 200"]}
	version_text: {pattern: "^teos [!-~]+\\n$", yes: ["teos 1.0\n"], no: ["teos \n", "teos 1.0"]}
}
