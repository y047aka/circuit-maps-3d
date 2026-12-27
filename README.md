# circuit-maps-3d

Racing circuits as surveyed GeoJSON: OpenStreetMap's map data in, one geometry per circuit out — the lap's centreline with how far round the lap every point stands and, where a source covers the circuit, the ground's height at each point, plus the pit lane.
Beside each geometry, the ground round the lap — its roads, buildings, car parks and water — for a consumer to draw under it. Where heights are sampled, roads carry a walked ground-height profile and areas carry one representative ground height.
Each circuit's inputs — the spec the geometry was laid from, and the evidence it was surveyed from — are kept in the repository, so every published byte can be reproduced.

| Word | Circuit | Heights |
| --- | --- | --- |
| `barcelona` | Circuit de Barcelona-Catalunya | ICGC terrain model, 0.5 m |
| `cota` | Circuit of the Americas | USGS 3DEP |
| `fuji` | Fuji Speedway | GSI |
| `imola` | Autodromo Internazionale Enzo e Dino Ferrari | Emilia-Romagna DTM |
| `le_mans` | Circuit de la Sarthe | IGN LiDAR HD |
| `monza` | Autodromo Nazionale di Monza | Lombardia DTM 5x5 |
| `sao_paulo` | Autódromo José Carlos Pace | PMSP LiDAR 2017 |
| `spa` | Circuit de Spa-Francorchamps | SPW MNT |
| `suzuka` | Suzuka Circuit | GSI (its surroundings: GSI elevation tiles) |

## Layout

| Path | What it is |
| --- | --- |
| `geometry/<word>.geojson` | **The output.** The published geometry, what a consumer loads; written by `--write`. |
| `surroundings/<word>.geojson` | The ground round the lap, published beside it for a consumer to draw under it; written by `surroundings --write` (below). |
| `circuits/<word>/` | **The inputs.** Everything the survey reads for one circuit: |
| `circuits/<word>/spec.json` | the circuit's spec — lap length, timing lines, sectors, corners — read by hand off the series' circuit map; the survey stretches the lap to them; |
| `circuits/<word>/overpass.json` | the Overpass answer the geometry was written from, kept by `--fetch`; |
| `circuits/<word>/elevation.json` | the heights its places were sampled at, kept by `elevation --fetch`. |
| `circuits/<word>/surroundings-elevation.json` | the surrounding roads' and areas' ground heights, kept separately by `surroundings-elevation --fetch`. |
| `circuits/sao_paulo/lidar-tiles.json` | where each of the LiDAR tiles São Paulo's heights are read from stands, off the tiles' own headers (below). |
| `src/`, `test/` | The pipeline, a Flix project (`flix.toml`). |
| `viewer/` | The viewer: an Elm SPA, bundled by Vite, that draws every circuit in 3D for review (below). The only npm project: it owns `package.json` and `pnpm-lock.yaml`. |
| `docs/adding-a-circuit.md` | The steps of adding a circuit, or taking a newer map for one. |

## Using the data

