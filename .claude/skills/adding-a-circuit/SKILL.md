---
name: adding-a-circuit
description: Add a circuit to circuit-maps-3d, or take a newer circuit map for one already here — write its spec, probe OpenStreetMap, author circuits/<word>/config.json and decisions.json, keep the evidence and lay the geometry. Use when asked to add, survey or re-survey a circuit, or to read a new season's map into a spec.
---

# Adding a circuit

`docs/adding-a-circuit.md` is the procedure, and this skill changes with it, in the same commit. Read it before the first step; what follows is how an agent walks it.

A circuit's change is **data**: `circuits/<word>/` and `geometry/<word>.geojson`, and nothing under `src/`, `test/`, `.github/` or the flake. If a step seems to need a change to the rules, stop and say so: that is its own pull request.

## Steps

1. **Choose the word** — snake_case, the stem the consumer's round ids share. It must not name a directory already under `circuits/`.
2. **Spec** — `circuits/<word>/spec.json`, read by hand off the series' circuit map in the shape the other specs keep. The map itself is never committed. Check every `printed` figure reads as its `metres`, and Lap by Pits against the centreline; a miss is recorded, not corrected.
3. **Probe** — `nix run .#geometry -- probe <lat>,<lon> --json [--radius <km>]`. Choose the relation by its length against the spec's centreline, and read how it tags the start/finish line. An empty answer means a box grounding.
4. **Config** — `circuits/<word>/config.json`: figures only, copied in shape from a circuit grounded the same way (`cota` for a relation with a tagged finish, `monza` for one without, `fuji` for a box). `Circuit.configOf` refuses a key it does not know.
5. **Decisions** — `circuits/<word>/decisions.json`: one decision for each of `box`, `pit`, `bypassed`, `decks`, `timing_line`, and `timed_from` beside a relation, that the config holds; the fence refuses a figure no decision is about. Say what each `rests_on`, what it was `checked_against`, the `residuals_m` and `good_to_m`, and whether the check is `independent_of_openstreetmap`. What is not settled stays `"open"` with `would_settle_it`; never settle a question by guessing.
6. **Evidence** — `nix run .#geometry -- survey <word> --fetch --json`. A refusal names its `kind` and the ways by id: read them and adjust the config (a box loosely authored is narrowed by its refusals). Then `elevation <word> --fetch` where the config names a source, then `survey <word> --write`.
7. **The finish line's place, where nothing tags it** — author `timing_line` first by eye, lay the survey, then read points off the map image the person supplied into `circuits/<word>/fit.json` (matched places with their degrees, drawn lines by spec name, all in the image's pixels) and run `nix run .#geometry -- fit <word> --json`. Move `timing_line` to the `zero`'s `lat`/`lon`, `survey <word> --write` again, and fit again until the zero stands near nought; its residuals go in the `timing-line-place` decision. Never commit the image.
8. **The README's table** — the one list naming every circuit by hand.
9. **Verify** — follow the `checking-a-change` skill, and look at `nix run .#snapshot -- <word>`'s pictures beside the map: `<word>-plan.png` is drawn north up, as most maps are not — turn one in your reading, not the other.

## A newer map

Replace the spec's figures, `season` and `issued`; `nix run .#geometry -- regenerate <word> --write`; then verify. A spec changed without its geometry fails the fence.

## What not to do

- Never edit `geometry/*.geojson` by hand: it is written by `survey --write` or `regenerate --write` alone.
- Never pass `--write` to make the fence pass. A survey that moves an existing circuit's bytes is its own change, measured with `diff`.
- Never take the finish line's place from OpenStreetMap or a third-party dataset without saying so in its decision (`"independent_of_openstreetmap": false`).
