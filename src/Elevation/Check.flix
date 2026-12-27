/// Whether a circuit's kept heights are still what their source answers: the kept places
/// asked again, as a fresh `--fetch` would ask them, and every height held to the one
/// kept, to the last figure. No height is written; São Paulo's tile headers are kept as
/// they are read, as any run of its source keeps them.
///
/// A height that differs is the source's data or its reading having moved, or a height
/// kept some other way than it is asked now; either way the kept file is not one a later
/// run would reproduce. Heights are asked of the terrain source itself, so this is no part
/// of the fence, and `--every` thins the places on a source answering one a request.
///
///     nix run .#geometry -- elevation-check <circuit> [--every <N>]
pub mod Elevation.Check {

    use Circuit.Circuit
    use Cli.Args.ArgsError
    use Cli.Args.Outcome
    use Elevation.Sample
    use Geodesy.Place
    use Sys.Console
    use Time.Clock
    use Util.GetOpt.ArgDescr
    use Util.GetOpt.OptionDescr

    pub type alias Request = {
        circuit = Circuit,
        every   = Int32
    }

    enum Setting with Eq {
        case Every(String)
        case Help
    }

    def optionDescrs(): List[OptionDescr[Setting]] =
        Cli.Args.helpDescr(Setting.Help) ::
        {
            optionIds     = Nil,
            optionNames   = "every" :: Nil,
            argDescriptor = ArgDescr.ReqArg(count -> Some(Setting.Every(count)), "N"),
            explanation   = "ask again for one kept place in N rather than for all of them"
        } :: Nil

    def isHelp(setting: Setting): Bool =
        setting == Setting.Help

    def everyNamed(setting: Setting): Option[String] =
        match setting {
            case Setting.Every(count) => Some(count)
            case _                    => None
        }

