/// The map's drawing laid over the survey by numbers rather than by eye.
///
///     nix run .#geometry -- fit <circuit> [--points <fit.json>] [--within <m>] [--json]
///
/// A circuit map gives every line a distance from its finish line and no line a degree.
/// Where nothing on the ground tags the finish line, its place is read off the drawing:
/// the drawing is placed over the survey, and the lines it draws are read against the
/// distances it prints. This is that reading, kept to figures.
///
/// The points are kept in `circuits/<word>/fit.json`, never the drawing: the maps are not
/// to be redistributed, so the image stays with whoever supplied it and only what was
/// read off it is kept — places on the drawing, in its pixels, matched to places on the
/// ground (`matched`), and the drawn lines' places in the same pixels, each by the name
/// the spec gives its printed distance (`lines`; `finish` is the zero).
///
/// Two steps, each by least squares:
///
/// 1. **The placement.** The similarity — a scale, a turn and a shift, and no shear — that
///    carries the drawing's pixels onto the survey's plane with the least squared miss
///    over the matched points. Each matched point's miss is its residual.
/// 2. **The zero.** Each drawn line, placed, stands somewhere round the published lap;
///    less its printed distance, that is where it says the finish line is. The zero is
///    the mean of what the lines say, and each line's residual is how far it says
///    otherwise.
///
/// The answer is where the zero stands against the published one, in metres round the
/// lap and in degrees, and every residual. A reading whose worst residual — a matched
/// point's, a line's, or a placed line's distance off the lap — exceeds `--within` is
/// refused: a verdict on stdout at 1, as a fence's is.
pub mod Fit {

    use Apart.Metred
    use Cli.Args.ArgsError
    use Cli.Args.Outcome
    use Geodesy.Place
    use Geodesy.Point
    use Sys.Console
    use Util.GetOpt.ArgDescr
    use Util.GetOpt.OptionDescr
    use Util.Json.Json

    import java.lang.Math

    /// How far a reading may miss before it is refused, unless the reader names
    /// another: the `within_m` the configs allow a timing line.
    pub def defaultWithin(): Float64 = 25.0

    // ------------------------------------------------------------- the points, read

    /// A place on the drawing, in its pixels: `x` to the right and `y` down, as an
    /// image is measured.
    pub type alias Pixel = {
        x = Float64,
        y = Float64
    }

    /// A place the drawing and the ground both show: a corner's apex, a bridge, the
    /// end of a pit wall. `what` is what it is, for the report.
    pub type alias Matched = {
        what   = String,
        pixel  = Pixel,
        ground = Place
    }

    /// A line the drawing draws, by the name the spec prints its distance under.
    pub type alias Drawn = {
        name  = String,
        pixel = Pixel
    }

    /// What was read off one drawing.
    pub type alias Points = {
        drawing = String,
        matched = List[Matched],
        lines   = List[Drawn]
    }

    /// The names a points file may give, and no others.
    def pointKeys(): List[String] =
        "drawing" :: "matched" :: "lines" :: Nil

    /// A `fit.json`, read: what drawing it was read off, two or more matched places
    /// that do not all stand at one pixel, and two or more drawn lines, each named once
    /// — a zero read from one line checks nothing.
    pub def pointsOf(text: String): Result[String, Points] =
        match Util.Json.parse(text) {
            case Err(problem) => Err("the points are no JSON: ${problem}")
            case Ok(Json.JObject(fields)) =>
                match Map.keysOf(fields) |> Set.toList |> List.filter(key -> not List.memberOf(key, pointKeys())) {
                    case Nil =>
                        forM(
                            drawing <- textAt("drawing", fields) |> Result.flatMap(Option.toOk("the points say no drawing they were read off"));
                            matched <- listAt("matched", fields) |> Result.flatMap(Result.traverse(matchedOf));
                            lines   <- listAt("lines", fields) |> Result.flatMap(Result.traverse(drawnOf));
                            _       <- enough(matched, lines)
                        ) yield {drawing = drawing, matched = matched, lines = lines}
                    case strays => Err("the points name ${String.intercalate(", ", strays)}, which they do not take (they name ${String.intercalate(", ", pointKeys())})")
                }
            case Ok(_) => Err("the points are no JSON object")
        }

