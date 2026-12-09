/// Handlers for the tests: a disk of fixtures in place of the filesystem, a console that
/// keeps what was said, and an OpenStreetMap and height sources that answer as a test
/// says they do. A command's way through is run under them as `Main` runs it
/// under the real ones, so a test can hand it the files it reads and read back what it
/// wrote and said, with nothing on disk and no network.
///
/// The disk answers `Store`'s effects as the filesystem does: a path holds a file or it
/// does not, a directory is any path some file stands under, and a geometry is published
/// only where `Store.publishable` lets it. Every write is recorded in order with its kind,
/// so a test can say not only what a run wrote but that it wrote nothing else.
pub mod Fixture {

    use Elevation.Heights
    use Elevation.Sample
    use Elevation.Source
    use Geodesy.Place
    use Overpass.OpenStreetMap
    use Store.Drawing
    use Store.Keeping
    use Store.Publishing
    use Store.Reading
    use Sys.Console

    /// The disk as a run left it: every file, and every write in the order it was made,
    /// as `kept <path>`, `published <path>` or `drew <path>`.
    pub type alias Disk = {
        files = Map[String, String],
        wrote = List[String]
    }

    /// `f` run over a disk holding `files`: what it came to, and the disk after.
    pub def onDisk(files: Map[String, String], f: Unit -> a \ ef): (a, Disk) \ ef - Reading - Keeping - Publishing - Drawing = region rc {
        let disk = Ref.fresh(rc, files);
        let wrote = Ref.fresh(rc, (Nil: List[String]));
        let written = (kind, path, text) -> {
            Ref.put(Map.insert(path, text, Ref.get(disk)), disk);
            Ref.put("${kind} ${path}" :: Ref.get(wrote), wrote);
            Ok(())
        };
        let result =
            run {
                run {
                    run {
                        run {
                            f()
                        } with handler Reading {
                            def read(path, k)       = k(Option.toOk("no file at ${path}", Map.get(path, Ref.get(disk))))
                            def list(dir, k)        = k(Ok(namesIn(dir, Ref.get(disk))))
                            def exists(path, k)     = k(Ok(Map.memberOf(path, Ref.get(disk)) or not List.isEmpty(namesIn(path, Ref.get(disk)))))
                            def isDirectory(dir, k) = k(Ok(not List.isEmpty(namesIn(dir, Ref.get(disk)))))
                        }
                    } with handler Keeping {
                        def keep(path, text, k) = k(written("kept", path, text))
                    }
                } with handler Publishing {
                    def publish(path, text, k) = k(Store.publishable(path) |> Result.flatMap(_ -> written("published", path, text)))
                }
            } with handler Drawing {
                def draw(path, text, k) = k(written("drew", path, text))
            };
        (result, {files = Ref.get(disk), wrote = List.reverse(Ref.get(wrote))})
    }

    /// The names directly inside `dir`: the next part of every path that stands under it,
    /// each once.
    def namesIn(dir: String, files: Map[String, String]): List[String] =
        let prefix = "${dir}/";
        Map.keysOf(files)
            |> Set.toList
            |> List.filter(String.startsWith({prefix = prefix}))
            |> List.map(path -> String.dropLeft(String.length(prefix), path))
            |> List.map(rest -> String.takeWhile(c -> c != '/', rest))
            |> List.distinct

    /// `f` run with a console that keeps every line said: what it came to, and the lines,
    /// those said on the error stream marked `! `.
    pub def heard(f: Unit -> a \ ef): (a, List[String]) \ ef - Console = region rc {
        let lines = Ref.fresh(rc, (Nil: List[String]));
        let said = line -> Ref.put(line :: Ref.get(lines), lines);
        let result =
            run {
                f()
            } with handler Console {
                def readln(k)          = k(None)
                def write(s, k)        = { said(s); k() }
                def writeLine(s, k)    = { said(s); k() }
                def writeErr(s, k)     = { said("! ${s}"); k() }
                def writeErrLine(s, k) = { said("! ${s}"); k() }
            };
        (result, List.reverse(Ref.get(lines)))
    }

    /// `f` run with an OpenStreetMap that answers nothing: a way through that asks no
    /// runner is run under it, and one that asks is refused.
    pub def unasked(f: Unit -> a \ ef): a \ ef - OpenStreetMap =
        run {
            f()
        } with handler OpenStreetMap {
            def answer(_, k) = k(Err("no runner answers in a test"))
        }

