# circuit-maps-3d

Racing circuits as surveyed GeoJSON: OpenStreetMap's map data in, one geometry per circuit out — the lap's centreline with how far round the lap every point stands and, where a source covers the circuit, the ground's height at each point, plus the pit lane.
Each circuit's inputs — the spec the geometry was laid from, and the evidence it was surveyed from — are kept in the repository, so every published byte can be reproduced.

| Word | Circuit | Heights |
| --- | --- | --- |
| `barcelona` | Circuit de Barcelona-Catalunya | ICGC MET-2 |
| `cota` | Circuit of the Americas | USGS 3DEP |
| `fuji` | Fuji Speedway | GSI |
| `imola` | Autodromo Internazionale Enzo e Dino Ferrari | Emilia-Romagna DTM |
| `le_mans` | Circuit de la Sarthe | IGN LiDAR HD |
| `monza` | Autodromo Nazionale di Monza | Lombardia DTM 5x5 |
| `sao_paulo` | Autódromo José Carlos Pace | PMSP LiDAR 2017 |
| `spa` | Circuit de Spa-Francorchamps | SPW MNT |
| `suzuka` | Suzuka Circuit | GSI |

## Layout

| Path | What it is |
| --- | --- |
| `geometry/<word>.geojson` | **The output.** The published geometry, what a consumer loads; written by `--write`. |
| `circuits/<word>/` | **The inputs.** Everything the survey reads for one circuit: |
| `circuits/<word>/config.json` | its grounding in OpenStreetMap — the relation or box, the timing line's place, the height source — figures only; a directory holding one is a circuit; |
| `circuits/<word>/fit.json` | where it keeps them, the points read off the map's drawing — places matched to the ground and the drawn lines, in the image's pixels; never the image; |
| `circuits/<word>/decisions.json` | the judgements those figures rest on, what each was checked against and how near, and the questions still open; |
| `circuits/<word>/spec.json` | the circuit's spec — lap length, timing lines, sectors, corners — read by hand off the series' circuit map; the survey stretches the lap to them; |
| `circuits/<word>/overpass.json` | the Overpass answer the geometry was written from, kept by `--fetch`; |
| `circuits/<word>/elevation.json` | the heights its places were sampled at, kept by `elevation --fetch`. |
| `src/`, `test/` | The pipeline, a Flix project (`flix.toml`). |
| `viewer/` | The viewer: an Elm SPA, bundled by Vite, that draws every circuit in 3D for review (below). The only npm project: it owns `package.json` and `pnpm-lock.yaml`. |
| `docs/adding-a-circuit.md` | The steps of adding a circuit, or taking a newer map for one. |
| `.github/apart.mjs` | The check that a pull request carries data (`circuits/`, `geometry/`) or rules, not both; CI's `apart` job. |
| `.claude/skills/` | The skills an agent works this repository by: `adding-a-circuit` and `checking-a-change`, each changed with the commands and docs it describes. |
| `docs/concept.md` | Where the project is going: agents doing the survey, the fence checking it, people approving it. |

## Using the data

