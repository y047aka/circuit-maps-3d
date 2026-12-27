/// Ground heights for a circuit's surroundings. Areas use one representative sample;
/// roads are walked at the survey's spacing so their terrain profile is not reduced to
/// a handful of OpenStreetMap nodes. The pure transformations are above; the command at
/// the bottom asks a source and keeps the samples.
///
///     nix run .#geometry -- surroundings-elevation <circuit> [--answer <overpass.json>] [--plan] [--fetch] [--max-requests <N>] [--write]
pub mod Surroundings.Height {

    use Circuit.Circuit
    use Cli.Args.ArgsError
    use Cli.Args.Outcome
    use Geodesy.Place
    use Surroundings.Lay.Area
    use Surroundings.Lay.Road
    use Surroundings.Lay.Surroundings
    use Sys.Console
    use Time.Clock
    use Util.GetOpt.ArgDescr
    use Util.GetOpt.OptionDescr

    /// The representative place of an area: the mean of its ring's vertices, excluding
    /// the closing duplicate. The mean is deterministic and, for the small footprints
    /// drawn here, is a better ground sample than an arbitrary corner. A degenerate ring
    /// falls back to its first position.
    pub def representative(area: Area): Option[Place] =
        let ring = area#ring;
        let open = match (List.head(ring), List.last(ring)) {
            case (Some(first), Some(last)) if first#lon == last#lon and first#lat == last#lat => Option.getWithDefault(ring, List.init(ring))
            case _ => ring
        };
        match open {
            case Nil => List.head(ring) |> Option.map(Surroundings.Lay.roundPlace)
            case _ =>
                let count = Int32.toFloat64(List.length(open));
                let lon = List.foldLeft((sum, at) -> sum + at#lon, 0.0, open) / count;
                let lat = List.foldLeft((sum, at) -> sum + at#lat, 0.0, open) / count;
                Some(Surroundings.Lay.roundPlace({lon = lon, lat = lat}))
        }

    /// A road walked at `Survey`'s spacing, with the same sixth-decimal spelling as the
    /// published surroundings. Consecutive positions that round together are said once.
    pub def roadPlaces(line: List[Place]): List[Place] =
        Survey.densified(line)
            |> List.map((each: Survey.Between) -> each#place)
            |> List.map(Surroundings.Lay.roundPlace)
            |> clean

    /// A heighted road already carries its walked line. Do not walk it again: rounding a
    /// segment can otherwise make it just over the spacing and add points on every run.
    pub def roadPlacesOf(road: Road): List[Place] =
        match road#elevation {
            case Some(_) => clean(road#line)
            case None    => roadPlaces(road#line)
        }

    /// A road of `laid` as it is walked. Where the collection carries heights every line has
    /// been walked already, one the source holds no height along included.
    def walkedIn(laid: Surroundings, road: Road): List[Place] =
        match laid#elevation {
            case Some(_) => clean(road#line)
            case None    => roadPlacesOf(road)
        }

    def clean(places: List[Place]): List[Place] =
        places
            |> List.foldLeft((kept, at) -> match kept {
                case last :: _ if last#lon == at#lon and last#lat == at#lat => kept
                case _ => at :: kept
            }, Nil)
            |> List.reverse

    /// Every place a height is asked for: one per area, then every road walking place.
    /// `distinctPlaces` makes shared vertices and shared road/area samples cost one request.
    pub def places(laid: Surroundings): List[Place] =
        let areas = List.filterMap(representative, laid#areas);
        let roads = List.flatMap(road -> walkedIn(laid, road), laid#lines);
        Elevation.distinctPlaces(List.append(areas, roads))

    /// Lay the kept samples over a surroundings reading. Areas retain their rings and
    /// repeat their representative height; roads replace their line with the walked line
    /// and carry one height per position. A place that was never asked for is an error, never
    /// a zero; one the source holds no height at leaves its area, or its stretch of the
    /// road, without heights.
    pub def apply(circuit: Circuit, laid: Surroundings, kept: Elevation.Kept): Result[String, Surroundings] =
        let none = kept#without |> List.map(Elevation.keyOf) |> List.toSet;
        forM(
            areas <- laid#areas |> Result.traverse(area -> areaWithHeight(circuit, kept, none, area));
            roads <- laid#lines |> Result.traverse(road -> roadsWithHeight(circuit, kept, none, road#kind, walkedIn(laid, road)))
        ) yield {
            extent = laid#extent,
            surveyedAt = laid#surveyedAt,
            areas = areas,
            lines = List.flatten(roads),
            elevation = Some(kept#dataset)
        }

    /// The height kept for a place, or nothing where the source holds none.
    def heightAt(circuit: Circuit, kept: Elevation.Kept, none: Set[String], at: Place): Result[String, Option[Float64]] =
        match Elevation.heightAt(kept, at) {
            case Some(metres) => Ok(Some(metres))
            case None if Set.memberOf(Elevation.keyOf(at), none) => Ok(None)
            case None => Err(
                "${circuit#word}: the kept surroundings elevation holds no height for ${Elevation.keyOf(at)}; run `surroundings-elevation ${circuit#word} --fetch` again"
            )
        }

    def areaWithHeight(circuit: Circuit, kept: Elevation.Kept, none: Set[String], area: Area): Result[String, Area] =
        match representative(area) {
            case None => Err("${circuit#word}: an area has no ring to sample")
            case Some(at) =>
                heightAt(circuit, kept, none, at) |> Result.map(height -> {
                    kind = area#kind,
                    ring = area#ring,
                    elevation = Option.map(List.repeat(List.length(area#ring)), height)
                })
        }

    /// A walked road as its stretches with heights and without, in order: one road where the
    /// source holds a height all along it, or none.
    def roadsWithHeight(circuit: Circuit, kept: Elevation.Kept, none: Set[String], kind: String, line: List[Place]): Result[String, List[Road]] =
        if (List.length(line) < 2)
            Err("${circuit#word}: a road has fewer than two positions after walking")
        else
            line
                |> Result.traverse(at -> heightAt(circuit, kept, none, at) |> Result.map(height -> (at, height)))
                |> Result.map(walked -> stretches(kind, walked))

    /// A line cut where its heights begin and end. A segment has heights where both its ends
    /// do, and neighbouring stretches share the position they meet at, so the road is drawn
    /// unbroken and a stretch cut again is itself.
    pub def stretches(kind: String, walked: List[(Place, Option[Float64])]): List[Road] =
        let high = segment -> match segment { case ((_, a), (_, b)) => Option.nonEmpty(a) and Option.nonEmpty(b) };
        let segments = List.zip(walked, List.drop(1, walked));
        let runs = List.foldRight((segment, acc) -> match acc {
            case (first :: rest) :: more if high(first) == high(segment) => (segment :: first :: rest) :: more
            case _                                                       => (segment :: Nil) :: acc
        }, Nil, segments);
        runs |> List.filterMap(one -> match one {
            case Nil => None
            case first :: _ =>
                let ends = fst(first) :: List.map(snd, one);
                Some({
                    kind = kind,
                    line = List.map(fst, ends),
                    elevation = if (high(first)) Some(List.filterMap(snd, ends)) else None
                })
        })

    // ---------------------------------------------------------------- the plan

    /// A read-only account of what a fetch would ask. `requests = None` is the
    /// tile-dependent São Paulo source, for which no fixed estimate is honest.
    pub type alias Plan = {
        places   = Int32,
        missing  = Int32,
        kept     = Int32,
        source   = Elevation.Source,
        requests = Option[Int32]
    }

    /// Count the places and the missing samples without asking a service. The cache
    /// is the same merged cache that `asking` will give to `gatheredForSource`.
    pub def planOf(placed: List[Place], have: List[Elevation.Sample], source: Elevation.Source): Plan =
        let heights = have |> List.map(each -> (Elevation.keyOf(each#place), each#metres)) |> List.toMap;
        let missing = List.filter(at -> not Map.memberOf(Elevation.keyOf(at), heights), placed);
        let total = List.length(placed);
        let missingCount = List.length(missing);
        {
            places = total,
            missing = missingCount,
            kept = total - missingCount,
            source = source,
            requests = Elevation.requestsFor(source, missing)
        }

    pub def planLines(circuit: Circuit, plan: Plan): List[String] =
        let dataset = Elevation.datasetOf(plan#source);
        let requestLine =
            if (plan#missing == 0)
                "0 requests"
            else
                match (plan#requests, Elevation.requestSize(plan#source)) {
                    case (Some(count), Some(size)) =>
                        let unit = if (size == 1) "place" else "places";
                        "estimated ${count} requests (${size} ${unit} per request, before retries)"
                    case (Some(count), None) =>
                        "at most ${count} requests (a tile each, before retries)"
                    case (None, _) =>
                        "request count is tile-dependent; no fixed estimate"
                };
        "${circuit#word}: ${plan#places} places, ${plan#missing} missing, ${plan#kept} kept" ::
        "${circuit#word}: ${dataset#name}" ::
        "${circuit#word}: ${requestLine}" :: Nil

    def withoutLines(circuit: Circuit, without: List[Place]): List[String] =
        if (List.isEmpty(without)) Nil
        else "${circuit#word}: ${List.length(without)} more places its source holds no height at" :: Nil

    /// Refuse a fetch before its first request when its estimated request count is
    /// over the reader's limit. The estimate deliberately excludes retries; the
    /// option is a preflight guard, not a claim that retries cannot add requests.
    pub def checkRequestLimit(circuit: Circuit, plan: Plan, maximum: Option[Int32]): Result[String, Unit] =
        match (maximum, plan#requests) {
            case (None, _) => Ok(())
            case (Some(_), None) =>
                Err("${circuit#word}: --max-requests cannot be used with ${Elevation.datasetOf(plan#source)#name}: its request count is tile-dependent; use --plan")
            case (Some(limit), Some(estimated)) =>
                if (estimated > limit)
                    Err("${circuit#word}: estimated ${estimated} requests exceeds --max-requests ${limit}; no requests were sent (the estimate excludes retries)")
                else
                    Ok(())
        }

    def progressInterval(): Int32 = 1000

    /// Progress goes to stderr so it does not mix with the command's final report.
    /// The first and last counts are always shown; intermediate counts are throttled.
    /// Whether a progress line is due. The interval is measured from the samples
    /// already kept when the run started, so a cache with an offset does not skip every
    /// intermediate report.
    pub def progressDue(total: Int32, done: Int32, since: Int32, always: Bool): Bool =
        let elapsed = done - since;
        always or done == total or (elapsed >= 0 and Int32.remainder(elapsed, progressInterval()) == 0)

    def reportProgress(circuit: Circuit, total: Int32, done: Int32, since: Int32, always: Bool): Unit \ IO =
        if (progressDue(total, done, since, always))
            Console.runWithIO(() -> Console.eprintln("${circuit#word}: ${done} / ${total} heights kept"))
        else
            ()

    // ---------------------------------------------------------------- the command

    pub type alias Request = {
        circuit     = Circuit,
        answer      = Option[String],
        plan        = Bool,
        fetch       = Bool,
        maxRequests = Option[Int32],
        write       = Bool
    }

    enum Setting with Eq {
        case Answer(String)
        case Fetch
        case Help
        case MaxRequests(String)
        case Plan
        case Writing
    }

    def optionDescrs(): List[OptionDescr[Setting]] =
        Cli.Args.helpDescr(Setting.Help) ::
        {
            optionIds     = Nil,
            optionNames   = "answer" :: Nil,
            argDescriptor = ArgDescr.ReqArg(path -> Some(Setting.Answer(path)), "OVERPASS.JSON"),
            explanation   = "lay heights from a surroundings answer kept here instead of\nthe published surroundings"
        } ::
        {
            optionIds     = Nil,
            optionNames   = "plan" :: Nil,
            argDescriptor = ArgDescr.NoArg(Setting.Plan),
            explanation   = "report places, missing samples and the estimated request count\nwithout asking a service or writing files"
        } ::
        {
            optionIds     = Nil,
            optionNames   = "fetch" :: Nil,
            argDescriptor = ArgDescr.NoArg(Setting.Fetch),
            explanation   = "ask the circuit's terrain source for missing surroundings heights\n(roads are walked at 10 m; this can make many requests)"
        } ::
        {
            optionIds     = Nil,
            optionNames   = "max-requests" :: Nil,
            argDescriptor = ArgDescr.ReqArg(count -> Some(Setting.MaxRequests(count)), "N"),
            explanation   = "refuse before fetching when the estimated request count exceeds N\n(retries are not included in the estimate)"
        } ::
        {
            optionIds     = Nil,
            optionNames   = "write" :: Nil,
            argDescriptor = ArgDescr.NoArg(Setting.Writing),
            explanation   = "write the heighted surroundings file in place"
        } :: Nil

    def isHelp(setting: Setting): Bool =
        setting == Setting.Help

    def answerNamed(setting: Setting): Option[String] =
        match setting {
            case Setting.Answer(path) => Some(path)
            case _                    => None
        }

    pub def parse(args: List[String]): Result[ArgsError, Request] =
        match Cli.Args.scan(optionDescrs(), args) {
            case Err(problem) => Err(problem)
            case Ok(scanned) => completed(scanned)
        }

    def completed(scanned: Cli.Args.Scanned[Setting]): Result[ArgsError, Request] =
        let answer = Cli.Args.lastNamed(answerNamed, scanned#options);
        match maxRequestsOf(scanned#options) {
            case Err(problem) => Err(problem)
            case Ok(maxRequests) =>
                let plan = List.memberOf(Setting.Plan, scanned#options);
                let fetch = List.memberOf(Setting.Fetch, scanned#options);
                let write = List.memberOf(Setting.Writing, scanned#options);
                if (plan and (fetch or write))
                    Err(ArgsError.ParseErrors("--plan is read-only and cannot be combined with --fetch or --write" :: Nil))
                else if (Option.nonEmpty(maxRequests) and not fetch)
                    Err(ArgsError.ParseErrors("--max-requests requires --fetch" :: Nil))
                else
                    match (answer, scanned#words) {
                        case (Some(path), _) if Cli.Args.isFlag(path) =>
                            Err(ArgsError.ParseErrors("--answer names no file to read" :: Nil))
                        case (_, Nil) =>
                            Err(ArgsError.ParseErrors("surroundings-elevation reads one circuit." :: Nil))
                        case (_, one :: _) =>
                            match Circuit.byWord(one) {
                                case None => Err(ArgsError.ParseErrors(Circuit.unknown(one) :: Nil))
                                case Some(circuit) => Ok({
                                    circuit = circuit,
                                    answer = answer,
                                    plan = plan,
                                    fetch = fetch,
                                    maxRequests = maxRequests,
                                    write = write
                                })
                            }
                    }
        }

    def maxRequestsOf(settings: List[Setting]): Result[ArgsError, Option[Int32]] =
        match Cli.Args.lastNamed(maxRequestsNamed, settings) {
            case None => Ok(None)
            case Some(spelled) =>
                match Int32.fromString(spelled) {
                    case Some(count) if count > 0 => Ok(Some(count))
                    case _ => Err(ArgsError.ParseErrors("--max-requests needs a positive integer, not '${spelled}'" :: Nil))
                }
        }

    def maxRequestsNamed(setting: Setting): Option[String] =
        match setting {
            case Setting.MaxRequests(count) => Some(count)
            case _                          => None
        }

    pub def usage(): String =
        Util.GetOpt.usageInfo(
            "usage: nix run .#geometry -- surroundings-elevation <circuit> [--answer <overpass.json>] [--plan] [--fetch] [--max-requests <N>] [--write]",
            optionDescrs()
        )

    pub def arguments(args: List[String]): Cli.Args.Parsed[Request] =
        Cli.Args.prepare(optionDescrs(), usage(), isHelp, completed, args)

    pub def exitCode(args: List[String]): Int32 \ {IO, Clock, Console} =
        Cli.Args.comeTo(arguments(args), asking)

    /// Read the input surroundings and its separate cache. `--fetch` fills only the
    /// missing places; without it the command checks that the cache covers the drawing.
    def asking(asked: Request): Outcome \ {IO, Clock} =
        let circuit = asked#circuit;
        match readInput(asked, circuit) {
            case Err(problem) => Outcome.Failed(problem)
            case Ok(laid) =>
                match readCache(circuit) {
                    case Err(problem) => Outcome.Failed(problem)
                    case Ok(have) =>
                        match Circuit.surroundingsSource(circuit) {
                            case None => Outcome.Failed("${circuit#word}: no elevation source is authored for this circuit")
                            case Some(source) =>
                                let dataset = Elevation.datasetOf(source);
                                let none = have#without |> List.map(Elevation.keyOf) |> List.toSet;
                                let wanted = places(laid);
                                let plan = planOf(List.filter(at -> not Set.memberOf(Elevation.keyOf(at), none), wanted), have#samples, source);
                                if (asked#plan)
                                    Outcome.Done(List.append(planLines(circuit, plan), withoutLines(circuit, have#without)))
                                else if (asked#fetch)
                                    match checkRequestLimit(circuit, plan, asked#maxRequests) {
                                        case Err(problem) => Outcome.Failed(problem)
                                        case Ok(_) =>
                                            reportProgress(circuit, plan#places, plan#kept, plan#kept, true);
                                            let keeping = found -> {
                                                keep(circuit, dataset, found)
                                                    |> Result.map(_ -> reportProgress(circuit, plan#places, List.length(found#samples), plan#kept, false))
                                            };
                                            match Elevation.gatheredAroundForSource(source, wanted, have, keeping) {
                                                case Err(problem) => Outcome.Failed("${circuit#word}: ${problem}")
                                                case Ok(found) =>
                                                    match keep(circuit, dataset, found) {
                                                        case Err(problem) => Outcome.Failed("${circuit#word}: ${problem}")
                                                        case Ok(_) =>
                                                            match finish(circuit, laid, dataset, found, asked#write) {
                                                                case Err(problem) => Outcome.Failed(problem)
                                                                case Ok(line) => Outcome.Done(line :: Nil)
                                                            }
                                                    }
                                            }
                                    }
                                else
                                    match have#samples {
                                        case Nil => Outcome.Done("${circuit#word}: no kept surroundings elevation yet — asking a source is `--fetch`'s" :: Nil)
                                        case _ =>
                                            match finish(circuit, laid, dataset, have, asked#write) {
                                                case Err(problem) => Outcome.Failed(problem)
                                                case Ok(line) => Outcome.Done(line :: Nil)
                                            }
                                    }
                        }
                }
        }

    /// Read either a hand-kept Overpass answer or the published GeoJSON, without asking
    /// OpenStreetMap. Heights already present in the published file are replaced from the
    /// cache on the next run, so the command is idempotent.
    def readInput(asked: Request, circuit: Circuit): Result[String, Surroundings] \ IO =
        match asked#answer {
            case Some(path) =>
                forM(
                    spelled <- Cli.Errors.readFile(path) |> Result.mapErr(problem -> "${problem}");
                    answer  <- Overpass.Answer.read(spelled) |> Result.mapErr(problem -> "${circuit#word}: the answer lays nothing: ${problem}");
                    box     <- Surroundings.boxOf(circuit) |> Result.mapErr(problem -> "${problem}");
                    laid    <- Surroundings.Lay.laid(box, answer) |> Result.mapErr(problem -> "${circuit#word}: ${problem}")
                ) yield laid
            case None => readPublished(circuit)
        }

    def readPublished(circuit: Circuit): Result[String, Surroundings] \ IO =
        let at = Circuit.surroundingsOf(circuit);
        Cli.Errors.readFile(at)
            |> Result.mapErr(problem -> "${problem}")
            |> Result.flatMap(text -> Surroundings.File.read(at, text))

    /// Read the separate surroundings cache, then reuse the lap's samples asked at
    /// the same places. A malformed file is refused, rather than being mistaken for
    /// an empty cache and causing a full fetch.
    def readCache(circuit: Circuit): Result[String, Elevation.Found] \ IO =
        match Circuit.surroundingsSource(circuit) {
            case None => Ok({samples = Nil, without = Nil})
            case Some(source) =>
                let dataset = Elevation.datasetOf(source);
                forM(
                    surrounding <- readSurroundingCache(circuit, dataset);
                    course <- readCourseCache(circuit, dataset)
                ) yield {samples = mergeSamples(surrounding#samples, course), without = surrounding#without}
        }

    def readSurroundingCache(circuit: Circuit, dataset: Elevation.Dataset): Result[String, Elevation.Found] \ IO =
        let at = Circuit.keptSurroundingsElevation(circuit);
        match Util.Files.exists(at) {
            case Err(problem) => Err("${at}: ${problem}")
            case Ok(false) => Ok({samples = Nil, without = Nil})
            case Ok(true) =>
                Cli.Errors.readFile(at)
                    |> Result.mapErr(problem -> "${problem}")
                    |> Result.flatMap(text -> Elevation.foundFromText(dataset, text))
                    |> Result.mapErr(problem -> "the kept surroundings elevation ${at} is malformed: ${problem}; repair or remove it before `--fetch`")
        }

    def readCourseCache(circuit: Circuit, dataset: Elevation.Dataset): Result[String, List[Elevation.Sample]] \ IO =
        Elevation.keptText(circuit) |> Result.flatMap(found -> match found {
            case None => Ok(Nil)
            case Some(text) => Elevation.keptFromText(dataset, text)
        })

    /// Surrounding samples win a key collision; course samples fill places the surrounding
    /// cache does not have, so a shared place is not asked for twice. A course sample asked
    /// at more than the surroundings' six decimals is left out: its height is of a place
    /// beside the rounded one, and asking there would not answer it again.
    pub def mergeSamples(primary: List[Elevation.Sample], secondary: List[Elevation.Sample]): List[Elevation.Sample] =
        def walk(rest: List[Elevation.Sample], seen: Set[String], kept: List[Elevation.Sample]): List[Elevation.Sample] =
            match rest {
                case Nil => List.reverse(kept)
                case sample :: more =>
                    let key = Elevation.keyOf(sample#place);
                    if (Set.memberOf(key, seen))
                        walk(more, seen, kept)
                    else
                        walk(more, Set.insert(key, seen), sample :: kept)
            };
        let askedThere = sample -> Elevation.keyOf(Surroundings.Lay.roundPlace(sample#place)) == Elevation.keyOf(sample#place);
        walk(List.append(primary, List.filter(askedThere, secondary)), Set.empty(), Nil)

    def keep(circuit: Circuit, dataset: Elevation.Dataset, found: Elevation.Found): Result[String, Unit] \ IO =
        Cli.Errors.writeFileAtomic(Circuit.keptSurroundingsElevation(circuit), Elevation.writtenFound(dataset, found))
            |> Result.mapErr(problem -> "${problem}")

    def keptOf(dataset: Elevation.Dataset, found: Elevation.Found): Elevation.Kept =
        {
            dataset = dataset,
            samples = found#samples,
            without = found#without,
            heights = found#samples |> List.map(each -> (Elevation.keyOf(each#place), each#metres)) |> List.toMap
        }

    /// Reapply the surrounding cache to a freshly laid answer. The ordinary surroundings
    /// refresh uses this when the published file already has heights: it must not silently
    /// strip them when the fresh answer has places the cache does not cover. Only the
    /// surrounding cache is used here, so a read-only refresh cannot create a new cache
    /// as a side effect.
    pub def reapply(circuit: Circuit, laid: Surroundings): Result[String, Surroundings] \ IO =
        match Circuit.surroundingsSource(circuit) {
            case None => Err("${circuit#word}: no elevation source is authored for this circuit")
            case Some(source) =>
                let dataset = Elevation.datasetOf(source);
                readSurroundingCache(circuit, dataset) |> Result.flatMap(have ->
                    if (List.isEmpty(have#samples))
                        Err("${circuit#word}: the published surroundings have heights, but no surrounding cache covers this answer; run `surroundings-elevation ${circuit#word} --fetch` first")
                    else
                        apply(circuit, laid, keptOf(dataset, have))
                )
        }

    /// Both the cache and the published GeoJSON are replaced by atomic rename when
    /// `write` is set, so a failed write cannot expose a partially written file.
    def finish(circuit: Circuit, laid: Surroundings, dataset: Elevation.Dataset, found: Elevation.Found, write: Bool): Result[String, String] \ IO =
        let kept = keptOf(dataset, found);
        let current = currentFound(laid, kept);
        let count = List.length(current#samples);
        let lacking = match List.length(current#without) {
            case 0    => ""
            case none => ", and none at ${none} places its source leaves out"
        };
        Surroundings.Height.apply(circuit, laid, kept) |> Result.flatMap(heighted -> {
            let at = Circuit.surroundingsOf(circuit);
            let text = Surroundings.File.file(heighted);
            if (write)
                forM(
                    _ <- keep(circuit, dataset, current);
                    _ <- Cli.Errors.writeFileAtomic(at, text) |> Result.mapErr(problem -> "${problem}")
                ) yield "${circuit#word}: ${count} surroundings heights written at ${at}${lacking}"
            else
                Ok("${circuit#word}: ${count} surroundings heights ready at ${at} — `--write` lays them${lacking}")
        })

    /// The samples used by this drawing, in its sampling order. In particular, a cache
    /// merged with lap samples does not carry unrelated lap places into the surroundings
    /// cache when an offline `--write` is requested.
    def currentFound(laid: Surroundings, kept: Elevation.Kept): Elevation.Found =
        let byKey = kept#samples |> List.map(each -> (Elevation.keyOf(each#place), each)) |> List.toMap;
        let none = kept#without |> List.map(Elevation.keyOf) |> List.toSet;
        let wanted = places(laid);
        {
            samples = List.filterMap(at -> Map.get(Elevation.keyOf(at), byKey), wanted),
            without = List.filter(at -> Set.memberOf(Elevation.keyOf(at), none), wanted)
        }
}
