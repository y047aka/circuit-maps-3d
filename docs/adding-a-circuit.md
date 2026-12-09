# Adding a circuit

A circuit is one word and two published files read by that word: its spec and its geometry.
`README.md` says *why* each part is what it is; this says *what to run, in what order, and what catches you when you skip a step*.
An agent walks it through the `adding-a-circuit` skill (`.claude/skills/`), which changes with this document in the same commit.

The word is snake_case, and is the word consumers ask for the circuit by (elm-motorsport-analysis uses the stem its round ids share: `fuji_6h` → `fuji`).
It names the circuit's input directory, `circuits/<word>/`, and the published geometry, `geometry/<word>.geojson`.
Choose it before anything else.

Paths below are relative to the repository root; the flake resolves every path from where the command is run.

## 1. Write the spec — `circuits/<word>/spec.json`

The spec is the one place the lap and its lines are written: the survey stretches the lap to it, the geometry carries its stretches, and a consumer may lay its timing lines from it.
Write it before surveying; `survey` and `regenerate` read it and fail without it.

Read the series' circuit map (the PDF stays out of the repository) into the shape the other specs keep; `README.md`'s spec section says what each part holds.
What the code reads, and so must be right:

- `season` — the season of the map.
- `lengths.centerline.metres` — the lap the survey is stretched to and the geometry is checked against.
- `lines.intermediate1.metres`, `lines.intermediate2.metres` and on — two or more imply the stretches written as the geometry's `sectors`: three from i1 and i2, and one more for every line numbered after them (Suzuka's `intermediate3`); one or none leaves the circuit publishing no lines, and a line numbered past one left out is refused.

Every figure is written twice, as `metres` and as the map printed it.
Before going on, check by hand what no reader checks: each `printed` figure reads as its `metres`, and Lap by Pits comes back from the centreline, Pit In, Pit Out and the pit lane — a miss is recorded in the README, not corrected.
The lines' order is checked: a spec whose lines do not run 0 < i1 < i2 < … < centreline is refused.
Where a map prints its sectors' lengths rather than its lines' distances, as Suzuka's course guide does, each line is the sum of the lengths before it, kept with the names it sums (`sums`), and the lengths themselves are kept, printed, on the `sectors` they measure.

## 2. Probe before authoring

```bash
nix run .#geometry -- probe <lat>,<lon> [--radius <km>]
```

Prints each candidate relation with its roles' ways measured.
The length is what tells the full circuit from the GP circuit standing beside it; the default 5 km box holds COTA and not a 13.6 km one — widen it for long circuits.
The report is for a human, not for a name: read it before writing a config, and note how the relation tags its start/finish line — no two of the kept circuits tag it alike.

**When the probe comes back empty,** OpenStreetMap holds that circuit as loose `highway=raceway` ways rather than a relation — Fuji is mapped that way.
Author the box grounding instead: no `relation`, a `box` around the ground, and a `timing_line` at the line's place.
`survey <word> --fetch` reads the ground and names every refusal by way id: author the box loosely and let the refusals tell you what else the box holds.

## 3. Author the config — `circuits/<word>/config.json`

A circuit is configured by its directory holding a `config.json`: no code names it, and every command that walks every circuit walks the directories that hold one, in the order of their words.
`Circuit.configOf` reads it and refuses a key it does not know, a figure of the wrong kind, and a grounding that is not exactly one; the other configs are the shapes to copy.
The config holds figures only. *How the relation is actually tagged*, and where its line's place came from, is a judgement, and belongs in `decisions.json` (below).

