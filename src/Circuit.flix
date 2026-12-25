/// The circuits this project writes, and the figures every drawing is laid from.
///
/// A circuit's config is authored once, here: the relation surveyed — or, where
/// OpenStreetMap holds no relation, the box whose raceway ways are chained by standing
/// at the authored line — and where the circuit puts its own timing line.
/// The length the lap is stretched to and the stretches it is timed in are the circuit
/// map's, read from the spec in the circuit's own directory (`specOf`) as `Figures`.
/// The directory named by the circuit's word keeps everything the survey reads — the
/// spec, the kept Overpass answer and the sampled heights — and no code. The byte fence — `nix run .#geometry -- survey <word>`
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
        // Where the surroundings' heights are asked, where that is another source than the
        // lap's: their places are ten times as many, and a service that answers one place
        // per request is too slow, and too heavily leaned on, for them.
        surroundingsElevation = Option[Elevation.Source],
        // The geometry file, from the directory the command was asked from.
        file     = String,
        // The prose the geometry file documents its survey with.
        survey   = String
    }

    /// The source the surroundings' heights are asked of: the lap's, unless another is named.
    pub def surroundingsSource(circuit: Circuit): Option[Elevation.Source] =
        match circuit#surroundingsElevation {
            case Some(source) => Some(source)
            case None         => circuit#elevation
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

    /// Le Mans. The relation tags one node `start-finish`, which is where the organiser
    /// measures from and so where the lap's zero stands.
    def leMans(): Circuit = {
        relation = Some(2126739i64),
        box      = None,
        pit      = None,
        bypassed = None,
        decks    = None,
        word     = "le_mans",
        timedFrom = "start-finish",
        timingLine = None,
        elevation = Some(Elevation.Source.IgnLidarHd),
        surroundingsElevation = None,
        file     = "geometry/le_mans.geojson",
        survey   = "The Circuit de la Sarthe"
    }

    /// The Circuit of the Americas. The relation tags two nodes 297 m apart along the lap —
    /// the series' 2026 map gives the start line the same offset — and `finish` is the one
    /// the lap is timed across; the circuit's own sector map puts that line at the place
    /// below.
    def cota(): Circuit = {
        relation = Some(6537729i64),
        box      = None,
        pit      = None,
        bypassed = None,
        decks    = None,
        word     = "cota",
        timedFrom = "finish",
        timingLine = Some({place = {lon = -97.6422583, lat = 30.1335278}, within = Some(10.0)}),
        elevation = Some(Elevation.Source.Usgs3dep),
        surroundingsElevation = None,
        file   = "geometry/cota.geojson",
        survey = "The Circuit of the Americas"
    }

    /// The Circuit de Barcelona-Catalunya, in the layout the WEC races here: the
    /// relation `284540` names itself "Grand Prix Circuit Without Chicane", the lap
    /// the 2023 chicane grew out of and the one kept for racing series the chicane
    /// was built for F1 alone. The chicane relation `2049529` stands beside it in
    /// OpenStreetMap and is the one this app surveyed until the WEC round came; the
    /// two share little more than four ways, so the two drawings differ wherever a
    /// mapper split them apart and the diff measures how far.
    ///
    /// The relation tags `start` and `finish` as two nodes carrying
    /// `raceway=start`/`raceway=finish`; the lap is timed across `finish`. The
    /// circuit publishes no distance for the line, so the place authored is the
    /// `start_finish` marker of the tobi/track-atlas dataset — a point that dataset
    /// placed on OpenStreetMap's own centreline, not a measurement of its own. The node
    /// stands about 15 m from it, within the 25 m allowed.
    def barcelona(): Circuit = {
        relation = Some(284540i64),
        box      = None,
        pit      = None,
        bypassed = None,
        decks    = None,
        word     = "barcelona",
        timedFrom = "finish",
        timingLine = Some({place = {lon = 2.262122, lat = 41.571101}, within = Some(25.0)}),
        elevation = Some(Elevation.Source.IcgcLidar50cm),
        surroundingsElevation = None,
        file   = "geometry/barcelona.geojson",
        survey = "The Circuit de Barcelona-Catalunya"
    }

    /// Monza. The relation `284565` carries its 20 lap ways under no role at all
    /// and names its pit under `pit_lane`. Its `start` and `finish` roles both name
    /// one node — and that node is a `highway=traffic_signals` point, the pit-exit
    /// light — so no role is named, and the lap is turned at the authored place.
    /// That place is the series' 2026 map's finish line, which no source gives in degrees:
    /// the map, laid over the survey, puts its finish line, its pit-in line and i2 between
    /// 298 and 334 m before the light, and the place is the survey's point 320 m before it.
    /// The map is drawn wider than the circuit, so the place is good to some 20 m.
    def monza(): Circuit = {
        relation = Some(284565i64),
        box      = None,
        pit      = None,
        bypassed = None,
        decks    = None,
        word     = "monza",
        timedFrom = "",
        timingLine = Some({place = {lon = 9.280768, lat = 45.616101}, within = Some(25.0)}),
        elevation = Some(Elevation.Source.LombardiaDtm5),
        surroundingsElevation = None,
        file   = "geometry/monza.geojson",
        survey = "The Autodromo Nazionale di Monza"
    }

    /// Fuji. OpenStreetMap holds no relation for this circuit at all — the probe of its
    /// ground answers nothing — so it is surveyed from a box: every `highway=raceway`
    /// way the ground holds, of which one closed line is the lap, `Pit lane` is the pit
    /// the `pit` field names — the other hanger is a 123 m unnamed connector — and the
    /// drift course, short circuit, kart track and abandoned stubs are what no line
    /// passes and a box survey therefore leaves out.
    /// No node stands at the line, so the zero stands on the authored place alone, and a
    /// place better sourced than this one moves the drawn zero and every Fuji baseline with it.
    /// That place is the series' 2026 map's finish line, which no source gives in degrees:
    /// the map, laid over the survey, puts its finish line, start line, i1 and i2 between 59
    /// and 99 m before the tobi/track-atlas `start_finish` marker the zero stood at, and
    /// the place is the survey's point 80 m before that marker, good to some 20 m.
    def fuji(): Circuit = {
        relation = None,
        box      = Some({south = 35.3397, west = 138.8927, north = 35.3997, east = 138.9527}),
        pit      = Some(148621414i64 :: Nil),
        bypassed = None,
        decks    = None,
        word     = "fuji",
        timedFrom = "",
        timingLine = Some({place = {lon = 138.926737, lat = 35.371955}, within = Some(25.0)}),
        elevation = Some(Elevation.Source.GsiDem),
        surroundingsElevation = None,
        file   = "geometry/fuji.geojson",
        survey = "The Fuji Speedway"
    }

    /// Spa-Francorchamps. The relation `284560` lists its 30 lap ways under no role at all,
    /// names one way `pit_lane`, and tags one node `start`; no role names the finish line,
    /// so the lap is turned at the authored place.
    ///
    /// That place is the map's finish line, which no source gives in degrees. The map puts
    /// its Start Line 122 m after the finish line, and a node stands 123.9 m behind the
    /// relation's `start` node along the lap — the agreement Barcelona (127 against 128) and
    /// COTA (296.6 against 297) show between their two tagged nodes — so `start` is the map's
    /// Start Line and the zero is the survey's point 122 m before it, to within the quarter
    /// metre the lap is thinned to.
    ///
    /// That place is taken off OpenStreetMap's own `start` node, so it checks the survey
    /// against nothing but itself: a `start` node moved in OpenStreetMap moves the zero with
    /// it on the next `--fetch`, and only the map's drawing could say which was right.
    ///
    /// Its heights are the SPW's LiDAR model of Wallonia at 0.5 m.
    def spa(): Circuit = {
        relation = Some(284560i64),
        box      = None,
        pit      = None,
        bypassed = None,
        decks    = None,
        word     = "spa",
        timedFrom = "",
        timingLine = Some({place = {lon = 5.9660150, lat = 50.4431125}, within = Some(10.0)}),
        elevation = Some(Elevation.Source.WalloniaMnt),
        surroundingsElevation = None,
        file   = "geometry/spa.geojson",
        survey = "The Circuit de Spa-Francorchamps"
    }

    /// São Paulo — Interlagos. The relation `6781071` lists its 25 lap ways under no role at
    /// all, names one way `pit_lane`, and tags both a `start` and a `finish` node standing
    /// 60.04 m apart along the lap, which is the offset the 2026 map prints for its Start Line.
    ///
    /// `timingLine` is the `finish` node's own place in the kept answer: it checks the tagged
    /// line against nothing but itself, and is there so that a re-fetch answering a `finish`
    /// moved more than 10 m fails before it writes anything.
    ///
    /// Its heights are the ground returns of the city's 2017 LiDAR survey, read off the
    /// tiles themselves (`Elevation.Pmsp`); a model of surfaces such as Copernicus GLO-30
    /// reads grandstands and trees into the lap. The surroundings' are read off the same
    /// tiles, further out where a roof hides the ground (`Elevation.Pmsp.wideRadii`).
    def saoPaulo(): Circuit = {
        relation = Some(6781071i64),
        box      = None,
        pit      = None,
        bypassed = None,
        decks    = None,
        word     = "sao_paulo",
        timedFrom = "finish",
        timingLine = Some({place = {lon = -46.7001274, lat = -23.7032239}, within = Some(10.0)}),
        elevation = Some(Elevation.Source.PmspLidar2017),
        surroundingsElevation = Some(Elevation.Source.PmspLidar2017Wide),
        file   = "geometry/sao_paulo.geojson",
        survey = "The Autódromo José Carlos Pace"
    }

    /// Imola. The relation `9291096` lists its 35 lap ways under no role at all, names one
    /// way `pit_lane`, and tags one node `start`; no role names the finish line, so the lap
    /// is turned at the authored place.
    ///
    /// The `start` node is the map's Start Line, not its finish line: it stands 229 m after
    /// the finish line read below, against the 218 m Start Line Offset the map prints.
    /// The authored place is the series' 2026 map's finish line, which no source gives in
    /// degrees: the map, laid over the survey at 1.7 m a pixel to a median 0.4 px, draws
    /// its finish line 238 m before `start` along the lap, and changes its sector colour
    /// at i1 and i2 where a finish line 227 m and 221 m before `start` would put them; the
    /// place is the survey's point 229 m before `start`, good to some 10 m. From there the
    /// printed Start Line (218 m) falls 11 m before `start` and Pit Out (222.8 m) 6 m before
    /// it. The map draws its Start Line 290 m round, which no figure it prints agrees with.
    /// The series' sector times at the 2025 and 2026 races share their laps out as a lap
    /// timed from this place would, and not as one timed from `start`.
    ///
    /// `bypassed` names the Variante Bassa chicane. The relation lists it under no role, as
    /// it lists every way the lap does run, and the bypass runs through the two nodes the
    /// chicane joins, so no walk of the relation's ground separates the lap from the chicane
    /// without being told which is which. The lap of the other 32 ways stands 4,904.5 m
    /// against the published 4,909 m.
    ///
    /// Its heights are Regione Emilia-Romagna's LiDAR model at 0.5 m from its 2022 survey,
    /// which covers Imola and Faenza but not the whole region; Regione Lombardia's DTM 5x5,
    /// Monza's, stops at Lombardy.
    def imola(): Circuit = {
        relation = Some(9291096i64),
        box      = None,
        pit      = None,
        bypassed = Some(176764793i64 :: 1025616646i64 :: 1025616647i64 :: Nil),
        decks    = None,
        word     = "imola",
        timedFrom = "",
        timingLine = Some({place = {lon = 11.7168418, lat = 44.3440472}, within = Some(25.0)}),
        elevation = Some(Elevation.Source.EmiliaRomagnaDtm),
        surroundingsElevation = None,
        file   = "geometry/imola.geojson",
        survey = "The Autodromo Internazionale Enzo e Dino Ferrari"
    }

    /// Suzuka, timed as Japan's national series time it: four sectors, where an F1 map
    /// gives three. The relation `284570` lists its 40 lap ways under no role at all and
    /// names one way `pit_lane`; it tags no node at any line, so the lap is turned at the
    /// authored place. Its chicane is the four-wheel one, which is the 5,807 m lap the
    /// circuit publishes; the lap of its ways stands 5,806.5 m.
    ///
    /// That place is the finish line of the circuit's November 2026 course guide, which
    /// gives it no degrees: the guide's sector map, laid over the survey at 1.4 m a pixel,
    /// draws its finish line here, and draws the Sector 1 and Sector 2 lines 15 m past and
    /// 14 m short of the 1,658 m and 2,594 m its printed sector lengths put them at; the
    /// place is good to some 20 m. Its Sector 3 line is drawn some 110 m past where the
    /// printed lengths put it, which the spec keeps (README, "Open: where Suzuka's Sector 3
    /// ends").
    /// The guide's main map draws its Start some 180 m after this line, and its kilometre
    /// boards and elevation profile measure from a point some 300 m after it; neither is
    /// the line the sectors are timed from.
    ///
    /// Its heights are the GSI's, as Fuji's are, decked (`Survey.bridged`) where the lap
    /// crosses itself, 4,941 m over 2,562 m — the deck's ends come within a metre of the
    /// bridge OpenStreetMap tags — and at `decks`, 2,026 m round after the NIPPO corner,
    /// where prefectural road 643 (三行庄野線, way `34096664`, `tunnel=yes`) passes under
    /// the lap and the model reads it six metres down for some 25 m. The place is where
    /// that road crosses the lap's line; the lap's own way, `183391642`, tags no tunnel.
    ///
    /// Its surroundings are read off GSI's tiles, a few dozen requests where the elevation
    /// API the lap was sampled from takes 11,320.
    def suzuka(): Circuit = {
        relation = Some(284570i64),
        box      = None,
        pit      = None,
        bypassed = None,
        decks    = Some({lon = 136.534854, lat = 34.844974} :: Nil),
        word     = "suzuka",
        timedFrom = "",
        timingLine = Some({place = {lon = 136.538549, lat = 34.845075}, within = Some(25.0)}),
        elevation = Some(Elevation.Source.GsiDem),
        surroundingsElevation = Some(Elevation.Source.GsiTiles),
        file   = "geometry/suzuka.geojson",
        survey = "The Suzuka Circuit"
    }

    /// The circuits there are, in the order a run over all of them walks them.
    pub def circuits(): List[Circuit] =
        cota() :: leMans() :: barcelona() :: monza() :: fuji() :: spa() :: saoPaulo() :: imola() :: suzuka() :: Nil

    /// A circuit by the word a consumer draws it by — the word its directory and its kept
    /// files are named by too.
    pub def byWord(word: String): Option[Circuit] =
        List.find(circuit -> circuit#word == word, circuits())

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

    /// Heights sampled for the published surroundings. This is separate from the lap's
    /// cache: sampling a road or a building must not make a later lap fetch discard it.
    pub def keptSurroundingsElevation(circuit: Circuit): String =
        keptIn(circuit, keptSurroundingsElevationName())

    /// What the headers of São Paulo's LiDAR tiles say (`Elevation.Pmsp`), kept so that a
    /// run reads only the headers of the tiles that have changed.
    pub def keptTiles(): String =
        keptIn(saoPaulo(), keptTilesName())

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

    /// The directory a circuit's surroundings (`Surroundings`) are published from: beside
    /// the geometries and not inside them, since a consumer drawing the lap alone asks
    /// none of their bytes.
    pub def surroundingsDir(): String =
        "surroundings"

    /// A circuit's surroundings, where a consumer reaches for them by the circuit's word.
    pub def surroundingsOf(circuit: Circuit): String =
        "${surroundingsDir()}/${circuit#word}${Geometry.extension()}"

    /// The name the spec is authored under in a circuit's own directory.
    pub def specName(): String =
        "spec.json"

    /// The name the Overpass answer is kept under in a circuit's own directory.
    pub def keptAnswerName(): String =
        "overpass.json"

    /// The name the sampled heights are kept under in a circuit's own directory.
    pub def keptElevationName(): String =
        "elevation.json"

    /// The name the surroundings' sampled heights are kept under.
    pub def keptSurroundingsElevationName(): String =
        "surroundings-elevation.json"

    /// The name the LiDAR tiles' headers are kept under.
    pub def keptTilesName(): String =
        "lidar-tiles.json"

    /// The names that say a directory was made for a circuit — the spec, the ones
    /// `keptAnswer`, `keptElevation`, `keptSurroundingsElevation` and `keptTiles` write, and the ones
    /// the fence's warning looks for in a directory it listed. The warning is the reading
    /// that can be wrong unnoticed: a name spelled a second time somewhere is a directory
    /// it stops calling out, and a fence that stays green.
    pub def keptNames(): List[String] =
        specName() :: keptAnswerName() :: keptElevationName() :: keptSurroundingsElevationName() :: keptTilesName() :: Nil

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
    pub def unknown(word: String): String =
        "no circuit is surveyed under '${word}': known are ${circuits() |> List.map(circuit -> circuit#word) |> String.intercalate(", ")}"
}
