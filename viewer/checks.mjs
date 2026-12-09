// The viewer's checks with no browser (`nix run .#check [--json] [word...]`): every
// published geometry, or the words named, read by `Circuit.Checks` -- the Elm the
// viewer's page runs, compiled by `elm make src/Headless.elm` into the file named by
// `HEADLESS_ELM` -- and the answer printed.
//
// A second implementation beside the pipeline's own refusals (`src/Geometry.flix`),
// in another language: it fails the run only on a `fail`. A `warn` is a question for
// whoever reviews the change, so it is printed and the run still passes.
//
// Exit: 0 with no `fail`; 1 with one, the checks on stdout; 2 when it could not run
// at all (an unknown word, a worker that did not answer), the reason on stderr.
//
// It reads `geometry/` and `circuits/` under the directory it is started in, and
// writes nothing.

import { existsSync, readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";

const usage = "usage: check [--json] [word...]";

function stop(reason) {
  process.stderr.write(`${reason}\n`);
  process.exit(2);
}

const args = process.argv.slice(2);
const json = args.includes("--json");
const named = args.filter((a) => a !== "--json");
if (named.some((a) => a.startsWith("-"))) stop(usage);

const published = readdirSync("geometry")
  .filter((name) => name.endsWith(".geojson"))
  .map((name) => name.slice(0, -".geojson".length))
  .sort();
const unknown = named.filter((word) => !published.includes(word));
if (unknown.length > 0) stop(`no geometry/<word>.geojson for: ${unknown.join(", ")}\n${usage}`);
const words = named.length > 0 ? named : published;

const given = words.map((word) => {
  const spec = join("circuits", word, "spec.json");
  return {
    word,
    geometry: readFileSync(join("geometry", `${word}.geojson`), "utf8"),
    spec: existsSync(spec) ? readFileSync(spec, "utf8") : null,
  };
});

const compiled = process.env.HEADLESS_ELM;
if (!compiled) stop("HEADLESS_ELM names no compiled worker: run this through `nix run .#check`");
// `elm make` writes a script that sets `this.Elm`; as an ES module this file has no
// `this`, so the script is run with one.
const scope = {};
new Function(readFileSync(compiled, "utf8")).call(scope);

const answer = await new Promise((resolve) => {
  const app = scope.Elm.Headless.init({ flags: given });
  app.ports.checked.subscribe(resolve);
});
if (answer.error) stop(`the worker did not read what it was given: ${answer.error}`);

const failed = answer.some((c) => c.checks.some((check) => check.status === "fail"));

if (json) {
  process.stdout.write(`${JSON.stringify(answer, null, 2)}\n`);
} else {
  const mark = { pass: "ok  ", warn: "WARN", fail: "FAIL", info: "    " };
  for (const { word, checks } of answer) {
    process.stdout.write(`${word}\n`);
    for (const { status, title, detail } of checks) {
      const said = detail ? `: ${detail}`.replaceAll("\n", "\n         ") : "";
      process.stdout.write(`  ${mark[status]} ${title}${said}\n`);
    }
  }
  const count = (status) => answer.reduce((n, c) => n + c.checks.filter((k) => k.status === status).length, 0);
  process.stdout.write(`${answer.length} circuits: ${count("fail")} fail, ${count("warn")} warn\n`);
}

process.exit(failed ? 1 : 0);
