// The form of a rule. What binds is `form`, which is data; `explain` is for a reader and binds nothing.
// The rules are in rules_*.cue, the names that forms use in vocabulary.cue, the patterns in grammars.cue.
package teos

import "strings"

areas: [string]: string
areas: {
	PR: "Process and settings"
	HT: "HTTP layer"
	PA: "Paths and the file tree"
	OP: "OPTIONS"
	PF: "PROPFIND"
	GE: "GET and HEAD"
	CN: "Connections and shutdown"
	LG: "Logging"
}

#Status: 100 | 200 | 206 | 207 | 304 | 400 | 403 | 404 | 405 | 408 | 412 | 413 | 414 | 416 | 431 | 500 | 503 | 505
#RuleId: or([for id, _ in rules {id}])
#Method: "OPTIONS" | "GET" | "HEAD" | "PROPFIND"

#Rule: {
	id!:   =~"^[A-Z]{2}-[1-9][0-9]*$"
	area!: or([for a, _ in areas {a}])
	// The id names its area.
	id: =~"^\(area)-"

	// How binding the form is.
	level!: "MUST" | "SHOULD" | "MAY"
	// How it is seen from outside the process.
	observe!: "wire" | "log" | "process" | "time"
	form!:    #Table | #Order | #Grammar | #Formula | #Structure | #Invariant | #Timing | #Judged
	// The text of a standard that the rule applies.
	basis?: string
	// Not normative.
	explain!: string & !=""
}

rules: [string]~(Id,_): #Rule & {id: Id, area: strings.Split(Id, "-")[0]}

// A number: typed when it is part of the matter itself (a zero, a count of one), by reference when it is a
// setting or a limit, or another input.
#Number:     int | #LimitRef | #SettingRef | {input!: #Input}
#LimitRef:   {limit!: or([for n, _ in limits {n}]), value!: int | string}
#SettingRef: {setting!: or([for n, _ in settings {n}])}

#Input: or([for n, _ in vocabulary.inputs {n}])