Consumers need only the files under `geometry/` (and, if they lay timing lines, each circuit's `spec.json`; if they draw the ground round the lap, `surroundings/`). Pin a tag or commit and copy them in by whichever route suits:

- **Nix flake** — `inputs.circuit-maps-3d.url = "github:y047aka/circuit-maps-3d";` and `circuit-maps-3d.packages.${system}.default` is a store path holding `geometry/<word>.geojson`, `surroundings/<word>.geojson` and the specs laid out flat as `specs/<word>.json`.
- **HTTP** — the raw files at a pinned ref, e.g. `https://raw.githubusercontent.com/y047aka/circuit-maps-3d/<ref>/geometry/le_mans.geojson`.

### The GeoJSON profile

One `FeatureCollection` in EPSG:4326, holding:

- one `outline` `LineString`: the lap, closed, starting at the line the circuit times from and running in the race's direction. Its properties:
  - `circuit`, `basis`, `source` (the OpenStreetMap relation), `license` (`ODbL`), `surveyed_at`, `direction`;
  - `lap_length_m` — the published lap; `surveyed_length_m` — what OpenStreetMap's line measured before it was stretched to it;
  - `metres` — point for point, how far round the lap each stands, in the published metres;
  - `sectors` — the stretches the map's intermediate lines imply (three, or four at Suzuka), and the map they came from, where the map gives them;
  - `frame` — the origin and parallel every point is projected through to metres; a consumer projecting the degrees itself uses this frame rather than choosing its own (`src/Geodesy.flix`, on a sphere of 6,371,008.8 m);
  - where the circuit has heights, `elevation` — their source, licence and datum, and an `attribution` where the source's terms ask for a sentence to be shown — and `elevation_m`, point for point, the height of each.
- one `pit_lane` `LineString`, with no metres, and `elevation_m` where the outline carries heights.

`src/Geometry/Write.flix` is the writer and `src/Geometry.flix` the reader that refuses what the profile forbids: metres not ascending to the published lap, sectors not adding up to it, a height per point where a file carries any.

### The surroundings profile

One GeoJSON `FeatureCollection` (RFC 7946) per circuit, in EPSG:4326:

```json
{
  "type": "FeatureCollection",
  "attribution": "© OpenStreetMap contributors",
  "license": "ODbL",
  "surveyed_at": "2026-12-20T14:08:18Z",
  "extent": {"south": 47.90893, "west": 0.20075, "north": 47.96637, "east": 0.25059},
  "features": [
    {"type": "Feature", "properties": {"kind": "parking"}, "geometry": {"type": "Polygon", "coordinates": [[[0.205978, 47.943235], ...]]}},
    {"type": "Feature", "properties": {"kind": "major"}, "geometry": {"type": "LineString", "coordinates": [[0.21391, 47.95006], ...]}}
  ]
}
```

- The areas are `Polygon` features, one ring each — closed, four positions at the least, counter-clockwise — of `kind` `building`, `parking` (`amenity=parking`) or `water` (`natural=water`). A way tagged as more than one is the first of these it is (`Surroundings.Lay.drawnAs`); a way that does not close bounds no area and is dropped.
- The roads are `LineString` features of `kind` `major` — `motorway`, `trunk`, `primary`, `secondary`, `tertiary`, `unclassified` and `residential` — or `minor` — `service` and `track` — each `_link` as its class. Footways, steps, cycle paths and the raceway itself are dropped.
- No other kind is written, and the features stand in drawing order: every area before every road, the areas widest first — by the box round each ring, degrees east by degrees north — so a building is drawn over the car park it stands in.
- Degrees are `[lon, lat]` at the sixth decimal (some 0.1 m), with a point rounding onto the one before it dropped and a road left with fewer than two points dropped whole.
- `attribution`, `license`, `surveyed_at` and `extent` are the collection's own members: the copyright the data is drawn on, the answer's `osm3s.timestamp_osm_base`, and the box it was asked of (below), which a consumer passes over.
- Where ground heights are present, the collection also carries `elevation` — the terrain dataset's source, licence, attribution where required, datum and service — and every feature carries `elevation_m`, point for point beside its positions, unless the dataset holds no height there (Imola's, below): such a feature has no `elevation_m`, and a road is cut into features where its heights begin and end, each sharing the position it meets the next at. Positions remain `[lon, lat]` pairs. An area uses one representative sample (the mean of its ring's vertices, excluding the closing duplicate) repeated at each ring position; the reader refuses an area whose heights are not all that same value. A road is walked at the survey's 10 m spacing and carries a height for every walked position; its line is densified when heights are present. Heighted road segments may not exceed 10 m plus the survey's 0.25 m rounding tolerance, and every height must be finite. Files without heights remain valid and are not held to the densification rule. These are ground heights, not building roof heights or bridge decks; bridge and tunnel handling is a separate question from terrain sampling.

`src/Surroundings/Lay.flix` lays an answer, `src/Surroundings/Height.flix` samples and applies ground heights, and `src/Surroundings/File.flix` writes and reads the profile, refusing height arrays that do not match their positions.

## Licence

The code is under the Apache License 2.0 (`LICENSE`).
OpenStreetMap data is © OpenStreetMap contributors, under the ODbL; every geometry, every surroundings file and every kept answer here is a derivative of it, and the written files carry the source relation and the licence in their own properties.
A consumer drawing a surroundings file shows its `attribution` wherever the drawing is shown, and what it passes on of the data — a copy of the file, a changed one — goes on under the ODbL.
Each height source's licence is written into the `elevation` property of the geometry or surroundings collection it was sampled for.

## Commands

All commands run through the Nix flake, from anywhere in the checkout; paths resolve from where the command is run.

| Command | Purpose |
| --- | --- |
| `nix run .#geometry -- survey <word> [--answer <file>] [--fetch] [--write]` | Survey a circuit from its kept answer and compare against the published bytes; `--fetch` asks OpenStreetMap now, `--write` lays the geometry |
| `nix run .#geometry -- regenerate [<word> ...] [--write \| --freeze]` | The property fence over every kept answer |
| `nix run .#geometry -- diff <a.geojson> <b.geojson> [--every <m>] [--svg <out.svg>]` | Two geometries laid against each other in metres |
| `nix run .#geometry -- elevation <word> [--fetch]` | Sample the surveyed places' heights from the circuit's source |
| `nix run .#geometry -- elevation-check <word> [--every <N>]` | Ask the source again for the kept heights, lap and surroundings, and fail unless every one is as kept; writes nothing |
| `nix run .#geometry -- probe <lat>,<lon> [--radius <km>]` | Ask OpenStreetMap what relations stand at a place, before a circuit has a config |
| `nix run .#geometry -- surroundings [<word> ...] [--fetch] [--answer <file>] [--write] [--question]` | Read each published surroundings file against the profile and its geometry's box; `--fetch` asks OpenStreetMap now, `--answer` lays from an answer fetched by hand, `--write` lays the file, `--question` prints what `--fetch` would ask |
| `nix run .#geometry -- surroundings-elevation <word> [--answer <file>] [--plan] [--fetch] [--max-requests <N>] [--write]` | Read the published surroundings (or a kept Overpass answer with `--answer`) and their separate height cache; `--plan` reports the request estimate without network or writes, `--fetch` asks only for missing places, and `--write` lays the heighted GeoJSON |
| `nix run .#test` | `flix test` — readings off fixtures, no network, no files written — then `test/check-sources.mjs` |
| `nix run .#fence` | `survey` over every kept answer, then `regenerate`, then `surroundings`; what CI runs |
| `nix run .#viewer -- [--base <ref>] [<Vite's flags>]` | The viewer's Vite dev server: the working tree's circuits in 3D at `http://127.0.0.1:8000/` |
| `nix run .#viewer-build -- [--base <ref>]` | Type-check the viewer and build it, the circuits as they stand included, into `viewer/dist/` |

Each module's header says what it reads and refuses; what follows is what crosses them.

## One pipeline, one thin config per circuit

A circuit joins as a record in `src/Circuit.flix` — the relation, or a box of raceway ground where OpenStreetMap tags no relation, the member role naming the line the lap is measured from, and the timing line's published coordinates — and as a directory named by the circuit's word under `circuits/`, holding its map record (`map.json`), whose centreline is the length the surveyed line is stretched to.
How each circuit is actually tagged is its config comment's to say.
A relation may list ground under no role that the lap no longer runs — Imola's bypassed Variante Bassa chicane — and `bypassed` names those ways by id, as `pit` names the pit lane's; a chain that walked the lap and the bypassed chicane both would have to split a way.
The config's timing-line coordinates are what make a run answering the wrong role fail before it writes anything, rather than drawing every car early.

What the pipeline writes is a published file, not a build artifact: it is committed, and nothing is generated from it at build time.

## The fence

A consumer's tests cannot hold a survey: the pipeline stretches whatever degrees it gets to the published lap length, so a point moved 20 m passes every test laid on the drawing.
`nix run .#geometry -- survey <word>` holds it instead, re-running the pipeline over the kept Overpass answer and failing unless it reproduces the published bytes exactly; `regenerate` does the same over every circuit, comparing every fenced property exactly and exempting `surveyed_at` alone.
CI runs both for every circuit and never passes `--write`: a fence that rewrites what it fences passes by construction.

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
A map gives its finish line no degrees, so where OpenStreetMap tags none at the line the authored place is read off the map's drawing laid over the survey; the config of each such circuit (Monza, Fuji, Imola, Suzuka) says how, and how near. Where the relation tags its own line, the map's Start Line Offset is its own check on the reading: the two nodes should stand that far apart along the lap, as São Paulo's tagged `start` and `finish` do at 60.04 m against the map's 60.2 m, as Barcelona's and COTA's tagged pair do at 127 against 128 and 296.6 against 297, and as the node behind Spa's lone `start` node does at 123.9 against 122.
A lone `start` node is the map's Start Line at Spa and at Imola, where the map's drawing puts its finish line 229 m before `start` against the 218 m Start Line Offset the map prints; which of the two lines a lone `start` names is the map's drawing's to say, and the config comment records it.
Every figure is kept twice, as `metres` and as the map printed it, because the print carries the precision the map was written to (0.01 m at Le Mans, whole metres elsewhere) and its decimal comma.
`lengths` and `lines` hold only what the map gives a distance for, every line measured from the finish line; `drawn` names what it draws without one, and lists such as Le Mans's timing loops are kept in the map's own order.
`sectors` and Le Mans's `zones` are the stretches the map colours, each bounded by the drawn labels its colour changes at.
A map's figures need not agree with one another: Lap by Pits should be the centreline less the track between Pit In and Pit Out plus the pit lane, and 2026's Fuji map misses that by 9 m and Barcelona's by 5.2 m. São Paulo's 2026 map misses it by 3 m and Spa's by 48 m, and at Spa Pit In - Pit Out (386.6 m) is all but the track between its own Pit In and Pit Out lines (386.4 m); the spec keeps what the map prints either way.
Suzuka's course guide prints its four sectors' lengths and no line's distance, and they add up to 5,808 m against the 5,807 m it prints for the lap: its lines are the sums of the lengths before them, and its fourth sector is the 1,083 m the lap leaves, not the 1,084 m printed. It prints no pit lane figure at all, so its spec carries none.

**Open: where Suzuka's Sector 3 ends.** The course guide's printed lengths and its drawing disagree on where Sector 3 ends and Sector 4 begins, by some 110 m, and the spec keeps the printed lengths until race data settles it:

| Source | Sector 3 ends | S3 / S4 |
| --- | --- | --- |
| The printed lengths, S1 + S2 + S3 — **the spec's `intermediate3`** | 4,724 m | 2,130 / 1,083 m |
| The sector map's Sector 3 (SPEED TRAP) line, laid over the survey | about 4,835 m | about 2,240 / 970 m |
| The guide's words, "Umamusume 130R 200m手前": the main map's 200 m board before 130R | about 4,845 m | about 2,250 / 960 m |

The sector map's other lines agree with the printed lengths (`Circuit.suzuka`), so the question is the Sector 3 line alone, and moving it moves no other line.
The drawn line stands where the words put it, 200 m before 130R. At the printed 4,724 m it would stand some 320 m before 130R, further along the West Straight from the board than anything in the guide says. The printed lengths may have been measured along another line than the centreline, or the drawing and the words may be the ones out of date.
To settle it from a race: on the West Straight a car covers 110 m in about 1.3 s at 300 km/h, so a series' published sector times say which line it times to. Read the S3 and S4 times of laps by one car alongside its speed trap or its telemetry, or set the share of the lap each sector takes against the shares the two lines would give. If the drawn line is the one timed to, `lines.intermediate3.metres` becomes that figure (keeping `sums` honest, as a line read off the drawing rather than summed), the drawing's reading is recorded here in place of this note, and `regenerate suzuka --write` re-lays the sectors.

## The heights

`elevation <word> --fetch` samples the places a survey walks (`Elevation.placesOf`) from the source the circuit's config names, and keeps the source's own values as `circuits/<word>/elevation.json`.
**A place whose height is kept is not asked for again**, and a run that fails half way keeps what it got: `--fetch` again asks for the rest. To sample a whole circuit anew, as when its source publishes a newer model, delete the file first.
A source that refuses a request (a 4xx other than 429) is not asked again; one that answers 429 is left alone for as long as its `Retry-After` says, or 30 seconds. `Retry-After` accepts delay-seconds and an RFC 1123 HTTP-date (for example `Wed, 21 Oct 2026 07:28:00 GMT`); other HTTP-date spellings are treated as absent. A date is rounded up so the next request is not sent before the named time. A named wait longer than 300 seconds stops the retry rather than making the run sleep that long; 5xx and transport failures otherwise get at most three attempts with backoff.

`elevation.json` is replaced by an atomic rename. A malformed existing file is refused rather than silently discarded; repair or remove it before running `--fetch` again.
The survey and the fence read them as they read the kept answer; how they are despiked, smoothed and thinned is `Survey.laidOut`'s, and a circuit keeping none is drawn without heights.

Surroundings have a separate cache, `circuits/<word>/surroundings-elevation.json`, so sampling roads and buildings never makes a later lap fetch discard them. Published geometry and surroundings files, like the cache, are replaced by atomic rename. Run `surroundings-elevation <word> --fetch --write` to add heights to the published GeoJSON. By default the command reads that GeoJSON rather than asking OpenStreetMap; `--answer <file>` lays from a kept surroundings Overpass answer instead. `--plan` reports the places, missing samples and estimated requests without asking a service or writing files. `--max-requests <N>` refuses before the first request when that estimate exceeds `N`; the estimate excludes retries. Fetch progress is written to stderr, with the initial and final counts and intermediate counts every 1,000 newly fetched samples (measured from the cache's initial count). `--fetch` asks only the terrain source for places not already kept, reuses the lap samples asked at exactly the same places, and checkpoints partial answers. Without `--fetch`, it checks the cache and never reaches a service. It is deliberately not part of the ordinary `surroundings` refresh or the CI fence: walking every road at 10 m can require thousands of requests on the one-place sources (Barcelona's ICGC, and GSI's API), so height sampling is an explicit, per-circuit operation. Commit the cache and the heighted GeoJSON together.

**A circuit's surroundings may name another source than its lap** (`surroundingsElevation` in `src/Circuit.flix`). Suzuka's are read off GSI's elevation tiles, at most 223 requests where the elevation API its lap was sampled from takes 11,319 and shuts out an address that leans on it. The two are one model: a tile's pixel is the height the API answers, before the API rounds it to 0.1 m (`Elevation.GsiTiles`). Samples of one service are never reused for the other, since each cache names a single source.

**A kept height is what its source answers at the place it is kept under, whatever it was asked with**, so asking again answers it again until the source changes. Two things are held for that: a request carries no more places than its source reads one by one (`Elevation.Geopf.batch` — IGN's reads coarser past some thirty), and a height is kept only under the degrees it was asked at. `elevation-check <word>` asks the kept places again and names what moved; it is how a source's new model is noticed. `--every 50` asks for one place in fifty, which is what the sources answering one place a request need.

**Imola's model stops short of its surroundings**: Regione Emilia-Romagna's covers the lap and some three quarters of the places round it. Those it holds no height at are kept as `without` in `surroundings-elevation.json`, so that they are neither asked for again nor mistaken for places never asked for, and are drawn without a height; `elevation-check` asks for them too, and says if the model has come to hold them. The service leaves such a place out of its answer without a word, so every request also asks for Imola's finish line, and an answer without that is a failure. Only a source named in `Elevation.leavesOut` is read so, and never a lap.

**São Paulo's source is a point cloud no service answers a place of**, so `--fetch` finds the few of the city's 5,544 LiDAR tiles the lap stands on by the extents in the tiles' headers, then streams those through `laszip4j` (LGPL-2.1) and keeps only the ground returns near a place; no tile is written to disk.
The headers are kept in `circuits/sao_paulo/lidar-tiles.json`, each with the ETag the bucket lists its tile under. A run asks for the listing (six requests) and reads only the headers of tiles that are new or whose ETag has changed. Reading them all, at three seconds each, takes over four hours; it is kept every twenty headers, so a run that stops goes on from there. The tiles are streamed at the same pace.
The places are found on the tiles' SIRGAS 2000 / UTM 23S grid by `proj4j` (Apache 2.0); those two are the project's only Maven dependencies. The heights calculated so far are checkpointed before each further tile is read, so a later tile or place failure does not discard them.
A height there is the median of the ground returns within 1 m of the place, or 1.5 m under a bridge, so it is read here rather than taken off a model; `resolution_m` says which radius.
Most of the surroundings' places are buildings, and no ground returns from under a roof, so the surroundings look further where 1.5 m holds none: 3, 5, 10, then 25 m (`Elevation.Pmsp.wideRadii`). The further the radius, the less the height is that of the place itself on a slope.

**The samples are keyed by the degrees they were asked at.** An answer re-fetched with any node moved leaves that place unsampled, and the survey and the fence refuse the circuit until `elevation <word> --fetch` samples it again; re-fetching an answer and re-sampling it are one change.

**Sampling a circuit adds points to its drawing**: a crest or a dip on a line straight on the plan is a point the thinning keeps.

**Where the lap passes over its own track or a road, it is decked**, since a terrain model reads the ground beneath, a pit too wide for `despiked`: the lap's own crossings are found on its line, and anything else it passes over is a place its config names (`decks`); how is `Survey.bridged`'s.

## The viewer

`viewer/` is an Elm app bundled by Vite (`vite-plugin-elm`), laid out as elm-motorsport-analysis's `app/` is. `nix run .#viewer` installs its packages (`pnpm install --frozen-lockfile`) and starts Vite's dev server over the working tree: every `geometry/<word>.geojson` and `circuits/<word>/` there is listed, read again on every request, so a geometry rewritten by `survey --write` is looked at by reloading the page.
`nix run .#viewer-build` writes the bundle into `viewer/dist/` with those files as they stand then — `circuits.json`, `geometry/`, `circuits/<word>/spec.json` and, with `--base`, `base/` — so it is a static site that needs no server of its own (`pnpm -C viewer preview` serves it).
The circuit is named by the URL's fragment (`#le_mans`).

- **The drawing** is elm-motorsport-analysis's `Motorsport.Chart.Tracker3d` ported without the race: the lap raised on its heights, seen through a perspective camera, projected through the file's own `frame` with the same `Geodesy`/`Shape`/`Relief` a consumer uses. Drag to turn, right- or shift-drag to pan, scroll to zoom; the heights can be drawn up to ten times over.
- **Over it**: the sectors in the spec's colours, every line the spec places, the pit lane, every surveyed point, arrows that say which way the lap runs, and a cursor round the lap shared with the height profile below.
- **The checks** in the sidebar read the file against this README's profile and against its spec — metres, closure, lap length, sectors against the intermediate lines, heights per point, the `direction` against the way the line actually runs, the steepest gradient over 20 m, the widest gap between points, whether the pit lane meets the lap. They are questions for a reviewer, not the fence: `src/Geometry.flix` and `nix run .#fence` are what refuse.
- **`--base <ref>`** draws the geometry as that ref holds it (`git show`) beside the working tree's, dashed orange, in the 3D drawing and the profile — `--base main` on a branch that moves a circuit shows what moved. `diff` measures the move; this shows it.

`viewer/data.ts` is the one reading of those files, behind both the dev server and the build (`vite.config.ts`'s `circuit-data` plugin): it answers only those paths and only for a word of `[a-z0-9_]`, and the dev server listens on 127.0.0.1 alone. `--base` reaches Vite as `VIEWER_BASE`.

## The surroundings

`surroundings <word> --fetch --write` asks OpenStreetMap for every way tagged `highway`, `building`, `amenity=parking` or `natural=water` in a box round the lap, and lays `surroundings/<word>.geojson` from the answer (`Overpass.Query.surroundings`):

```
[out:json][timeout:90];(way["highway"](<box>);way["building"](<box>);way["amenity"="parking"](<box>);way["natural"="water"](<box>););out geom;
```

**The box is the published geometry's** (`Surroundings.Lay.extentOf`), so the geometry is laid first.

**No Overpass answer is kept for them**; the fence reads each file against the profile and its geometry's box instead (`Surroundings.flix` says why). Surrounding height samples are kept separately as described above; a heighted file is also reapplied against that cache, with no network.

**To refresh them**, ask again and lay the file down: `surroundings <word> --fetch` alone answers whether today's answer moves a way in the published file (a `surveyed_at` that moved alone is no change), and `--fetch --write` writes it. With no word, `surroundings` reads every circuit. The runners are those of every other question (below). When none of them answers, fetch by hand from any Overpass runner the question `surroundings <word> --question` prints — the box the geometry asks for today, which is not the published file's `extent` once the lap has moved — and lay from it: `surroundings <word> --answer <file> --write`. `--fetch --answer <file>` keeps what the runner answered at `<file>`, to read.

A runner can answer from a database months old (`Overpass.runners`): a refresh that lands an older `surveyed_at` than the file it replaces is worth asking again.

If the published file already has heights, a refresh reapplies the surrounding cache when it covers the fresh answer. If a new road or area is not covered, the refresh refuses rather than silently stripping the heights; run `surroundings-elevation <word> --fetch --write` to sample the missing places and lay the file again.

## The probe, and OpenStreetMap's answers

`Overpass.flix` spells the runners and what follows a failure once, for the probe's question, the survey's and the surroundings' alike; its `flix test` pins that only the survey asks for `node(w)`.

| a runner answers | the run |
|---|---|
| 400 (a syntax error) | gives the question up, and asks no other runner |
| 406 (this client is banned) | warns, asks the next runner at once, and asks this one nothing more |
| 429 (too many questions), 5xx, nothing at all, a 200 that is no whole JSON | rests 30 seconds and asks again, twice each runner |
| 200 with a `remark` (out of time or memory), any other status | asks the next runner at once |

A 406 from overpass-api.de is a ban its operators placed by hand: ask them about it before running again, and do not change the User-Agent to pass it ([the operators' own words](https://github.com/drolbr/Overpass-API/issues/791)).

`Service.flix` spells a run's name, its pace and the reading of what a service answered with, for Overpass and the elevation sources alike. `Service.pace()` waits 3 seconds between requests.
**A proxy answers a timed-out request as 200 with an HTML page**, so that reading — beside `Geodesy.earthMetres` — is held to one spelling by `test/check-sources.mjs`: a second reading asking only the status would hand HTML on as a geometry.

## Wiring a test cannot see

**The runner changes directory.** `flix` must start where `flix.toml` is, while a reader names paths from wherever they stand, so the flake exports `GEOMETRY_FROM` as the directory the command was asked from and `Util/Files.flix` resolves every path there. Rename the variable in either place and every typed path is a file not found.

**A file that will not read is a failure, not an absence.** `Util/Files.flix`'s `exists` and `isDirectory` answer a stat that answers nothing as a failure rather than `false`: an unreadable kept answer must not read as a circuit "not surveyed yet", nor an unlistable published directory as a warning with nothing to say, both of which would exit 0. `test/check-sources.mjs` holds that shape, because no test here meets a file.

**The repository's layout is said once, in `Circuit.flix`**: the input directory, the published directory and the names a circuit's directory keeps its inputs under. The warning listing kept files that answer no circuit reads those functions; a name spelled again beside a writer is a directory the warning stops calling out. `TestCircuit` holds a circuit's geometry path to its word.

**One place decides an exit code**: every command is `arguments` over its own flag table and `asking` over its readings, and `Cli.Args.comeTo` turns either into a code. A `Verdict` — the drawing moved — is the negative answer the reader came for, said on stdout at 1; `Failed` is a run that never got to answer, said on stderr.
`--help` is a value in `Parsed`, so `TestUsage.flix` asserts which answer a run of tokens comes to without running anything.

Every tool is the asking and the reading of an answer; the asking stays in the command, and the reading sits in a module that opens nothing, so `nix run .#test` hands it a fixture.
What is judged against the repository's real bytes is the fence.
