import { defineConfig, type Plugin } from "vite";
import elmPlugin from "vite-plugin-elm";
import { mkdir, writeFile } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { Data } from "./data";

// The repository the viewer reads its circuits from: the directory above this one.
const root = resolve(import.meta.dirname, "..");

// A git ref whose geometries are drawn beside the working tree's, e.g. `main`.
// `nix run .#viewer -- --base <ref>` sets it.
const base = process.env.VIEWER_BASE || null;

// Serve (dev) and write out (build) the working tree's circuits at the paths
// the Elm app asks for: see `data.ts`.
function circuits(): Plugin {
  const data = new Data(root, base);
  let outDir = "dist";
  return {
    name: "circuit-data",
    async configResolved(config) {
      outDir = resolve(config.root, config.build.outDir);
      if (base !== null && !(await data.existsAt(base, null))) {
        throw new Error(`VIEWER_BASE=${base}: not a ref this repository knows`);
      }
    },
    configureServer(server) {
      server.middlewares.use(async (req, res, next) => {
        const path = decodeURIComponent((req.url ?? "/").split("?")[0]);
        try {
          const found = await data.answer(path);
          if (found === null) {
            // Under the data's own directories a miss is a 404, not the app's page.
            if (!/^\/(geometry|circuits|base)\//.test(path)) return next();
            res.statusCode = 404;
            res.end("not found");
            return;
          }
          // Every answer is the working tree as it stands now.
          res.setHeader("Content-Type", found.type);
          res.setHeader("Cache-Control", "no-store");
          res.end(found.body);
        } catch (error) {
          next(error);
        }
      });
    },
    async closeBundle() {
      for (const path of await data.paths()) {
        const found = await data.answer(path);
        if (found === null) continue;
        const target = join(outDir, path);
        await mkdir(dirname(target), { recursive: true });
        await writeFile(target, found.body);
      }
    },
  };
}

export default defineConfig({
  // Every path the app asks for is relative, so the bundle stands at any path it is served under.
  base: "./",
  // `debug: false` keeps the Elm time-travel debugger out of the dev server; a
  // production build optimizes regardless.
  plugins: [elmPlugin({ debug: false }), circuits()],
  server: { port: 8000, strictPort: true, host: "127.0.0.1" },
  preview: { port: 8000, strictPort: true, host: "127.0.0.1" },
  build: { outDir: "dist", emptyOutDir: true },
});
