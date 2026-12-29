// The file tree of the conformance scenarios. What a scenario expects of an entry (address, headers,
// properties) is computed here from its name, size and time.
package teos

import (
	"list"
	"net"
	"strings"
	"time"
)

#Fixture: {
	key!: =~"^[a-z0-9]+(_[a-z0-9]+)*$"
	// Key of the directory that holds it; "" for the working directory of the runner.
	in!:   string
	kind!: "directory" | "file" | "symlink" | "fifo" | "socket"
	// Name on disk: text, or hexadecimal bytes when it is not valid UTF-8.
	name?:     string
	name_hex?: =~"^([0-9a-f]{2})+$"
	// Octal permissions, set after the tree exists.
	mode: =~"^0[0-7]{3}$"
	if kind == "directory" {mode: *"0755" | string}
	if kind != "directory" {mode: *"0644" | string}

	// Modification time, set last, children before their directory.
	mtime:    *"2024-01-02T03:04:05.250Z" | string
	purpose!: string & !=""

	if kind == "file" {
		size!: int & >=0
		// pattern: the byte at offset n is n mod 251.
		// sparse: a hole that reads as zeros, with each marker written at its offset.
		// text: the bytes of text.
		content: *"pattern" | "sparse" | "text"
		if content == "sparse" {markers!: [...{offset!: int, text!: string}]}
		if content == "text" {text!: string}
	}
	if kind == "symlink" {target!: string}

	// Files that the runner adds to a directory: count files named entry- and a number from 0 with five
	// digits and .txt, one byte (offset 0 of pattern) long.
	numbered?: int

	// Whether a listing of its directory shows it.
	listed: *true | false

	// Computed: the canonical address (PF-16), and what a listing says about the entry.
	href?:     string
	modified?: #Match
	type?:     string
	properties?: [string]: _
}

_encoded: {for k, f in fixtures if f.name != _|_ {(k): strings.Replace(net.QueryEscape(f.name), "+", "%20", -1)}}

fixtures: [string]~(Key,F): #Fixture & {
	key: Key
	if F.name != _|_ if Key == "root" {href: "/"}
	if F.name != _|_ if F.in != "" if F.in != "outside" {
		href: fixtures[F.in].href + _encoded[Key] + [if F.kind == "directory" {"/"}, ""][0]
	}
	if F.kind == "file" || F.kind == "directory" {
		modified: *(time.FormatString("Mon, 02 Jan 2006 15:04:05", F.mtime) + " GMT") | #Match
	}
	if F.kind == "file" if F.name != _|_ {
		let Parts = strings.Split(F.name, ".")
		let Ext = strings.ToLower(Parts[len(Parts)-1])
		type: [if len(Parts) > 1 if mime.by_extension[Ext] != _|_ {mime.by_extension[Ext]}, mime.fallback][0]
		properties: {
			"{DAV:}displayname":      F.name
			"{DAV:}resourcetype":     ""
			"{DAV:}getcontentlength": "\(F.size)"
			"{DAV:}getlastmodified":  F.modified
			"{DAV:}getcontenttype":   F.type
			"{DAV:}getetag": pattern: _etag
		}
	}
	if F.kind == "directory" if F.name != _|_ {
		properties: {
			if Key != "root" {"{DAV:}displayname": F.name}
			"{DAV:}resourcetype": element: "{DAV:}collection"
			"{DAV:}getlastmodified": F.modified
		}
	}
}

