/// Which relation OpenStreetMap holds a circuit as -- the question asked before a
/// circuit has a config, and the one a config is then authored from.
///
///     nix run .#geometry -- probe 47.96,0.23 --radius 5
///     nix run .#geometry -- probe 47.9661,0.2086,47.9925,0.2405
///
/// Each candidate relation the box holds is printed whole: its tags as they stand,
/// its member ways measured, its roles counted. Around Le Mans the full 13.6 km
/// circuit and the 4.4 km Grand Prix circuit both stand, and the measured lap is
/// what tells them apart -- which is why the report goes to a human and asks
/// nothing of a name.
///
/// Nothing here is written: the answer the report prints is what a circuit's
/// config is authored from, and the pipeline that draws the geometry begins
/// there. `Candidates` is the reading of an answer already got, `Overpass.Query`
/// spells the two questions, and this is the asking and the printing.
pub mod Probe {

    use Candidates.{bboxOf, bounds, describe, looksLikeACircuit, measure}
    use Cli.Args.ArgsError
    use Cli.Args.Outcome
    use Overpass.OpenStreetMap
    use Overpass.Answer.Element
    use Sys.Console
    use Util.GetOpt.ArgDescr
    use Util.GetOpt.OptionDescr

    /// How far round each centre to look, and the places to look round.
    pub type alias Request = {
        radius = Float64,
        places = List[String],
        json   = Bool
    }

    /// How far a centre is widened by default: 5 km, which holds the Grand Prix
    /// circuit at Le Mans and not the full Sarthe one.
    pub def defaultRadius(): Float64 = 5.0

    /// How many candidates get their ways asked for. A box that catches a road
    /// tagged as a route catches it for its whole length.
    pub def probeLimit(): Int32 = 10

    enum Setting with Eq {
        case Help
        case Json
        case Radius(String)
    }

    def optionDescrs(): List[OptionDescr[Setting]] =
        Cli.Args.helpDescr(Setting.Help) ::
        {
            optionIds     = Nil,
            optionNames   = "radius" :: Nil,
            argDescriptor = ArgDescr.ReqArg(km -> Some(Setting.Radius(km)), "KM"),
            explanation   = "how far round each named centre to look\n(default ${defaultRadius()} km)"
        } ::
        Cli.Args.jsonDescr(Setting.Json) :: Nil

    def isHelp(setting: Setting): Bool =
        setting == Setting.Help

    pub def parse(args: List[String]): Result[ArgsError, Request] =
        match Cli.Args.scan(optionDescrs(), args) {
            case Err(problem) => Err(problem)
            case Ok(scanned)  => completed(scanned)
        }

