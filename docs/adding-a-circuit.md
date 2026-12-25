# Adding a circuit

A circuit is one word and two published files read by that word: its spec and its geometry.
`README.md` says *why* each part is what it is; this says *what to run, in what order, and what catches you when you skip a step*.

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
Author the box grounding instead: `relation = None`, a `box` around the ground, and a `timingLine` at the line's place.
`survey <word> --fetch` reads the ground and names every refusal by way id: author the box loosely and let the refusals tell you what else the box holds.

## 3. Author the config — `src/Circuit.flix`

Add one `def <word>(): Circuit` and append it to `circuits()`.
Its doc-comment is where *how the relation is actually tagged*, and where its line's place came from, belong.
Its `file` is `geometry/<word>.geojson`; `TestCircuit` holds it to the word.

- `relation` / `box` / `pit` — exactly one grounding: the relation the ways are named by, or the box whose raceway ways are chained by standing at the line. A box at a racing complex may hang more than one line off the lap, and the survey reads geometry and one-way tags rather than any way's `name`; `pit` names the pit lane's ways by id then, as a relation's members do.
- `bypassed` — where a relation lists ground under no role that the lap no longer runs (Imola's bypassed Variante Bassa chicane), its ways' ids. The chain takes every unroled way and a failure to chain names what it left out; this is how a name answers it.
- `timedFrom` — the relation member naming the line the lap is timed across; every metre is measured from it. Leave it `""` where the relation tags no member at the finish line (Monza's roles name the pit-exit light): the lap is then turned at `timingLine`'s place, as a box's is.
- `timingLine` — the finish line's place (and the `within` the survey may allow). With a `timedFrom` it checks the tagged node; without one it *is* the zero.
- `elevation` — the height source that covers the circuit's country, if any (`Elevation.Source`).
- `surroundingsElevation` — the height source of the surroundings, where the lap's answers too few places per request for them (Suzuka reads GSI's tiles rather than its API); `None` is the lap's.
- `decks` — a place where the lap passes over something other than its own track, such as a road in a tunnel, read where OpenStreetMap's road crosses the lap's line; the lap's own crossings need none. Find them in the height profile, as a pit some metres deep and tens of metres wide.

**The finish line's place.** The map gives every distance from its finish line and none of its degrees.
Check a tagged line against the map's Start Line Offset: the relation's `start` node should stand that far after `finish` (Barcelona 127 m against 128, COTA 296.6 against 297).
Where nothing tags the line, the place is read off the map's drawing laid over the survey, its drawn lines read against their printed distances; Monza's and Fuji's config comments say how, and that it is good to some 20 m.
A place taken off OpenStreetMap or a third-party dataset checks the survey against nothing but itself — say so in the comment.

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

Then ask for the ground round the lap, which is asked of the box the geometry just laid:

```bash
nix run .#geometry -- surroundings <word> --fetch --write
```

writes `surroundings/<word>.geojson`; when no runner answers, README's "The surroundings" says how to lay from an answer fetched by hand.
Commit it beside the geometry.

Where the circuit has a terrain source, add ground heights explicitly, one circuit at a time:

```bash
nix run .#geometry -- surroundings-elevation <word> --plan
nix run .#geometry -- surroundings-elevation <word> --fetch --write
```

`--plan` is read-only: it reports the places, missing samples and estimated requests without asking a service or writing files. `--max-requests <N>` can refuse a fetch before its first request when that estimate is too large (retries are excluded). Fetch progress goes to stderr. This reads the published surroundings (or a hand-kept surroundings Overpass answer with `--answer <file>`), samples one representative place per area and walks roads at the survey's 10 m spacing, and keeps the samples in `circuits/<word>/surroundings-elevation.json`. It does not ask OpenStreetMap and does not run in the CI fence; the first fetch can make many terrain-service requests. Commit the cache and the heighted GeoJSON together. A later ordinary surroundings refresh reuses the cache when it covers the answer and refuses rather than dropping heights if it does not.

## 5. The lists that name every circuit

These freeze the inventory, so a new circuit fails each by name until it joins:

- `test/TestSurvey.flix` — the `known are …` refusal message.
- `test/TestRegenerate.flix` — the `drawn`/`words` lists over `Circuit.circuits()`.
- `README.md`'s table of circuits.

## 6. Verify

| Command | What it catches |
| --- | --- |
| `nix run .#test` | the project's readings off fixtures; the source facts no `@Test` can see |
| `nix run .#geometry -- survey <word>` | byte fence: the published file must come back identical, run with **no** `--write` |
| `nix run .#fence` | the byte fence over every circuit, then the property fence — a new circuit must not move another — then every surroundings file read against its geometry's box |

Then look at it: `nix run .#viewer -- --base main` and open the circuit (`http://127.0.0.1:8000/#<word>`).
Read the sidebar's checks, then the drawing against the series' map: the lines laid where the map draws them, the lap running the way the arrows say, the pit lane joining where it should, and the height profile free of spikes.
A circuit already published is drawn beside its `main` geometry, so a newer survey shows what moved.

Then release (tag) the change, and draw it consumer-side: in elm-motorsport-analysis that is the circuit's word on its wire enum, a `Layout` module, and an arm in `Shared.drawingFor`; its `syncCircuitData` copies the surroundings in with the geometry.

## A newer map for a circuit already here

1. Replace the spec's figures, `season` and `issued` with the new map's, and check them as in step 1.
2. `nix run .#geometry -- regenerate <word> --write` re-lays the geometry on the new lap and stretches; commit both files together. A spec changed alone is a geometry whose lap and sectors no longer match it, and the fence fails.
3. `nix run .#fence`.

A survey re-fetched for any reason can move the lap's extent: the fence's `surroundings` then names the circuit whose file was asked of another box, and `surroundings <word> --fetch --write` asks again.

## Hazards

- **An Overpass proxy answers a timed-out request as 200 with an HTML page.** `Service.answered` is the one reading of what a service answered with; never add a second reading that asks only the status.
- **An unreadable file is a failure, not an absence.** New file-reading branches via `Util/Files`' `exists`/`isDirectory` or reports via `Cli/Errors`; a discarded `Err(_)` fails `check-sources.mjs`.
- **The geometry files carry the ODbL attribution** in their own properties — keep the writer's `claims` list and the fence's exemption list answering to `TestRegenerate` if a property is added.
- **A survey that moves an existing circuit's bytes is its own change**: every consumer drawing on those degrees moves with it, and the move is measured in metres by `diff`.
