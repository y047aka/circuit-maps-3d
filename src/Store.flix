/// What a run may do to the files around it, each kind of doing an effect of its own, so
/// that a function's type says which it reaches:
///
/// - `Reading`: reading a file, listing a directory, asking whether a path holds a file
///   or a directory. Everything the fence does to the disk.
/// - `Keeping`: writing evidence — an Overpass answer, a circuit's sampled heights — that
///   a later run reads as its input.
/// - `Publishing`: writing a geometry under the published directory, the bytes a consumer
///   reads. The handler refuses any other path.
/// - `Drawing`: writing a picture for a person to look at, `diff`'s overlay; nothing
///   reads it again.
///
/// A function typed `\ Reading` can neither keep, publish nor reach a network, and the
/// compiler holds it to that: the fence's own question is typed so (`Survey.reproduces`,
/// `Regenerate.reproduced`). `Main` hands every command the handlers below, and each
/// command's `exitCode` says which of these it reaches.
///
/// The handlers are the one place a file is touched: they reach `Util.Files`, which
/// resolves a path against `GEOMETRY_FROM`, and nothing else does
/// (`test/check-sources.mjs`).
pub mod Store {

    /// Reading what is on disk, which is all the fence may do there.
    pub eff Reading {
        /// A file as one text, or what the filesystem said about it.
        def read(path: String): Result[String, String]

        /// The names inside a directory.
        def list(dir: String): Result[String, List[String]]

        /// Whether there is a file at `path`; a stat that answered nothing is a failure,
        /// not `false` (`Util.Files.exists`).
        def exists(path: String): Result[String, Bool]

        /// Whether `dir` is a directory whose names can be listed.
        def isDirectory(dir: String): Result[String, Bool]
    }

    /// Writing evidence a later run reads: a kept answer, kept heights.
    pub eff Keeping {
        def keep(path: String, text: String): Result[String, Unit]
    }

    /// Writing a published geometry.
    pub eff Publishing {
        def publish(path: String, text: String): Result[String, Unit]
    }

    /// Writing a picture for a reader, which no run reads again.
    pub eff Drawing {
        def draw(path: String, text: String): Result[String, Unit]
    }

    /// `Reading` handled by the filesystem.
    pub def runReadingWithIO(f: Unit -> a \ ef): a \ (ef - Reading) + IO =
        run { f() } with handler Reading {
            def read(path, k)        = k(Util.Files.read(path))
            def list(dir, k)         = k(Util.Files.list(dir))
            def exists(path, k)      = k(Util.Files.exists(path))
            def isDirectory(dir, k)  = k(Util.Files.isDirectory(dir))
        }

    /// `Keeping` handled by the filesystem.
    pub def runKeepingWithIO(f: Unit -> a \ ef): a \ (ef - Keeping) + IO =
        run { f() } with handler Keeping {
            def keep(path, text, k) = k(Util.Files.write(path, text))
        }

    /// `Publishing` handled by the filesystem, for a path under the published directory
    /// alone: a geometry is published where a consumer reaches for it, and a write
    /// anywhere else typed as publishing is a mistake, refused before the disk is asked.
    pub def runPublishingWithIO(f: Unit -> a \ ef): a \ (ef - Publishing) + IO =
        run { f() } with handler Publishing {
            def publish(path, text, k) = k(published(path, text))
        }

    def published(path: String, text: String): Result[String, Unit] \ IO =
        publishable(path) |> Result.flatMap(_ -> Util.Files.write(path, text))

    /// Whether a geometry may be published at `path`: a file directly under the
    /// published directory, as every circuit's `file` is, and nowhere a `..` would lead.
    pub def publishable(path: String): Result[String, Unit] =
        let parts = String.splitOn({substr = "/"}, path);
        match parts {
            case dir :: name :: Nil if dir == Circuit.servedDir() and name != "" and name != "." and name != ".." => Ok(())
            case _ => Err("a geometry is published as a file under ${Circuit.servedDir()}/, not at ${path}")
        }

    /// `Drawing` handled by the filesystem.
    pub def runDrawingWithIO(f: Unit -> a \ ef): a \ (ef - Drawing) + IO =
        run { f() } with handler Drawing {
            def draw(path, text, k) = k(Util.Files.write(path, text))
        }

}
