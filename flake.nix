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

        geometryApp = mkGeometryApp "geometry" [ ] ''flix run -- "$@"'';

        # `flix test` reads fixtures; `check-sources.mjs` reads the project's own
        # sources for the facts no pure @Test can reach.
        testApp = mkGeometryApp "test" [ pkgs.nodejs_26 ] "flix test && node test/check-sources.mjs";

        # Every kept answer re-surveyed against the published bytes, never with
        # `--write`: a fence that rewrites what it fences passes by construction.
        # The surroundings keep no answer, so they are read as published: each file
        # of the profile, and covering the box its geometry asks for today.
        fenceApp = mkGeometryApp "fence" [ ] ''
          words=$(find circuits -mindepth 2 -maxdepth 2 -name overpass.json | cut -d/ -f2 | sort)
          for word in $words; do
            flix run -- survey "$word"
          done
          flix run -- regenerate
          flix run -- surroundings
        '';

        # The viewer, `viewer/`: an Elm app bundled by Vite, the only npm project here.
        # `viewer` is Vite's dev server, reading the working tree's circuits on every
        # request; `viewer-build` type-checks and writes the bundle, with the circuits
        # as they stand, into `viewer/dist`. `--base <ref>` draws that ref's geometries
        # beside the working tree's; every other argument is Vite's (`--port`, `--open`).
        mkViewerApp = name: script:
          mkGeometryApp name [ pkgs.nodejs_26 pkgs.pnpm pkgs.elmPackages.elm ] ''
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

        viewerApp = mkViewerApp "viewer" ''pnpm start "''${rest[@]}"'';
        viewerBuildApp = mkViewerApp "viewer-build" ''pnpm run typecheck && pnpm run build "''${rest[@]}"'';

        # What a consumer reads: the geometries, the surroundings drawn under them
        # as `surroundings/<word>.geojson`, and each circuit's spec laid out flat beside
        # them as `specs/<word>.json`.
        data = pkgs.runCommand "circuit-maps-3d-data" { } ''
          mkdir -p $out/specs
          cp -r ${./geometry} $out/geometry
          cp -r ${./surroundings} $out/surroundings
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
          geometry = { type = "app"; program = "${geometryApp}/bin/geometry"; meta.description = "The geometry pipeline, one word at a time: survey | diff | regenerate | elevation | probe | surroundings (paths resolve from where the command is run)"; };
          test     = { type = "app"; program = "${testApp}/bin/test";         meta.description = "flix test, then test/check-sources.mjs: no network, no files written"; };
          fence    = { type = "app"; program = "${fenceApp}/bin/fence";       meta.description = "Re-survey every kept Overpass answer and fail unless it reproduces the published geometry; read every published surroundings file"; };
          viewer   = { type = "app"; program = "${viewerApp}/bin/viewer";     meta.description = "Vite dev server for the viewer: the working tree's circuits in 3D on 127.0.0.1:8000 ([--base <ref>] [Vite's flags])"; };
          viewer-build = { type = "app"; program = "${viewerBuildApp}/bin/viewer-build"; meta.description = "Type-check and build the viewer into viewer/dist, the circuits included ([--base <ref>])"; };
        };
      });
}
