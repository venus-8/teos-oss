// Rules: paths and the file tree, PROPFIND, GET and HEAD.
package teos

rules: {
	"PA-1": {level: "MUST", observe: "wire", basis: "RFC 3986 sections 2.4 and 3.3", form: {
		kind: "formula"
		inputs: path: "path"
		outputs: {
			segments_raw: "path == \"/\" ? [] : split(drop_suffix(drop_prefix(path, \"/\"), \"/\"), \"/\")"
			"path.slash": "path != \"/\" && ends_with(path, \"/\")"
		}
		examples: [
			{given: path: "/", gives: {segments_raw: [], "path.slash": false}},
			{given: path: "/a/b.c", gives: {segments_raw: ["a", "b.c"], "path.slash": false}},
			{given: path: "/a%2Fb/", gives: {segments_raw: ["a%2Fb"], "path.slash": true}},
			{given: path: "//", gives: {segments_raw: [""], "path.slash": true}},
			{given: path: "/a//", gives: {segments_raw: ["a", ""], "path.slash": true}},
		]
	}, explain: "The path is split before it is decoded, so %2F is never a separator; / alone is the root."}
	"PA-4": {level: "MUST", observe: "wire", basis: "RFC 3986 section 2.1", form: {
		kind:  "table"
		each:  "segment"
		stops: true
		usual: {"segment.raw": "a", "segment.bytes": "a", "segment.utf8": true}
		rows: [
			{id: "broken_percent", when: "segment.raw": matches: "percent_broken", then: {status: 400, connection: "keep"}, examples: [{"segment.raw": "%zz"}, {"segment.raw": "a%"}, {"segment.raw": "%4"}]},
			{id: "empty", when: "segment.bytes": "", then: {status: 400, connection: "keep"}, examples: [{"segment.raw": "", "segment.bytes": ""}]},
			{id: "dots", when: "segment.bytes": matches: "dot_segment", then: {status: 400, connection: "keep"}, examples: [{"segment.bytes": "."}, {"segment.raw": "%2e%2E", "segment.bytes": ".."}]},
			{id: "not_utf8", when: "segment.utf8": false, then: {status: 400, connection: "keep"}, examples: [{"segment.raw": "%FF", "segment.bytes": "\u00ff", "segment.utf8": false}]},
			{id: "character", when: "segment.bytes": matches: "forbidden_character", then: {status: 400, connection: "keep"}, examples: [{"segment.raw": "a%2Fb", "segment.bytes": "a/b"}, {"segment.raw": "%00", "segment.bytes": "\u0000"}, {"segment.raw": "%EF%BF%BF", "segment.bytes": "\uffff"}]},
			{id: "valid", when: {}, then: goes_on: true, examples: [{}, {"segment.bytes": "..."}]},
		]
	}, explain: "Nothing is repaired: no doubled slash is merged and no dot segment resolved. The characters refused are the slash and those that cannot stand in XML."}
	"PA-6": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "requests", holds: compare: "bytes"}, explain: "Letter case counts, two Unicode spellings are two names, a backslash is an ordinary character."}
	"PA-7": {level: "MUST", observe: "wire", form: {
		kind:  "table"
		each:  "segment"
		stops: true
		usual: {"parent.searchable": true, "entry.kind": "file", "segment.last": true, "path.slash": false, "entry.readable": true}
		rows: [
			{id: "closed_way", when: "parent.searchable": false, then: {status: 403, connection: "keep"}, examples: [{"parent.searchable": false}, {"parent.searchable": false, "entry.kind": "missing"}]},
			{id: "missing", when: "entry.kind": "missing", then: {status: 404, connection: "keep"}, examples: [{"entry.kind": "missing"}]},
			{id: "link", when: "entry.kind": "link", then: {status: 404, connection: "keep"}, examples: [{"entry.kind": "link"}, {"entry.kind": "link", "segment.last": false}]},
			{id: "special", when: "entry.kind": "other", then: {status: 404, connection: "keep"}, examples: [{"entry.kind": "other"}]},
			{id: "file_on_the_way", when: {"entry.kind": "file", "segment.last": false}, then: {status: 404, connection: "keep"}, examples: [{"segment.last": false}]},
			{id: "file_with_slash", when: {"entry.kind": "file", "path.slash": true}, then: {status: 404, connection: "keep"}, examples: [{"path.slash": true}, {"path.slash": true, "entry.readable": false}]},
			{id: "on_the_way", when: "segment.last": false, then: goes_on: true, examples: [{"entry.kind": "directory", "segment.last": false}, {"entry.kind": "directory", "segment.last": false, "entry.readable": false}]},
			{id: "unreadable", when: "entry.readable": false, then: {status: 403, connection: "keep"}, examples: [{"entry.readable": false}, {"entry.kind": "directory", "entry.readable": false}]},
			{id: "found", when: {}, then: goes_on: true, examples: [{}, {"entry.kind": "directory"}, {"entry.kind": "directory", "path.slash": true}]},
		]
	}, explain: "One lookup per segment from the root at any length and depth, in the directory just found. No link is followed, because it could lead out."}
	"PA-15": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "requests", holds: observed: "after_arrival"}, explain: "Each lookup sees its own moment after arrival. Replacing a directory name cannot redirect the rest of the walk."}
}

