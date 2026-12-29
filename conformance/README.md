# Conformance runner

Runs the scenarios of `../spec/gen/spec.json` against a server; step meaning is `../spec/runner.cue`. Bun, no packages, Linux (libc through `bun:ffi`). Not as root.

    bun conformance/run.ts --server '<command>' [--only SC-9,SC-36] [--case <name>] [--slow] [--jobs N] [--seed N] [--json <file>]

The command is split into words (quotes group), no shell. The server gets exactly the environment of the step. Exit 0 requires at least one pass, no failure or runner error and no inconclusive stall trial.

Verdicts include passed, failed, not counted (a step began late, run three times), too slow (under 20 MB in a second) and inconclusive (SC-54 exhausted the attempts without observing a first-byte stall).

Scenarios run `--jobs` at a time; those that are timed, loaded, on the default port or that change or remember the tree run alone at the end (`ALONE` in `run.ts`).

| File | Holds |
|---|---|
| run.ts, report.ts | options, scenario order, output |
| steps.ts | steps, case time limit, response checks, request lines paired with responses |
| client.ts | raw TCP on libc: bounded reading, FIN or reset, times of arrival |
| stall.ts | SC-54 pipeline drain, file comparison and partial header checks after the admission probes |
| server.ts | the process, its pipes of 65536 bytes, signals, free ports |
| match.ts, listing.ts, xml.ts, tree.ts, always.ts | matchers, listings, the fixture tree, checks of SC-1 |

Run `bun test conformance` for step coverage and planted faults. In `pressure.test.ts` the test peer models a fixed writable window with short timers. The runner takes its real trial sizes, timings and attempts from the scenario.

`match.ts` converts the RE2 subset used by the spec because the runner takes patterns only from `../spec/gen/spec.json`. `match.test.ts` checks every pattern there, including listing `extra`.

For raw sends the runner uses the request-line grammar and skips framed bodies when pairing final responses. LG-6 requires both method and target as sent, or both null for a missing or invalid line or a 503. If HT-7 can reject the request before the line's final LF (414 for target bytes or 431 for head bytes including leading empty lines), either pair is valid.
