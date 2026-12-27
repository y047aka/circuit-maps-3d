/// The ground round each circuit — its roads, buildings, car parks and water — asked of
/// OpenStreetMap and published as `surroundings/<word>.geojson`, for a consumer to draw
/// under the lap.
///
///     nix run .#geometry -- surroundings [<circuit> ...]
///     nix run .#geometry -- surroundings <circuit> --fetch [--answer <overpass.json>] [--write]
///     nix run .#geometry -- surroundings <circuit> --answer <overpass.json> [--write]
///     nix run .#geometry -- surroundings <circuit> --question
///
/// The box is the published geometry's (`Surroundings.Lay.extentOf`), so the geometry is
/// laid first. `--question` prints what `--fetch` would ask, box and all, and asks
/// nothing: what a hand-fetched answer must answer for `--answer` to lay it.
///
/// No answer is kept beside a circuit for these. An answer of every way round Le Mans is
/// some 6 MB of tags no drawing reads, and the surroundings are not fenced to the byte as
/// the lap is: a road moved in OpenStreetMap moves no line a car is timed across, and the
/// published file carries the moment of the map it was laid from (`surveyed_at`). What is
/// held instead, with no network, is that each published file reads as the profile
/// (`Surroundings.File.read`) and still covers the box its geometry asks for: a lap
/// re-surveyed beyond its old extent is a lap drawn over ground nobody asked for.
///
/// A file may also carry the optional ground heights laid by `Surroundings.Height`.
/// Their samples live in `circuits/<word>/surroundings-elevation.json`, separately from
/// the lap's cache. A refresh of an already heighted file reapplies that cache, and
/// refuses rather than stripping heights when the fresh answer has places it does not cover.
/// The no-network fence does the same reapplication, so edited or incomplete heights fail
/// instead of passing as a profile-only file.
pub mod Surroundings {

    use Circuit.Circuit
    use Circuit.Box
    use Cli.Args.ArgsError
    use Cli.Args.Outcome
    use Cli.Errors.CliError
    use Net.Https.Https
    use Surroundings.Lay.Surroundings
    use Sys.Console
    use Time.Clock
    use Util.GetOpt.ArgDescr
    use Util.GetOpt.OptionDescr
    use Util.Json.Json

    /// The circuits one run walks; the answer it lays from, where it is named; and
    /// whether it asks now and whether it lays the files down.
    pub type alias Request = {
        circuits = List[Circuit],
        answer   = Option[String],
        fetch    = Bool,
        write    = Bool,
        question = Bool
    }

    // ------------------------------------------------------------------- the command

    pub def parse(args: List[String]): Result[ArgsError, Request] =
        match Cli.Args.scan(optionDescrs(), args) {
            case Err(problem) => Err(problem)
            case Ok(scanned)  => completed(scanned)
        }

