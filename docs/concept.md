# The concept: agents survey, the fence checks, people approve

This is the direction the project is moving in, and why; what of it is built is marked done.
`README.md` says what the project is today, and `docs/adding-a-circuit.md` the steps a circuit joins by.
Where this and they disagree, they describe what runs, and this what is planned.

## What stays

The core does not move: every published byte is reproduced from inputs kept in the repository, and the fence — `survey` and `regenerate`, never with `--write` — refuses anything else.
The repository's job stays the circuit data and nothing more.

What changes is who does the work.
Adding a circuit has been a person reading the CLI's output against a circuit map and OpenStreetMap, and most of its steps are judgements, not computation: which relation to survey, where a box ends, which member the lap is timed from, where an untagged finish line stands, where the lap is decked, how a map's figures are transcribed, which of two disagreeing sources wins.
That work is moving to AI agents working in conversation with a person, guided by skills; the person supplies what only they can and approves what is published.

## Who does what

| Party | Does | Does not |
| --- | --- | --- |
| **The Flix CLI** | The canonical computation and the gate: the only writer of `geometry/`, and the fence that checks it | Judge: which relation, where a line stands |
| **An agent** | Runs the CLI, explores with scripts of its own, proposes judgements and writes the inputs | Edit a published file by hand, or change a gate in the change it gates |
| **A person** | Supplies what cannot be committed or fetched (the series' circuit maps, race data), settles disagreements between sources, approves and tags | Transcribe by hand, or iterate on a box |
| **The viewer** | The review surface: shows a reviewer what a change moved, as a preview of a pull request | Author inputs; it is not an editing tool |
| **The repository's data** | The inputs, the record of every judgement and the rules: the memory one agent session leaves the next | |

## Principles

**The CLI is the canonical implementation, not a convenience.**
Agents write throwaway scripts readily, so a command that only saves typing is worth little.
What a command is for is fixing a computation in one place: the sphere and the `frame` the metres are measured on (`Geodesy`), the stretch to the published lap, the despiking and decking of heights, and the hazards learnt the hard way, such as a proxy answering a timeout as 200 with an HTML page.
A script that measures with another sphere, or on the surveyed line before it was stretched, gives plausible numbers that are wrong by metres.

**Exploration can be ad hoc; evidence and gates cannot.**
- A one-off question ("which raceway ways stand near this one?") is answered by whatever script the agent writes.
- A number a judgement rests on must come again from a command in the repository: a script whose output decided something is promoted into the CLI or a test.
- A script written twice for the same question is a candidate for promotion.
- A gate is a fixed implementation that the change it judges does not edit: a check an agent writes for its own change passes by construction, as a fence that rewrites what it fences does.

**Nothing an agent can edit is a wall; the defence is that every edit is seen.**
Any language, runtime permission or hook can be changed by an agent with write access to the repository.
The agent to plan for is not malicious but takes shortcuts: it loosens a check that fails, or grants itself a permission that was refused.
So the aim is not to make a change impossible but to make it conspicuous and approved by someone else:
- the authority stands outside the agent's diff: `main` is protected, its checks are required, and the fence, the tests, CI and `flake.nix` have code owners whose approval a change to them needs;
- a change to the data and a change to the rules travel in separate pull requests, and CI fails a circuit's pull request that touches `src/Geometry.flix` or the tests;
- the profile is checked twice, by implementations in two languages (below), so hollowing out one leaves the other;
- the inputs and the Nix pins let anyone run the fence again elsewhere: in the end the authority is that reproducibility, not any code.

**Effects say what a function may touch.**
Flix's effects make what a function reaches visible in its signature, so a function that starts to reach the network or the published files changes a line a reviewer reads.

## The plan

### 1. Effects that say what the gate cannot do — done

The commands were typed `\ { IO, Https }`, and `IO` reaches anything.
They are now split along what the repository means by them, as effects of its own, each with one handler (`README.md`, "What a function reaches is in its type"):

| Effect | What it is |
| --- | --- |
| `Store.Reading` | Reading a file, listing a directory, asking whether a path holds either |
| `Store.Keeping` | Writing evidence a later run reads |
| `Store.Publishing` | Writing a geometry, refused anywhere but directly under `geometry/` |
| `Store.Drawing` | Writing `diff`'s overlay |
| `Overpass.OpenStreetMap` | Asking OpenStreetMap |
| `Elevation.Heights` | Asking a height source |

Each command is split into the ways a run of it can go, each typed with what it reaches.
The fence's own question — `Survey.reproduces` and `Regenerate.reproduced` — is typed to `Store.Reading` and the console alone, so the compiler holds that the fence neither writes nor asks a network; `test/check-sources.mjs` holds that `nix run .#fence` still comes to that question, and that only `Store`'s handlers reach the filesystem.
`IO` is left where it belongs: inside the handlers, and inside a height source's own asking (São Paulo's tiles are streamed through Java), which only `Elevation.Heights`' handler reaches.

