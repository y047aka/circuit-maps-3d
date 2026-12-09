/// The circuits this project writes, and the figures every drawing is laid from.
///
/// A circuit's config is data, `circuits/<word>/config.json`, read and refused here: the
/// relation surveyed — or, where OpenStreetMap holds no relation, the box whose raceway
/// ways are chained by standing at the authored line — and where the circuit puts its own
/// timing line. What each of those rests on is its `decisions.json`'s to say, beside it.
/// Adding a circuit is adding its directory: no code names a circuit.
/// The length the lap is stretched to and the stretches it is timed in are the circuit
/// map's, read from the spec in the circuit's own directory (`specOf`) as `Figures`.
/// The directory named by the circuit's word keeps everything the survey reads — the
/// config, its judgements, the spec, the kept Overpass answer and the sampled heights. The byte fence — `nix run .#geometry -- survey <word>`
/// — lays them against the bytes this repository publishes.
///
/// The steps a circuit joins by are `docs/adding-a-circuit.md`'s to say.
pub mod Circuit {

    use Geodesy.Place
    use Util.Json.Json

    /// Where the line the lap is measured from is put by the circuit itself. A circuit that
    /// publishes no place tags nothing a survey could mistake for it, and is asked nothing.
    pub type alias TimingLine = {
        place  = Place,
        within = Option[Float64]
    }

    /// What a circuit map gives: the length the lap is stretched to, and the stretches its
    /// intermediate lines imply, which travel into the geometry as `sectors`.
    pub type alias Figures = {
        lap       = Float64,
        published = Option[Publishes]
    }

    /// The authored stretches, and the map they were copied from. The same pair a kept
    /// geometry carries of them, and what the timing report names its lines from.
    pub type alias Publishes = {
        source    = String,
        stretches = List[Float64]
    }

    /// One intermediate timing line the published stretches imply, named as the
    /// geometry names it: a line is `s2` because the second sector begins at it.
    pub type alias ImpliedLine = {
        id     = String,
        metres = Float64
    }

    /// The intermediate lines one circuit's published stretches imply, in the order a
    /// car drives them: each stretch ends where the next begins, and the last ends at
    /// the line the lap is measured from — which is where the lap started, so it is
    /// not a line to place. The stretches are trusted with the lap length they add up
    /// to and nothing else, at `stretchTolerance`.
    ///
    /// The naming — `s2` for the second sector's start — is the rule the geometry is
    /// written under, and the one a consumer's timing report names its lines by.
    pub def impliedLines(stretches: List[Float64], lap: Float64): Result[String, List[ImpliedLine]] =
        let total = List.foldLeft((sum, stretch) -> sum + stretch, 0.0, stretches);
        if (Float64.abs(total - lap) > stretchTolerance())
            Err("the sectors add up to ${Util.Format.spelled(total)} m, not the published ${Util.Format.spelled(lap)} m")
        else
            Ok(implied(Option.getWithDefault(Nil, List.init(stretches)), 0.0, 2, Nil))

    /// The lines the stretches imply, in order, each named for the sector that begins
    /// at it.
    def implied(stretches: List[Float64], at: Float64, sector: Int32, lines: List[ImpliedLine]): List[ImpliedLine] =
        match stretches {
            case Nil => List.reverse(lines)
            case one :: more =>
                let standing = at + one;
                implied(more, standing, sector + 1, {id = "s${sector}", metres = standing} :: lines)
        }

    /// The ground a box-surveyed circuit is asked of: OpenStreetMap's own
    /// south,west,north,east extent.
    pub type alias Box = {
        south  = Float64,
        west   = Float64,
        north  = Float64,
        east   = Float64
    }

    /// The extent a box is asked and echoed with, in the order Overpass takes it.
    pub def extent(box: Box): String =
        "${box#south},${box#west},${box#north},${box#east}"