Consumers need only the files under `geometry/` (and, if they lay timing lines, each circuit's `spec.json`). Pin a tag or commit and copy them in by whichever route suits:

- **Nix flake** — `inputs.circuit-maps-3d.url = "github:y047aka/circuit-maps-3d";` and `circuit-maps-3d.packages.${system}.default` is a store path holding `geometry/<word>.geojson` and the specs laid out flat as `specs/<word>.json`.
- **HTTP** — the raw files at a pinned ref, e.g. `https://raw.githubusercontent.com/y047aka/circuit-maps-3d/<ref>/geometry/le_mans.geojson`.

### The GeoJSON profile

One `FeatureCollection` in EPSG:4326, holding:

- one `outline` `LineString`: the lap, closed, starting at the line the circuit times from and running in the race's direction. Its properties:
  - `circuit`, `basis`, `source` (the OpenStreetMap relation), `license` (`ODbL`), `surveyed_at`, `direction`;
  - `lap_length_m` — the published lap; `surveyed_length_m` — what OpenStreetMap's line measured before it was stretched to it;
  - `metres` — point for point, how far round the lap each stands, in the published metres;
  - `sectors` — the stretches the map's intermediate lines imply (three, or four at Suzuka), and the map they came from, where the map gives them;
  - `frame` — the origin and parallel every point is projected through to metres; a consumer projecting the degrees itself uses this frame rather than choosing its own (`src/Geodesy.flix`, on a sphere of 6,371,008.8 m);
  - where the circuit has heights, `elevation` — their source, licence and datum — and `elevation_m`, point for point, the height of each.
- one `pit_lane` `LineString`, with no metres, and `elevation_m` where the outline carries heights.

`src/Geometry/Write.flix` is the writer and `src/Geometry.flix` the reader that refuses what the profile forbids: metres not ascending to the published lap, sectors not adding up to it, a height per point where a file carries any.

## Licence

The code is under the Apache License 2.0 (`LICENSE`).
OpenStreetMap data is © OpenStreetMap contributors, under the ODbL; every geometry and every kept answer here is a derivative of it, and the written files carry the source relation and the licence in their own properties.
Each height source's licence is written into the `elevation` property of the geometry it was sampled for.

## Commands

All commands run through the Nix flake, from anywhere in the checkout; paths resolve from where the command is run.

| Command | Purpose |
| --- | --- |
| `nix run .#geometry -- survey <word> [--answer <file>] [--fetch] [--write] [--json]` | Survey a circuit from its kept answer and compare against the published bytes; `--fetch` asks OpenStreetMap now, `--write` lays the geometry |
| `nix run .#geometry -- regenerate [<word> ...] [--write \| --freeze]` | The property fence over every kept answer |
| `nix run .#geometry -- diff <a.geojson> <b.geojson> [--every <m>] [--svg <out.svg>] [--json]` | Two geometries laid against each other in metres |
| `nix run .#geometry -- elevation <word> [--fetch]` | Sample the surveyed places' heights from the circuit's source |
| `nix run .#geometry -- fit <word> [--points <fit.json>] [--within <m>] [--json]` | Lay the map's drawing over the survey by least squares from points read off it, and answer where the zero stands and each line's residual |
| `nix run .#geometry -- probe <lat>,<lon> [--radius <km>] [--json]` | Ask OpenStreetMap what relations stand at a place, before a circuit has a config |
| `nix run .#test` | `flix test` — readings off fixtures, no network, no files written — then `test/check-sources.mjs` |
| `nix run .#fence` | `survey` over every kept answer, then `regenerate`; what CI runs |
| `nix run .#check -- [--json] [<word> ...]` | The viewer's checks over every published geometry, or the words named, with no browser; fails on a `fail` only |
| `nix run .#viewer -- [--base <ref>] [<Vite's flags>]` | The viewer's Vite dev server: the working tree's circuits in 3D at `http://127.0.0.1:8000/` |
| `nix run .#viewer-build -- [--base <ref>]` | Type-check the viewer and build it, the circuits as they stand included, into `viewer/dist/` |
| `nix run .#snapshot -- [--base <ref>] [--out <dir>] [<word> ...]` | Photograph every circuit as the viewer draws it, in 3D and straight down, with headless Chromium, into `snapshots/` |

Each module's header says what it reads and refuses; what follows is what crosses them.

## One pipeline, one thin config per circuit

A circuit joins as a directory named by its word under `circuits/`, and as nothing else: its `config.json` names the relation, or a box of raceway ground where OpenStreetMap tags no relation, the member role naming the line the lap is measured from, and the timing line's published coordinates; its `spec.json` is the map's record, whose centreline is the length the surveyed line is stretched to. No code names a circuit, so a circuit's change and a change to the rules travel apart.
How each circuit is actually tagged, and every other reading a figure rests on, is its `decisions.json`'s to say.
A relation may list ground under no role that the lap no longer runs — Imola's bypassed Variante Bassa chicane — and `bypassed` names those ways by id, as `pit` names the pit lane's; a chain that walked the lap and the bypassed chicane both would have to split a way.
The config's timing-line coordinates are what make a run answering the wrong role fail before it writes anything, rather than drawing every car early.

What the pipeline writes is a published file, not a build artifact: it is committed, and nothing is generated from it at build time.

## The fence

A consumer's tests cannot hold a survey: the pipeline stretches whatever degrees it gets to the published lap length, so a point moved 20 m passes every test laid on the drawing.
`nix run .#geometry -- survey <word>` holds it instead, re-running the pipeline over the kept Overpass answer and failing unless it reproduces the published bytes exactly; `regenerate` does the same over every circuit, comparing every fenced property exactly and exempting `surveyed_at` alone.
CI runs both for every circuit and never passes `--write`: a fence that rewrites what it fences passes by construction.
`regenerate` reads every circuit's `decisions.json` before it walks them (`Decisions.judged`): a decisions file that does not read, or a config figure no decision is about, fails the run, and each question still open is said on stderr with what would settle it. A circuit that keeps a `fit.json` has it fitted again (`Fit.held`): a fit missing by more than 25 m, or putting the zero more than 25 m from the published one, fails the run.

The fence's property list is the writer's own (`Geometry.Write.claims`) less that one exemption; `TestRegenerate` holds both directions — every claim the writer lays is fenced or exempt, and every fenced name is a claim the writer lays.

A regeneration is read with `diff`, which lays the moved file against the kept one in metres.
A survey that moved is a change for every consumer drawing on those degrees; the size of a move is measured on the GeoJSON.

`--fetch` asks OpenStreetMap now and keeps the answer only once the survey can read it — an answer that surveys nothing is evidence nobody can re-run. Keeping an answer is `--fetch`'s alone and laying the geometry `--write`'s alone, so `--fetch` without `--write` answers whether a fresh survey moves the published bytes and writes nothing else.

## What the bytes are kept to

Every surveyed point is held in OpenStreetMap's degrees with how far round the lap it stands, and a consumer projects them through the `frame` written beside them.
The frame's origin is the survey's north-west corner, so the drawing never falls below zero.

## The spec, kept as read

`circuits/<word>/spec.json` is what the latest of the series' circuit maps prints, read off it by hand; the PDF stays out of the repository, since the maps are not to be redistributed, and the spec keeps the season, the date the map was issued and the circuit's full name.
A new map replaces the spec, and the geometry is re-laid from it with `regenerate --write`.
`Circuit.figuresOf` refuses a spec whose lines do not stand in the order a car reaches them, every one before the finish line closes the lap.
A map gives its finish line no degrees, so where OpenStreetMap tags none at the line the authored place is read off the map's drawing laid over the survey; the `timing-line-place` decision of each such circuit (Monza, Fuji, Imola, Suzuka) says how, and how near. Where the relation tags its own line, the map's Start Line Offset is its own check on the reading: the two nodes should stand that far apart along the lap, as São Paulo's tagged `start` and `finish` do at 60.04 m against the map's 60.2 m, as Barcelona's and COTA's tagged pair do at 127 against 128 and 296.6 against 297, and as the node behind Spa's lone `start` node does at 123.9 against 122.
A lone `start` node is the map's Start Line at Spa and at Imola, where the map's drawing puts its finish line 229 m before `start` against the 218 m Start Line Offset the map prints; which of the two lines a lone `start` names is the map's drawing's to say, and the circuit's decisions record it.
Every figure is kept twice, as `metres` and as the map printed it, because the print carries the precision the map was written to (0.01 m at Le Mans, whole metres elsewhere) and its decimal comma.
`lengths` and `lines` hold only what the map gives a distance for, every line measured from the finish line; `drawn` names what it draws without one, and lists such as Le Mans's timing loops are kept in the map's own order.
`sectors` and Le Mans's `zones` are the stretches the map colours, each bounded by the drawn labels its colour changes at.
A map's figures need not agree with one another: Lap by Pits should be the centreline less the track between Pit In and Pit Out plus the pit lane, and 2026's Fuji map misses that by 9 m and Barcelona's by 5.2 m. São Paulo's 2026 map misses it by 3 m and Spa's by 48 m, and at Spa Pit In - Pit Out (386.6 m) is all but the track between its own Pit In and Pit Out lines (386.4 m); the spec keeps what the map prints either way.
Suzuka's course guide prints its four sectors' lengths and no line's distance, and they add up to 5,808 m against the 5,807 m it prints for the lap: its lines are the sums of the lengths before them, and its fourth sector is the 1,083 m the lap leaves, not the 1,084 m printed. It prints no pit lane figure at all, so its spec carries none.

**Open: where Suzuka's Sector 3 ends.** The course guide's printed lengths and its drawing disagree on where Sector 3 ends and Sector 4 begins, by some 110 m, and the spec keeps the printed lengths until race data settles it. It is kept open as `sector-3-end` in `circuits/suzuka/decisions.json`:

| Source | Sector 3 ends | S3 / S4 |
| --- | --- | --- |
| The printed lengths, S1 + S2 + S3 — **the spec's `intermediate3`** | 4,724 m | 2,130 / 1,083 m |
| The sector map's Sector 3 (SPEED TRAP) line, laid over the survey | about 4,835 m | about 2,240 / 970 m |
| The guide's words, "Umamusume 130R 200m手前": the main map's 200 m board before 130R | about 4,845 m | about 2,250 / 960 m |

The sector map's other lines agree with the printed lengths (`four-sectors` in its decisions), so the question is the Sector 3 line alone, and moving it moves no other line.
The drawn line stands where the words put it, 200 m before 130R. At the printed 4,724 m it would stand some 320 m before 130R, further along the West Straight from the board than anything in the guide says. The printed lengths may have been measured along another line than the centreline, or the drawing and the words may be the ones out of date.
To settle it from a race: on the West Straight a car covers 110 m in about 1.3 s at 300 km/h, so a series' published sector times say which line it times to. Read the S3 and S4 times of laps by one car alongside its speed trap or its telemetry, or set the share of the lap each sector takes against the shares the two lines would give. If the drawn line is the one timed to, `lines.intermediate3.metres` becomes that figure (keeping `sums` honest, as a line read off the drawing rather than summed), the drawing's reading is recorded as the decision settled, in place of this note, and `regenerate suzuka --write` re-lays the sectors.

## The heights

`elevation <word> --fetch` samples the places a survey walks (`Elevation.placesOf`) from the source the circuit's config names, and keeps the source's own values as `circuits/<word>/elevation.json`.
The survey and the fence read them as they read the kept answer; how they are despiked, smoothed and thinned is `Survey.laidOut`'s, and a circuit keeping none is drawn without heights.

**São Paulo's source is a point cloud no service answers a place of**, so `--fetch` reads every one of the city's 5,544 LiDAR tiles' headers to find the few the lap stands on, then streams those through `laszip4j` (LGPL-2.1) and keeps only the ground returns near a place; no tile is written to disk.
The places are found on the tiles' SIRGAS 2000 / UTM 23S grid by `proj4j` (Apache 2.0); those two are the project's only Maven dependencies.
A height there is the median of the ground returns within 1 m of the place, or 1.5 m under a bridge, so it is read here rather than taken off a model; `resolution_m` says which radius.

**The samples are keyed by the degrees they were asked at.** An answer re-fetched with any node moved leaves that place unsampled, and the survey and the fence refuse the circuit until `elevation <word> --fetch` samples it again; re-fetching an answer and re-sampling it are one change.

**Sampling a circuit adds points to its drawing**: a crest or a dip on a line straight on the plan is a point the thinning keeps.

**Where the lap passes over its own track or a road, it is decked**, since a terrain model reads the ground beneath, a pit too wide for `despiked`: the lap's own crossings are found on its line, and anything else it passes over is a place its config names (`decks`); how is `Survey.bridged`'s.

## The viewer

`viewer/` is an Elm app bundled by Vite (`vite-plugin-elm`), laid out as elm-motorsport-analysis's `app/` is. `nix run .#viewer` installs its packages (`pnpm install --frozen-lockfile`) and starts Vite's dev server over the working tree: every `geometry/<word>.geojson` and `circuits/<word>/` there is listed, read again on every request, so a geometry rewritten by `survey --write` is looked at by reloading the page.
`nix run .#viewer-build` writes the bundle into `viewer/dist/` with those files as they stand then — `circuits.json`, `geometry/`, `circuits/<word>/spec.json` and, with `--base`, `base/` — so it is a static site that needs no server of its own (`pnpm -C viewer preview` serves it).
The circuit is named by the URL's fragment (`#le_mans`); `#le_mans/plan` opens it straight down, north up.

- **The drawing** is elm-motorsport-analysis's `Motorsport.Chart.Tracker3d` ported without the race: the lap raised on its heights, seen through a perspective camera, projected through the file's own `frame` with the same `Geodesy`/`Shape`/`Relief` a consumer uses. Drag to turn, right- or shift-drag to pan, scroll to zoom; the heights can be drawn up to ten times over.
- **Over it**: the sectors in the spec's colours, every line the spec places, the pit lane, every surveyed point, arrows that say which way the lap runs, and a cursor round the lap shared with the height profile below.
- **The checks** in the sidebar read the file against this README's profile and against its spec — metres, closure, lap length, sectors against the intermediate lines, heights per point, the `direction` against the way the line actually runs, the steepest gradient over 20 m, the widest gap between points, whether the pit lane meets the lap. They are questions for a reviewer, not the fence: `src/Geometry.flix` and `nix run .#fence` are what refuse.
  `nix run .#check` runs the same `Circuit.Checks` with no browser: `viewer/src/Headless.elm` is a `Platform.worker` that takes every circuit's files as flags and answers on a port, and `viewer/checks.mjs` reads the files, runs it under Node and prints what it says, or JSON with `--json`. A `fail` fails the run (exit 1), and CI runs it; a `warn` is printed and stays a question for the review. It is a second reading of the profile, in another language, beside `src/Geometry.flix`'s refusals, not a copy of them. A file that does not read is answered as one `fail`; an unknown word or a worker that does not answer stops the run at 2.
- **Snapshots**: `nix run .#snapshot -- [--base <ref>] [--out <dir>] [<word> ...]` builds the viewer, serves it on a port of its own and has a headless Chromium photograph every circuit as the page opens and straight down (`viewer/snapshot.mjs`), into `snapshots/` (ignored by git): `<word>.png` and `<word>-plan.png`, 1600 × 1000, the camera the page's own initial one, so a picture changes only when the geometry or the viewer does. A page that does not draw its circuit fails the run. They are an agent's eyes — set beside the series' map — and CI keeps them with every run as the `snapshots` artifact.
- **`--base <ref>`** draws the geometry as that ref holds it (`git show`) beside the working tree's, dashed orange, in the 3D drawing and the profile — `--base main` on a branch that moves a circuit shows what moved. `diff` measures the move; this shows it.

`viewer/data.ts` is the one reading of those files, behind both the dev server and the build (`vite.config.ts`'s `circuit-data` plugin): it answers only those paths and only for a word of `[a-z0-9_]`, and the dev server listens on 127.0.0.1 alone. `--base` reaches Vite as `VIEWER_BASE`.

## The probe, and OpenStreetMap's answers

`Overpass.flix` spells the runners and the backoff once, for the probe's question and the survey's alike; its `flix test` pins that only the survey asks for `node(w)`.
`Service.flix` spells a run's name, its pace and the reading of what a service answered with, for Overpass and the elevation sources alike.
**A proxy answers a timed-out request as 200 with an HTML page**, so that reading — beside `Geodesy.earthMetres` — is held to one spelling by `test/check-sources.mjs`: a second reading asking only the status would hand HTML on as a geometry.

## Wiring a test cannot see

**The runner changes directory.** `flix` must start where `flix.toml` is, while a reader names paths from wherever they stand, so the flake exports `GEOMETRY_FROM` as the directory the command was asked from and `Util/Files.flix` resolves every path there. Rename the variable in either place and every typed path is a file not found.

**The pipeline runs from a kept jar, not `flix run`.** `nix run .#geometry` and `.#fence` compile the pipeline once, with `flix build-fatjar`, and keep the jar under `${XDG_CACHE_HOME:-~/.cache}/circuit-maps-3d/`, named by a digest of the Flix that built it, every `.flix` under `src/`, `flix.toml` and `packages.lock`; a run whose sources match a kept jar starts it at once, and one whose sources changed compiles a new one first. `flix run` compiles on every run, some 10 s, where the kept jar answers in under one; the fence went from some 110 s to some 10. A compile that fails stops the run on stderr at 1, as `Failed` does, rather than running an older jar. `nix run .#test` still compiles through `flix test`.

**A file that will not read is a failure, not an absence.** `Util/Files.flix`'s `exists` and `isDirectory`, which `Store.Reading` answers with, answer a stat that answers nothing as a failure rather than `false`: an unreadable kept answer must not read as a circuit "not surveyed yet", nor an unlistable published directory as a warning with nothing to say, both of which would exit 0. `test/check-sources.mjs` holds that shape, because no test here meets a file.

**The repository's layout is said once, in `Circuit.flix`**: the input directory, the published directory and the names a circuit's directory keeps its inputs under, `config.json` among them — the one whose presence makes a directory a circuit. The warning listing kept files that answer no circuit reads those functions; a name spelled again beside a writer is a directory the warning stops calling out. `TestCircuit` holds a circuit's geometry path to its word.

**One place decides an exit code**: every command is `arguments` over its own flag table and `asking` over its readings, and `Cli.Args.comeTo` turns either into a code. A `Verdict` — the drawing moved — is the negative answer the reader came for, said on stdout at 1; `Failed` is a run that never got to answer, said on stderr.

**`--json` is the same answer for a program.** `survey`, `probe` and `diff` take it and print one JSON document where the sentences would have gone, on the same stream and at the same exit code: an answer or a verdict on stdout, and a run that never got to one on stderr as `{"error": ...}` beside whatever it had found. Every document carries `said`, the sentences it stands for. `survey` says what it `came_to` (`reproduces`, `moved` with the line the bytes `parted` at, `written`, `never_surveyed`, `stopped`) and, where the survey refused the answer, the `refusal`: its `kind` and what it found — the way the relation names and the answer lacks, each way left out of the chain with its length and its gap, the distance a line stands from where the config says. The refusals are values (`src/Survey/Refused.flix`) whose sentences are the ones the survey always printed. `probe` gives each relation's tags whole and its ways measured; `diff` each line as its file says it is and each direction's sampling. A wrong argument and `--help` stay sentences: they are answered before a word reads `--json`.
`--help` is a value in `Parsed`, so `TestUsage.flix` asserts which answer a run of tokens comes to without running anything.

Every tool is the asking and the reading of an answer; the asking stays in the command, and the reading sits in a module that opens nothing, so `nix run .#test` hands it a fixture.

**What a function reaches is in its type.** Touching a file and asking a network are effects of the project's own, each with one handler, and `Main.flix` runs every command under all of them:

| Effect | What it is | Handled by |
| --- | --- | --- |
| `Store.Reading` | reading a file, listing a directory, asking whether a path holds either | the filesystem |
| `Store.Keeping` | writing evidence a later run reads: a kept answer, kept heights | the filesystem |
| `Store.Publishing` | writing a geometry, and only under `geometry/` | the filesystem, which refuses any other path |
| `Store.Drawing` | writing `diff`'s overlay, which nothing reads again | the filesystem |
| `Overpass.OpenStreetMap` | asking OpenStreetMap a query | the runners, on `Service`'s pace |
| `Elevation.Heights` | asking a height source the heights of places | the sources, on the same pace |

The tests hand a command handlers of their own instead (`test/Fixture.flix`): a disk of fixtures that records every write by its kind, so a test of the fence holds that it wrote nothing. Each command's `exitCode` says which it reaches, and the fence's own question — `Survey.reproduces` and `Regenerate.reproduced`, which `nix run .#fence` comes to — is typed to `Store.Reading` and the console alone: the compiler holds that the fence neither writes a file nor asks a network. `test/check-sources.mjs` holds the rest of the chain: that the fence still asks that question, and that no source but `Store.flix` reaches `Util.Files`, so no file is touched where no type shows it.
What is judged against the repository's real bytes is the fence.
