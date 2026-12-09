// Data and rules travel in separate pull requests (docs/concept.md).
//
//   node .github/apart.mjs <base>
//
// names every file changed between <base> and HEAD by its kind and fails when a
// change carries data and rules together. Data is a circuit's own: its inputs under
// `circuits/` and its published geometry under `geometry/`. Docs — `docs/`, the
// Markdown at the root and the skills under `.claude/` — travel with either. Every
// other file is a rule: a change to it is a change to every circuit at once.
//
// A pull request that must carry both is merged by the owner bypassing the ruleset,
// deliberately and on the record, as a change to the rules already is.

import { execFileSync } from "node:child_process";

const base = process.argv[2];
if (!base) {
  console.error("usage: node .github/apart.mjs <base>");
  process.exit(2);
}

let changed;
try {
  changed = execFileSync("git", ["diff", "--name-only", `${base}...HEAD`], { encoding: "utf8" })
    .split("\n")
    .filter((line) => line !== "");
} catch (error) {
  console.error(`the changes since ${base} could not be listed: ${error.message}`);
  process.exit(2);
}

export const kindOf = (path) =>
  path.startsWith("circuits/") || path.startsWith("geometry/")
    ? "data"
    : path.startsWith("docs/") || path.startsWith(".claude/") || /^[^/]+\.md$/.test(path)
      ? "docs"
      : "rules";

const kinds = { data: [], rules: [], docs: [] };
for (const path of changed) kinds[kindOf(path)].push(path);

const shown = (paths) => {
  const head = paths.slice(0, 8).map((path) => `  ${path}`);
  return paths.length > 8 ? [...head, `  and ${paths.length - 8} more`] : head;
};

for (const kind of ["data", "rules", "docs"]) {
  if (kinds[kind].length > 0) console.log([`${kind}: ${kinds[kind].length} file(s)`, ...shown(kinds[kind])].join("\n"));
}

if (kinds.data.length > 0 && kinds.rules.length > 0) {
  console.error(
    "This change carries data and rules together: send the circuits' files and the rules in separate pull requests, " +
      "or have the owner merge it bypassing the ruleset, on the record."
  );
  process.exit(1);
}
console.log(changed.length === 0 ? "nothing changed" : "one kind of change, or docs beside it");