    /// One circuit: what was surveyed, what the circuit says the survey is worth, and
    /// where the file it draws lands.
    pub type alias Circuit = {
        // The two groundings, exactly one of them filled: the relation the ways are
        // named by, or the box whose raceway ways are chained by standing at the line.
        relation = Option[Int64],
        box      = Option[Box],
        // The ways the pit lane is, named by id. Only a box needs it: a relation tags
        // its pit members, and a box's ground may hold more than one line hanging off
        // the lap — which of them is the pit is a reading of names and turns, and the
        // survey reads geometry and one-way tags alone.
        pit      = Option[List[Int64]],
        // The ways a relation lists under no role that the lap no longer runs, named by id.
        bypassed = Option[List[Int64]],
        // The places the lap passes over something other than its own track — a road in
        // a tunnel under it — where the terrain model reads the ground beneath and the
        // survey lays a deck (`Survey.bridged`). The lap's own crossings are found on the
        // line and need no place.
        decks    = Option[List[Place]],
        // The word the summaries send for the circuit, which names its directory, its
        // kept answer and the file a consumer reads.
        word     = String,
        // The relation member the lap is measured from. A relation may tag more than one
        // line, and every metre is measured from whichever one was answered to. A box
        // names no members, and neither does a relation that tags no member at its line:
        // either one's line is the `timingLine`'s place itself.
        timedFrom = String,
        timingLine = Option[TimingLine],
        // Where the heights of the surveyed places are asked, if anywhere: a source
        // covers its own country, so each circuit names the one that covers it.
        elevation = Option[Elevation.Source],
        // The geometry file, from the directory the command was asked from.
        file     = String,
        // The prose the geometry file documents its survey with.
        survey   = String
    }

    /// How far a relation's node may stand from the published line and still be it: the
    /// relation tags the line itself, so the distance allowed is the map's own crosshair.
    pub def nodeWithin(): Float64 = 10.0

    /// How far a circuit's published stretches may miss the lap they are trusted to
    /// add up to. Asked once, by `impliedLines`.
    pub def stretchTolerance(): Float64 = 0.15

    /// How far a box's surveyed lap may miss the published one, as a share of it. Every
    /// kept survey lands within a quarter percent of the length it was stretched to; a
    /// box picks its lap by standing near the line alone, and this is what refuses a
    /// shorter course silently inflated to the published figure.
    pub def lengthTolerance(): Float64 = 0.02

    // ------------------------------------------------------- the circuits there are

    /// The circuits there are: every directory under `inputDir` holding a `config.json`,
    /// in the order their words sort. Adding a circuit is adding its directory; no list
    /// in the code names them. A config that will not read fails the whole walk rather
    /// than leaving its circuit out of it.
    pub def circuits(): Result[String, List[Circuit]] \ Store.Reading =
        words() |> Result.flatMap(Result.traverse(configured))

    /// The words a circuit is configured under, sorted.
    pub def words(): Result[String, List[String]] \ Store.Reading =
        forM(
            names <- Store.Reading.list(inputDir()) |> Result.mapErr(problem -> "${inputDir()}: ${problem}");
            found <- Result.traverse(name -> isConfigured(name) |> Result.map(held -> if (held) name :: Nil else Nil), names)
        ) yield List.sort(List.flatten(found))

    def isConfigured(name: String): Result[String, Bool] \ Store.Reading =
        if (not isWord(name))
            Ok(false)
        else
            Store.Reading.exists(configOfWord(name)) |> Result.mapErr(problem -> "${configOfWord(name)}: ${problem}")

    /// A circuit by the word a consumer draws it by — the word its directory and its kept
    /// files are named by too. A word no directory configures is refused with the words
    /// that are.
    pub def byWord(word: String): Result[String, Circuit] \ Store.Reading =
        let missing = () -> words() |> Result.flatMap(known -> Err(unknown(word, known)));
        if (not isWord(word))
            missing()
        else
            match Store.Reading.exists(configOfWord(word)) {
                case Err(problem) => Err("${configOfWord(word)}: ${problem}")
                case Ok(true)     => configured(word)
                case Ok(false)    => missing()
            }

    def configured(word: String): Result[String, Circuit] \ Store.Reading =
        Cli.Errors.readFile(configOfWord(word))
            |> Result.mapErr(problem -> "${problem}")
            |> Result.flatMap(text -> configOf(word, text) |> Result.mapErr(problem -> "${configOfWord(word)}: ${problem}"))