The split moved no byte: every command answered as before, word for word and with the same exit code, over every circuit, a drifted file and the failures tried; `--write` re-laid identical bytes.
A command's tests now hand it handlers in place of the real ones (`test/Fixture.flix`): a disk of fixtures that records every write by its kind, and a console that keeps what was said. The fence's ways through `survey` and `regenerate` are run over it — reproducing what `--write` laid, saying a moved geometry is drift, a circuit never surveyed, bytes with no answer behind them — and each test holds that the fence wrote nothing; `--write` is held to publishing the one geometry and nothing else.
The ways that ask a network are run the same way, under an OpenStreetMap and height sources that answer as the test says: `--fetch` keeps the answer before anything is laid and keeps nothing a survey cannot read, `--freeze` keeps then publishes, `elevation --fetch` asks the circuit's own source and keeps only its heights, the probe says a box holds no circuit — and a run without those flags asks nothing.

Flix's `eff-lock` and `eff-check` lock and check the effect signatures of the Flix packages a project depends on; this project depends on none, only on Maven's jars, so they hold nothing here yet.

### 2. A CLI that starts at once — done

An agent runs a command dozens of times in a session, so a compile on every run is the cost that matters.
`nix run .#geometry` and `.#fence` now run a jar compiled once and kept, compiling again only when the sources change (`README.md`, "The pipeline runs from a kept jar").
Measured on one machine, without the some 3 s Nix takes to evaluate the flake of a dirty tree:

| Run | `flix run` | Kept jar |
| --- | --- | --- |
| `--help` | 10.9 s | 0.16 s |
| `survey suzuka` | 10.4 s | 0.56 s |
| The fence, every circuit | 111.8 s | some 9 s |
| Compiling the jar, once per change to the sources | — | some 11 s |

A class-data archive (`-XX:+AutoCreateSharedArchive`) took some 0.1 s more off a run, and was left out as not worth a second file to keep.

### Code owners and `main`'s ruleset

`.github/CODEOWNERS` names the rules — `src/`, `test/`, `.github/`, the flake, the Flix project's files and the viewer's checks — and `.github/pull_request_template.md` asks every pull request what kind of change it is, what the fence said, which signatures changed and which judgements it made.
Code owners only bind once `main` requires them, which is a setting of the repository and not a file: a ruleset on `main` requiring a pull request, the `test` check, and a code owner's review, with the repository's admins allowed to bypass it through a pull request.
With one maintainer, the owner cannot approve a pull request opened under their own account, an agent's included: a change to the rules is then merged only by bypassing the ruleset, deliberately and on the record, while a change to data alone needs no owner's review at all. That is the distinction the principles ask for.

