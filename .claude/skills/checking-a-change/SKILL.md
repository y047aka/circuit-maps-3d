---
name: checking-a-change
description: Check a change to circuit-maps-3d before it is proposed — run the tests, the fence and the viewer's checks, measure any moved geometry with diff, and fill the pull request template. Use before committing or opening a pull request, after any change to circuits/, geometry/, src/ or test/.
---

# Checking a change

Run every command from the repository root. Each exits 0 when it has nothing against the change.

| Command | What it says |
| --- | --- |
| `nix run .#test` | The readings off fixtures, and the source facts `test/check-sources.mjs` holds |
| `nix run .#fence` | Every kept answer reproduces its published bytes; every circuit's decisions read and answer for its config; open questions on stderr |
| `nix run .#check -- --json` | The viewer's checks over every published geometry; `"fail"` fails, `"warn"` is to be read |
| `nix run .#geometry -- survey <word> --json` | One circuit's fence, with what it `came_to` and, if refused, the `refusal` |
| `nix run .#geometry -- diff <old.geojson> <new.geojson> --json` | How far a moved geometry moved, in metres |

Prefer `--json` where a command takes it: the document carries `said`, the sentences a person would read, beside the figures. A run that never got to answer is `{"error": ...}` on stderr.

## Reading the result

- **The fence moved a circuit** — the bytes are a change for every consumer. Keep the old file, lay the new one with `--write` only if the move is meant, and give `diff`'s figures.
- **A refusal** — the survey says why the answer cannot be read; fix the config or the decision it names, never the reader.
- **An open question** — leave it open unless the evidence its `would_settle_it` names is in hand.

## The pull request

Data (`circuits/`, `geometry/`) and rules (everything else but `docs/`) travel in separate pull requests; CI refuses one that carries both. Fill `.github/pull_request_template.md`:

- **What changes** — data, rules or docs.
- **The fence** — what `nix run .#fence` said; "no byte moved", or `diff`'s figures.
- **Signatures** — for rules, every function whose effects changed, before and after.
- **Judgements** — for data, the decisions added or changed, by id.
- **Looked at** — `nix run .#viewer -- --base main` cannot be opened by an agent without a browser; say so rather than claiming a look.