- `survey` — the sentence the survey's reports name the circuit by (`"The Fuji Speedway"`).
- `relation` / `box` / `pit` — exactly one grounding: the relation the ways are named by, or the box (`south`, `west`, `north`, `east`) whose raceway ways are chained by standing at the line. A box at a racing complex may hang more than one line off the lap, and the survey reads geometry and one-way tags rather than any way's `name`; `pit` names the pit lane's ways by id then, as a relation's members do, and is refused beside a relation.
- `bypassed` — where a relation lists ground under no role that the lap no longer runs (Imola's bypassed Variante Bassa chicane), its ways' ids. The chain takes every unroled way and a failure to chain names what it left out; this is how a name answers it.
- `timed_from` — the relation member naming the line the lap is timed across; every metre is measured from it. Leave it out where the relation tags no member at the finish line (Monza's roles name the pit-exit light): the lap is then turned at `timing_line`'s place, as a box's is.
- `timing_line` — the finish line's place, `lat`, `lon` and the `within_m` the survey may allow. With a `timed_from` it checks the tagged node; without one it *is* the zero. A relation needs one or the other, a box needs this.
- `elevation` — the height source that covers the circuit's country, if any, by its name (`gsi-dem`, `ign-lidar-hd`, …; `Elevation.nameOf`).
- `decks` — a place (`lat`, `lon`) where the lap passes over something other than its own track, such as a road in a tunnel, read where OpenStreetMap's road crosses the lap's line; the lap's own crossings need none. Find them in the height profile, as a pit some metres deep and tens of metres wide.

**The judgements — `circuits/<word>/decisions.json`.** Every figure above that is a reading rather than a fact has a decision whose `about` names its key: what was judged (`judgement`), what it `rests_on`, what it was `checked_against`, the `residuals_m` of that check and the `good_to_m` it leaves the figure, and whether the check is `independent_of_openstreetmap`.
A question that is not settled is kept `"status": "open"` with what `would_settle_it` — Suzuka's `sector-3-end` is the shape.
`regenerate` refuses a circuit whose `box`, `pit`, `bypassed`, `decks`, `timing_line` or, beside a relation, `timed_from` no decision is about (`Decisions.wanted`), and says every open question on each run.

**The finish line's place.** The map gives every distance from its finish line and none of its degrees.
Check a tagged line against the map's Start Line Offset: the relation's `start` node should stand that far after `finish` (Barcelona 127 m against 128, COTA 296.6 against 297).
Where nothing tags the line, the place is read off the map's drawing laid over the survey, its drawn lines read against their printed distances; Monza's and Fuji's `timing-line-place` decisions say how, and that it is good to some 20 m.
A place taken off OpenStreetMap or a third-party dataset checks the survey against nothing but itself — say so in its decision, `"independent_of_openstreetmap": false`.

**Reading the drawing by numbers — `circuits/<word>/fit.json`.** Rather than by eye, read off the map's image, in its pixels, three or more places the ground shows too (an apex, a bridge, the end of a pit wall) with their degrees, and every line the drawing draws, by the name the spec prints its distance under (`finish` is the zero):

```json
{"drawing": "the series' 2026 circuit map",
 "matched": [{"what": "Parabolica's apex", "x": 812, "y": 403, "lat": 45.6178, "lon": 9.2847}],
 "lines": [{"name": "finish", "x": 700, "y": 410}, {"name": "pitIn", "x": 655, "y": 380}]}
```

```bash
nix run .#geometry -- fit <word> [--within <m>] [--json]
```

places the drawing over the survey by least squares and answers where the zero stands against the published one, and each matched place's and line's residual; a reading missing by more than `--within` (25 m) is refused. Keep the image out of the repository — only the points are kept. Lay the survey with `timing_line` at the place the fit answers, then run `fit` again: the zero should now stand at nought. The fence re-reads a kept `fit.json` on every run and fails if it misses, or puts the zero more than 25 m from the published one. Cite it in the `timing-line-place` decision, its residuals as `residuals_m`.

## 4. Keep the evidence, lay the geometry

```bash
nix run .#geometry -- survey <word> --fetch
```

asks OpenStreetMap and keeps `circuits/<word>/overpass.json`, writing nothing else.
Where the config names a height source, sample the kept answer before laying the geometry:

```bash
nix run .#geometry -- elevation <word> --fetch
```

keeps `circuits/<word>/elevation.json`; every later `--fetch` of the answer needs it re-sampled.
Then lay the geometry from what is kept:

```bash
nix run .#geometry -- survey <word> --write
```

Commit `circuits/<word>/` and the `.geojson` together: the first is re-runnable evidence, the last the published file.
To read a fresh survey against the old one: `nix run .#geometry -- diff <a.geojson> <b.geojson> [--svg ...]`.

## 5. The table that names every circuit

No code lists the circuits: `regenerate`, the fence and a refused word's `known are …` read them off the directories.
`README.md`'s table of circuits is the one list left; add the circuit's row.

## 6. Verify

| Command | What it catches |
| --- | --- |
| `nix run .#test` | the project's readings off fixtures; the source facts no `@Test` can see |
| `nix run .#geometry -- survey <word>` | byte fence: the published file must come back identical, run with **no** `--write` |
| `nix run .#fence` | the byte fence over every circuit, then the property fence — a new circuit must not move another |

Then look at it: `nix run .#viewer -- --base main` and open the circuit (`http://127.0.0.1:8000/#<word>`, or `#<word>/plan` straight down), or with no browser `nix run .#snapshot -- --base main <word>` and open `snapshots/<word>.png` and `<word>-plan.png`.
Read the sidebar's checks, then the drawing against the series' map: the lines laid where the map draws them, the lap running the way the arrows say, the pit lane joining where it should, and the height profile free of spikes.
A circuit already published is drawn beside its `main` geometry, so a newer survey shows what moved.

Then release (tag) the change, and draw it consumer-side: in elm-motorsport-analysis that is the circuit's word on its wire enum, a `Layout` module, and an arm in `Shared.drawingFor`.

## A newer map for a circuit already here

1. Replace the spec's figures, `season` and `issued` with the new map's, and check them as in step 1.
2. `nix run .#geometry -- regenerate <word> --write` re-lays the geometry on the new lap and stretches; commit both files together. A spec changed alone is a geometry whose lap and sectors no longer match it, and the fence fails.
3. `nix run .#fence`.

## Hazards

- **An Overpass proxy answers a timed-out request as 200 with an HTML page.** `Service.answered` is the one reading of what a service answered with; never add a second reading that asks only the status.
- **An unreadable file is a failure, not an absence.** New file-reading branches via `Store.Reading`'s `exists`/`isDirectory` or reports via `Cli/Errors`; a discarded `Err(_)` fails `check-sources.mjs`.
- **The geometry files carry the ODbL attribution** in their own properties — keep the writer's `claims` list and the fence's exemption list answering to `TestRegenerate` if a property is added.
- **A survey that moves an existing circuit's bytes is its own change**: every consumer drawing on those degrees moves with it, and the move is measured in metres by `diff`.
