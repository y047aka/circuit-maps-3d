/// Handlers for the tests: a disk of fixtures in place of the filesystem, and a console
/// that keeps what was said. A command's way through is run under them as `Main` runs it
/// under the real ones, so a test can hand it the files it reads and read back what it
/// wrote and said, with nothing on disk and no network.
///
/// The disk answers `Store`'s effects as the filesystem does: a path holds a file or it
/// does not, a directory is any path some file stands under, and a geometry is published
/// only where `Store.publishable` lets it. Every write is recorded in order with its kind,
/// so a test can say not only what a run wrote but that it wrote nothing else.
pub mod Fixture {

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

    /// A disk's files from pairs of a path and its text.
    pub def files(pairs: List[(String, String)]): Map[String, String] =
        List.toMap(pairs)

}