The check that a pull request does not carry data and rules together is the `apart` job (`.github/apart.mjs`): it names every changed file data (`circuits/`, `geometry/`), docs (`docs/`, the root's Markdown, `.claude/`) or rules, and fails on data beside rules. Since phase 4 no code names a circuit, so adding one touches data alone. Whether `main` requires the job is the ruleset's setting, as the `test` check is; a pull request that must carry both is merged by the bypass.

### 3. Output an agent reads

- `probe`, `survey`'s refusals and `diff` gain `--json`: way ids, lengths, roles and distances as data rather than prose — **done**. Each prints one document on the stream its sentences would have gone to, at their exit code, carrying those sentences as `said`. The survey's refusals became values (`Survey.Refused`) whose sentences are word for word the strings they were, so the prose a person reads and the fields a program reads cannot drift apart. `regenerate` and `elevation` do not take it yet.
- The viewer's checks (`viewer/src/Circuit/Checks.elm`) are run without a browser — **done**: `nix run .#check [--json] [word...]` compiles `viewer/src/Headless.elm`, a `Platform.worker` around the same `Checks.run` the page calls, and `viewer/checks.mjs` runs it under Node over the published files, in CI as well. They stay a second, independent implementation of the profile beside `src/Geometry.flix`, not a copy of it.
  Only a `fail` fails the run; a `warn` is a question for the review, so it is printed and passes. When it came in, every circuit read with no `fail` and no `warn`.

### 4. Eyes for the agent, and a fit for its reading

- **Snapshots** — **done**: the viewer rendered headless with a fixed camera — the plan with every line labelled, the pit lane and the height profile — as images an agent sets beside the series' circuit map. `nix run .#snapshot` serves the build and has Chromium's own `--screenshot` take each circuit at the page's initial camera and at `#<word>/plan`; no Playwright, so the flake carries the browser it runs. CI keeps them as an artifact of every run, the preview a pull request is reviewed by.
- **`fit`** — **done**: a command that takes points matched between a map's drawing and the survey (`circuits/<word>/fit.json`), solves the map's placement by least squares — a similarity, from places the drawing and the ground both show — and the zero by least squares against the distances the map prints, and answers where the zero stands and each drawn line's residual. The "good to some 20 m" the decisions carry becomes a number, a reading missing by more than `--within` is refused, and the fence fits a kept `fit.json` again on every run. No circuit keeps one yet: the maps' images are not in this repository, so the points are read when a person supplies the map.
  The maps are not to be redistributed: the image stays with the person who supplied it, and only the matched points and the fit are kept.

### 5. Inputs and judgements as data

- **`circuits/<word>/config.json`** — **done**: the circuit records once authored in `src/Circuit.flix` are data that `Circuit.configOf` reads and refuses, and a directory holding one is a circuit. Adding a circuit touches no code, which is what lets data and rules travel in separate pull requests; the commands walk the directories in the order of their words, a word no directory answers is a run's failure naming the words that do, and the tests read fixtures of their own rather than the kept circuits. The README's table is the one list left by hand.
- **`circuits/<word>/decisions.json`** — **done**: every judgement, what it rests on, its residuals and what it was checked against — the prose the config comments held. An unsettled question is kept `open` with the evidence that would settle it: Suzuka's Sector 3 is the first. `Decisions` reads them and the fence refuses a config figure no decision is about; what a judgement says stays a person's to read.

### 6. Skills, hooks and review

- The skills move into the repository (`.claude/skills/`), changed in the same commit as the commands they describe, and one with `docs/adding-a-circuit.md` — **done**: `adding-a-circuit` walks that document, and `checking-a-change` runs the tests, the fence and the checks and fills the pull request template.
- A hook refuses an edit to `geometry/*.geojson` other than through `survey --write`.
- An agent's change arrives as a pull request carrying the viewer's preview against `main`, `diff`'s figures and the judgements it made; the person reviews there, and the agent answers the review.

## Phases

| Phase | Work | Why first |
| --- | --- | --- |
| 1 | Measure the CLI's start; keep the built jar. Code owners and branch protection — **done**, but for the ruleset, which is a setting | Small, and everything after rests on it |
| 2 | Split the effects; `Publish` apart — **done** | The fence's properties held by the compiler |
| 3 | `--json`; the Elm checks run headless — **done** | The agent reads its evidence |
| 4 | `config.json`, `decisions.json`; the skills in the repository; data and rules apart in CI — **done** | Memory across sessions; data apart from rules |
| 5 | Snapshots and `fit` — **done**, though no circuit keeps a `fit.json` until a person supplies its map | The last step resting on a person's eye |

## Decisions taken

**Flix stays.**
Its effects suit agentic work: what a function touches is in its type and inferred, without a library's ceremony.
The cost is the JVM's compile and start, which phase 1 is to answer.

The alternatives were weighed against what the repository needs, and São Paulo decided it: its heights are read from LAZ tiles, streamed over ranged HTTP, and decompressing LAZ needs an existing library (LASzip, laz-perf, laz-rs or laszip4j). The UTM projection, which `proj4j` does today, is small enough to write if it ever has to be.
- **TypeScript with Effect** suits agents and has the libraries, but the effects are a library's, and the code it asks for is what this project avoids. Without Effect, effects are a convention held by lint. Deno's per-process permissions would have kept the fence from writing, but Deno's own development is to end in 2027.
- **Emela** is effect-oriented and designed around agents, closest to this concept in spirit, but at 0.29 its native target has no binary file IO and no HTTP client, which São Paulo needs. Worth looking at again.
- **Roc** could keep LAZ and HTTP in a platform host of its own, and confine the application to what that platform offers; whether the 0.1 compiler hosts such a platform was not verified.
- **Koka** could reach LASzip and libcurl through its C interface, at the cost of writing those bindings.

## Open questions

- Whether the split reads well enough to keep: it asked for a handler per effect and for each command to be cut into the ways it can go, and the types got longer (`exitCode`s name up to five effects). Phase 2's change is the place to judge it.
- How the `fit` threshold is chosen: from the residuals of the circuits whose lines are tagged in OpenStreetMap, where the answer is known.