    /// `f` run with an OpenStreetMap that answers each question with `answering`'s
    /// answer: what it came to, and every question asked, in order.
    pub def answered(answering: String -> Result[String, String], f: Unit -> a \ ef): (a, List[String]) \ ef - OpenStreetMap = region rc {
        let asked = Ref.fresh(rc, (Nil: List[String]));
        let result =
            run {
                f()
            } with handler OpenStreetMap {
                def answer(question, k) = {
                    Ref.put(question :: Ref.get(asked), asked);
                    k(answering(question))
                }
            };
        (result, List.reverse(Ref.get(asked)))
    }

    /// `f` run with height sources that answer every place with `height`'s metres, read
    /// at a metre: what it came to, and the source each asking was made of, in order.
    pub def sampled(height: Place -> Float64, f: Unit -> a \ ef): (a, List[Source]) \ ef - Heights = region rc {
        let asked = Ref.fresh(rc, (Nil: List[Source]));
        let result =
            run {
                f()
            } with handler Heights {
                def sample(source, places, k) = {
                    Ref.put(source :: Ref.get(asked), asked);
                    k(Ok(List.map(at -> ({place = at, metres = height(at), resolution = 1.0}: Sample), places)))
                }
            };
        (result, List.reverse(Ref.get(asked)))
    }

    /// A disk's files from pairs of a path and its text.
    pub def files(pairs: List[(String, String)]): Map[String, String] =
        List.toMap(pairs)


    // ---------------------------------------------------------------- what --json said

    /// The document a run printed under `--json`, read back, with the stream it went to:
    /// `true` for stdout. Each answer is one printed document, so a run that said more
    /// or less than one has none.
    pub def document(outcome: Cli.Args.Outcome): Option[(Bool, Util.Json.Json)] =
        let read = (onOut, lines) -> match lines {
            case one :: Nil => Util.Json.parse(one) |> Result.toOption |> Option.map(json -> (onOut, json))
            case _          => None
        };
        match outcome {
            case Cli.Args.Outcome.Done(lines)       => read(true, lines)
            case Cli.Args.Outcome.Verdict(lines)    => read(true, lines)
            case Cli.Args.Outcome.Unanswered(lines) => read(false, lines)
            case Cli.Args.Outcome.Failed(_)         => None
        }

    /// A value down a document: each step a field's name, or an index into an array.
    pub def at(path: List[String], json: Util.Json.Json): Option[Util.Json.Json] =
        match path {
            case Nil => Some(json)
            case step :: rest =>
                let next = match json {
                    case Util.Json.Json.JObject(fields) => Map.get(step, fields)
                    case Util.Json.Json.JArray(items)   => Int32.fromString(step) |> Option.flatMap(i -> Vector.nth(i, items))
                    case _                              => None
                };
                Option.flatMap(at(rest), next)
        }

    /// The text down a document, where there is text there.
    pub def textAt(path: List[String], json: Util.Json.Json): Option[String] =
        match at(path, json) {
            case Some(Util.Json.Json.JString(said)) => Some(said)
            case _                                  => None
        }

    /// The number down a document, spelled as it was printed.
    pub def numberAt(path: List[String], json: Util.Json.Json): Option[String] =
        match at(path, json) {
            case Some(Util.Json.Json.JNumber(n)) => Some("${n}")
            case _                               => None
        }

    // ------------------------------------------------------------- configs, as kept

    /// The configs the tests lay their fixtures under, as `circuits/<word>/config.json`
    /// keeps them: COTA's, timed from a tagged node and checked against a place, and Le
    /// Mans's, timed from a node alone. `TestCircuit` holds each to the file it copies.
    pub def configText(word: String): Option[String] =
        match word {
            case "cota"    => Some("{   \"survey\": \"The Circuit of the Americas\",   \"relation\": 6537729,   \"timed_from\": \"finish\",   \"timing_line\": {     \"lat\": 30.1335278,     \"lon\": -97.6422583,     \"within_m\": 10   },   \"elevation\": \"usgs-3dep\" }")
            case "le_mans" => Some("{   \"survey\": \"The Circuit de la Sarthe\",   \"relation\": 2126739,   \"timed_from\": \"start-finish\",   \"elevation\": \"ign-lidar-hd\" }")
            case _         => None
        }

    /// A circuit the tests lay their fixtures under, read from its kept config.
    pub def circuit(word: String): Option[Circuit.Circuit] =
        configText(word) |> Option.flatMap(text -> Circuit.configOf(word, text) |> Result.toOption)
}
