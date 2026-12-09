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
7. **The README's table** — the one list naming every circuit by hand.
8. **Verify** — follow the `checking-a-change` skill.

## A newer map

Replace the spec's figures, `season` and `issued`; `nix run .#geometry -- regenerate <word> --write`; then verify. A spec changed without its geometry fails the fence.

## What not to do

- Never edit `geometry/*.geojson` by hand: it is written by `survey --write` or `regenerate --write` alone.
- Never pass `--write` to make the fence pass. A survey that moves an existing circuit's bytes is its own change, measured with `diff`.
- Never take the finish line's place from OpenStreetMap or a third-party dataset without saying so in its decision (`"independent_of_openstreetmap": false`).
