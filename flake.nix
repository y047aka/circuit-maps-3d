{
  description = "Circuit maps from OpenStreetMap: one surveyed GeoJSON per circuit, with heights, and the pipeline that lays them";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils, ... }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};

        flix = pkgs.flix.overrideAttrs (old: rec {
          version = "0.79.0";
          src = pkgs.fetchurl {
            url = "https://github.com/flix/flix/releases/download/v${version}/flix.jar";
            hash = "sha256-j60qoJVnp+2rzEP0EB+mGZEx3ywikp4AHIdlnXZPbc8=";
          };
        });

        # `flix` has to be started where `flix.toml` is, while a reader names paths
        # from wherever they stand: `GEOMETRY_FROM` is that directory, and
        # `Util/Files.flix` resolves every path against it.
        mkGeometryApp = name: runtimeInputs: cmd:
          pkgs.writeShellApplication {
            inherit name;
            runtimeInputs = [ flix pkgs.git ] ++ runtimeInputs;
            text = ''
              export GEOMETRY_FROM="$PWD"
              cd "$(git rev-parse --show-toplevel)"
              ${cmd}
            '';
          };

        # The pipeline compiled once and kept. `flix run` compiles on every run, some
        # 10 s, where the compiled jar answers in well under one, and an agent runs the
        # pipeline dozens of times a session. `kept_jar` sets `jar` to the jar compiled
        # from the sources as they stand, compiling it first if it is not kept yet.
        # It is kept under the user's cache, named by a digest of everything compiled
        # into it: the Flix it was built by, every `.flix` under `src/`, `flix.toml` and
        # `packages.lock`. A changed source is so a new jar, never a stale one, and
        # checkouts at one revision share it; a jar unused for 14 days is removed.
        # Called as a statement, not in `$(...)`, so a failed compile stops the run.
        jarInputs = [ pkgs.jre pkgs.coreutils pkgs.findutils pkgs.util-linux ];
        keptJar = ''
          kept_jar() {
            local digest cache
            digest=$({
              echo "${flix}"
              find src -type f -name '*.flix' -print0 | LC_ALL=C sort -z | xargs -0 sha256sum
              sha256sum flix.toml packages.lock
            } | sha256sum | cut -c1-16)
            cache="''${XDG_CACHE_HOME:-$HOME/.cache}/circuit-maps-3d"
            jar="$cache/geometry-$digest.jar"
            mkdir -p "$cache"
            exec 9>"$cache/.lock"
            flock 9
            if [ ! -f "$jar" ]; then
              echo "compiling the pipeline into $jar" >&2
              rm -f artifact/*.jar
              flix build-fatjar >&2
              cp artifact/*.jar "$jar.part"
              mv "$jar.part" "$jar"
              find "$cache" -name 'geometry-*.jar' -mtime +14 -delete
            fi
            exec 9>&-
            touch "$jar"
          }
        '';

        geometryApp = mkGeometryApp "geometry" jarInputs ''
          ${keptJar}
          kept_jar
          java -jar "$jar" "$@"
        '';

        # `flix test` reads fixtures; `check-sources.mjs` reads the project's own
        # sources for the facts no pure @Test can reach.
        testApp = mkGeometryApp "test" [ pkgs.nodejs_26 ] "flix test && node test/check-sources.mjs";

        # Every kept answer re-surveyed against the published bytes, never with
        # `--write`: a fence that rewrites what it fences passes by construction.
        # Compiled once, by `kept_jar`, for every run it makes.
        fenceApp = mkGeometryApp "fence" jarInputs ''
          ${keptJar}
          kept_jar
          words=$(find circuits -mindepth 2 -maxdepth 2 -name overpass.json | cut -d/ -f2 | sort)
          for word in $words; do
            java -jar "$jar" survey "$word"
          done
          java -jar "$jar" regenerate
        '';

        # The viewer, `viewer/`: an Elm app bundled by Vite, the only npm project here.
        # `viewer` is Vite's dev server, reading the working tree's circuits on every
        # request; `viewer-build` type-checks and writes the bundle, with the circuits
        # as they stand, into `viewer/dist`. `--base <ref>` draws that ref's geometries
        # beside the working tree's; every other argument is Vite's (`--port`, `--open`).
        mkViewerApp = name: script: mkViewerAppWith name [ ] script;
        mkViewerAppWith = name: extra: script:
          mkGeometryApp name ([ pkgs.nodejs_26 pkgs.pnpm pkgs.elmPackages.elm ] ++ extra) ''
            base=""
            rest=()
            while [ $# -gt 0 ]; do
              case "$1" in
                --base) base="''${2:?--base needs a ref}"; shift 2 ;;
                *) rest+=("$1"); shift ;;
              esac
            done
            export VIEWER_BASE="$base"
            cd viewer
            pnpm install --frozen-lockfile --silent
            ${script}
          '';

        # The viewer's checks with no browser: `Circuit.Checks`, the Elm the page runs,
        # compiled into a worker (`viewer/src/Headless.elm`) and run by Node over every
        # published geometry, or the words named. Fails on a `fail` only; `--json` for
        # an agent. A second reading beside the pipeline's, in another language.
        checkApp = mkGeometryApp "check" [ pkgs.nodejs_26 pkgs.elmPackages.elm pkgs.coreutils ] ''
          built=$(mktemp -d)
          trap 'rm -rf "$built"' EXIT
          (cd viewer && elm make src/Headless.elm --optimize --output "$built/headless.js" >&2)
          HEADLESS_ELM="$built/headless.js" node viewer/checks.mjs "$@"
        '';

        viewerApp = mkViewerApp "viewer" ''pnpm start "''${rest[@]}"'';
        viewerBuildApp = mkViewerApp "viewer-build" ''pnpm run typecheck && pnpm run build "''${rest[@]}"'';

        # The viewer photographed with no person at it: the build, served, and a
        # headless Chromium taking each circuit as the page opens and straight down
        # (`viewer/snapshot.mjs`), into `snapshots/` or `--out <dir>`. `--base <ref>`
        # draws that ref's geometries beside, as the viewer does.
        snapshotApp = mkViewerAppWith "snapshot" [ pkgs.chromium ] ''
          pnpm run build >&2
          cd ..
          CHROMIUM=chromium node viewer/snapshot.mjs "''${rest[@]}"
        '';

        # What a consumer reads: the geometries, and each circuit's spec laid
        # out flat beside them as `specs/<word>.json`.
        data = pkgs.runCommand "circuit-maps-3d-data" { } ''
          mkdir -p $out/specs
          cp -r ${./geometry} $out/geometry
          for dir in ${./circuits}/*/; do
            word=$(basename "$dir")
            cp "$dir/spec.json" "$out/specs/$word.json"
          done
        '';

      in {
        packages.default = data;

        devShells.default = pkgs.mkShell {
          buildInputs = [ flix pkgs.nodejs_26 pkgs.pnpm pkgs.elmPackages.elm pkgs.elmPackages.elm-format ];
        };

        apps = {
          geometry = { type = "app"; program = "${geometryApp}/bin/geometry"; meta.description = "The geometry pipeline, one word at a time: survey | diff | regenerate | elevation | probe (paths resolve from where the command is run)"; };
          test     = { type = "app"; program = "${testApp}/bin/test";         meta.description = "flix test, then test/check-sources.mjs: no network, no files written"; };
          fence    = { type = "app"; program = "${fenceApp}/bin/fence";       meta.description = "Re-survey every kept Overpass answer and fail unless it reproduces the published geometry"; };
          check    = { type = "app"; program = "${checkApp}/bin/check";       meta.description = "The viewer's checks (Circuit.Checks) over every published geometry, no browser; fails on a fail only ([--json] [word...])"; };
          viewer   = { type = "app"; program = "${viewerApp}/bin/viewer";     meta.description = "Vite dev server for the viewer: the working tree's circuits in 3D on 127.0.0.1:8000 ([--base <ref>] [Vite's flags])"; };
          viewer-build = { type = "app"; program = "${viewerBuildApp}/bin/viewer-build"; meta.description = "Type-check and build the viewer into viewer/dist, the circuits included ([--base <ref>])"; };
          snapshot = { type = "app"; program = "${snapshotApp}/bin/snapshot"; meta.description = "Build the viewer and photograph every circuit, in 3D and straight down, with headless Chromium ([--base <ref>] [--out <dir>] [word...])"; };
        };
      });
}