    def completed(scanned: Cli.Args.Scanned[Setting]): Result[ArgsError, Request] =
        match (everyOf(scanned#options), scanned#words) {
            case (Err(problem), _) => Err(problem)
            case (_, Nil)          => Err(ArgsError.ParseErrors("elevation-check reads one circuit." :: Nil))
            case (Ok(every), one :: _) =>
                match Circuit.byWord(one) {
                    case None          => Err(ArgsError.ParseErrors(Circuit.unknown(one) :: Nil))
                    case Some(circuit) => Ok({circuit = circuit, every = every})
                }
        }

    def everyOf(settings: List[Setting]): Result[ArgsError, Int32] =
        match Cli.Args.lastNamed(everyNamed, settings) {
            case None => Ok(1)
            case Some(spelled) =>
                match Int32.fromString(spelled) {
                    case Some(count) if count > 0 => Ok(count)
                    case _ => Err(ArgsError.ParseErrors("--every needs a positive integer, not '${spelled}'" :: Nil))
                }
        }

    pub def usage(): String =
        Util.GetOpt.usageInfo(
            "usage: nix run .#geometry -- elevation-check <circuit> [--every <N>]",
            optionDescrs()
        )

    pub def arguments(args: List[String]): Cli.Args.Parsed[Request] =
        Cli.Args.prepare(optionDescrs(), usage(), isHelp, completed, args)

    pub def exitCode(args: List[String]): Int32 \ {IO, Clock, Console} =
        Cli.Args.comeTo(arguments(args), asking)

    // ---------------------------------------------------------------- the comparing

    /// One in `every` of the samples, the first among them.
    pub def thinned(every: Int32, samples: List[a]): List[a] =
        List.zip(List.range(0, List.length(samples)), samples)
            |> List.filterMap(pair -> match pair {
                case (at, sample) => if (Int32.remainder(at, every) == 0) Some(sample) else None
            })

    /// The kept samples answered otherwise now, each beside the height answered.
    pub def moved(kept: List[Sample], now: List[Sample]): List[(Sample, Float64)] =
        let answered = now |> List.map(each -> (Elevation.keyOf(each#place), each#metres)) |> List.toMap;
        kept |> List.filterMap(each -> match Map.get(Elevation.keyOf(each#place), answered) {
            case Some(metres) if metres != each#metres => Some((each, metres))
            case _                                     => None
        })

    /// What the comparing says of one kept file: all as kept, or how many moved and the
    /// widest of them.
    pub def verdict(what: String, kept: List[Sample], now: List[Sample]): Result[String, String] =
        let apart = pair -> match pair { case (each, metres) => Float64.abs(metres - each#metres) };
        let differing = moved(kept, now);
        match List.maximumBy((a, b) -> apart(a) <=> apart(b), differing) {
            case None => Ok("${what}: ${List.length(kept)} heights asked again, every one as kept")
            case Some((each, metres)) =>
                Err("${what}: ${List.length(differing)} of ${List.length(kept)} heights asked again are not as kept, the widest at ${Elevation.keyOf(each#place)}: ${each#metres} m kept, ${metres} m now")
        }

    /// The verdict on the places kept as ones the source holds no height at: whether the
    /// source leaves out the same ones still. `line` is what the heights came to.
    pub def outline(what: String, line: String, kept: List[Place], now: List[Place]): Result[String, String] =
        let keys = places -> places |> List.map(Elevation.keyOf) |> List.toSet;
        if (keys(kept) != keys(now))
            Err("${what}: ${Set.size(Set.difference(keys(kept), keys(now)))} places kept as without a height have one now, and ${Set.size(Set.difference(keys(now), keys(kept)))} kept with one have none")
        else if (List.isEmpty(kept))
            Ok(line)
        else
            Ok("${line}, and ${List.length(kept)} places still without one")

    // ---------------------------------------------------------------- the asking

    /// The lap's kept file, then the surroundings'; one that is not kept is not asked of.
    /// Each asking keeps its own pace, so the pause between the two is held here.
    def asking(asked: Request): Outcome \ {IO, Clock} =
        let circuit = asked#circuit;
        let lap = checked(asked, "lap", circuit#elevation, Circuit.keptElevation(circuit));
        match lap {
            case Ok(Some(_)) => Net.HttpLayer.sleep(Time.Duration.toMillis(Service.pace()))
            case _           => ()
        };
        let around = checked(asked, "surroundings", Circuit.surroundingsSource(circuit), Circuit.keptSurroundingsElevation(circuit));
        match (lap, around) {
            case (Err(problem), _) => Outcome.Failed(problem)
            case (_, Err(problem)) => Outcome.Failed(problem)
            case (Ok(first), Ok(second)) =>
                let said = List.append(Option.toList(first), Option.toList(second));
                let lines = List.map(each -> match each { case Ok(line) => line case Err(line) => line }, said);
                if (List.isEmpty(said))
                    Outcome.Done("${circuit#word}: keeps no heights" :: Nil)
                else if (List.exists(Result.isErr, said))
                    Outcome.Verdict(lines)
                else
                    Outcome.Done(lines)
        }

    def checked(asked: Request, what: String, authored: Option[Elevation.Source], path: String): Result[String, Option[Result[String, String]]] \ {IO, Clock} =
        let named = "${asked#circuit#word} ${what}";
        match (authored, Util.Files.exists(path)) {
            case (_, Err(problem)) => Err("${path}: ${problem}")
            case (_, Ok(false))    => Ok(None)
            case (None, _)         => Err("${named}: no elevation source is authored for this circuit")
            case (Some(source), Ok(true)) =>
                match Cli.Errors.readFile(path) |> Result.mapErr(problem -> "${problem}") |> Result.flatMap(Elevation.read) {
                    case Err(problem) => Err("${path}: ${problem}")
                    case Ok(kept) =>
                        if (kept#dataset#service != Elevation.datasetOf(source)#service)
                            Ok(Some(Err("${named}: kept of ${kept#dataset#service}, which is not the source it is asked of now")))
                        else {
                            let some = thinned(asked#every, kept#samples);
                            let none = thinned(asked#every, kept#without);
                            let places = List.append(List.map(each -> each#place, some), none);
                            Elevation.gatheredAroundForSource(source, places, {samples = Nil, without = Nil}, _ -> checked_ecast(Ok(())))
                                |> Result.mapErr(problem -> "${named}: ${problem}")
                                |> Result.map(now -> Some(verdict(named, some, now#samples) |> Result.flatMap(line -> outline(named, line, none, now#without))))
                        }
                }
        }
}