    def completed(scanned: Cli.Args.Scanned[Setting]): Result[ArgsError, Request] =
        complete(scanned#options, scanned#words, List.memberOf(Setting.Json, scanned#options))

    def complete(settings: List[Setting], places: List[String], json: Bool): Result[ArgsError, Request] =
        match radiusOf(settings) {
            case Err(problem) => Err(problem)
            case Ok(radius)   =>
                match places {
                    case Nil   => Err(ArgsError.ParseErrors(placesWanted() :: Nil))
                    case named => Ok({ radius = radius, places = named, json = json })
                }
        }

    def placesWanted(): String =
        "the probe reads one or more places, each a <lat>,<lon> centre or a <south>,<west>,<north>,<east> box."

    /// The last `--radius` wins, as a repeated option usually does. Nought and a
    /// negative are refused rather than widened into a box that does not open.
    def radiusOf(settings: List[Setting]): Result[ArgsError, Float64] =
        match Cli.Args.lastNamed(radiusNamed, settings) {
            case None => Ok(defaultRadius())
            case Some(spelled) =>
                match Float64.fromString(spelled) {
                    case Some(km) =>
                        if (km > 0.0)
                            Ok(km)
                        else
                            Err(ArgsError.ParseErrors(notARadius(spelled) :: Nil))
                    case None => Err(ArgsError.ParseErrors(notARadius(spelled) :: Nil))
                }
        }

    def notARadius(spelled: String): String =
        "\"${spelled}\" is not a radius: --radius is kilometres, and more than nought."

    def radiusNamed(setting: Setting): Option[String] =
        match setting {
            case Setting.Radius(km) => Some(km)
            case _                  => None
        }

    pub def usage(): String =
        Util.GetOpt.usageInfo(
            "usage: nix run .#geometry -- probe <lat>,<lon> [...] [--radius <km>] [--json], or <south>,<west>,<north>,<east> [...]",
            optionDescrs()
        )

    // ------------------------------------------------------------------ the asking

    /// The exit code the probe comes to: 1 for arguments it cannot ask with, and
    /// for a question no runner answered.
    pub def exitCode(args: List[String]): Int32 \ { Console, OpenStreetMap } =
        Cli.Args.comeTo(arguments(args), asking)

    /// The arguments as far as the flag table reads them, before the probe asks
    /// which places its reader named.
    pub def arguments(args: List[String]): Cli.Args.Parsed[Request] =
        Cli.Args.prepare(optionDescrs(), usage(), isHelp, completed, args)

    /// Every place named, probed in turn, and said: as sentences, each place as soon as
    /// it is probed, or with `--json` as one document once every place is. The first
    /// question no runner answers ends the run: the next place would be refused for the
    /// same reason.
    pub def asking(request: Request): Outcome \ { Console, OpenStreetMap } =
        match probedAll(request#radius, request#places, shown(request#json), Nil) {
            case Ok(probed) =>
                if (request#json) Cli.Json.answered(false, document(request, probed)) else Outcome.Done(Nil)
            case Err((problem, probed)) =>
                if (request#json)
                    Cli.Json.failed(problem, ("radius_km", Cli.Json.spelled(request#radius)) :: ("places", Cli.Json.list(placeJson, probed)) :: Nil)
                else
                    Outcome.Failed(problem)
        }

    /// A place probed, printed at once as sentences; under `--json` nothing is printed
    /// until the document is whole.
    def shown(json: Bool, probed: Probed): Unit \ Console =
        if (json) () else foreach (line <- spokenOf(probed)) Console.println(line)

    /// One place probed: the box it opened to, and what each relation the box holds
    /// came to.
    pub type alias Probed = {
        place     = String,
        box       = Candidates.Box,
        relations = List[Seen]
    }

    pub type alias Seen = {
        relation = Element,
        came     = Came
    }

    /// What a relation came to: left alone for its tags or for the limit, or asked for
    /// its ways and measured — or not, where the answer for them would not read.
    pub enum Came {
        case NotACircuit
        case OverLimit
        case Measured(Candidates.Measured)
        case Unmeasured(String)
    }

    /// The places in turn, each shown once it is probed. A failure carries the places
    /// probed before it.
    def probedAll(
        radius: Float64,
        places: List[String],
        show: Probed -> Unit \ ef,
        done: List[Probed]
    ): Result[(String, List[Probed]), List[Probed]] \ { ef, OpenStreetMap } =
        match places {
            case Nil => Ok(List.reverse(done))
            case place :: rest =>
                match probePlace(radius, place) {
                    case Err(problem) => Err((problem, List.reverse(done)))
                    case Ok(probed) =>
                        show(probed);
                        probedAll(radius, rest, show, probed :: done)
                }
        }

    /// One place: the box it opens to, the relations the box holds, and each of those
    /// that could name a circuit asked again for its ways and measured.
    def probePlace(radius: Float64, place: String): Result[String, Probed] \ OpenStreetMap =
        forM(
            box   <- bboxOf(place, radius);
            found <- Overpass.read(Overpass.Query.candidates(bounds(box)))
        ) yield {place = place, box = box, relations = seenAll(found#elements)}

    /// What a box holding nothing tagged as a circuit means, which is either an
    /// answer about the box or one about OpenStreetMap.
    def untagged(): String =
        "  nothing tagged as a circuit, a motor-sport route or a raceway here. Either the box misses the circuit -- widen it -- or OpenStreetMap holds the ground untagged, and this pipeline, which chains a relation's ways, has nothing to start from."

    /// Each candidate relation the answer names; the ones whose tags could name a
    /// circuit are asked again for their ways and measured, up to the limit. A
    /// candidate whose ways come back wrong is reported and the reading goes on.
    def seenAll(elements: List[Element]): List[Seen] \ OpenStreetMap =
        let (_, seen) = List.foldLeft((held, element) -> {
            let (probed, said) = held;
            let came = cameTo(probeLimit(), probed, element);
            let counted = match came {
                case Came.Measured(_)   => probed + 1
                case Came.Unmeasured(_) => probed + 1
                case _                  => probed
            };
            (counted, {relation = element, came = came} :: said)
        }, (0, Nil), elements);
        List.reverse(seen)

    def cameTo(limit: Int32, probed: Int32, element: Element): Came \ OpenStreetMap =
        if (not looksLikeACircuit(element#tags))
            Came.NotACircuit
        else if (probed >= limit)
            Came.OverLimit
        else
            match measured(element) {
                case Ok(read)     => Came.Measured(read)
                case Err(problem) => Came.Unmeasured(problem)
            }

    /// The relation's ways, asked for and measured: the asking is here, the reading
    /// of the answer is `Candidates.measure`'s.
    def measured(element: Element): Result[String, Candidates.Measured] \ OpenStreetMap =
        Overpass.read(Overpass.Query.ways(element#id))
            |> Result.flatMap(answer -> measure(answer#elements, element#id))

    // ------------------------------------------------------------------ the saying

    /// A place as the sentences print it: the box, then each relation and what it came to.
    def spokenOf(probed: Probed): List[String] =
        "" :: List.append(headerOf(probed), linesOf(probed))

    def headerOf(probed: Probed): List[String] =
        "== ${probed#place} (bbox ${bounds(probed#box)})" :: Nil

    def linesOf(probed: Probed): List[String] =
        match probed#relations {
            case Nil  => untagged() :: Nil
            case seen => List.flatMap(seenLines, seen)
        }

    def seenLines(seen: Seen): List[String] =
        "  relation ${seen#relation#id}  ${describe(seen#relation#tags)}" :: (cameLine(seen#came) :: Nil)

    def cameLine(came: Came): String =
        match came {
            case Came.NotACircuit      => "      not probed: tagged as neither a circuit, a motor-sport route nor a raceway"
            case Came.OverLimit        => "      not probed: the limit of probed candidates is used up"
            case Came.Measured(read)   => "      ${spelled(read)}"
            case Came.Unmeasured(why)  => "      probing failed: ${why}"
        }

    /// The probe as one document: the radius, and each place with the relations its
    /// box holds, their tags whole and their ways measured.
    def document(request: Request, probed: List[Probed]): Util.Json.Json =
        Cli.Json.object(
            ("radius_km", Cli.Json.spelled(request#radius))
            :: ("places", Cli.Json.list(placeJson, probed))
            :: Nil
        )

    def placeJson(probed: Probed): Util.Json.Json =
        Cli.Json.object(
            ("place", Cli.Json.text(probed#place))
            :: ("bbox", Cli.Json.object(
                ("south", Cli.Json.degrees(probed#box#s)) :: ("west", Cli.Json.degrees(probed#box#w))
                :: ("north", Cli.Json.degrees(probed#box#n)) :: ("east", Cli.Json.degrees(probed#box#e)) :: Nil))
            :: ("relations", Cli.Json.list(seenJson, probed#relations))
            :: ("said", Cli.Json.texts(List.append(headerOf(probed), linesOf(probed))))
            :: Nil
        )

    def seenJson(seen: Seen): Util.Json.Json = {
        let tags = seen#relation#tags |> Map.toList |> List.map(pair -> match pair { case (k, v) => (k, Cli.Json.text(v)) });
        let (probed, more) = match seen#came {
            case Came.NotACircuit     => ("not_a_circuit", Nil)
            case Came.OverLimit       => ("over_limit", Nil)
            case Came.Measured(read)  => ("measured", ("measured", measuredJson(read)) :: Nil)
            case Came.Unmeasured(why) => ("failed", ("problem", Cli.Json.text(why)) :: Nil)
        };
        Cli.Json.object(
            ("id", Cli.Json.id(seen#relation#id))
            :: ("tags", Cli.Json.object(tags))
            :: ("probed", Cli.Json.text(probed))
            :: more
        )
    }

    /// What a relation measures to: the lap chained from its unroled ways, the pit, and
    /// every role it carries ways under, in whole metres as the sentence prints them.
    def measuredJson(read: Candidates.Measured): Util.Json.Json =
        Cli.Json.object(
            ("lap", tallyJson(read#lap))
            :: ("pit", Cli.Json.maybe(tallyJson, read#pit))
            :: ("roles", Cli.Json.list(tallyJson, read#roles))
            :: ("node_roles", Cli.Json.texts(read#nodeRoles))
            :: Nil
        )

    def tallyJson(entry: Candidates.Tally): Util.Json.Json =
        Cli.Json.object(
            ("role", Cli.Json.text(entry#role))
            :: ("ways", Cli.Json.count(entry#ways))
            :: ("metres", Cli.Json.metres(0, entry#metres))
            :: Nil
        )

    /// What a relation measures to, in the one line the probe prints beside its id.
    /// The role a lap is chained from prints as `(none)`, since the empty string is
    /// not a thing a reader can see.
    def spelled(read: Candidates.Measured): String =
        let pitNote = match read#pit {
            case None    => ""
            case Some(p) => ", pit ${whole(p#metres)} m"
        };
        let nodeNote = match read#nodeRoles {
            case Nil => ""
            case _   => "; nodes: ${String.intercalate(", ", read#nodeRoles)}"
        };
        "lap ${whole(read#lap#metres)} m over ${read#lap#ways} unroled way${plural(read#lap#ways)}${pitNote}; roles: ${String.intercalate(", ", List.map(tallyOf, read#roles))}${nodeNote}"

    def tallyOf(entry: Candidates.Tally): String =
        let named = if (entry#role == "") "(none)" else entry#role;
        "${named}: ${entry#ways} way${plural(entry#ways)}"

    /// A distance as the probe prints it: whole metres, which is all a relation
    /// measured off an answer is worth.
    def whole(metres: Float64): String =
        "${(metres + 0.5) |> Float64.floor |> Float64.truncateToInt64}"

    def plural(ways: Int32): String = if (ways == 1) "" else "s"
}
