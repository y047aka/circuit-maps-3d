/**
 * The files the viewer reads, off the repository's working tree: the one
 * reading behind both the dev server (answered on each request, so a geometry
 * rewritten by `survey --write` shows on the next reload) and the build (written
 * into `dist/` as it stands then).
 *
 *   circuits.json              the circuits there are: every `geometry/<word>.geojson`
 *                              and every `circuits/<word>/`
 *   geometry/<word>.geojson    the published geometry
 *   circuits/<word>/spec.json  its spec
 *   base/<word>.geojson        with a base ref, the geometry as that ref holds it
 *                              (`git show`), drawn beside it for comparison
 *
 * Only those paths are answered, and only for a word of `[a-z0-9_]`.
 */

import { execFile } from "node:child_process";
import { readdir, readFile, stat } from "node:fs/promises";
import { join } from "node:path";
import { promisify } from "node:util";

const run = promisify(execFile);
const WORD = /^[a-z0-9_]+$/;

export type Entry = { word: string; geometry: boolean; spec: boolean; base: boolean };
export type Manifest = { base: string | null; circuits: Entry[] };
export type Answer = { body: string | Buffer; type: string };

export class Data {
  constructor(
    readonly root: string,
    readonly base: string | null,
  ) {}

  /** Whether `ref` names a commit, or with a path, whether that commit holds it. */
  async existsAt(ref: string, path: string | null): Promise<boolean> {
    const spec = path === null ? `${ref}^{commit}` : `${ref}:${path}`;
    try {
      await run("git", ["-C", this.root, "cat-file", "-e", spec]);
      return true;
    } catch {
      return false;
    }
  }

  async manifest(): Promise<Manifest> {
    const words = new Set<string>();
    for (const name of await namesIn(join(this.root, "geometry"))) {
      if (name.endsWith(".geojson")) words.add(name.slice(0, -".geojson".length));
    }
    for (const entry of await directoriesIn(join(this.root, "circuits"))) words.add(entry);
    const base = this.base;
    const circuits = await Promise.all(
      [...words]
        .filter((word) => WORD.test(word))
        .sort()
        .map(async (word) => ({
          word,
          geometry: await isFile(join(this.root, "geometry", `${word}.geojson`)),
          spec: await isFile(join(this.root, "circuits", word, "spec.json")),
          base: base !== null && (await this.existsAt(base, `geometry/${word}.geojson`)),
        })),
    );
    return { base, circuits };
  }

  /** What a path under the viewer is answered with, or `null` where it is not one of the viewer's. */
  async answer(path: string): Promise<Answer | null> {
    const parts = path.replace(/^\/+|\/+$/g, "").split("/");
    const geojsonWord = (name: string) => name.endsWith(".geojson") && WORD.test(name.slice(0, -".geojson".length));

    if (path === "/circuits.json") {
      return { body: JSON.stringify(await this.manifest()), type: "application/json" };
    }
    if (parts.length === 2 && parts[0] === "geometry" && geojsonWord(parts[1])) {
      return file(join(this.root, "geometry", parts[1]), "application/geo+json");
    }
    if (parts.length === 3 && parts[0] === "circuits" && WORD.test(parts[1]) && parts[2] === "spec.json") {
      return file(join(this.root, "circuits", parts[1], "spec.json"), "application/json");
    }
    if (this.base !== null && parts.length === 2 && parts[0] === "base" && geojsonWord(parts[1])) {
      try {
        const { stdout } = await run("git", ["-C", this.root, "show", `${this.base}:geometry/${parts[1]}`], {
          encoding: "buffer",
          maxBuffer: 64 * 1024 * 1024,
        });
        return { body: stdout, type: "application/geo+json" };
      } catch {
        return null;
      }
    }
    return null;
  }

  /** Every path the viewer can ask for, as the manifest stands now. */
  async paths(): Promise<string[]> {
    const { circuits } = await this.manifest();
    return [
      "/circuits.json",
      ...circuits.flatMap((c) => [
        ...(c.geometry ? [`/geometry/${c.word}.geojson`] : []),
        ...(c.spec ? [`/circuits/${c.word}/spec.json`] : []),
        ...(c.base ? [`/base/${c.word}.geojson`] : []),
      ]),
    ];
  }
}

/** Whether a path names a file. A path that does not answer at all is a failure, not an absence. */
async function isFile(path: string): Promise<boolean> {
  try {
    return (await stat(path)).isFile();
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return false;
    throw error;
  }
}

async function namesIn(dir: string): Promise<string[]> {
  try {
    return await readdir(dir);
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return [];
    throw error;
  }
}

async function directoriesIn(dir: string): Promise<string[]> {
  try {
    return (await readdir(dir, { withFileTypes: true })).filter((e) => e.isDirectory()).map((e) => e.name);
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return [];
    throw error;
  }
}

async function file(path: string, type: string): Promise<Answer | null> {
  try {
    return { body: await readFile(path), type };
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return null;
    throw error;
  }
}