fixtures: {
	root:      {in: "", kind: "directory", name: "root", listed: false, purpose: "the served directory"}
	root_link: {in: "", kind: "symlink", name: "root-link", target: "root", listed: false, purpose: "a root reached through a symbolic link"}
	outside:   {in: "", kind: "directory", name: "outside", listed: false, purpose: "beside the root"}
	secret:    {in: "outside", kind: "file", name: "secret.txt", content: "text", text: "teos-outside-the-root", size: len(text), listed: false, purpose: "content that no response may hold"}

	video: {in: "root", kind: "file", name: "video.mkv", size: 1048576, purpose: "the ordinary file"}
	big:   {in: "root", kind: "file", name: "big.mkv", size: 268435456, purpose: "larger than all socket buffers, for stalled and interrupted responses"}
	huge: {in:      "root"
		kind:    "file"
		name:    "huge.mkv"
		size:    5368709120
		content: "sparse"
		markers: [
			{offset: 2147483640, text: "teos-across-2GiB"},
			{offset: 4294967288, text: "teos-across-4GiB"},
			{offset: 5368709104, text: "teos-end-of-file"},
		]
		purpose: "offsets on both sides of 2^31 and 2^32"}
	empty:   {in: "root", kind: "file", name: "empty.mkv", size: 0, purpose: "a file without bytes"}
	epoch:   {in: "root", kind: "file", name: "epoch.txt", size: 10, mtime: "1970-01-01T00:00:00.000Z", purpose: "the earliest modification time"}
	future:  {in: "root", kind: "file", name: "future.txt", size: 10, mtime: "2100-01-01T00:00:00.000Z", modified: same_as_header: "Date", purpose: "a modification time later than now"}
	metrics: {in: "root", kind: "file", name: "metrics", size: 10, purpose: "a name another server might reserve; a name without a dot"}

	films:             {in: "root", kind: "directory", name: "films", purpose: "the ordinary directory"}
	subtitle:          {in: "films", kind: "file", name: "a.srt", size: 100, purpose: "a file beside a film"}
	hidden:            {in: "films", kind: "file", name: ".hidden.mkv", size: 100, purpose: "a leading dot"}
	dot_only:          {in: "films", kind: "file", name: ".mkv", size: 100, purpose: "the only dot is the first character"}
	dot_last:          {in: "films", kind: "file", name: "b.mkv.", size: 100, purpose: "a dot at the end: an empty extension"}
	partial:           {in: "films", kind: "file", name: "x.mkv.part", size: 100, purpose: "a name that marks an unfinished download"}
	upper:             {in: "films", kind: "file", name: "UPPER.MKV", size: 100, purpose: "letter case in the name and in the extension"}
	special:           {in: "films", kind: "file", name: "a b & (c) [d] %#?+'\"<>\\;=%41.mkv", size: 101, purpose: "characters that need encoding or escaping, and a name that holds a percent sequence"}
	spaces:            {in: "films", kind: "file", name: "  two spaces  ", size: 106, purpose: "spaces that belong to the name"}
	cyrillic:          {in: "films", kind: "file", name: "имя.mp4", size: 102, purpose: "a name outside ASCII"}
	composed:          {in: "films", kind: "file", name: "caf\u00e9.mkv", size: 103, purpose: "one Unicode spelling of a name"}
	decomposed:        {in: "films", kind: "file", name: "cafe\u0301.mkv", size: 104, purpose: "the other Unicode spelling of the same name"}
	markup:            {in: "films", kind: "file", name: "page.bin", content: "text", text: "<html></html>", size: len(text), purpose: "content that says another type than the name"}
	empty_directory:   {in: "films", kind: "directory", name: "empty", purpose: "a directory without entries"}
	series:            {in: "films", kind: "directory", name: "s", purpose: "sorts before s.txt by name, after it if the final slash were counted"}
	series_text:       {in: "films", kind: "file", name: "s.txt", size: 100, purpose: "see series"}
	episode:           {in: "series", kind: "file", name: "deep.mkv", size: 100, purpose: "a file two levels down"}
	special_directory: {in: "films", kind: "directory", name: "d (&)", purpose: "a directory whose address can be spelt in several ways"}
	special_child:     {in: "special_directory", kind: "file", name: "c(.mkv", size: 100, purpose: "a child below it"}
	bad_utf:           {in: "films", kind: "file", name_hex: "626164ff2e6d6b76", size: 100, listed: false, purpose: "a name that is not UTF-8"}
	control_character: {in: "films", kind: "file", name: "tab\tname.mkv", size: 100, listed: false, purpose: "a name with a control character"}
	noncharacter:      {in: "films", kind: "file", name: "non\uffffchar.mkv", size: 100, listed: false, purpose: "a name with U+FFFF, which XML cannot hold"}

	link_file:      {in: "root", kind: "symlink", name: "link-file.mkv", target: "video.mkv", listed: false, purpose: "a link to a file inside the root"}
	link_out:       {in: "root", kind: "symlink", name: "link-out.txt", target: "../outside/secret.txt", listed: false, purpose: "a link to a file outside the root"}
	link_directory: {in: "root", kind: "symlink", name: "link-directory", target: "films", listed: false, purpose: "a link to a directory inside the root"}
	link_outside:   {in: "root", kind: "symlink", name: "link-outside", target: "../outside", listed: false, purpose: "a link to a directory outside the root"}
	link_dangling:  {in: "root", kind: "symlink", name: "link-dangling", target: "nowhere", listed: false, purpose: "a link to nothing"}
	fifo:           {in: "root", kind: "fifo", name: "pipe", listed: false, purpose: "opening it could block"}
	socket:         {in: "root", kind: "socket", name: "socket", listed: false, purpose: "neither a file nor a directory"}

	locked_file:      {in: "root", kind: "file", name: "locked.mkv", size: 105, mode: "0000", purpose: "a file the server may not read"}
	locked_directory: {in: "root", kind: "directory", name: "locked", mode: "0000", purpose: "a directory the server may neither read nor search"}
	locked_child:     {in: "locked_directory", kind: "file", name: "inside.mkv", size: 100, purpose: "a file below it"}
	search_only:      {in: "root", kind: "directory", name: "search-only", mode: "0311", purpose: "a directory that may be searched but not read"}
	search_child:     {in: "search_only", kind: "file", name: "inside.mkv", size: 100, purpose: "a file below it"}
	names_only:       {in: "root", kind: "directory", name: "names-only", mode: "0444", purpose: "a directory that may be read but not searched, so that the metadata of its entries cannot be read"}
	names_child:      {in: "names_only", kind: "file", name: "inside.mkv", size: 100, listed: false, purpose: "a file below it"}

	types: {in: "root", kind: "directory", name: "types", purpose: "one file for each known extension"}
	for e, _ in mime.by_extension {
		"type_\(e)": {in: "types", kind: "file", name: "sample.\(e)", size: 1, purpose: "the extension \(e)"}
	}
	crowd:   {in: "root", kind: "directory", name: "crowd", numbered: limits.prompt_listing_entries.value, purpose: "the largest listing that has to be prompt"}
	scratch: {in: "root", kind: "directory", name: "scratch", purpose: "empty at first; scenarios that change files work here"}
}

// Every fixture is used by a scenario, by key or as an entry of a listing.
_in_scenarios:    {for _, s in scenarios for f in s.tree {(f): true}}
_unused_fixtures: [for k, f in fixtures if _in_scenarios[k] == _|_ if _in_scenarios[f.in] == _|_ {k}]
_unused_fixtures: []

// What a listing holds: the directory first, then its listed entries by the bytes of their names.
_entry: {for k, f in fixtures if f.properties != _|_ if f.href != _|_ {(k): {href: f.href, found: f.properties}}}
_listing: {
	for k, f in fixtures if f.kind == "directory" if f.href != _|_ {
		let Children = [for c, g in fixtures if g.in == k if g.listed {key: c, name: g.name}]
		(k): [_entry[k], for c in list.Sort(Children, {x: {}, y: {}, less: x.name < y.name}) {_entry[c.key]}]
	}
}