rules: {
	"PF-2": {level: "MUST", observe: "wire", basis: "RFC 4918 sections 9.1 and 10.2", form: {
		kind:  "table"
		usual: {"depth.count": 1, "depth.value": "0"}
		rows: [
			{id: "absent", when: "depth.count": 0, then: {status: 403, shape: "depth_refused", connection: "keep"}, examples: [{"depth.count": 0}]},
			{id: "several", when: "depth.count": above: 1, then: {status: 400, connection: "keep"}, examples: [{"depth.count": 2}]},
			{id: "zero", when: "depth.value": matches: "depth_0", then: {goes_on: true, sets: lists: ["resource"]}, examples: [{}]},
			{id: "one", when: "depth.value": matches: "depth_1", then: {goes_on: true, sets: lists: ["resource", "children"]}, examples: [{"depth.value": "1"}]},
			{id: "infinity", when: "depth.value": matches: "depth_infinity", then: {status: 403, shape: "depth_refused", connection: "keep"}, examples: [{"depth.value": "Infinity"}]},
			{id: "other", when: {}, then: {status: 400, connection: "keep"}, examples: [{"depth.value": "00"}, {"depth.value": ""}, {"depth.value": "2"}]},
		]
	}, explain: "A request without Depth means infinity, and infinity is refused: its answer would grow with the whole tree."}
	"PF-3": {level: "MUST", observe: "wire", basis: "RFC 4918 sections 9.1.1 and 16", form: {
		kind: "shape"
		of:   "depth_refused"
		is:   {content_type: limits.listing_content_type.ref, document: _xml_document, element: "{DAV:}error", children: [{element: "{DAV:}propfind-finite-depth", children: []}]}
	}, explain: "The error body of PF-2."}
	"PF-4": {level: "MUST", observe: "wire", basis: "RFC 4918 sections 8.2, 9.1, 14.20 and 17", form: {
		kind:  "table"
		usual: {"body.bytes": 50, "xml.doctype": false, "xml.encoding": "utf-8", "xml.well_formed": true, "xml.levels": 2, "xml.root": "{DAV:}propfind", "xml.selectors": ["prop"], "xml.includes": 0}
		let Bad = {status: 400, connection: "keep"}
		rows: [
			{id: "empty", when: "body.bytes": 0, then: {goes_on: true, sets: asks: "allprop"}, examples: [{"body.bytes": 0}]},
			{id: "doctype", when: "xml.doctype": true, then: Bad, examples: [{"xml.doctype": true}]},
			{id: "encoding", when: "xml.encoding": "other", then: Bad, examples: [{"xml.encoding": "other"}]},
			{id: "malformed", when: "xml.well_formed": false, then: Bad, examples: [{"xml.well_formed": false}]},
			{id: "deep", when: "xml.levels": above: limits.xml_depth.ref, then: Bad, examples: [{"xml.levels": limits.xml_depth.value + 1}]},
			{id: "root", when: "xml.root": fails: "propfind_root", then: Bad, examples: [{"xml.root": "{}propfind"}]},
			{id: "include", when: {"xml.selectors": not: ["allprop"], "xml.includes": above: 0}, then: Bad, examples: [{"xml.includes": 1}]},
			{id: "includes", when: "xml.includes": above: 1, then: Bad, examples: [{"xml.selectors": ["allprop"], "xml.includes": 2}]},
			{id: "one", when: "xml.selectors": in: [["prop"], ["allprop"], ["propname"]], then: {goes_on: true, sets: asks: input: "xml.selectors"}, examples: [{"xml.levels": limits.xml_depth.value}, {"xml.selectors": ["allprop"], "xml.includes": 1}, {"xml.selectors": ["propname"]}]},
			{id: "none_or_several", when: {}, then: Bad, examples: [{"xml.selectors": []}, {"xml.selectors": ["prop", "allprop"]}, {"xml.selectors": ["prop", "prop"]}]},
		]
	}, explain: "An empty body asks for the same as allprop. Without document types there is nothing to expand and nothing to fetch."}
	"PF-6": {level: "MUST", observe: "wire", basis: "RFC 4918 sections 8.2 and 17", form: {
		kind: "shape"
		of:   "propfind_document"
		is: {
			names_compared_by: ["namespace", "local name"]
			read: {
				"{DAV:}propfind": children: ["{DAV:}prop", "{DAV:}allprop", "{DAV:}propname", "{DAV:}include"]
				"{DAV:}prop":    {children: "any", each_child_is: "the name of a property"}
				"{DAV:}include": {children: "any", each_child_is: "the name of a property"}
				"{DAV:}allprop": children:          []
				"{DAV:}propname": children:         []
				"the name of a property": children: []
			}
			order_of_children_counts: false
			ignored:                  ["children not in the list of their parent, with all they hold", "attributes", "text", "comments", "processing instructions"]
		}
	}, explain: "What is ignored has to be well-formed all the same."}
	"PF-8": {level: "MUST", observe: "wire", basis: "RFC 4918 sections 9.1 and 14.22", form: {
		kind:  "table"
		each:  "property"
		stops: false
		usual: {asks: "prop", "property.exists": true, "property.asked": true}
		rows: [
			{id: "name", when: {asks: "propname", "property.exists": true}, then: sets: propstat: "200_empty", examples: [{asks: "propname", "property.asked": false}]},
			{id: "all", when: {asks: "allprop", "property.exists": true}, then: sets: propstat: "200_with_value", examples: [{asks: "allprop", "property.asked": false}, {asks: "allprop"}]},
			{id: "named", when: {asks: "prop", "property.exists": true, "property.asked": true}, then: sets: propstat: "200_with_value", examples: [{}]},
			{id: "unknown", when: {asks: in: ["prop", "allprop"], "property.exists": false, "property.asked": true}, then: sets: propstat: "404_empty", examples: [{"property.exists": false}, {asks: "allprop", "property.exists": false}]},
			{id: "not_asked", when: {}, then: sets: propstat: "absent", examples: [{"property.asked": false}, {asks: "propname", "property.exists": false, "property.asked": false}]},
		]
	}, explain: "Decided for every resource and property; how the elements are put together is in PF-12."}
	"PF-12": {level: "MUST", observe: "wire", basis: "RFC 4918 sections 13 and 14", form: {
		kind: "shape"
		of:   "listings"
		is: {
			content_type: limits.listing_content_type.ref
			document:     _xml_document
			element:      "{DAV:}multistatus"
			children: [{
				element:      "{DAV:}response"
				one_for_each: {rule: "PF-2", output: "lists"}
				order:        ["resource", {children_by: "PF-15"}]
				children: [
					{element: "{DAV:}href", text: {rule: "PF-16", output: "href"}},
					{element: "{DAV:}propstat", when_any: [{"properties.at_200": above: 0}, {"properties.at_404": 0}], children: [
						{element: "{DAV:}prop", children: [{element: "the name of the property", one_for_each: {rule: "PF-8", output: "propstat", is: ["200_with_value", "200_empty"]}, content: {"200_with_value": rule: "PF-13", "200_empty": "empty"}}]},
						{element: "{DAV:}status", text: "HTTP/1.1 200 OK"},
					]},
					{element: "{DAV:}propstat", when_any: [{"properties.at_404": above: 0}], children: [
						{element: "{DAV:}prop", children: [{element: "the name of the property", one_for_each: {rule: "PF-8", output: "propstat", is: ["404_empty"]}, content: "404_empty": "empty"}]},
						{element: "{DAV:}status", text: "HTTP/1.1 404 Not Found"},
					]},
				]
			}]
			nothing_else: true
			free:         ["prefixes", "white space between elements", "the order of the two propstat", "the order of the properties in a prop"]
		}
	}, explain: "The document of a 207."}
	"PF-13": {level: "MUST", observe: "wire", basis: "RFC 4918 section 15", form: {
		kind: "shape"
		of:   "listings"
		is: properties: {
			"{DAV:}displayname":      {of: ["file", "directory"], of_the_root: false, value: input: "file.name"}
			"{DAV:}resourcetype":     {of: ["file", "directory"], value: {file: "empty", directory: children: [{element: "{DAV:}collection", children: []}]}}
			"{DAV:}getlastmodified":  {of: ["file", "directory"], value: {rule: "GE-4", output: "last_modified", grammar: "date_imf"}}
			"{DAV:}getcontentlength": {of: ["file"], value: expr: "text(size)"}
			"{DAV:}getcontenttype":   {of: ["file"], value: {rule: "GE-5", output: "content_type"}}
			"{DAV:}getetag":          {of: ["file"], value: {header: "ETag", grammar: "own_entity_tag"}}
		}
	}, explain: "A resource has these properties and no other, readable or not. No white space is added around a value, and spaces at the ends of a name belong to it."}
	"PF-14": {level: "MUST", observe: "wire", basis: "RFC 4918 section 15", form: {
		kind: "invariant"
		over: "listings"
		holds: equal: {"{DAV:}getcontentlength": "Content-Length", "{DAV:}getlastmodified": "Last-Modified", "{DAV:}getcontenttype": "Content-Type", "{DAV:}getetag": "ETag"}
	}, explain: "What a listing says of a file is what HEAD says."}
	"PF-15": {level: "MUST", observe: "wire", form: {
		kind: "formula"
		inputs: names:           "children.names"
		outputs: children_order: "sort_bytes(names)"
		examples: [{given: names: ["s.txt", "s", "B", "a"], gives: children_order: ["B", "a", "s", "s.txt"]}]
	}, explain: "The slash that ends the address of a directory does not count."}
	"PF-16": {level: "MUST", observe: "wire", basis: "RFC 3986 section 2.3", form: {
		kind:   "formula"
		inputs: {names: "resource.names", directory: "resource.directory"}
		outputs: href: "\"/\" + join(percent_encode_each(names, \"[A-Za-z0-9._~-]\"), \"/\") + (directory && count(names) > 0 ? \"/\" : \"\")"
		examples: [
			{given: {names: [], directory: true}, gives: href: "/"},
			{given: {names: ["films"], directory: true}, gives: href: "/films/"},
			{given: {names: ["films", "a b&c%41.mkv"], directory: false}, gives: href: "/films/a%20b%26c%2541.mkv"},
			for f in ["cyrillic", "special", "special_child", "series", "decomposed"] {
				{given: {names: [if fixtures[f].in != "root" for n in [if fixtures[f].in == "special_directory" {"films"}, fixtures[fixtures[f].in].name] {n}, fixtures[f].name], directory: fixtures[f].kind == "directory"}, gives: href: fixtures[f].href}
			},
		]
	}, explain: "One resource has one address, however the request spelt it."}
	"PF-17": {level: "MUST", observe: "wire", basis: "RFC 4918 section 8.3", form: {kind: "invariant", over: "listings", holds: leads_back: limits.target_bytes.ref}, explain: "What a listing names can be requested by that name."}
	"PF-18": {level: "MUST", observe: "wire", form: {
		kind:  "table"
		each:  "child"
		stops: false
		usual: {"entry.name_served": true, "entry.kind": "file", "entry.metadata": true, "entry.readable": true}
		rows: [
			{id: "name", when: "entry.name_served": false, then: sets: entry: "left_out", examples: [{"entry.name_served": false}]},
			{id: "metadata", when: "entry.metadata": false, then: sets: entry: "left_out", examples: [{"entry.metadata": false}]},
			{id: "kind", when: "entry.kind": in: ["link", "other", "missing"], then: sets: entry: "left_out", examples: [{"entry.kind": "link"}, {"entry.kind": "other"}, {"entry.kind": "missing"}]},
			{id: "listed", when: {}, then: sets: entry: "listed", examples: [{}, {"entry.kind": "directory"}, {"entry.readable": false}]},
		]
	}, explain: "Each entry is observed at one moment after the request has arrived; one that is there unchanged all the time is listed exactly once. Names with a leading dot and unfinished downloads are ordinary entries."}
}

