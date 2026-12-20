/// The ground round each circuit — its roads, buildings, car parks and water — asked of
/// OpenStreetMap and published as `surroundings/<word>.json`, for a consumer to draw
/// under the lap.
///
///     nix run .#geometry -- surroundings [<circuit> ...]
///     nix run .#geometry -- surroundings <circuit> --fetch [--answer <overpass.json>] [--write]
///     nix run .#geometry -- surroundings <circuit> --answer <overpass.json> [--write]
///
/// The box is the published geometry's: its lap's extent, widened by
/// `Surroundings.Lay.margin` (`extentOf`). So the geometry is laid first, and the
/// surroundings are asked of what it publishes.
///
/// No answer is kept beside a circuit for these. An answer of every way round Le Mans is
/// some 6 MB of tags no drawing reads, and the surroundings are not fenced to the byte as
/// the lap is: a road moved in OpenStreetMap moves no line a car is timed across, and the
/// published file carries the moment of the map it was laid from (`surveyedAt`). What is
/// held instead, with no network, is that each published file reads as the profile
/// (`Surroundings.File.read`) and still covers the box its geometry asks for: a lap
/// re-surveyed beyond its old extent is a lap drawn over ground nobody asked for.
///
/// `--fetch` asks now and answers whether the published file is what OpenStreetMap
/// answers today; `--write` lays the file down. `--answer` names an answer to lay from
/// instead of asking — one fetched by hand from a runner `Overpass.runners` does not walk
/// — or, beside `--fetch`, where to keep the answer the runner gave, for reading.
pub mod Surroundings {

    use Circuit.Circuit
    use Circuit.Box
    use Cli.Args.ArgsError
    use Cli.Args.Outcome
    use Cli.Errors.CliError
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
        write    = Bool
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
            List.exists(setting -> setting == Setting.Writing, scanned#options)
        )

    enum Setting with Eq {
        case Answer(String)
        case Fetch
        case Help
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
    /// named.
    def complete(named: List[String], answer: Option[String], fetch: Bool, write: Bool): Result[ArgsError, Request] =
        match answer {
            case Some(path) if Cli.Args.isFlag(path) =>
                Err(ArgsError.ParseErrors("--answer names no file to read" :: Nil))
            case _ =>
                match Regenerate.picked(named) {
                    case Err(problem) => Err(ArgsError.ParseErrors(problem :: Nil))
                    case Ok(chosen) =>
                        if (Option.nonEmpty(answer) and List.length(chosen) != 1)
                            Err(ArgsError.ParseErrors("--answer is one circuit's answer: name that one circuit." :: Nil))
                        else if (write and not fetch and Option.isEmpty(answer))
                            Err(ArgsError.ParseErrors("--write lays the surroundings from an answer: --fetch one, or name one with --answer." :: Nil))
                        else
                            Ok({circuits = chosen, answer = answer, fetch = fetch, write = write})
                }
        }

    pub def usage(): String =
        Util.GetOpt.usageInfo(
            "usage: nix run .#geometry -- surroundings [<circuit> ...] [--fetch] [--answer <overpass.json>] [--write]",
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
        let walked =
            if (asked#fetch or Option.nonEmpty(asked#answer))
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
        match walked {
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

    /// The parallel the geometry's frame scales east and west at, which the box is
    /// widened at too, so its 500 m are the drawing's 500 m.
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

    /// One published file, read with no network: that it is a file of the profile, and
    /// that it covers the box its circuit's geometry asks for today.
    def checked(circuit: Circuit): Result[CliError, (Bool, List[String])] \ IO =
        let at = Circuit.surroundingsOf(circuit);
        match Util.Files.exists(at) {
            case Err(problem) => Err(CliError.Reading(problem))
            case Ok(false)    => Ok((false, "${circuit#word}: no surroundings published at ${at} — --fetch --write lays them" :: Nil))
            case Ok(true) =>
                forM(
                    spelled <- Cli.Errors.readFile(at);
                    served  <- Surroundings.File.read(at, spelled) |> Result.mapErr(CliError.Reading);
                    box     <- boxOf(circuit)
                ) yield
                    if (Circuit.extent(served#extent) == Circuit.extent(box))
                        (true, "${circuit#word}: ${counted(served)}, covering the geometry's box" :: Nil)
                    else
                        (false,
                            "${circuit#word}: ${at} was asked of ${Circuit.extent(served#extent)}, and the geometry now asks ${Circuit.extent(box)} — --fetch --write asks again"
                                :: Nil)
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
    def laidAnew(asked: Request, circuit: Circuit): Result[CliError, (Bool, List[String])] \ { IO, Clock, Console } =
        forM(
            box     <- boxOf(circuit);
            spelled <- answerText(asked, circuit, box);
            answer  <- Overpass.Answer.read(spelled) |> Result.mapErr(problem -> CliError.Reading("${circuit#word}: the answer lays nothing: ${problem}"));
            laid    <- Ok(Surroundings.Lay.laid(box, answer));
            judged  <- landed(asked, circuit, Surroundings.File.file(laid), laid)
        ) yield judged

    /// The answer's text: asked of the runners, and kept where `--answer` says when it is
    /// named beside `--fetch`; or read from the file `--answer` names.
    def answerText(asked: Request, circuit: Circuit, box: Box): Result[CliError, String] \ { IO, Clock, Console } =
        if (asked#fetch)
            forM(
                spelled <- Service.paced(() -> Overpass.ask(Overpass.Query.surroundings(Circuit.extent(box))))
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

    def landed(asked: Request, circuit: Circuit, written: String, laid: Surroundings): Result[CliError, (Bool, List[String])] \ IO =
        let at = Circuit.surroundingsOf(circuit);
        if (asked#write)
            Cli.Errors.writeFile(at, written)
                |> Result.map(_ -> (true, "${circuit#word}: ${counted(laid)}, written at ${at}" :: Nil))
        else
            match Util.Files.exists(at) {
                case Err(problem) => Err(CliError.Reading(problem))
                case Ok(false)    => Ok((false, "${circuit#word}: ${counted(laid)} answered, and nothing published at ${at} — --write lays it" :: Nil))
                case Ok(true) =>
                    Cli.Errors.readFile(at)
                        |> Result.map(served ->
                            if (served == written)
                                (true, "${circuit#word}: the published surroundings are what the answer draws, way for way" :: Nil)
                            else
                                (false,
                                    "${circuit#word}: the answer draws ${counted(laid)}, not the published file"
                                        :: "  ${Survey.firstPart(written, served)}"
                                        :: Nil)
                        )
            }

    /// What a file holds, in the words a run reports it in.
    def counted(laid: Surroundings): String =
        let stamp = match laid#surveyedAt {
            case None     => ""
            case Some(at) => ", surveyed at ${at}"
        };
        "${List.length(laid#areas)} areas and ${List.length(laid#lines)} roads${stamp}"
}