    def enough(matched: List[Matched], lines: List[Drawn]): Result[String, Unit] =
        let names = List.map(line -> line#name, lines);
        let twice = names |> List.filter(name -> List.count(seen -> seen == name, names) > 1) |> List.distinct;
        if (List.length(matched) < 2)
            Err("the points match ${List.length(matched)} place(s): a placement needs two or more")
        else if (List.length(lines) < 2)
            Err("the points draw ${List.length(lines)} line(s): a zero read from one line checks nothing")
        else if (not List.isEmpty(twice))
            Err("the points draw ${String.intercalate(", ", twice)} more than once")
        else
            Ok(())

    def matchedOf(json: Json): Result[String, Matched] =
        match json {
            case Json.JObject(fields) =>
                forM(
                    what <- textAt("what", fields) |> Result.flatMap(Option.toOk("a matched place says not what it is"));
                    x    <- numberAt("x", fields);
                    y    <- numberAt("y", fields);
                    lat  <- numberAt("lat", fields);
                    lon  <- numberAt("lon", fields)
                ) yield {what = what, pixel = {x = x, y = y}, ground = {lat = lat, lon = lon}}
            case _ => Err("a matched place is not an object")
        }

    def drawnOf(json: Json): Result[String, Drawn] =
        match json {
            case Json.JObject(fields) =>
                forM(
                    name <- textAt("name", fields) |> Result.flatMap(Option.toOk("a drawn line gives no name"));
                    x    <- numberAt("x", fields);
                    y    <- numberAt("y", fields)
                ) yield {name = name, pixel = {x = x, y = y}}
            case _ => Err("a drawn line is not an object")
        }

    def textAt(key: String, fields: Map[String, Json]): Result[String, Option[String]] =
        match Map.get(key, fields) {
            case None                     => Ok(None)
            case Some(Json.JString(said)) => Ok(Some(said))
            case Some(_)                  => Err("the points' ${key} is not text")
        }

    def listAt(key: String, fields: Map[String, Json]): Result[String, List[Json]] =
        match Map.get(key, fields) {
            case Some(Json.JArray(items)) => Ok(Vector.toList(items))
            case Some(_)                  => Err("the points' ${key} is not a list")
            case None                     => Err("the points give no ${key}")
        }

    def numberAt(key: String, fields: Map[String, Json]): Result[String, Float64] =
        match Map.get(key, fields) {
            case Some(Json.JNumber(spelled)) =>
                Float64.fromString(BigDecimal.toPlainString(spelled)) |> Option.toOk("the points' ${key} is a number no double reads")
            case Some(_) => Err("the points' ${key} is not a number")
            case None    => Err("a point gives no ${key}")
        }

    // ----------------------------------------------------------- the printed distances

    /// What the spec prints for every line it gives a distance to, from the finish
    /// line: `finish` itself at nought, and each of `lines` at its `metres`.
    pub def printedOf(text: String): Result[String, Map[String, Float64]] =
        match Util.Json.parse(text) {
            case Err(problem) => Err("the spec is no JSON: ${problem}")
            case Ok(Json.JObject(fields)) =>
                match Map.get("lines", fields) {
                    case None => Ok(Map.singleton("finish", 0.0))
                    case Some(Json.JObject(lines)) =>
                        lines
                            |> Map.toList
                            |> Result.traverse(match (name, line) -> metresOf(name, line) |> Result.map(metres -> (name, metres)))
                            |> Result.map(found -> Map.insert("finish", 0.0, List.toMap(found)))
                    case Some(_) => Err("the spec's lines are not an object")
                }
            case Ok(_) => Err("the spec is no JSON object")
        }

    def metresOf(name: String, line: Json): Result[String, Float64] =
        match line {
            case Json.JObject(fields) =>
                match Map.get("metres", fields) {
                    case Some(Json.JNumber(spelled)) =>
                        Float64.fromString(BigDecimal.toPlainString(spelled)) |> Option.toOk("the spec's lines.${name}.metres is a number no double reads")
                    case _ => Err("the spec's lines.${name} gives no metres")
                }
            case _ => Err("the spec's lines.${name} is not an object")
        }

    // ---------------------------------------------------------------- the placement

    /// The similarity carrying a pixel onto the plane: `east = a·x − b·y + east0` and
    /// `south = b·x + a·y + south0`. The image's `y` runs down as the plane's south
    /// does, so a drawing with north up is turned by nought.
    pub type alias Placement = {
        a      = Float64,
        b      = Float64,
        east0  = Float64,
        south0 = Float64
    }

    pub def placed(placement: Placement, pixel: Pixel): Point = {
        x = (placement#a * pixel#x) - (placement#b * pixel#y) + placement#east0,
        y = (placement#b * pixel#x) + (placement#a * pixel#y) + placement#south0
    }

    /// Metres a pixel of the drawing comes to.
    pub def metresPerPixel(placement: Placement): Float64 =
        Geodesy.hypot(placement#a, placement#b)

    /// Degrees the drawing is turned by, clockwise, to lie on the plane north up.
    pub def turnedBy(placement: Placement): Float64 =
        unsafe IO { Math.atan2(placement#b, placement#a) } / Geodesy.radians()

    /// The least-squares similarity over pairs of a pixel and the place it stands at
    /// on the plane: each side centred on its own mean, the turn and scale are the
    /// pairs' dot and cross products over the pixels' spread. Pairs whose pixels all
    /// stand at one place spread nothing, and place nothing.
    pub def placementOf(pairs: List[(Pixel, Point)]): Result[String, Placement] =
        match pairs {
            case Nil => Err("no place is matched")
            case _ =>
                let n = Int32.toFloat64(List.length(pairs));
                let mean = f -> List.foldLeft((total, pair) -> total + f(pair), 0.0, pairs) / n;
                let mx = mean(match (pixel, _) -> pixel#x);
                let my = mean(match (pixel, _) -> pixel#y);
                let me = mean(match (_, point) -> point#x);
                let ms = mean(match (_, point) -> point#y);
                let sum = f -> List.foldLeft((total, pair) -> total + f(pair), 0.0, pairs);
                let spread = sum(match (pixel, _) -> ((pixel#x - mx) * (pixel#x - mx)) + ((pixel#y - my) * (pixel#y - my)));
                if (spread == 0.0)
                    Err("the matched places all stand at one pixel: they place nothing")
                else {
                    let a = sum(match (pixel, point) -> ((pixel#x - mx) * (point#x - me)) + ((pixel#y - my) * (point#y - ms))) / spread;
                    let b = sum(match (pixel, point) -> ((pixel#x - mx) * (point#y - ms)) - ((pixel#y - my) * (point#x - me))) / spread;
                    Ok({a = a, b = b, east0 = me - (a * mx) + (b * my), south0 = ms - (b * mx) - (a * my)})
                }
        }

    // ---------------------------------------------------------------------- the fit

    /// A matched place and how far the placement puts its pixel from its ground.
    pub type alias Missed = {
        what   = String,
        metres = Float64
    }

    /// A drawn line read: what the map prints for it, where round the published lap
    /// its placed pixel stands, how far off the lap, and how far it says the zero is
    /// from where the fit puts it.
    pub type alias Read = {
        name     = String,
        printed  = Float64,
        surveyed = Float64,
        offLap   = Float64,
        residual = Float64
    }

    /// The fit: the placement and its misses, the lap it was read round, where the zero
    /// stands against the published zero — metres round the lap, and the place — and
    /// every line's reading.
    pub type alias Fitted = {
        placement = Placement,
        missed    = List[Missed],
        lap       = Float64,
        zero      = Float64,
        zeroAt    = Place,
        read      = List[Read]
    }

    /// The fit of the points over a published lap — its places, and the metres each
    /// stands at from the published zero — against the printed distances.
    pub def fitOf(points: Points, printed: Map[String, Float64], coords: List[Place], metres: List[Float64]): Result[String, Fitted] =
        match (Geodesy.parallelOf(coords), List.last(metres)) {
            case (Some(parallel), Some(lap)) if lap > 0.0 =>
                let onPlane = Geodesy.projectOn(parallel);
                forM(
                    line      <- Apart.line(List.map(onPlane, coords), metres);
                    printings <- Result.traverse(drawn -> Map.get(drawn#name, printed) |> Option.toOk(unprinted(drawn#name, printed)), points#lines);
                    placement <- placementOf(List.map(m -> (m#pixel, onPlane(m#ground)), points#matched));
                    stood     <- Result.traverse(drawn -> Apart.nearestOn(line, placed(placement, drawn#pixel)) |> Option.toOk("the lap holds no places to read ${drawn#name} on"), points#lines)
                ) yield {
                    let says = List.zipWith((near, print) -> wrapped(lap, near#metres - print), stood, printings);
                    let first = Option.getWithDefault(0.0, List.head(says));
                    let zero = wrapped(lap, first + (List.foldLeft((total, said) -> total + wrapped(lap, said - first), 0.0, says) / Int32.toFloat64(List.length(says))));
                    let read = List.zip(points#lines, List.zip(stood, printings)) |> List.map(match (drawn, (near, print)) -> {
                        name = drawn#name, printed = print, surveyed = near#metres, offLap = near#distance,
                        residual = wrapped(lap, near#metres - print - zero)
                    });
                    {
                        placement = placement,
                        missed = List.map(m -> {what = m#what, metres = apartOnPlane(placed(placement, m#pixel), onPlane(m#ground))}, points#matched),
                        lap = lap,
                        zero = zero,
                        zeroAt = unprojected(parallel, Apart.interpolate(line, round(lap, zero))),
                        read = read
                    }
                }
            case _ => Err("the published lap holds no places to fit to")
        }

    def unprinted(name: String, printed: Map[String, Float64]): String =
        "the spec prints no distance for ${name} (it prints ${String.intercalate(", ", Map.keysOf(printed) |> Set.toList)})"

    def apartOnPlane(one: Point, other: Point): Float64 =
        Geodesy.hypot(one#x - other#x, one#y - other#y)

    /// A distance round a lap of `lap` metres, taken the shorter way: from half a lap
    /// back to half a lap on.
    pub def wrapped(lap: Float64, metres: Float64): Float64 =
        metres - (lap * Float64.round(metres / lap))

    /// A distance round the lap as a metre of it, from nought up to the lap.
    def round(lap: Float64, metres: Float64): Float64 =
        let turned = metres - (lap * Float64.floor(metres / lap));
        if (turned >= lap) 0.0 else turned

    /// A place of the plane back in degrees: `Geodesy.projectOn`, undone.
    pub def unprojected(parallel: Float64, point: Point): Place = {
        lat = 0.0 - (point#y / (Geodesy.radians() * Geodesy.earthMetres())),
        lon = point#x / (Geodesy.radians() * Geodesy.earthMetres() * Geodesy.cos(parallel))
    }

    /// The worst a reading misses by, and what missed it: a matched place, a line's
    /// residual, or a placed line's distance off the lap.
    pub def worstOf(fitted: Fitted): (String, Float64) =
        let misses =
            List.map(m -> ("${m#what} placed", m#metres), fitted#missed) :::
            List.map(r -> ("${r#name}'s residual", Float64.abs(r#residual)), fitted#read) :::
            List.map(r -> ("${r#name} off the lap", r#offLap), fitted#read);
        List.foldLeft((worst, miss) -> if (snd(miss) > snd(worst)) miss else worst, ("nothing", 0.0), misses)

    // --------------------------------------------------------------------- the words

    pub def spoken(word: String, points: Points, fitted: Fitted, within: Float64): List[String] =
        let (what, worst) = worstOf(fitted);
        let header = "${word}: ${points#drawing} placed by ${List.length(points#matched)} matched places at ${Util.Format.fixed(3, metresPerPixel(fitted#placement))} m a pixel, turned ${Util.Format.fixed(1, turnedBy(fitted#placement))}°";
        let misses = List.map(m -> "  matched ${m#what}: placed ${Util.Format.fixed(1, m#metres)} m from its ground", fitted#missed);
        let zero = "the zero stands ${Util.Format.fixed(1, fitted#zero)} m round the ${Util.Format.fixed(1, fitted#lap)} m lap from the published zero, at ${Util.Format.fixed(7, fitted#zeroAt#lat)},${Util.Format.fixed(7, fitted#zeroAt#lon)}";
        let lines = List.map(r -> "  ${r#name}: printed ${Util.Format.spelled(r#printed)} m, stands ${Util.Format.fixed(1, r#surveyed)} m round, ${Util.Format.fixed(1, r#offLap)} m off the lap, residual ${Util.Format.fixed(1, r#residual)} m", fitted#read);
        let judged =
            if (worst > within)
                "refused: ${what} misses by ${Util.Format.fixed(1, worst)} m, more than the ${Util.Format.spelled(within)} m allowed"
            else
                "good to ${Util.Format.fixed(1, worst)} m (${what}), within the ${Util.Format.spelled(within)} m allowed";
        header :: misses ::: (zero :: lines) ::: (judged :: Nil)

    pub def inJson(word: String, points: Points, fitted: Fitted, within: Float64): Json =
        let (what, worst) = worstOf(fitted);
        Cli.Json.object(
            ("said", Cli.Json.texts(spoken(word, points, fitted, within)))
            :: ("word", Cli.Json.text(word))
            :: ("drawing", Cli.Json.text(points#drawing))
            :: ("metres_per_pixel", Cli.Json.metres(4, metresPerPixel(fitted#placement)))
            :: ("turned_deg", Cli.Json.metres(2, turnedBy(fitted#placement)))
            :: ("matched", Cli.Json.list(m -> Cli.Json.object(("what", Cli.Json.text(m#what)) :: ("missed_m", Cli.Json.metres(1, m#metres)) :: Nil), fitted#missed))
            :: ("lap_m", Cli.Json.metres(1, fitted#lap))
            :: ("zero", Cli.Json.object(
                    ("from_published_m", Cli.Json.metres(1, fitted#zero))
                    :: ("lat", Cli.Json.metres(7, fitted#zeroAt#lat))
                    :: ("lon", Cli.Json.metres(7, fitted#zeroAt#lon))
                    :: Nil))
            :: ("lines", Cli.Json.list(r -> Cli.Json.object(
                    ("name", Cli.Json.text(r#name))
                    :: ("printed_m", Cli.Json.spelled(r#printed))
                    :: ("surveyed_m", Cli.Json.metres(1, r#surveyed))
                    :: ("off_lap_m", Cli.Json.metres(1, r#offLap))
                    :: ("residual_m", Cli.Json.metres(1, r#residual))
                    :: Nil), fitted#read))
            :: ("worst", Cli.Json.object(("what", Cli.Json.text(what)) :: ("metres", Cli.Json.metres(1, worst)) :: Nil))
            :: ("within_m", Cli.Json.spelled(within))
            :: ("refused", Cli.Json.flag(worst > within))
            :: Nil
        )

    // ------------------------------------------------------------------- the command

    pub type alias Request = {
        word   = String,
        points = Option[String],
        within = Float64,
        json   = Bool
    }

    enum Setting with Eq {
        case Help
        case Json
        case Points(String)
        case Within(String)
    }

    def optionDescrs(): List[OptionDescr[Setting]] =
        Cli.Args.helpDescr(Setting.Help) ::
        {
            optionIds     = Nil,
            optionNames   = "points" :: Nil,
            argDescriptor = ArgDescr.ReqArg(path -> Some(Setting.Points(path)), "FIT.JSON"),
            explanation   = "the points read off the drawing\n(default circuits/<circuit>/fit.json)"
        } ::
        {
            optionIds     = Nil,
            optionNames   = "within" :: Nil,
            argDescriptor = ArgDescr.ReqArg(metres -> Some(Setting.Within(metres)), "METRES"),
            explanation   = "the most a reading may miss by\n(default ${Util.Format.spelled(defaultWithin())} m)"
        } ::
        Cli.Args.jsonDescr(Setting.Json) :: Nil

    def isHelp(setting: Setting): Bool =
        setting == Setting.Help

    pub def usage(): String =
        Util.GetOpt.usageInfo(
            "usage: nix run .#geometry -- fit <circuit> [--points <fit.json>] [--within <m>] [--json]",
            optionDescrs()
        )

    pub def parse(args: List[String]): Result[ArgsError, Request] =
        match Cli.Args.scan(optionDescrs(), args) {
            case Err(problem) => Err(problem)
            case Ok(scanned)  => completed(scanned)
        }

    def completed(scanned: Cli.Args.Scanned[Setting]): Result[ArgsError, Request] =
        let points = Cli.Args.lastNamed(pointsNamed, scanned#options);
        let within = Cli.Args.lastNamed(withinNamed, scanned#options);
        match (scanned#words, allowed(within)) {
            case (_, Err(problem))       => Err(ArgsError.ParseErrors(problem :: Nil))
            case (word :: Nil, Ok(most)) => Ok({word = word, points = points, within = most, json = List.memberOf(Setting.Json, scanned#options)})
            case (words, _)              => Err(ArgsError.ParseErrors("fit reads one circuit: ${List.length(words)} named." :: Nil))
        }

    def pointsNamed(setting: Setting): Option[String] =
        match setting {
            case Setting.Points(path) => Some(path)
            case _                    => None
        }

    def withinNamed(setting: Setting): Option[String] =
        match setting {
            case Setting.Within(metres) => Some(metres)
            case _                      => None
        }

    def allowed(within: Option[String]): Result[String, Float64] =
        match within {
            case None => Ok(defaultWithin())
            case Some(spelled) =>
                match Float64.fromString(spelled) {
                    case Some(metres) if metres > 0.0 => Ok(metres)
                    case _                             => Err("\"${spelled}\" is not a distance")
                }
        }

    pub def arguments(args: List[String]): Cli.Args.Parsed[Request] =
        Cli.Args.prepare(optionDescrs(), usage(), isHelp, completed, args)

    /// The exit code the fit comes to: 1 for arguments it cannot ask with, a file it
    /// cannot read, and a reading refused.
    pub def exitCode(args: List[String]): Int32 \ { Store.Reading, Console } =
        Cli.Args.comeTo(arguments(args), asking)

    /// The circuit's points, spec and published lap read, the drawing fitted, and the
    /// answer said: a reading within what is allowed is done, one beyond it a verdict.
    pub def asking(asked: Request): Outcome \ Store.Reading =
        let reading = forM(
            circuit <- Circuit.byWord(asked#word);
            path    =  Option.getWithDefault(Circuit.fitOfWord(asked#word), asked#points);
            points  <- readText(path) |> Result.flatMap(text -> pointsOf(text) |> Result.mapErr(problem -> "${path}: ${problem}"));
            printed <- readText(Circuit.specOf(circuit)) |> Result.flatMap(text -> printedOf(text) |> Result.mapErr(problem -> "${Circuit.specOf(circuit)}: ${problem}"));
            lap     <- readText(circuit#file) |> Result.flatMap(Geometry.outline(asked#word));
            fitted  <- fitOf(points, printed, lap#coords, lap#metres)
        ) yield (points, fitted);
        match reading {
            case Err(problem) =>
                if (asked#json) Cli.Json.failed(problem, Nil) else Outcome.Failed(problem)
            case Ok((points, fitted)) =>
                let refused = snd(worstOf(fitted)) > asked#within;
                if (asked#json)
                    Cli.Json.answered(refused, inJson(asked#word, points, fitted, asked#within))
                else if (refused)
                    Outcome.Verdict(spoken(asked#word, points, fitted, asked#within))
                else
                    Outcome.Done(spoken(asked#word, points, fitted, asked#within))
        }

    /// The fence's reading of a circuit's kept points, where it keeps any: the fit
    /// must hold within the default allowance, and the zero it reads must stand within
    /// it of the published zero — a drawing that puts the finish line elsewhere than
    /// the geometry does is a disagreement the fence will not pass. Nothing is said of
    /// a circuit that keeps no points.
    pub def held(circuit: Circuit.Circuit): Result[String, Option[String]] \ Store.Reading =
        let path = Circuit.fitOfWord(circuit#word);
        match Store.Reading.exists(path) {
            case Err(problem) => Err("${path}: ${problem}")
            case Ok(false)    => Ok(None)
            case Ok(true) =>
                forM(
                    points  <- readText(path) |> Result.flatMap(text -> pointsOf(text) |> Result.mapErr(problem -> "${path}: ${problem}"));
                    printed <- readText(Circuit.specOf(circuit)) |> Result.flatMap(text -> printedOf(text) |> Result.mapErr(problem -> "${Circuit.specOf(circuit)}: ${problem}"));
                    lap     <- readText(circuit#file) |> Result.flatMap(Geometry.outline(circuit#word));
                    fitted  <- fitOf(points, printed, lap#coords, lap#metres);
                    said    <- agreed(circuit#word, fitted)
                ) yield Some(said)
        }

    def agreed(word: String, fitted: Fitted): Result[String, String] =
        let (what, worst) = worstOf(fitted);
        let within = defaultWithin();
        if (worst > within)
            Err("${word}: the kept fit misses by ${Util.Format.fixed(1, worst)} m (${what}), more than the ${Util.Format.spelled(within)} m allowed")
        else if (Float64.abs(fitted#zero) > within)
            Err("${word}: the kept fit puts the zero ${Util.Format.fixed(1, fitted#zero)} m from the published zero, more than the ${Util.Format.spelled(within)} m allowed")
        else
            Ok("${word}: the kept fit puts the zero ${Util.Format.fixed(1, fitted#zero)} m from the published zero, good to ${Util.Format.fixed(1, worst)} m")

    def readText(path: String): Result[String, String] \ Store.Reading =
        Cli.Errors.readFile(path) |> Result.mapErr(problem -> "${problem}")

}