_xml_document: "well-formed XML 1.0 with namespaces in UTF-8"

rules: {
	"GE-1": {level: "MUST", observe: "wire", form: {
		kind: "table"
		rows: [
			{id: "directory", when: "resource.kind": "directory", then: {status: 405, shape: "directory_refused", connection: "keep"}, examples: [{"resource.kind": "directory"}]},
			{id: "file", when: {}, then: goes_on: true, examples: [{"resource.kind": "file"}]},
		]
	}, explain: "For GET and HEAD."}
	"GE-2": {level: "MUST", observe: "wire", basis: "RFC 9110 sections 9.3.1 and 15.3.7", form: {
		kind: "invariant"
		over: "file_responses"
		holds: required_headers: {
			"Content-Type":  {rule: "GE-5", output: "content_type"}
			"Accept-Ranges": "bytes"
		}
	}, explain: "Status, body, Content-Length and Content-Range are in GE-10."}
	"GE-3": {level: "MUST", observe: "wire", basis: "RFC 9110 sections 9.3.2 and 14.2", form: {
		kind:  "invariant"
		over:  "head_responses"
		holds: {same_as_get_without: ["Range", "If-Range"], body_bytes: 0}
	}, explain: "Content-Length is that of the GET."}
	"GE-4": {level: "MUST", observe: "wire", basis: "RFC 9110 section 8.8.2.1", form: {
		kind:   "formula"
		inputs: {modified: "modified", now: "now"}
		outputs: last_modified: "max(0, min(floor(modified), now))"
		examples: [
			{given: {modified: 1704164645.25, now: 1800000000}, gives: last_modified: 1704164645},
			{given: {modified: 1704164645.999, now: 1800000000}, gives: last_modified: 1704164645},
			{given: {modified: -1.5, now: 1800000000}, gives: last_modified: 0},
			{given: {modified: 0, now: 1800000000}, gives: last_modified: 0},
			{given: {modified: 4102444800, now: 1800000000}, gives: last_modified: 1800000000},
			{given: {modified: 1800000000, now: 1800000000}, gives: last_modified: 1800000000},
		]
	}, explain: "The fraction is cut off; the time is neither before 1970 nor after the Date of the response."}
	"GE-5": {level: "MUST", observe: "wire", form: {
		kind: "formula"
		inputs: name:          "file.name"
		outputs: content_type: "mime(lower(part(name, \"extension\", \"extension\")))"
		examples: [
			{given: name: "a.b.MKV", gives: content_type: mime.by_extension.mkv},
			{given: name: ".mkv", gives: content_type: mime.by_extension.mkv},
			{given: name: "a.mkv.", gives: content_type: mime.fallback},
			{given: name: "mkv", gives: content_type: mime.fallback},
			{given: name: "a.part", gives: content_type: mime.fallback},
		]
	}, explain: "Neither the content of the file nor a table of the host has a say."}
	"GE-6": {level: "MUST", observe: "wire", basis: "RFC 9110 section 8.8.3", form: {
		kind: "invariant"
		over: "validated_responses"
		holds: {
			required_headers: {
				"Last-Modified": {rule: "GE-4", output: "last_modified", grammar: "date_imf"}
				ETag: grammar: "own_entity_tag"
			}
			max_etag_bytes: limits.etag_bytes.ref
		}
	}, explain: "A 304 carries the same two as the 200 would. The tag is a strong one of free composition, short enough so that a client can send it back."}
	"GE-7": {level: "MUST", observe: "wire", basis: "RFC 9110 section 8.8.1", form: {
		kind: "table"
		rows: [
			{id: "none", when: "file.change": "none", then: sets: etag: "same", examples: [{"file.change": "none"}]},
			{id: "metadata", when: "file.change": "metadata", then: sets: etag: "either", examples: [{"file.change": "metadata"}]},
			{id: "changed", when: {}, then: sets: etag: "differs", examples: [{"file.change": "content"}, {"file.change": "other_file"}]},
		]
	}, explain: "Also when size and modification time are set back. The status change time of Linux moves with every change and cannot be set back, so no content has to be read; two changes within one time step of the file system may give one tag."}
	"GE-8": {level: "MUST", observe: "wire", basis: "RFC 9110 sections 14.1.2 and 14.2", form: {
		kind:  "grammar"
		input: "range.value"
		alternatives: [
			{id: "first_last", grammar: "range_first_last", then: {goes_on: true, sets: {"range.form": "first_last", a: part: "a", b: part: "b"}}},
			{id: "first", grammar: "range_first", then: {goes_on: true, sets: {"range.form": "first", a: part: "a"}}},
			{id: "suffix", grammar: "range_suffix", then: {goes_on: true, sets: {"range.form": "suffix", n: part: "n"}}},
		]
		otherwise: {goes_on: true, sets: "range.form": "ignored"}
	}, explain: "One range of bytes; anything else is ignored."}
	"GE-10": {level: "MUST", observe: "wire", basis: "RFC 9110 sections 14.2, 14.4, 15.3.7 and 15.5.17", form: {
		kind:  "table"
		usual: {"range.count": 1, "range.applies": true, "range.form": "first_last", a: 2, b: 5, n: 3, size: 10}
		let Whole = {status: 200, shape: "file", sets: {first: 0, last: expr: "size - 1", content_length: expr: "text(size)"}}
		let None = {status: 416, shape: "range_refused", sets: content_range: expr: "\"bytes */\" + text(size)"}
		let Part = {status: 206, shape: "range", sets: {content_length: expr: "text(last - first + 1)", content_range: expr: "\"bytes \" + text(first) + \"-\" + text(last) + \"/\" + text(size)", ...}}
		rows: [
			{id: "absent", when: "range.count": 0, then: Whole, examples: [{"range.count": 0}]},
			{id: "several", when: "range.count": above: 1, then: Whole, examples: [{"range.count": 2}]},
			{id: "not_applied", when: "range.applies": false, then: Whole, examples: [{"range.applies": false}, {"range.applies": false, a: 99}]},
			{id: "ignored", when: "range.form": "ignored", then: Whole, examples: [{"range.form": "ignored"}, {"range.form": "ignored", size: 0}]},
			{id: "reversed", when: {"range.form": "first_last", a: above: input: "b"}, then: Whole, examples: [{a: 6}, {a: 12, b: 11}, {a: 6, size: 0}]},
			{id: "empty_file", when: size: 0, then: None, examples: [{size: 0, a: 0, b: 0}, {size: 0, "range.form": "suffix"}]},
			{id: "zero_suffix", when: {"range.form": "suffix", n: 0}, then: None, examples: [{"range.form": "suffix", n: 0}]},
			{id: "suffix", when: "range.form": "suffix", then: Part & {sets: {first: expr: "max(0, size - n)", last: expr: "size - 1"}}, examples: [{"range.form": "suffix"}, {"range.form": "suffix", n: 1}, {"range.form": "suffix", n: 10}, {"range.form": "suffix", n: 11}]},
			{id: "past_end", when: a: at_least: input: "size", then: None, examples: [{a: 10, b: 10}, {"range.form": "first", a: 10}]},
			{id: "to_end", when: "range.form": "first", then: Part & {sets: {first: expr: "a", last: expr: "size - 1"}}, examples: [{"range.form": "first"}, {"range.form": "first", a: 0}, {"range.form": "first", a: 9}]},
			{id: "part", when: {}, then: Part & {sets: {first: expr: "a", last: expr: "min(b, size - 1)"}}, examples: [{}, {a: 5}, {b: 9}, {b: 10}, {a: 9, b: 9}, {a: 0, b: 9}]},
		]
	}, explain: "For GET; HEAD takes the row absent (GE-3). The body is the bytes from first to last. A range that covers the whole file is 206 too."}
	"GE-14": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "file_responses", holds: {arithmetic: "exact", largest: "9223372036854775807"}}, explain: "On both sides of 2^31 and 2^32."}
	"GE-15": {level: "MUST", observe: "wire", basis: "RFC 9110 section 13.1.5", form: {
		kind:  "table"
		usual: {"if_range.count": 1, "if_range.equals": "etag"}
		rows: [
			{id: "absent", when: "if_range.count": 0, then: sets: range: "applies", examples: [{"if_range.count": 0}]},
			{id: "several", when: "if_range.count": above: 1, then: sets: range: "ignored", examples: [{"if_range.count": 2}]},
			{id: "equal", when: "if_range.equals": in: ["etag", "last_modified"], then: sets: range: "applies", examples: [{}, {"if_range.equals": "last_modified"}]},
			{id: "different", when: {}, then: sets: range: "ignored", examples: [{"if_range.equals": "neither"}]},
		]
	}, explain: "A weak tag is never equal, because the ETag of the file is strong."}
	"GE-16": {level: "MUST", observe: "wire", basis: "RFC 9110 sections 5.6.7, 13.1.3 and 13.1.4", form: {
		kind:  "grammar"
		input: "date.value"
		alternatives: [
			{id: "imf", grammar: "date_imf", when: "date.count": 1, then: {goes_on: true, sets: date: time_of: "date_imf"}},
			{id: "rfc850", grammar: "date_rfc850", when: "date.count": 1, then: {goes_on: true, sets: date: {time_of: "date_rfc850", years_after_now_at_most: 50}}},
			{id: "asctime", grammar: "date_asctime", when: "date.count": 1, then: {goes_on: true, sets: date: time_of: "date_asctime"}},
		]
		otherwise: {goes_on: true, sets: date: "ignored"}
	}, explain: "For If-Modified-Since and If-Unmodified-Since. Whether the day of the week fits is not looked at."}
	"GE-17": {level: "MUST", observe: "wire", basis: "RFC 9110 sections 5.6.1, 8.8.3.2 and 13.1", form: {
		kind: "formula"
		inputs: list:  "list.text"
		outputs: tags: "list == \"*\" ? \"*\" : while_matches(list_members(list), \"entity_tag\")"
		examples: [
			{given: list: "*", gives: tags: "*"},
			{given: list: ",\"a,b\" ,, W/\"c\",", gives: tags: ["\"a,b\"", "W/\"c\""]},
			{given: list: "\"a\", junk, \"b\"", gives: tags: ["\"a\""]},
			{given: list: "*, \"a\"", gives: tags: []},
			{given: list: "", gives: tags: []},
		]
	}, explain: "What the list says up to its first malformed member."}
	"GE-26": {level: "MUST", observe: "wire", basis: "RFC 9110 sections 8.8.3.2, 13.1.1 and 13.1.2", form: {
		kind:   "formula"
		inputs: {tags: "list.tags", etag: "file.etag"}
		outputs: {
			if_match:      "tags == \"*\" || strong_member(tags, etag)"
			if_none_match: "tags == \"*\" || weak_member(tags, etag)"
		}
		examples: [
			{given: {tags: "*", etag: "\"a\""}, gives: {if_match: true, if_none_match: true}},
			{given: {tags: ["\"b\"", "\"a\""], etag: "\"a\""}, gives: {if_match: true, if_none_match: true}},
			{given: {tags: ["W/\"a\""], etag: "\"a\""}, gives: {if_match: false, if_none_match: true}},
			{given: {tags: ["\"b\""], etag: "\"a\""}, gives: {if_match: false, if_none_match: false}},
			{given: {tags: [], etag: "\"a\""}, gives: {if_match: false, if_none_match: false}},
		]
	}, explain: "Of a header that is there; without the header the input is absent."}
	"GE-18": {level: "MUST", observe: "wire", basis: "RFC 9110 sections 13.1, 13.2.2 and 15.4.5", form: {
		kind:  "table"
		usual: {if_match: "absent", if_none_match: "absent", "if_unmodified_since.counts": false, if_unmodified_since: 0, "if_modified_since.counts": false, if_modified_since: 0, last_modified: 100}
		let Failed = {status: 412, shape: "precondition_failed", connection: "keep"}
		let Same = {status: 304, shape: "not_modified", connection: "keep"}
		rows: [
			{id: "no_match", when: if_match: "false", then: Failed, examples: [{if_match: "false"}, {if_match: "false", if_none_match: "true"}]},
			{id: "modified_since", when: {if_match: "absent", "if_unmodified_since.counts": true, last_modified: above: input: "if_unmodified_since"}, then: Failed, examples: [{"if_unmodified_since.counts": true, if_unmodified_since: 99}, {"if_unmodified_since.counts": true, if_unmodified_since: -1}]},
			{id: "match", when: if_none_match: "true", then: Same, examples: [{if_none_match: "true"}, {if_none_match: "true", if_match: "true", "if_unmodified_since.counts": true}]},
			{id: "not_modified", when: {if_none_match: "absent", "if_modified_since.counts": true, last_modified: at_most: input: "if_modified_since"}, then: Same, examples: [{"if_modified_since.counts": true, if_modified_since: 100}, {"if_modified_since.counts": true, if_modified_since: 101}]},
			{id: "passed", when: {}, then: goes_on: true, examples: [{}, {"if_unmodified_since.counts": true, if_unmodified_since: 100}, {"if_modified_since.counts": true, if_modified_since: 99}, {"if_modified_since.counts": true, if_modified_since: -1}, {if_match: "true", "if_unmodified_since.counts": true}, {if_none_match: "false", "if_modified_since.counts": true, if_modified_since: 100}]},
		]
	}, explain: "For GET and HEAD, before the range. A date counts only when the tag condition of its kind is absent."}
	"GE-22": {level: "MUST", observe: "wire", form: {
		kind:  "table"
		each:  "body_byte"
		stops: true
		rows: [
			{id: "there", when: "byte.at_read": in: ["original", "changed"], then: {goes_on: true, sets: sends: "the byte as read"}, examples: [{"byte.at_read": "original"}, {"byte.at_read": "changed"}]},
			{id: "missing", when: "byte.at_read": "missing", then: cut: "file_shrunk", examples: [{"byte.at_read": "missing"}]},
			{id: "unreadable", when: {}, then: cut: "read_error", examples: [{"byte.at_read": "unreadable"}]},
		]
	}, explain: "The file that was opened for the response is read on, whatever happens to its name. Nothing is sent in place of a byte that cannot be read."}
	"GE-25": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "file_responses", holds: buffered_bytes: limits.buffered_bytes.ref}, explain: "A film is not read into memory, and a client that stops reading stops the server."}
	"GE-24": {level: "MUST", observe: "wire", form: {kind: "invariant", over: "file_responses", holds: content: "one_state"}, explain: "The headers of a response describe the file whose bytes it sends; later changes of its bytes are the matter of GE-22."}
}
