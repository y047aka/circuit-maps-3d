// The circuit geometry pipeline, under one jar:
//
//     nix run .#geometry -- survey    <circuit> [--answer <overpass.json>] [--fetch] [--write] [--json]
//     nix run .#geometry -- diff      <a.geojson> <b.geojson> [--every <m>] [--svg <out.svg>] [--json]
//     nix run .#geometry -- elevation <circuit> [--fetch]
//     nix run .#geometry -- fit       <circuit> [--points <fit.json>] [--within <m>] [--json]
//     nix run .#geometry -- regenerate [<circuit> ...] [--write | --freeze]
//     nix run .#geometry -- probe     <lat>,<lon> [...] [--radius <km>] [--json]
//
// Each word is a module — its readings, its asking if it asks one, and its
// printing; this is the dispatch of a word, the usage a wrong one is answered
// with, the exit code one comes to, and the handlers every word is run under.
// What a word reaches is its `exitCode`'s type:
//
//     diff        Store.Reading, Store.Drawing
//     elevation   Store.Reading, Store.Keeping, Elevation.Heights
//     fit         Store.Reading
//     probe       Overpass.OpenStreetMap
//     regenerate  Store.Reading, Store.Keeping, Store.Publishing, Overpass.OpenStreetMap
//     survey      Store.Reading, Store.Keeping, Store.Publishing, Overpass.OpenStreetMap
//
// and the fence's own question, `Survey.reproduces` and `Regenerate.reproduced`,
// reaches `Store.Reading` alone.
use Sys.Console
use Sys.Env
use Sys.Exit
use Time.Clock

def main(): Unit \ { Env, IO, Clock, Exit, Console } =
    match Env.getArgs() {
        case Nil =>
            Console.println(usage());
            Exit.exit(0)
        case "--help" :: _ =>
            Console.println(usage());
            Exit.exit(0)
        case "diff" :: rest =>
            Exit.exit(handled(() -> Diff.exitCode(rest)))
        case "elevation" :: rest =>
            Exit.exit(handled(() -> Elevation.exitCode(rest)))
        case "fit" :: rest =>
            Exit.exit(handled(() -> Fit.exitCode(rest)))
        case "probe" :: rest =>
            Exit.exit(handled(() -> Probe.exitCode(rest)))
        case "regenerate" :: rest =>
            Exit.exit(handled(() -> Regenerate.exitCode(rest)))
        case "survey" :: rest =>
            Exit.exit(handled(() -> Survey.exitCode(rest)))
        case word :: _ =>
            Console.eprintln("\"${word}\" is no command of these");
            Console.eprintln(usage());
            Exit.exit(1)
    }

/// A word run under every handler there is: the files by the filesystem, OpenStreetMap
/// by its runners, the heights by their sources.
def handled(word: Unit -> Int32 \ ef): Int32 \ (ef - Store.Reading - Store.Keeping - Store.Publishing - Store.Drawing - Overpass.OpenStreetMap - Elevation.Heights - Net.Https.Https) + { IO, Clock } =
    Store.runReadingWithIO(() ->
        Store.runKeepingWithIO(() ->
            Store.runPublishingWithIO(() ->
                Store.runDrawingWithIO(() ->
                    Overpass.runWithRunners(() ->
                        Elevation.runWithSources(word)
                    )
                )
            )
        )
    )

/// Each command's own usage: the flake app a reader types, beside the arguments it takes.
def usage(): String =
    Diff.usage() + "\n${Elevation.usage()}" + "\n${Fit.usage()}" + "\n${Probe.usage()}" + "\n${Regenerate.usage()}" + "\n${Survey.usage()}"