    def completed(scanned: Cli.Args.Scanned[Setting]): Result[ArgsError, Request] =
        complete(
            scanned#words,
            Cli.Args.lastNamed(answerNamed, scanned#options),
            List.exists(setting -> setting == Setting.Fetch, scanned#options),
            List.exists(setting -> setting == Setting.Writing, scanned#options),
            List.exists(setting -> setting == Setting.Question, scanned#options)
        )

    enum Setting with Eq {
        case Answer(String)
        case Fetch
        case Help
        case Question
        case Writing
    }

    def optionDescrs(): List[OptionDescr[Setting]] =
        Cli.Args.helpDescr(Setting.Help) ::
        {
            optionIds     = Nil,
            optionNames   = "answer" :: Nil,
            argDescriptor = ArgDescr.ReqArg(path -> Some(Setting.Answer(path)), "OVERPASS.JSON"),
            explanation   = "lay the surroundings from the answer kept here; beside\n--fetch, keep the runner's answer here"
        } ::
        {
            optionIds     = Nil,
            optionNames   = "fetch" :: Nil,
            argDescriptor = ArgDescr.NoArg(Setting.Fetch),
            explanation   = "ask OpenStreetMap now instead of reading what is published"
        } ::
        {
            optionIds     = Nil,
            optionNames   = "question" :: Nil,
            argDescriptor = ArgDescr.NoArg(Setting.Question),
            explanation   = "print the question --fetch would ask, and ask nothing"
        } ::
        {
            optionIds     = Nil,
            optionNames   = "write" :: Nil,
            argDescriptor = ArgDescr.NoArg(Setting.Writing),
            explanation   = "lay the surroundings file down instead of answering\nwhether the published one is what the answer draws"
        } :: Nil

    def isHelp(setting: Setting): Bool =
        setting == Setting.Help

    def answerNamed(setting: Setting): Option[String] =
        match setting {
            case Setting.Answer(path) => Some(path)
            case _                    => None
        }

    /// An answer is one circuit's, so a run naming one names one circuit; and a run
    /// laying files down lays them from an answer, so `--write` asks for one, fetched or
    /// named. A question printed is one circuit's too, and is all its run does.
    def complete(named: List[String], answer: Option[String], fetch: Bool, write: Bool, question: Bool): Result[ArgsError, Request] =
        match answer {
            case Some(path) if Cli.Args.isFlag(path) =>
                Err(ArgsError.ParseErrors("--answer names no file to read" :: Nil))
            case _ =>
                match Regenerate.picked(named) {
                    case Err(problem) => Err(ArgsError.ParseErrors(problem :: Nil))
                    case Ok(chosen) =>
                        if (question and (fetch or write or Option.nonEmpty(answer)))
                            Err(ArgsError.ParseErrors("--question asks nothing and lays nothing: it goes alone." :: Nil))
                        else if (question and List.length(chosen) != 1)
                            Err(ArgsError.ParseErrors("--question is one circuit's question: name that one circuit." :: Nil))
                        else if (Option.nonEmpty(answer) and List.length(chosen) != 1)
                            Err(ArgsError.ParseErrors("--answer is one circuit's answer: name that one circuit." :: Nil))
                        else if (write and not fetch and Option.isEmpty(answer))
                            Err(ArgsError.ParseErrors("--write lays the surroundings from an answer: --fetch one, or name one with --answer." :: Nil))
                        else
                            Ok({circuits = chosen, answer = answer, fetch = fetch, write = write, question = question})
                }
        }

    pub def usage(): String =
        Util.GetOpt.usageInfo(
            "usage: nix run .#geometry -- surroundings [<circuit> ...] [--fetch] [--answer <overpass.json>] [--write] [--question]",
            optionDescrs()
        )

    /// The exit code a run comes to: 1 for arguments it cannot ask with, a file or an
    /// answer that would not read, and a published file that is not what was asked.
    pub def exitCode(args: List[String]): Int32 \ { IO, Clock, Console } =
        Cli.Args.comeTo(arguments(args), asking)

    /// The arguments as far as the flag table reads them, before this module asks which
    /// circuits the words answer to.
    pub def arguments(args: List[String]): Cli.Args.Parsed[Request] =
        Cli.Args.prepare(optionDescrs(), usage(), isHelp, completed, args)

    // ------------------------------------------------------------------- the asking

    /// Every circuit named, in turn. A circuit that could not be asked, read or written
    /// ends the walk; a published file that is not what was asked for is a verdict, and
    /// the circuits beside it are walked.
    pub def asking(asked: Request): Outcome \ { IO, Clock, Console } =
        Overpass.paced(() -> walked(asked))

    def walked(asked: Request): Outcome \ { IO, Https, Console } =
        let each =
            if (asked#question)
                Result.traverse(circuit -> boxOf(circuit) |> Result.map(box -> (true, questionOf(box) :: Nil)), asked#circuits)
            else if (asked#fetch or Option.nonEmpty(asked#answer))
                Result.traverse(laidAnew(asked), asked#circuits)
            else
                forM(
                    stray  <- unlisted();
                    judged <- Result.traverse(checked, asked#circuits)
                ) yield {
                    foreach (line <- stray)
                        Console.eprintln(line);
                    judged
                };
        match each {
            case Err(problem) => Outcome.Failed("${problem}")
            case Ok(judged) =>
                let said = List.flatMap(one -> match one { case (_, lines) => lines }, judged);
                if (List.forAll(one -> match one { case (held, _) => held }, judged))
                    Outcome.Done(said)
                else
                    Outcome.Verdict(said)
        }

    /// The box a circuit's surroundings are asked of, read off the geometry it publishes.
    pub def boxOf(circuit: Circuit): Result[CliError, Box] \ IO =
        forM(
            spelled <- Cli.Errors.readFile(circuit#file);
            line    <- Geometry.outline(circuit#file, spelled) |> Result.mapErr(CliError.Reading);
            frame   <- parallelOf(circuit#file, spelled) |> Result.mapErr(CliError.Reading);
            box     <- Surroundings.Lay.extentOf(line#coords, frame) |> Result.mapErr(problem -> CliError.Reading("${circuit#file}: ${problem}"))
        ) yield box

    /// What `--fetch` asks of the runners for a box: the one spelling, so an answer
    /// fetched by hand from it lays as one fetched here would.
    pub def questionOf(box: Box): String =
        Overpass.Query.surroundings(Circuit.extent(box))

    /// The parallel the geometry's frame scales east and west at.
    def parallelOf(name: String, spelled: String): Result[String, Float64] =
        match Util.Json.parse(spelled) {
            case Err(problem) => Err("${name}: ${problem}")
            case Ok(json) =>
                Geometry.featuresOf(json)
                    |> List.map(Geometry.propertiesOf)
                    |> List.find(props -> Geometry.word("role", props) == Some("outline"))
                    |> Option.flatMap(props -> match Map.get("frame", props) {
                        case Some(Json.JObject(frame)) => Map.get("parallel", frame) |> Option.flatMap(Geometry.number)
                        case _                         => None
                    })
                    |> Option.toOk("${name}: the outline gives no frame.parallel to widen the box at")
        }

    // ---------------------------------------------------------------- the check

    /// One published file, read with no network: that it is a file of the profile, that
    /// it covers the box its circuit's geometry asks for today, and that a heighted file
    /// still matches its surrounding cache.
    def checked(circuit: Circuit): Result[CliError, (Bool, List[String])] \ IO =
        let at = Circuit.surroundingsOf(circuit);
        match Util.Files.exists(at) {
            case Err(problem) => Err(CliError.Reading(problem))
            case Ok(false)    => Ok((false, "${circuit#word}: no surroundings published at ${at} — --fetch --write lays them" :: Nil))
            case Ok(true) =>
                forM(
                    spelled <- Cli.Errors.readFile(at);
                    served  <- Surroundings.File.read(at, spelled) |> Result.mapErr(CliError.Reading);
                    verified <- match served#elevation {
                        case None => Ok(served)
                        case Some(previousHeight) =>
                            match Circuit.surroundingsSource(circuit) {
                                case Some(source) if Elevation.datasetOf(source)#service == previousHeight#service =>
                                    Surroundings.Height.reapply(circuit, served) |> Result.mapErr(problem -> CliError.Reading(problem))
                                case _ =>
                                    Err(CliError.Reading("${circuit#word}: the published surroundings use a different elevation source; run `surroundings-elevation ${circuit#word} --fetch` to sample them again"))
                            }
                    };
                    box     <- boxOf(circuit)
                ) yield
                    if (Circuit.extent(served#extent) != Circuit.extent(box))
                        (false,
                            "${circuit#word}: ${at} was asked of ${Circuit.extent(served#extent)}, and the geometry now asks ${Circuit.extent(box)} — --fetch --write asks again"
                                :: Nil)
                    else if (Surroundings.File.file(verified) != Surroundings.File.file(served))
                        (false,
                            "${circuit#word}: ${at} does not match its surrounding height cache — run `surroundings-elevation ${circuit#word} --fetch --write`"
                                :: Nil)
                    else
                        (true, "${circuit#word}: ${counted(served)}, covering the geometry's box" :: Nil)
        }

    /// Files under the surroundings directory no circuit answers to: a word misspelled,
    /// or a circuit gone, whose file a consumer would go on drawing. A warning that
    /// changes no verdict, as the fence's own is.
    def unlisted(): Result[CliError, List[String]] \ IO =
        let dir = Circuit.surroundingsDir();
        match Util.Files.isDirectory(dir) {
            case Err(problem) => Err(CliError.Reading(problem))
            case Ok(false)    => Ok(Nil)
            case Ok(true) =>
                Util.Files.list(dir)
                    |> Result.mapErr(problem -> CliError.Reading("${dir}: ${problem}"))
                    |> Result.map(names ->
                        Regenerate.Unlisted.detect(
                            List.map(circuit -> Circuit.lastPart(Circuit.surroundingsOf(circuit)), Circuit.circuits()),
                            List.map(Circuit.lastPart, names)
                        )
                            |> List.map(name -> "${dir}/${name}: surroundings no circuit draws")
                    )
        }

    // ---------------------------------------------------------------- the laying

    /// One circuit laid from an answer — asked now, or read where `--answer` names it —
    /// and laid down or laid against what is published.
    def laidAnew(asked: Request, circuit: Circuit): Result[CliError, (Bool, List[String])] \ { IO, Https, Console } =
        forM(
            box     <- boxOf(circuit);
            spelled <- answerText(asked, circuit, box);
            answer  <- Overpass.Answer.read(spelled) |> Result.mapErr(problem -> CliError.Reading("${circuit#word}: the answer lays nothing: ${problem}"));
            laid    <- Surroundings.Lay.laid(box, answer) |> Result.mapErr(problem -> CliError.Reading("${circuit#word}: ${problem}"));
            heighted <- preserveHeight(circuit, laid);
            judged  <- landed(asked, circuit, Surroundings.File.file(heighted), heighted)
        ) yield judged

    /// A refresh of an already heighted file must not silently strip its heights. Reuse
    /// the separate cache when it covers the fresh answer; otherwise tell the reader to
    /// fetch the surrounding heights explicitly before writing.
    def preserveHeight(circuit: Circuit, laid: Surroundings): Result[CliError, Surroundings] \ IO =
        let at = Circuit.surroundingsOf(circuit);
        match Util.Files.exists(at) {
            case Err(problem) => Err(CliError.Reading(problem))
            case Ok(false) => Ok(laid)
            case Ok(true) =>
                match Cli.Errors.readFile(at) {
                    case Err(problem) => Err(problem)
                    case Ok(text) =>
                        match Surroundings.File.read(at, text) {
                            case Err(problem) => Err(CliError.Reading(problem))
                            case Ok(previous) =>
                                match previous#elevation {
                                    case None => Ok(laid)
                                    case Some(previousHeight) =>
                                        match Circuit.surroundingsSource(circuit) {
                                            case Some(source) if Elevation.datasetOf(source)#service == previousHeight#service =>
                                                Surroundings.Height.reapply(circuit, laid)
                                                    |> Result.mapErr(problem -> CliError.Reading(problem))
                                            case _ =>
                                                Err(CliError.Reading("${circuit#word}: the published surroundings use a different elevation source; run `surroundings-elevation ${circuit#word} --fetch` to sample them again"))
                                        }
                                }
                        }
                }
        }

    /// The answer's text: asked of the runners, and kept where `--answer` says when it is
    /// named beside `--fetch`; or read from the file `--answer` names.
    def answerText(asked: Request, circuit: Circuit, box: Box): Result[CliError, String] \ { IO, Https, Console } =
        if (asked#fetch)
            forM(
                spelled <- Overpass.ask(questionOf(box))
                    |> Result.mapErr(problem -> CliError.Reading("${circuit#word}: ${problem}"));
                _ <- match asked#answer {
                    case None       => Ok(())
                    case Some(path) => Cli.Errors.writeFile(path, spelled) |> Result.map(_ -> Console.println("${circuit#word}: kept the runner's answer at ${path}"))
                }
            ) yield spelled
        else
            match asked#answer {
                case Some(path) => Cli.Errors.readFile(path)
                case None       => Err(CliError.Reading("${circuit#word}: no answer to lay from"))
            }

    /// The laid file against the published one, line for line but the stamp: every answer
    /// asked today carries today's `surveyed_at`, so a byte comparison would call every
    /// fetch a change. A stamp that moved alone is said, and holds.
    def landed(asked: Request, circuit: Circuit, written: String, laid: Surroundings): Result[CliError, (Bool, List[String])] \ IO =
        let at = Circuit.surroundingsOf(circuit);
        if (asked#write)
            Cli.Errors.writeFileAtomic(at, written)
                |> Result.map(_ -> (true, "${circuit#word}: ${counted(laid)}, written at ${at}" :: Nil))
        else
            match Util.Files.exists(at) {
                case Err(problem) => Err(CliError.Reading(problem))
                case Ok(false)    => Ok((false, "${circuit#word}: ${counted(laid)} answered, and nothing published at ${at} — --write lays it" :: Nil))
                case Ok(true) =>
                    Cli.Errors.readFile(at)
                        |> Result.map(served ->
                            let (drawn, kept) = (unstamped(written), unstamped(served));
                            if (drawn == kept) {
                                let moved = if (served == written) "" else " (only its surveyed_at moves)";
                                (true, "${circuit#word}: the published surroundings are what the answer draws, way for way${moved}" :: Nil)
                            } else
                                (false,
                                    "${circuit#word}: the answer draws ${counted(laid)}, not the published file"
                                        :: "  ${Survey.firstPart(drawn, kept)}"
                                        :: Nil)
                        )
            }

    /// A file's text with its stamp blanked: the line `Surroundings.File` writes
    /// `surveyed_at` on alone keeps its place and loses its value, so a line two files
    /// part at is numbered as it stands in the published file.
    pub def unstamped(text: String): String =
        String.splitOn({substr = "\n"}, text)
            |> List.map(line -> if (String.startsWith({prefix = stampLine()}, line)) "${stampLine()} …," else line)
            |> String.intercalate("\n")

    def stampLine(): String = "  \"surveyed_at\":"

    /// What a file holds, in the words a run reports it in.
    def counted(laid: Surroundings): String =
        let stamp = match laid#surveyedAt {
            case None     => ""
            case Some(at) => ", surveyed at ${at}"
        };
        let height = match laid#elevation {
            case None          => ""
            case Some(_) =>
                let all = List.map(one -> one#elevation, laid#areas) ++ List.map(one -> one#elevation, laid#lines);
                match List.count(Option.isEmpty, all) {
                    case 0    => ", with ground heights"
                    case none => ", with ground heights but on ${none} of them"
                }
        };
        "${List.length(laid#areas)} areas and ${List.length(laid#lines)} roads${height}${stamp}"
}
