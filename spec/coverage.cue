// Which case of which scenario proves which branch of a rule. The check tool derives the branches from the
// forms, fails when one is neither here nor under gaps, and writes them to each case as `branches`.
//
// RULE/row: a row of a table, a check of an order, an alternative of a grammar, or its otherwise.
// RULE/row/in and RULE/row/out: a row that compares with a setting, a limit or another input, at the last
// number for which the comparison holds and at the first for which it does not.
package teos

coverage: [or([for s, _ in scenarios {s}])]: [string]: string
coverage: {
	"SC-2": {
		"PR-15/arguments": "version, invalid environment"
		"PR-2/version":    "version, empty environment"
		"PR-2/other":      "arguments --help, 1"
	}
	"SC-3": {
		"PR-15/variables":   "TEOS_HEADER_TIMEOUT_SECONDS \"0\""
		"PR-15/root":        "root missing"
		"PR-5/required":     "root not set"
		"PR-5/malformed":    "root relative"
		"PR-5/below":        "TEOS_HEADER_TIMEOUT_SECONDS \"0\""
		"PR-5/below/in":     "TEOS_HEADER_TIMEOUT_SECONDS \"0\""
		"PR-5/above":        "TEOS_MAX_CONNECTIONS \"\(settings.TEOS_MAX_CONNECTIONS.max+1)\""
		"PR-5/above/in":     "TEOS_MAX_CONNECTIONS \"\(settings.TEOS_MAX_CONNECTIONS.max+1)\""
		"PR-7/no_directory": "root missing"
		"PR-7/unreadable":   "root may not be read"
		"PR-7/unsearchable": "root may not be searched"
	}
	"SC-4": {
		"PR-2/none":      "root only"
		"PR-5/foreign":   "names outside the family"
		"PR-5/ignored":   "names a container platform adds"
		"PR-5/undefined": "unknown name"
		"PR-5/default":   "root only"
		"PR-5/text":      "root only"
		"PR-5/good":      "every minimum"
		"PR-5/below/out": "every minimum"
		"PR-5/above/out": "every maximum"
		"PR-7/good":      "root only"
	}
	"SC-6": {
		"PR-8/ipv6_wildcard": "[::]:{port}"
		"PR-8/ipv4_wildcard": "0.0.0.0:{port}"
		"PR-8/one":           "127.0.0.1:{port}"
		"PR-15/listener":     "a port that is taken"
		"PR-10/not_free":     "a port that is taken"
	}
	"SC-7": "PR-10/free": "restart"
	"SC-9": {
		"HT-1/lines":   "malformed line before a wrong version"
		"HT-1/version": "HTTP/2.0"
		"HT-2/other":   "HTTP/1.2"
		"HT-4/broken":  "no version"
		"HT-4/valid":   "values that are allowed"
		"HT-36/early":  "no version"
		"HT-36/late":   "a TLS hello"
	}
	"SC-10": {
		"HT-1/head_size":        "too large and a wrong version"
		"HT-7/fits":             "exactly the limit"
		"HT-7/fits/in":          "exactly the limit"
		"HT-7/fits/out":         "one byte more"
		"HT-7/large":            "one byte more"
		"HT-7/long_target":      "a long target"
		"HT-7/long_target/in":   "a target one byte above its limit"
		"HT-7/long_target/out":  "a target of its limit"
		"HT-36/intact":          "exactly the limit"
		"HT-36/long_target":     "malformed method, a target one byte above its limit"
		"HT-36/long_target/in":  "malformed method, a target one byte above its limit"
		"HT-36/long_target/out": "malformed method, a target of its limit"
		"HT-36/large":           "malformed, one byte above the limit"
		"HT-36/large/in":        "malformed, one byte above the limit"
		"HT-36/large/out":       "malformed, of the limit"
	}
	"SC-11": {
		"HT-1/host":        "none"
		"HT-2/served":      "none in HTTP/1.0"
		"HT-8/several":     "two"
		"HT-8/missing":     "none"
		"HT-8/missing_1_0": "none in HTTP/1.0"
		"HT-8/invalid":     "invalid value a/b"
		"HT-8/valid":       "value other.test"
	}
	"SC-12": {
		"HT-1/framing":       "FOO, both headers"
		"HT-10/both":         "GET, both headers"
		"HT-10/length_twice": "GET, length twice"
		"HT-10/coding_twice": "GET, chunked twice"
		"HT-10/bad_length":   "GET, length with a sign"
		"HT-10/coding_1_0":   "chunked in HTTP/1.0"
		"HT-10/other_coding": "GET, gzip"
		"HT-10/chunked":      "chunked in upper case"
	}
	"SC-13": {
		"HT-1/body_transfer":      "one byte more, announced, /missing"
		"HT-10/length":            "exactly the limit"
		"HT-15/broken":            "a chunk size that is no number"
		"HT-15/large":             "one byte more, announced, /films/"
		"HT-15/large/in":          "one byte more, announced by a chunk"
		"HT-15/large/out":         "exactly the limit"
		"HT-15/framing_large":     "extensions and trailers together, one byte above it"
		"HT-15/framing_large/in":  "extensions and trailers together, one byte above it"
		"HT-15/framing_large/out": "extensions and trailers together, at the limit"
		"HT-15/fits":              "exactly the limit, chunked with extensions and a trailer"
	}
	"SC-14": {
		"HT-15/not_needed": "GET with broken chunks"
		"HT-18/unread":     "GET with a body that never comes"
		"CN-1/by_rule":     "GET with a body that never comes"
	}
	"SC-15": {
		"HT-18/needed":      "a late body without Expect"
		"HT-23/not_asked":   "a late body without Expect"
		"HT-23/old_version": "HTTP/1.0"
		"HT-23/not_needed":  "GET"
		"HT-23/arrived":     "a part of the body with the head"
		"HT-23/asked":       "PROPFIND"
	}
	"SC-16": {
		"HT-1/method":   "PUT"
		"HT-13/refused": "PUT"
	}
	"SC-17": {
		"HT-21/origin":    "/video.mkv?"
		"HT-21/absolute":  "http://any.test/video.mkv"
		"HT-21/otherwise": "refused *"
	}
	"SC-20": {
		"HT-1/target":         "/films/%C3"
		"PA-4/broken_percent": "/%zz"
		"PA-4/empty":          "//films/"
		"PA-4/dots":           "/.."
		"PA-4/not_utf8":       "/films/%C3"
		"PA-4/character":      "/films/%00"
	}
	"SC-21": {
		"PA-4/valid":           "special"
		"PA-7/missing":         "missing /films/missi"
		"PA-7/file_on_the_way": "missing /films/a.srt"
		"PA-7/found":           "subtitle"
	}
	"SC-22": "PA-7/file_with_slash": "/video.mkv/"
	"SC-23": {
		"PA-7/link":    "/link-file.mkv"
		"PA-7/special": "/pipe"
		"PF-18/name":   "not listed in films"
		"PF-18/kind":   "not listed in root"
	}
	"SC-25": {
		"PA-7/closed_way": "/locked/missing"
		"PA-7/on_the_way": "below a directory that may only be searched"
		"PA-7/unreadable": "locked_file"
		"PF-18/metadata":  "a directory whose entries have no metadata"
	}
	"SC-26": {
		"GE-7/none":     "the entity tag"
		"GE-7/metadata": "the entity tag"
		"GE-7/changed":  "the entity tag"
	}
	"SC-27": {
		"HT-13/served":   "/films/"
		"HT-21/server":   "*"
		"OP-1/directory": "/films/"
		"OP-1/file":      "/video.mkv"
		"OP-1/server":    "*"
	}
	"SC-28": {
		"HT-1/depth":    "absent"
		"PF-2/absent":   "absent"
		"PF-2/several":  "Depth: 1 and Depth: 1"
		"PF-2/zero":     "0"
		"PF-2/one":      "1"
		"PF-2/infinity": "infinity"
		"PF-2/other":    "Depth: 00"
	}
	"SC-29": "PF-18/listed": "films"
	"SC-31": {
		"HT-10/none":     "no body"
		"PF-4/empty":     "no body"
		"PF-4/one":       "allprop"
		"PF-4/deep/out":  "the deepest nesting"
		"PF-8/name":      "propname"
		"PF-8/all":       "allprop"
		"PF-8/named":     "named properties"
		"PF-8/unknown":   "only properties that do not exist"
		"PF-8/not_asked": "named properties"
	}
	"SC-32": {
		"HT-1/body_content":    "not XML"
		"PF-4/doctype":         "a document type"
		"PF-4/encoding":        "UTF-16, little endian"
		"PF-4/malformed":       "not XML"
		"PF-4/deep":            "nested one level too deep"
		"PF-4/deep/in":         "nested one level too deep"
		"PF-4/root":            "no namespace"
		"PF-4/include":         "include alone"
		"PF-4/includes":        "include twice"
		"PF-4/none_or_several": "nothing asked"
	}
	"SC-34": {
		"GE-1/directory": "GET /films/"
		"GE-1/file":      "video"
		"GE-10/absent":   "video"
	}
	"SC-36": {
		"HT-1/range":         "bytes=-0"
		"GE-8/first_last":    "bytes=5-9"
		"GE-8/first":         "bytes=0-"
		"GE-8/suffix":        "bytes=-500"
		"GE-8/otherwise":     "ignored bytes=a-b"
		"GE-10/several":      "two headers"
		"GE-10/ignored":      "ignored items=0-5"
		"GE-10/reversed":     "ignored bytes=6-5"
		"GE-10/reversed/in":  "ignored bytes=6-5"
		"GE-10/reversed/out": "bytes=0-0"
		"GE-10/empty_file":   "empty file, bytes=0-0"
		"GE-10/zero_suffix":  "bytes=-0"
		"GE-10/suffix":       "bytes=-500"
		"GE-10/past_end":     "bytes=\(fixtures.video.size)-"
		"GE-10/past_end/in":  "bytes=\(fixtures.video.size)-"
		"GE-10/past_end/out": "bytes=\(fixtures.video.size-1)-"
		"GE-10/to_end":       "bytes=0-"
		"GE-10/part":         "bytes=5-9"
		"GE-15/absent":       "bytes=0-0"
	}
	"SC-38": {
		"GE-10/not_applied": "another tag"
		"GE-15/several":     "the tag twice"
		"GE-15/equal":       "the date"
		"GE-15/different":   "another tag"
	}
	"SC-39": {
		"HT-1/resource":            "/missing with If-None-Match: *"
		"HT-1/is_file":             "/films/ with If-None-Match: *"
		"HT-1/conditions":          "If-Match: {!v.ETag} and Range: bytes=99999999-"
		"GE-16/imf":                "If-Modified-Since: \(_http_date.at)"
		"GE-16/rfc850":             "If-Modified-Since: Tuesday, 02-Jan-24 03:04:05 GMT"
		"GE-16/asctime":            "If-Modified-Since: Tue Jan  2 03:04:05 2024"
		"GE-16/otherwise":          "If-Modified-Since: yesterday"
		"GE-18/no_match":           "If-Match: {!v.ETag}"
		"GE-18/modified_since":     "If-Unmodified-Since: \(_http_date.before)"
		"GE-18/modified_since/in":  "If-Unmodified-Since: \(_http_date.before)"
		"GE-18/modified_since/out": "If-Unmodified-Since: \(_http_date.at)"
		"GE-18/match":              "If-None-Match: *"
		"GE-18/not_modified":       "If-Modified-Since: \(_http_date.at)"
		"GE-18/not_modified/in":    "If-Modified-Since: \(_http_date.at)"
		"GE-18/not_modified/out":   "If-Modified-Since: \(_http_date.before)"
		"GE-18/passed":             "If-Match: *"
	}
	"SC-40": {
		"GE-22/there":   "bytes are appended"
		"GE-22/missing": "the file becomes shorter"
		"LG-7/cut":      "the file becomes shorter"
	}
	"SC-41": {
		"HT-27/none":       "one after another"
		"CN-1/version_1_0": "HTTP/1.0 0"
		"CN-1/asked":       "Connection: close"
		"CN-1/open":        "one after another"
	}
	"SC-42": "CN-1/half_closed": "a client that closes its sending side"
	"SC-46": {
		"CN-14/below":     "three connections"
		"CN-14/below/in":  "three connections"
		"CN-14/below/out": "three connections"
		"CN-14/full":      "three connections"
		"LG-6/none":       "three connections"
	}
	"SC-48": {
		"CN-1/stopping": "SIGTERM"
		"CN-18/owes":    "SIGTERM"
		"CN-18/silent":  "SIGTERM"
	}
	"SC-50": {
		"LG-6/known":     "20 clients"
		"LG-7/completed": "20 clients"
		"LG-9/reads":     "20 clients"
	}
	"SC-51": "LG-9/lost": "closed log"
	"SC-55": "LG-9/slow": "pause and drain"
}

// Branches that no scenario proves, and why.
gaps: [string]: string & !=""
gaps: {
	"HT-18/read":       "Whether a server reads a body that it does not need is its choice; SC-14 takes both ways."
	"HT-27/before":     "The runner cannot make the host fail."
	"HT-27/after":      "The runner cannot make the host fail."
	"GE-22/unreadable": "The runner cannot make reading fail; the row missing proves the same way out."
}