// A condition on one input. A plain value: the input equals it.
#Condition: string | int | bool | [...string] |
	{in!: [...]} |
	{not!: _} |
	{above!: #Number} | {at_most!: #Number} | {below!: #Number} | {at_least!: #Number} |
	{
		// The whole text matches the grammar; or it does not.
		matches!: #GrammarName
	} | {fails!: #GrammarName} |
	{
		// A member of the list matches the grammar.
		has!: #GrammarName
	}

#Conditions: [#Input]: #Condition

// An outcome. What is not named is not decided here.
#Then: {
	// The request goes on to the next check, or the row leaves the matter as it is.
	goes_on?: true
	// The answer: a status with the shape of responses.cue, or any of several.
	status?:     #Status
	shape?:      or([for n, _ in shapes {n}])
	status_any?: [...#Status]
	// Of the connection after the answer.
	connection?: "keep" | "close"
	// The response begun is ended by closing the connection.
	cut?: or(log.request.fields.cut_reason.enum)
	// The process.
	process?: "listens" | "startup failure" | "prints its version"
	// Names of vocabulary.outputs, with a value, an expression, or a number by reference.
	sets?: [or([for n, _ in vocabulary.outputs {n}])]: #Value
}

// A value: a literal; the value of an input; an expression over inputs (see #Formula); a named part of the
// input that a grammar matched, with what stands for a part that is not there; the output of another rule,
// written by a grammar when one is named; any of several.
#Value: null | string | bool | int | [...] | #LimitRef |
	{input!: #Input} |
	{expr!: string} |
	{part!: string, default?: string} |
	{rule!: #RuleId, output!: string, grammar?: #GrammarName} |
	{any_of!: [...]} |
	{time_of!: #GrammarName, years_after_now_at_most?: int} |
	{[or(["method", "target", "outcome", "body_bytes", "cut_reason"])]: _}

// The rows are tried from the first; the first whose conditions all hold decides. A row without conditions
// holds always. The examples of a row give the inputs that differ from `usual`, and lead to this row.
#Table: {
	kind!: "table"
	// Tried once, or for each of these in order.
	each?: or([for n, _ in vocabulary.items {n}])
	// With each. true: the first of them for which a row does not give goes_on decides the whole matter.
	// false: every one of them gets an outcome of its own.
	stops?: bool
	if each != _|_ {stops!: bool}

	// The events at which it is tried, when the inputs alone do not say it.
	tried?: [_, ...] & [...#Event]
	// Where a row gives something else than goes_on, it holds in place of what these rules say of the matter.
	overrides?: [_, ...] & [...#RuleId]
	usual:      #Given
	rows!:      [_, _, ...] & [...#Row]
}
#Row: {
	id!:       =~"^[a-z0-9]+(_[a-z0-9]+)*$"
	when!:     #Conditions
	then!:     #Then
	examples!: [_, ...] & [...#Given]
}
#Given: [#Input]: _

// The order in which the checks of other rules are made. The first that refuses decides.
#Order: {
	kind!: "order"
	checks!: [_, ...] & [...{
		id!:     =~"^[a-z0-9]+(_[a-z0-9]+)*$"
		rules!:  [_, ...] & [...#RuleId]
		methods: *["any"] | [...#Method]
		// The statuses with which it refuses a request, or the outcomes with which it ends a start.
		refuses?: [_, ...] & [...#Status]
		ends?:    [_, ...] & [...("startup failure" | "prints its version")]
		// What becomes of the connection after the refusal. "keep" yields to HT-18, an unread body.
		connection?: "close" | "keep"
	}]
	// The answer when no check refuses, by method: the rule that gives it, its row when that is fixed, or the
	// answer itself.
	passed!: [#Method | "the start"]: {rule!: #RuleId, row?: string} | #Then
}

// The syntax of one input. The first alternative whose grammar and conditions hold decides.
#Grammar: {
	kind!:  "grammar"
	input!: #Input
	alternatives!: [_, ...] & [...{
		id!:      =~"^[a-z0-9]+(_[a-z0-9]+)*$"
		grammar!: #GrammarName
		when:     #Conditions
		then!:    #Then
	}]
	otherwise!: #Then
}

// Outputs computed from inputs. The expressions are in the common subset of CEL and JavaScript, with the
// functions of vocabulary.functions; numbers are exact at any size.
#Formula: {
	kind!: "formula"
	// The short name that the expressions use for each input.
	inputs!: [string]:                                    #Input
	outputs!: [or([for n, _ in vocabulary.outputs {n}])]: string
	examples!: [_, ...] & [...{given!: [string]: _, gives!: [string]: _}]
}

// The structure of an output.
#Structure: {
	kind!: "shape"
	of!:   or([for n, _ in vocabulary.sets {n}])
	// Its keys are in vocabulary.structure.
	is!: {...}
}

// What holds for every member of a set.
#Invariant: {
	kind!:   "invariant"
	over!:   or([for n, _ in vocabulary.sets {n}])
	except?: [...#RuleId]
	holds!: [or([for n, _ in vocabulary.properties {n}])]: _
}

// after: when `unless` has not happened for this time, counted from the latest of `from`, the action
// follows, by CN-12. within: the action has happened when this time is over. until: it goes on to that event.
#Timing: {
	kind!: "timing"
	from!: [_, ...] & [...#Event]
	{after!: #LimitRef | #SettingRef} | {within!: #LimitRef | #SettingRef}
	unless?: #Event
	until?:  #Event
	when?:   #Conditions
	// While it applies, it holds in place of what these rules say.
	overrides?: [_, ...] & [...#RuleId]
	then!:      [_, ...] & [...or([for n, _ in vocabulary.actions {n}])]
}
#Event: or([for n, _ in vocabulary.events {n}])

// What only a person can judge.
#Judged: {
	kind!:        "judged"
	text!:        string & !=""
	reason!:      string & !=""
	verified_by!: string & !=""
}