    /// A word names a directory and two files, so it is spelled as nothing else can be
    /// read as a path: lower-case letters, digits and underscores, and at least one.
    pub def isWord(word: String): Bool =
        not String.isEmpty(word) and String.forAll(c -> (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9') or c == '_', word)

    // ------------------------------------------------------------- a config, read

    /// The names a config may give, and no others: a name misspelled is a field the
    /// survey would silently go without.
    pub def configKeys(): List[String] =
        "survey" :: "relation" :: "box" :: "pit" :: "bypassed" :: "decks" ::
        "timed_from" :: "timing_line" :: "elevation" :: Nil

    /// A circuit's `config.json`, read: the grounding the survey is asked of, the line the
    /// lap is measured from, and where its heights are sampled. Its word is its
    /// directory's, and its geometry is served under that word.
    ///
    /// What the survey would read two ways is refused here: a relation and a box both or
    /// neither; a box with no `timing_line`, since a box names no member to measure from;
    /// a relation that names no `timed_from` and no `timing_line`; `pit` beside a relation,
    /// which tags its own pit; and `bypassed` or `timed_from` beside a box, which lists no
    /// members to bypass or time from.
    pub def configOf(word: String, text: String): Result[String, Circuit] =
        match Util.Json.parse(text) {
            case Err(problem)              => Err("the config is no JSON: ${problem}")
            case Ok(Json.JObject(fields))  => fromFields(word, fields)
            case Ok(_)                     => Err("the config is no JSON object")
        }

    def fromFields(word: String, fields: Map[String, Json]): Result[String, Circuit] =
        match Map.keysOf(fields) |> Set.toList |> List.filter(key -> not List.memberOf(key, configKeys())) {
            case Nil =>
                forM(
                    survey     <- textField("survey", fields) |> Result.flatMap(Option.toOk("the config names no survey"));
                    relation   <- optionalAt("relation", wholeId, fields);
                    box        <- optionalAt("box", boxOf, fields);
                    pit        <- optionalAt("pit", idsOf, fields);
                    bypassed   <- optionalAt("bypassed", idsOf, fields);
                    decks      <- optionalAt("decks", placesOf, fields);
                    timedFrom  <- textField("timed_from", fields) |> Result.map(Option.getWithDefault(""));
                    timingLine <- optionalAt("timing_line", lineOf, fields);
                    elevation  <- optionalAt("elevation", sourceOf, fields);
                    _          <- grounded(relation, box, pit, bypassed, timedFrom, timingLine)
                ) yield {
                    relation = relation, box = box, pit = pit, bypassed = bypassed, decks = decks,
                    word = word, timedFrom = timedFrom, timingLine = timingLine, elevation = elevation,
                    file = "${servedDir()}/${word}${Geometry.extension()}", survey = survey
                }
            case strays => Err("the config names ${String.intercalate(", ", strays)}, which configures nothing (a config names ${String.intercalate(", ", configKeys())})")
        }

    def grounded(relation: Option[Int64], box: Option[Box], pit: Option[List[Int64]], bypassed: Option[List[Int64]], timedFrom: String, timingLine: Option[TimingLine]): Result[String, Unit] =
        match (relation, box) {
            case (Some(_), Some(_)) => Err("the config names a relation and a box: a circuit is surveyed from one of them")
            case (None, None)       => Err("the config names neither a relation nor a box to survey")
            case (Some(_), None) =>
                if (Option.nonEmpty(pit))
                    Err("the config names a pit beside a relation, which tags its own pit_lane")
                else if (timedFrom == "" and Option.isEmpty(timingLine))
                    Err("the config names no timed_from and no timing_line: nothing says where the lap is measured from")
                else
                    Ok(())
            case (None, Some(_)) =>
                if (Option.isEmpty(timingLine))
                    Err("the config names a box and no timing_line: a box names nothing to measure from")
                else if (Option.nonEmpty(bypassed) or timedFrom != "")
                    Err("the config names bypassed or timed_from beside a box, which lists no members")
                else
                    Ok(())
        }

    def textField(key: String, fields: Map[String, Json]): Result[String, Option[String]] =
        match Map.get(key, fields) {
            case None                     => Ok(None)
            case Some(Json.JString(said)) => Ok(Some(said))
            case Some(_)                  => Err("the config's ${key} is not text")
        }

    def optionalAt(key: String, read: (String, Json) -> Result[String, a], fields: Map[String, Json]): Result[String, Option[a]] =
        match Map.get(key, fields) {
            case None       => Ok(None)
            case Some(json) => read(key, json) |> Result.map(Some)
        }

    def numberOf(key: String, json: Json): Result[String, Float64] =
        match json {
            case Json.JNumber(spelled) =>
                Float64.fromString(BigDecimal.toPlainString(spelled)) |> Option.toOk("the config's ${key} is a number no double reads")
            case _ => Err("the config's ${key} is not a number")
        }

    def wholeId(key: String, json: Json): Result[String, Int64] =
        match json {
            case Json.JNumber(spelled) =>
                Int64.fromString(BigDecimal.toPlainString(spelled)) |> Option.toOk("the config's ${key} is not a whole id")
            case _ => Err("the config's ${key} is not an id")
        }

    def idsOf(key: String, json: Json): Result[String, List[Int64]] =
        match json {
            case Json.JArray(items) => items |> Vector.toList |> Result.traverse(wholeId(key))
            case _                  => Err("the config's ${key} is not a list of ids")
        }

    /// An object holding exactly the names given, each a number, and those named
    /// optional where it holds them.
    def numbersOf(key: String, wanted: List[String], optional: List[String], json: Json): Result[String, Map[String, Float64]] =
        match json {
            case Json.JObject(fields) =>
                let names = fields |> Map.keysOf |> Set.toList;
                let strays = names |> List.filter(name -> not List.memberOf(name, wanted) and not List.memberOf(name, optional));
                let missing = wanted |> List.filter(name -> not Map.memberOf(name, fields));
                if (not List.isEmpty(strays))
                    Err("the config's ${key} names ${String.intercalate(", ", strays)}, which it does not take")
                else if (not List.isEmpty(missing))
                    Err("the config's ${key} gives no ${String.intercalate(", ", missing)}")
                else
                    names
                        |> Result.traverse(name -> Map.get(name, fields) |> Option.toOk("") |> Result.flatMap(numberOf("${key}.${name}")) |> Result.map(n -> (name, n)))
                        |> Result.map(List.toMap)
            case _ => Err("the config's ${key} is not an object")
        }

    def placeOf(key: String, json: Json): Result[String, Place] =
        numbersOf(key, "lat" :: "lon" :: Nil, Nil, json)
            |> Result.map(n -> {lat = Map.getWithDefault("lat", 0.0, n), lon = Map.getWithDefault("lon", 0.0, n)})

    def placesOf(key: String, json: Json): Result[String, List[Place]] =
        match json {
            case Json.JArray(items) => items |> Vector.toList |> Result.traverse(placeOf(key))
            case _                  => Err("the config's ${key} is not a list of places")
        }

    def lineOf(key: String, json: Json): Result[String, TimingLine] =
        numbersOf(key, "lat" :: "lon" :: Nil, "within_m" :: Nil, json)
            |> Result.map(n -> {
                place  = {lat = Map.getWithDefault("lat", 0.0, n), lon = Map.getWithDefault("lon", 0.0, n)},
                within = Map.get("within_m", n)
            })

    def boxOf(key: String, json: Json): Result[String, Box] =
        numbersOf(key, "south" :: "west" :: "north" :: "east" :: Nil, Nil, json)
            |> Result.flatMap(n -> {
                let at = name -> Map.getWithDefault(name, 0.0, n);
                if (at("south") >= at("north") or at("west") >= at("east"))
                    Err("the config's ${key} does not open north-east")
                else
                    Ok({south = at("south"), west = at("west"), north = at("north"), east = at("east")})
            })

    def sourceOf(key: String, json: Json): Result[String, Elevation.Source] =
        match json {
            case Json.JString(name) =>
                Elevation.sourceNamed(name)
                    |> Option.toOk("the config's ${key} names ${name}, which is no height source (known are ${Elevation.sources() |> List.map(Elevation.nameOf) |> String.intercalate(", ")})")
            case _ => Err("the config's ${key} is not a source's name")
        }

    // ------------------------------------------------------------ the circuit's spec

    /// A circuit's spec — the figures its series' circuit map publishes — authored by hand
    /// in the circuit's own directory.
    pub def specOf(circuit: Circuit): String =
        keptIn(circuit, specName())

    /// A spec read: the centreline is the lap, and the intermediate lines, where the
    /// map gives two or more, imply the stretches between them.
    /// A stretch is the difference of two printed distances, and is held to the hundredth
    /// of a metre the most precise map prints, so that it is written as the map prints it
    /// and not as the double the subtraction left.
    pub def figuresOf(text: String): Result[String, Figures] =
        match Util.Json.parse(text) {
            case Err(problem) => Err("the spec is no JSON: ${problem}")
            case Ok(json) =>
                forM(
                    season <- wholeAt("season" :: Nil, json);
                    lap    <- metresAt("lengths" :: "centerline" :: "metres" :: Nil, json);
                    lines  <- intermediates(json);
                    _      <- inOrder(lap, lines)
                ) yield {
                    lap = lap,
                    published =
                        if (List.length(lines) < 2)
                            None
                        else
                            Some({
                                source = "the ${season} circuit map",
                                stretches = List.map(hundredth, between(0.0 :: List.append(lines, lap :: Nil)))
                            })
                }
        }

    /// The most intermediate lines a spec is read for. No map timed here draws more than
    /// three, and a numbered line past this one is refused rather than left unread.
    def mostIntermediates(): Int32 = 9

    /// The spec's intermediate lines, `intermediate1` onwards, in the order they are
    /// numbered. A line numbered past a missing one is a gap in the spec, not a map
    /// timing fewer lines, and is refused.
    def intermediates(json: Json): Result[String, List[Float64]] =
        let path = n -> "lines" :: "intermediate${n}" :: "metres" :: Nil;
        List.range(1, mostIntermediates() + 2)
            |> List.map(n -> optionalMetresAt(path(n), json))
            |> List.sequence
            |> Result.flatMap(found -> {
                let lines = found |> List.takeWhile(o -> not Option.isEmpty(o)) |> List.filterMap(identity);
                let named = List.length(lines);
                if (named > mostIntermediates())
                    Err("the spec names more than ${mostIntermediates()} intermediate lines")
                else if (List.exists(o -> not Option.isEmpty(o), List.drop(named, found)))
                    Err("the spec names a line past lines.intermediate${named + 1}, which it leaves out")
                else
                    Ok(lines)
            })

    def between(stops: List[Float64]): List[Float64] =
        List.zip(stops, List.drop(1, stops)) |> List.map(pair -> match pair { case (one, next) => next - one })

    /// The lines a record places stand in the order a car reaches them, all of them before the
    /// finish line closes the lap: a survey laid from lines out of order fails nowhere else.
    def inOrder(lap: Float64, lines: List[Float64]): Result[String, Unit] =
        let stops = List.append(0.0 :: lines, lap :: Nil);
        if (List.forAll(pair -> match pair { case (one, next) => one < next }, List.zip(stops, List.drop(1, stops))))
            Ok(())
        else
            Err("the spec's lines do not stand in order round its ${Util.Format.whole(lap)} m lap")

    def hundredth(metres: Float64): Float64 =
        Float64.round(metres * 100.0) / 100.0

    def at(path: List[String], json: Json): Option[Json] =
        match path {
            case Nil => Some(json)
            case key :: rest =>
                match json {
                    case Json.JObject(members) => Map.get(key, members) |> Option.flatMap(at(rest))
                    case _                               => None
                }
        }

    def numberAt(path: List[String], json: Json): Result[String, Option[Float64]] =
        match at(path, json) {
            case None => Ok(None)
            case Some(Json.JNumber(spelled)) =>
                match Float64.fromString(BigDecimal.toPlainString(spelled)) {
                    case Some(number) => Ok(Some(number))
                    case None         => Err("the spec's ${String.intercalate(".", path)} is a number no double reads")
                }
            case Some(_) => Err("the spec's ${String.intercalate(".", path)} is not a number")
        }

    def metresAt(path: List[String], json: Json): Result[String, Float64] =
        numberAt(path, json) |> Result.flatMap(found -> Option.toOk("the spec gives no ${String.intercalate(".", path)}", found))

    def optionalMetresAt(path: List[String], json: Json): Result[String, Option[Float64]] =
        numberAt(path, json)

    def wholeAt(path: List[String], json: Json): Result[String, Int64] =
        metresAt(path, json) |> Result.map(number -> Float64.truncateToInt64(Float64.round(number)))

    /// The Overpass answer a kept geometry was drawn from, kept beside the config that
    /// surveyed it: evidence the regeneration fence reads, never bytes a consumer asks for.
    pub def keptAnswer(circuit: Circuit): String =
        keptIn(circuit, keptAnswerName())

    /// The heights the kept answer's places were sampled at, kept beside it: evidence the
    /// survey and the regeneration fence read, since neither reaches a network.
    pub def keptElevation(circuit: Circuit): String =
        keptIn(circuit, keptElevationName())

    /// The kept answer of the circuit a word names, before any config is read.
    pub def keptAnswerOf(word: String): String =
        "${inputDir()}/${word}/${keptAnswerName()}"

    def keptIn(circuit: Circuit, name: String): String =
        "${inputDir()}/${circuit#word}/${name}"

    // ------------------------------------------------------- where a circuit's files are

    /// The directory of the survey's inputs: one directory per circuit, named by the
    /// circuit's word, holding its spec and its kept evidence.
    pub def inputDir(): String =
        "circuits"

    /// The directory the geometries are published from, which is where a consumer
    /// reaches for a circuit's file. A circuit's own file stays authored in its config
    /// rather than derived from this, and `TestCircuit` holds it to the word.
    pub def servedDir(): String =
        "geometry"

    /// A circuit's config, in its own directory.
    pub def configOfWord(word: String): String =
        "${inputDir()}/${word}/${configName()}"

    /// The points read off a circuit's map, beside its config (`Fit`).
    pub def fitOfWord(word: String): String =
        "${inputDir()}/${word}/${fitName()}"

    /// The name the points read off a circuit's map are kept under.
    pub def fitName(): String =
        "fit.json"

    /// A circuit's judgements, beside its config.
    pub def decisionsOfWord(word: String): String =
        "${inputDir()}/${word}/${decisionsName()}"

    /// The name a circuit's config is authored under in its own directory.
    pub def configName(): String =
        "config.json"

    /// The name the judgements a circuit's config and spec rest on are kept under.
    pub def decisionsName(): String =
        "decisions.json"

    /// The name the spec is authored under in a circuit's own directory.
    pub def specName(): String =
        "spec.json"

    /// The name the Overpass answer is kept under in a circuit's own directory.
    pub def keptAnswerName(): String =
        "overpass.json"

    /// The name the sampled heights are kept under in a circuit's own directory.
    pub def keptElevationName(): String =
        "elevation.json"

    /// The names that say a directory was made for a circuit — the spec, the ones
    /// `keptAnswer` and `keptElevation` write, and the ones the fence's warning looks for in a
    /// directory it listed. The warning is the reading that can be wrong unnoticed: a
    /// name spelled a second time somewhere is a directory it stops calling out, and a
    /// fence that stays green.
    pub def keptNames(): List[String] =
        configName() :: decisionsName() :: fitName() :: specName() :: keptAnswerName() :: keptElevationName() :: Nil

    /// A path's last part: the name a file is known by where a directory has been
    /// listed rather than a path authored. Everything above the name is dropped rather
    /// than trusted to match, since the two sides of such a comparison are spelled by
    /// different means.
    pub def lastPart(path: String): String =
        match String.splitOn({substr = "/"}, path) |> List.filter(part -> part != "") {
            case Nil   => ""
            case parts => Option.getWithDefault("", List.last(parts))
        }

    /// The sentence for a word no circuit answers to, naming the words that do.
    pub def unknown(word: String, known: List[String]): String =
        "no circuit is surveyed under '${word}': known are ${String.intercalate(", ", known)}"
}
