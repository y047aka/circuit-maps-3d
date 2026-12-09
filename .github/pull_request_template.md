## What changes

<!-- One of: data (a circuit's inputs and geometry), rules (the pipeline, its checks, how they are built and run), docs. Data and rules travel in separate pull requests: CI's `apart` job fails one carrying both. -->

## The fence

<!-- `nix run .#fence`: does every kept answer still reproduce the published bytes? A change meant to move no byte says so; one that moves a circuit gives `diff`'s figures for it. -->

## Signatures

<!-- For a rules change: every function whose effects changed, before and after. "None" if none did. -->

## Judgements

<!-- For a data change: each judgement made — which relation, which member the lap is timed from, where a line stands and how near — and what it rests on. -->

## Looked at

<!-- What was looked at in the viewer (`nix run .#viewer -- --base main`), and the sidebar's checks. -->
