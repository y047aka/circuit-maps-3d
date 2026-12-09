// The viewer, photographed: each circuit as the page draws it, with a fixed camera,
// as images an agent sets beside the series' circuit map.
//
//   node viewer/snapshot.mjs [--out <dir>] [word...]
//
// Serves the built viewer (`viewer/dist`, from `nix run .#viewer-build`) on a port of
// its own and has a headless Chromium (`$CHROMIUM`, or `chromium` on the path) take two
// pictures of every circuit the build holds a geometry for, or of the words named:
//
//   <word>.png        the page as it opens: the lap raised in 3D, its lines labelled,
//                     the pit lane, the height profile and the sidebar's checks
//   <word>-plan.png   the same, straight down with north up (`#<word>/plan`), the
//                     drawing a map's is laid against
//
// into `snapshots/` or the directory named. The camera is the page's own initial one, so
// a picture is the same picture until the geometry or the viewer changes. A page that
// does not draw its circuit fails the run: the picture would show an error, not a lap.
//
// Exits 0 with every picture taken, 1 when a page did not draw, 2 when the run itself
// could not start.

import { execFile } from "node:child_process";
import { createServer } from "node:http";
import { mkdir, readFile, stat } from "node:fs/promises";
import { extname, join, normalize, resolve, sep } from "node:path";
import { promisify } from "node:util";

const run = promisify(execFile);
const here = new URL(".", import.meta.url).pathname;
const dist = join(here, "dist");
const chromium = process.env.CHROMIUM || "chromium";
const WIDTH = 1600;
const HEIGHT = 1000;

const args = process.argv.slice(2);
let out = "snapshots";
const words = [];
for (let i = 0; i < args.length; i++) {
  if (args[i] === "--out") out = args[++i] ?? fail("--out needs a directory");
  else if (args[i].startsWith("-")) fail(`no flag ${args[i]}: [--out <dir>] [word...]`);
  else words.push(args[i]);
}

function fail(why) {
  console.error(why);
  process.exit(2);
}

const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".json": "application/json", ".geojson": "application/json" };

// The built page and the files the build laid beside it, and nothing outside it.
const server = createServer(async (request, response) => {
  const path = decodeURIComponent(new URL(request.url, "http://localhost").pathname);
  const file = normalize(join(dist, path === "/" ? "index.html" : path));
  if (!file.startsWith(dist + sep)) {
    response.writeHead(403).end();
    return;
  }
  try {
    const body = await readFile(file);
    response.writeHead(200, { "content-type": types[extname(file)] ?? "application/octet-stream" }).end(body);
  } catch {
    response.writeHead(404).end();
  }
});

try {
  await stat(join(dist, "index.html"));
} catch {
  fail(`${dist} holds no built viewer: run nix run .#viewer-build first`);
}

const manifest = JSON.parse(await readFile(join(dist, "circuits.json"), "utf8"));
const drawn = manifest.circuits.filter((entry) => entry.geometry).map((entry) => entry.word);
const unknown = words.filter((word) => !drawn.includes(word));
if (unknown.length > 0) fail(`no geometry is built for ${unknown.join(", ")}: built are ${drawn.join(", ")}`);
const picked = words.length > 0 ? words : drawn;

await new Promise((ready) => server.listen(0, "127.0.0.1", ready));
const origin = `http://127.0.0.1:${server.address().port}/`;
await mkdir(out, { recursive: true });

// Chromium's own headless switches: a fixed window, virtual time long enough for the
// page to fetch its files and draw, and no sandbox, since the page is our own build
// served from this machine.
const flags = [
  "--headless",
  "--no-sandbox",
  "--disable-gpu",
  "--hide-scrollbars",
  "--force-device-scale-factor=1",
  `--window-size=${WIDTH},${HEIGHT}`,
  "--virtual-time-budget=15000",
];

let failed = 0;
for (const word of picked) {
  for (const [fragment, name] of [[word, `${word}.png`], [`${word}/plan`, `${word}-plan.png`]]) {
    const url = `${origin}#${fragment}`;
    const { stdout: dom } = await run(chromium, [...flags, "--dump-dom", url], { maxBuffer: 64 * 1024 * 1024 });
    if (!dom.includes("Circuit in 3D")) {
      console.error(`${word}: #${fragment} drew no circuit`);
      failed++;
      continue;
    }
    const picture = resolve(out, name);
    await run(chromium, [...flags, `--screenshot=${picture}`, url]);
    console.log(`${word}: ${picture}`);
  }
}

server.close();
process.exit(failed > 0 ? 1 : 0);
