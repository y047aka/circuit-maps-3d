/// The survey between an Overpass answer and a geometry file: the lap chained out of a
/// relation's ways, the line stretched to the length the circuit publishes
/// and thinned to what a drawing can show. `nix run .#geometry -- survey` holds the whole of
/// it to the bytes this repository publishes, over both kept answers.
///
/// The answer these are handed is `Overpass.Answer`'s reading of one — that reading is
/// `Overpass.TestAnswer`'s; the fixture below just spells an `out body` answer the slots of
/// a chain can be walked out of.
///
/// The word's own arguments — which circuit, which answer, whether a file is laid down — are
/// read here as well; those bytes, spelled and laid out, are `Geometry.TestWrite`'s, and the
/// sphere, the projection and the tenth they are measured in are `TestGeodesy`'s.
pub mod TestSurvey {

    use Circuit.Circuit
    use Cli.Args.Outcome
    use Geodesy.Place
    use Geodesy.Point

    // ------------------------------------------------------------------ the fixtures

    /// A node of an answer, at the degrees OpenStreetMap surveyed for it.
    def node(id: Int32, lat: Float64, lon: Float64): String =
        "{\"type\":\"node\",\"id\":${id},\"lat\":${lat},\"lon\":${lon}}"

    /// A way of an answer. The one tag a chain reads is `oneway`, which is the only
    /// permission a chain has to turn a way around.
    def way(id: Int32, oneway: Bool, ids: List[Int32]): String =
        let driven = if (oneway) "yes" else "no";
        "{\"type\":\"way\",\"id\":${id},\"tags\":{\"oneway\":\"${driven}\"},\"nodes\":${numbers(ids)}}"

    /// A relation: its members, in the order the survey walks them, which is no order at
    /// all — a lap has to be chained out of them rather than read off them.
    def relation(id: Int32, members: List[String]): String =
        "{\"type\":\"relation\",\"id\":${id},\"tags\":{\"name\":\"a circuit\"},\"members\":${spells(members)}}"

    def member(kind: String, role: String, ref: Int32): String =
        "{\"type\":\"${kind}\",\"role\":\"${role}\",\"ref\":${ref}}"

    /// An answer of these elements, stamped with when the map it surveyed was surveyed.
    def answer(elements: List[String]): String =
        "{\"version\":0.6,\"elements\":${spells(elements)},\"osm3s\":{\"timestamp_osm_base\":\"2026-04-01T10:00:00Z\"}}"

    def spells(words: List[String]): String =
        "[${String.intercalate(",", words)}]"

    def numbers(ids: List[Int32]): String =
        "[${String.intercalate(",", List.map(id -> "${id}", ids))}]"

    /// Six places: the four corners of a lap, and two beyond it that a pit lane runs
    /// between. The lap runs east, then south, then west, then home — clockwise on a
    /// drawing whose `y` runs south, which is the direction a survey is asked to say for
    /// itself.
    def places(): List[String] =
        node(1, 30.0, -97.6) :: node(2, 30.0, -97.59) :: node(3, 29.99, -97.59) :: node(4, 29.99, -97.6) :: node(
            5,
            30.05,
            -97.55
        ) :: node(6, 30.05, -97.54) :: Nil

    def lapWays(): List[String] =
        way(10, true, 1 :: 2 :: Nil)
            :: way(11, false, 2 :: 3 :: Nil)
            :: way(12, false, 3 :: 4 :: Nil)
            :: way(13, false, 4 :: 1 :: Nil)
            :: Nil

    def pitWays(): List[String] =
        way(20, false, 5 :: 6 :: Nil) :: Nil

    /// The members of a relation that holds the whole circuit: the line the lap is timed
    /// from, the ways the lap is chained from and the ways the pit lane is drawn from.
    def members(): List[String] =
        member("node", "start-finish", 1)
            :: member("way", "", 10)
            :: member("way", "", 11)
            :: member("way", "", 12)
            :: member("way", "", 13)
            :: member("way", "pit_lane", 20)
            :: Nil

    // ------------------------------------------------------------------- the heights

    /// The kept samples of a square, every place the survey asks for less the places
    /// `dropped` names, on ground rising a metre to the east every thousandth of a
    /// degree: a plane, so the places between two nodes stand on the
    /// straight line joining theirs and the thinning keeps no more than the corners.
    def heightsFor(places: List[Place], dropped: List[Place]): String =
        places
            |> List.filter(at -> not List.memberOf(spelledAt(at), List.map(spelledAt, dropped)))
            |> List.map(at -> {place = at, metres = 100.0 + (at#lon + 97.6) * 1000.0, resolution = 1.0})
            |> Elevation.written(Elevation.datasetOf(Elevation.Source.Usgs3dep))

    def spelledAt(at: Place): String = Geometry.Write.coordinate(at#lon, at#lat)

    /// The square's survey with no heights, and the places a sampling of it asks for.
    def unheighted(circuit: Circuit, text: String): Result[String, Survey.Read] =
        Survey.geometry(text, None, circuit, {lap = 4150.0, published = None})

    @Test
    def testATurnedZeroIsSampledAtItsOwnDegrees(): Unit \ Assert =
        let circuit = turnedRelationCircuit(None, Some(boxLine()));
        match unheighted(circuit, square(7)) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "the square refused: ${problem}")
            case Ok(read) =>
                let places = Elevation.placesOf(read#answer, read#geometry);
                let zero = read#geometry#centreline |> List.head |> Option.map(each -> spelledAt(each#place));
                // The six nodes the answer holds, then the zero the lap is turned at,
                // which no node stands at: a height is asked there rather than drawn
                // between the two nodes either side of it.
                Assert.assertTrue(Option.map(spelledAt, List.nth(6, places)) == zero);
                Assert.assertTrue(Option.map(z -> String.startsWith({prefix = "[-97.59"}, z), zero) == Some(true))
        }

    @Test
    def testALineIsWalkedNoFurtherThanTheSpacingBetweenTwoPlaces(): Unit \ Assert =
        // Two nodes 963 m apart on the plan are walked in 97 steps of 9.9 m; two 7 m
        // apart are walked in one. Every place stands on the straight line between its
        // nodes, and the nodes themselves are walked where they stand.
        let line = {lat = 30.0, lon = -97.6} :: {lat = 30.0, lon = -97.59} :: {lat = 30.0, lon = -97.58993} :: Nil;
        let walked = Survey.densified(line);
        let places = List.map(each -> each#place, walked);
        let steps = List.zip(places, List.drop(1, places)) |> List.map(pair -> match pair { case (a, b) => Geodesy.apart(a, b) });
        Assert.assertTrue(List.length(walked) == 99);
        Assert.assertTrue(List.forAll(step -> step <= Survey.spacing() and step > 6.0, steps));
        Assert.assertTrue(List.forAll(at -> at#lat == 30.0, places));
        Assert.assertTrue(List.map(spelledAt, List.filter(each -> each#fall == 0.0, walked) |> List.map(each -> each#place)) == List.map(spelledAt, line))

    @Test
    def testASpikeIsTheMedianAroundItAndASlopeIsLeftAsSampled(): Unit \ Assert =
        // A pit five metres deep and one place wide, where a road passes under: it is the
        // height of the climb either side of it. The steady climb itself, a metre every ten,
        // stands on the line its neighbours draw and keeps its sampled heights.
        let along = List.map(i -> Int32.toFloat64(i) * 10.0, List.range(0, 11));
        let climb = 100.0 :: 101.0 :: 102.0 :: 103.0 :: 104.0 :: 100.0 :: 106.0 :: 107.0 :: 108.0 :: 109.0 :: 110.0 :: Nil;
        Assert.assertTrue(Survey.despiked(None, along, climb) == 100.0 :: 101.0 :: 102.0 :: 103.0 :: 104.0 :: 105.0 :: 106.0 :: 107.0 :: 108.0 :: 109.0 :: 110.0 :: Nil);
        // Half a metre off its median is the model's own unevenness, and is kept.
        let rough = 100.0 :: 100.5 :: 100.0 :: 100.5 :: 100.0 :: Nil;
        Assert.assertTrue(Survey.despiked(None, List.take(5, along), rough) == rough);
        // Round a lap, the places either side of the finish line are neighbours.
        let lap = 103.0 :: 100.0 :: 100.0 :: 100.0 :: 100.0 :: 100.0 :: 100.0 :: 100.0 :: 100.0 :: 100.0 :: 103.0 :: Nil;
        Assert.assertTrue(List.head(Survey.despiked(Some(100.0), along, lap)) == Some(100.0))

    /// A figure of eight in metres, walked every ten: east along y = 0 from -200 to 200,
    /// up and back west along y = 200, south along x = 0 across the first pass at the
    /// origin, and home round the south-west. The first pass is the lower; the second
    /// crosses it 1,000 m round the lap. Every place stands at 100 m but the second pass's
    /// within 20 m of the crossing, which read the lower pass's ground under the bridge.
    def eight(): List[Geodesy.Point] =
        let corners = {x = -200.0, y = 0.0} :: {x = 200.0, y = 0.0} :: {x = 200.0, y = 200.0} :: {x = 0.0, y = 200.0} ::
            {x = 0.0, y = -200.0} :: {x = -200.0, y = -200.0} :: Nil;
        let closed = List.append(corners, List.take(1, corners));
        List.zip(closed, List.drop(1, closed)) |> List.flatMap(pair -> match pair {
            case (a, b) =>
                let steps = Float64.truncateToInt32(Float64.round(Geodesy.hypot(b#x - a#x, b#y - a#y) / 10.0));
                List.range(0, steps) |> List.map(k -> {
                    let t = Int32.toFloat64(k) / Int32.toFloat64(steps);
                    {x = a#x + t * (b#x - a#x), y = a#y + t * (b#y - a#y)}
                })
        })

    def eightAlong(): List[Float64] =
        List.mapWithIndex((k, _) -> Int32.toFloat64(k) * 10.0, eight())

    def eightLength(): Float64 = Int32.toFloat64(List.length(eight())) * 10.0

    def underTheBridge(along: Float64): Bool = Float64.abs(along - 1000.0) <= 20.0

    @Test
    def testTheLapCrossesItselfWhereTheEightDoes(): Unit \ Assert =
        let crossings = Survey.crossingsOf(eightLength(), List.toVector(eight()), List.toVector(eightAlong()));
        Assert.assertTrue(crossings == (200.0, 1000.0) :: Nil)

    @Test
    def testTheUpperPassIsDeckedAndTheLowerLeftAsSampled(): Unit \ Assert =
        // The bridge: the second pass reads the lower one's 100 m for 20 m either side of
        // the crossing, and stands at 106 m everywhere else on it.
        let read = List.map(along -> if (along >= 900.0 and along <= 1100.0 and not underTheBridge(along)) 106.0 else 100.0, eightAlong());
        let laid = Survey.bridged(eightLength(), eight(), Nil, eightAlong(), read);
        let heightAt = along -> List.zip(eightAlong(), laid) |> List.find(pair -> fst(pair) == along) |> Option.map(snd) |> Option.getWithDefault(0.0);
        // The upper pass is decked level with its approaches...
        Assert.assertTrue(List.forAll(along -> heightAt(along) == 106.0, 980.0 :: 1000.0 :: 1020.0 :: Nil));
        // ...the lower one keeps the ground it read, and nothing else is touched.
        Assert.assertTrue(heightAt(200.0) == 100.0);
        Assert.assertTrue(
            List.zip(eightAlong(), List.zip(read, laid))
                |> List.filter(pair -> not underTheBridge(fst(pair)))
                |> List.forAll(pair -> fst(snd(pair)) == snd(snd(pair)))
        )

    @Test
    def testAnAuthoredPlaceIsDeckedWhereTheLapSagsThere(): Unit \ Assert =
        // A road in a tunnel under the first pass, 300 m round at (100, 0): the model reads
        // it 6 m down for 20 m either side. No line of the lap's own crosses there, so the
        // place is the config's to name; named, the pit is decked level, and nothing else
        // on the lap is touched.
        let underTheRoad = along -> Float64.abs(along - 300.0) <= 20.0;
        let read = List.map(along -> if (underTheRoad(along)) 94.0 else 100.0, eightAlong());
        let road = {x = 100.0, y = 3.0} :: Nil;
        Assert.assertTrue(Survey.bridged(eightLength(), eight(), Nil, eightAlong(), read) == read);
        Assert.assertTrue(List.forAll(height -> height == 100.0, Survey.bridged(eightLength(), eight(), road, eightAlong(), read)))

    @Test
    def testACrossingNeitherPassSagsAtIsLeftAsSampled(): Unit \ Assert =
        // Both passes read their own height at the crossing: a model that holds the bridge.
        let read = List.map(along -> if (along >= 900.0 and along <= 1100.0) 106.0 else 100.0, eightAlong());
        Assert.assertTrue(Survey.bridged(eightLength(), eight(), Nil, eightAlong(), read) == read)

    @Test
    def testSmoothingFlattensASawtoothAndKeepsASlope(): Unit \ Assert =
        let along = List.map(i -> Int32.toFloat64(i) * 10.0, List.range(0, 21));
        let middle = (heights: List[Float64]) -> List.nth(10, heights) |> Option.getWithDefault(0.0);
        // Nought is the heights as they came.
        let saw = List.map(i -> if (Int32.remainder(i, 2) == 0) 181.2 else 180.1, List.range(0, 21));
        Assert.assertTrue(Survey.smoothed(None, along, 0.0, saw) == saw);
        // A metre's sawtooth every ten metres is all but gone at twenty.
        Assert.assertTrue(Float64.abs(middle(Survey.smoothed(None, along, 20.0, saw)) - 180.65) < 0.05);
        // A steady slope stands where it was away from the ends of the line.
        let slope = List.map(i -> 100.0 + Int32.toFloat64(i) * 0.5, List.range(0, 21));
        Assert.assertTrue(Float64.abs(middle(Survey.smoothed(None, along, 20.0, slope)) - 105.0) < 1.0e-9)

    @Test
    def testEveryKeptPointCarriesItsHeight(): Unit \ Assert =
        let circuit = turnedRelationCircuit(None, Some(boxLine()));
        let figures = {lap = 4150.0, published = None};
        match unheighted(circuit, square(7)) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "the square refused: ${problem}")
            case Ok(read) =>
                let places = Elevation.placesOf(read#answer, read#geometry);
                match Survey.geometry(square(7), Some(heightsFor(places, Nil)), circuit, figures) {
                    case Err(problem) => Assert.assertTrueWithMsg(false, "the heights were refused: ${problem}")
                    case Ok(heighted) =>
                        let file = Geometry.Write.file(circuit, figures, heighted#geometry);
                        // The zero first, at the height asked at its own degrees; then the
                        // nodes the lap turns through, each at its own.
                        Assert.assertTrue(String.contains({substr = "\"elevation_m\": [104,110,110,100,100,104]"}, file));
                        Assert.assertTrue(String.contains({substr = "\"elevation\": {\"source\":\"USGS 3D Elevation Program (3DEP), best available\",\"license\":\"public domain\",\"datum\":\"NAVD88\"}"}, file));
                        // The pit lane carries its own, between its two nodes.
                        Assert.assertTrue(String.contains({substr = "\"elevation_m\": [150,160]"}, file))
                }
        }

    @Test
    def testAPlaceTheSamplesDoNotCoverRefusesTheCircuit(): Unit \ Assert =
        let circuit = turnedRelationCircuit(None, Some(boxLine()));
        match unheighted(circuit, square(7)) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "the square refused: ${problem}")
            case Ok(read) =>
                let places = Elevation.placesOf(read#answer, read#geometry);
                let moved = read#geometry#centreline |> List.take(1) |> List.map(each -> each#place);
                match Survey.geometry(square(7), Some(heightsFor(places, moved)), circuit, {lap = 4150.0, published = None}) {
                    case Ok(_) => Assert.assertTrueWithMsg(false, "a place with no height was drawn")
                    case Err(problem) =>
                        Assert.assertTrue(String.contains({substr = "no height for 2 of the places the survey walks, the first at [-97.59"}, problem));
                        Assert.assertTrue(String.contains({substr = "`elevation turned --fetch`"}, problem))
                }
        }

    /// The answer of the square circuit, as the relation named.
    pub def square(id: Int32): String =
        answer(relation(id, members()) :: List.append(places(), List.append(lapWays(), pitWays())))

    /// An answer read, chained and written: the bytes the file would carry, or the sentence
    /// that refuses it.
    def written(word: String, text: String): Result[String, String] =
        match Fixture.circuit(word) {
            case None => Err("the test names no circuit")
            case Some(circuit) =>
                match Overpass.Answer.read(text) {
                    case Err(problem) => Err(problem)
                    case Ok(reading) =>
                        let figures = {lap = lapOf(word), published = None};
                        Result.map(geometry -> Geometry.Write.file(circuit, figures, geometry), Survey.geometryOf(reading, circuit, figures))
                }
        }

    /// The lap a real circuit's map gives, which these fixtures stretch the square to.
    def lapOf(word: String): Float64 =
        match word {
            case "le_mans" => 13625.7
            case _         => 5513.0
        }

    def refused(phrase: String, read: Result[e, a]): Bool with ToString[e] =
        match read {
            case Err(problem) => String.contains({substr = phrase}, "${problem}")
            case Ok(_)        => false
        }

    /// The file the survey wrote says this, or the survey refused to write one at all —
    /// which is a failure of a different kind, and says so.
    def says(phrase: String, read: Result[String, String]): Unit \ Assert =
        match read {
            case Ok(text) => Assert.assertTrue(String.contains({substr = phrase}, text))
            case Err(problem) => Assert.assertTrueWithMsg(false, "the survey refused: ${problem}")
        }

    // -------------------------------------------------------------------- the answer

    @Test
    def testSurveyRefusesAnAnswerAboutAnotherRelation(): Unit \ Assert =
        // The relation is what the survey is read out of; an answer that holds another one
        // is an answer about another place, and the refusal says which one was asked for.
        Assert.assertTrue(refused("the answer holds no relation 2126739", written("le_mans", square(424242))))

    @Test
    def testSurveyRefusesAQuestionTheRelationCannotAnswer(): Unit \ Assert =
        // Every metre is measured from whichever relation member was answered to, so a
        // circuit asking for a line the relation tags no member for is a circuit and a
        // survey that have nothing to do with each other. COTA asks for `finish`; this
        // answer tags its line `start-finish`.
        Assert.assertTrue(
            refused(
                "relation 6537729 tags no member with role 'finish'",
                written("cota", square(6537729))
            )
        )

    @Test
    def testSurveyRefusesALineThatDoesNotStandWhereTheCircuitPutsIt(): Unit \ Assert =
        // COTA puts its `finish` line at a published place, and the relation's node has to
        // stand within the map's own crosshair of it. The refusal lists the lines the
        // relation does tag and how far each stands from the published place, which is the
        // reading the reader needed in the first place.
        let asking = answer(List.append(relation(6537729, member("node", "finish", 1) :: Nil) :: Nil, places()));
        Assert.assertTrue(refused("which is not within 10 m", written("cota", asking)));
        Assert.assertTrue(refused("The relation's lines: role=finish is", written("cota", asking)))

    @Test
    def testSurveyRefusesALineWhoseNodeTheAnswerDoesNotHold(): Unit \ Assert =
        // A node the answer does not hold has no place to be measured from: the refusal
        // names the node, where measuring from the zero of the map would say how far the
        // sea stands from COTA.
        let asking = answer(List.append(relation(6537729, member("node", "finish", 999) :: Nil) :: Nil, places()));
        Assert.assertTrue(
            refused("role=finish names node 999, which the answer holds no place for", written("cota", asking))
        )

    /// The `within` a circuit authors narrows the distance its node is held to, and one
    /// that names none leaves the ten metres every node is held to. COTA authors its
    /// crosshair at the same ten the fallback is, so one fixture read both ways is what
    /// tells the two readings apart. Flix leaves no way to say one field of a record
    /// differently, so each reading below spells every field COTA's says and differs
    /// only in the crosshair under test.
    @Test
    def testThePublishedLineNarrowsItsOwnCrosshairAndNamesNoneToTen(): Unit \ Assert =
        let asking = answer(List.append(relation(6537729, member("node", "finish", 1) :: Nil) :: Nil, places()));
        match Fixture.circuit("cota") {
            case None => Assert.assertTrue(false)
            case Some(cota) =>
                let place = Option.getWithDefault({lat = 0.0, lon = 0.0}, Option.map(line -> line#place, cota#timingLine));
                let narrowed = {
                    relation = cota#relation,
                    box = cota#box,
                    pit = cota#pit,
                    bypassed = cota#bypassed,
                    decks = cota#decks,
                    word = cota#word,
                    timedFrom = cota#timedFrom,
                    timingLine = Some({place = place, within = Some(5.0)}),
                    elevation = cota#elevation,
                    file = cota#file,
                    survey = cota#survey
                };
                let unauthored = {
                    relation = narrowed#relation,
                    box = narrowed#box,
                    pit = narrowed#pit,
                    bypassed = narrowed#bypassed,
                    decks = narrowed#decks,
                    word = narrowed#word,
                    timedFrom = narrowed#timedFrom,
                    timingLine = Some({place = place, within = None}),
                    elevation = narrowed#elevation,
                    file = narrowed#file,
                    survey = narrowed#survey
                };
                match Overpass.Answer.read(asking) {
                    case Err(problem) => Assert.assertTrueWithMsg(false, "read the answer: ${problem}")
                    case Ok(reading) =>
                        // Authored: the distance the circuit names is the distance kept.
                        Assert.assertTrue(refused("which is not within 5 m", Survey.geometryOf(reading, narrowed, {lap = 5513.0, published = None})));
                        // Named none: the ten metres every node is held to, quoted in
                        // the refusal and not the authored figure it leaves behind.
                        Assert.assertTrue(refused("which is not within 10 m", Survey.geometryOf(reading, unauthored, {lap = 5513.0, published = None})))
                }
        }

    // -------------------------------------------------------------------- the chain

    /// One way of a relation as a chain sees it. The ids are the answer's, which an answer
    /// spells as far bigger numbers than these; only the fixture's are small.
    def part(id: Int32, oneway: Bool, ids: List[Int32]): Survey.Segment = {
        id = Int32.toInt64(id),
        nodes = List.map(Int32.toInt64, ids),
        oneway = oneway
    }

    def at(held: Map[Int64, Place], id: Int32, lat: Float64, lon: Float64): Map[Int64, Place] =
        Map.insert(Int32.toInt64(id), {lat = lat, lon = lon}, held)

    def corners(): Map[Int64, Place] =
        at(at(at(at(Map.empty(), 1, 30.0, -97.6), 2, 30.0, -97.59), 3, 29.99, -97.59), 4, 29.99, -97.6)

    @Test
    def testChainTurnsAWayThatIsNotDrivenOneWay(): Unit \ Assert =
        // The way the lap starts from has to be driven the way the race goes round; after
        // it a way may be taken backwards, which is what closes a lap out of ways each
        // mapper drew in whichever direction they happened to walk.
        let chained = Survey.chain(
            part(10, true, 1 :: 2 :: Nil) :: part(11, false, 4 :: 3 :: Nil) :: part(12, false, 3 :: 2 :: Nil) :: part(13, false, 4 :: 1 :: Nil) :: Nil,
            corners(),
            Some(1i64)
        );
        match chained {
            case Err(problem) => Assert.assertTrueWithMsg(false, "chained: ${problem}")
            // Turned to start at the line the lap is measured from, and closed back onto
            // it: the first place is the last one again.
            case Ok(ids) => Assert.assertTrue(ids == 1i64 :: 2i64 :: 3i64 :: 4i64 :: 1i64 :: Nil)
        }

    @Test
    def testChainRefusesAWayItCouldNotTake(): Unit \ Assert =
        // A way the chain never reached is a survey read wrongly, and is reported with the
        // two figures that decide its remedy: how long it is, and how far its nearest end
        // stands from where the chain stopped.
        let chained = Survey.chain(
            part(10, true, 1 :: 2 :: Nil) :: part(11, false, 2 :: 3 :: Nil) :: part(99, true, 7 :: 8 :: Nil) :: Nil,
            at(at(corners(), 7, 29.9, -97.9), 8, 29.9, -97.89),
            Some(1i64)
        );
        Assert.assertTrue(refused("ways left out of the chain: 99 is", chained));
        Assert.assertTrue(refused("where the chain stopped, oneway", chained))

    @Test
    def testChainRefusesALapThatDoesNotComeBack(): Unit \ Assert =
        // The lap closed is what every metre on it is measured from; three sides of a
        // square stop somewhere else than they started, and say how far away.
        let chained = Survey.chain(
            part(10, true, 1 :: 2 :: Nil) :: part(11, false, 2 :: 3 :: Nil) :: Nil,
            corners(),
            Some(1i64)
        );
        Assert.assertTrue(refused("the lap does not close: its last point stands", chained))

    @Test
    def testChainRefusesAStartNoWayCarries(): Unit \ Assert =
        let chained = Survey.chain(part(10, true, 2 :: 3 :: Nil) :: Nil, corners(), Some(1i64));
        Assert.assertTrue(refused("no way opens the line", chained))

    @Test
    def testChainOpensALineWithNothingToTimeFromWhereNoOtherEnds(): Unit \ Assert =
        // A pit lane has no line to start at, so it opens with the way no other way runs
        // into, and is expected to close back onto nothing.
        let chained = Survey.chain(
            part(20, false, 5 :: 6 :: Nil) :: part(21, false, 6 :: 7 :: Nil) :: Nil,
            at(corners(), 5, 30.05, -97.55),
            None
        );
        match chained {
            case Err(problem) => Assert.assertTrueWithMsg(false, "chained: ${problem}")
            case Ok(ids)      => Assert.assertTrue(ids == 5i64 :: 6i64 :: 7i64 :: Nil)
        }

    // ------------------------------------------------------------------- the thinning

    def point(pair: (Float64, Float64)): Point =
        match pair {
            case (x, y) => {x = x, y = y}
        }

    def line(points: List[(Float64, Float64)]): List[Point] = List.map(point, points)

    @Test
    def testSimplifyThinsALineToWhatADrawingCannotShow(): Unit \ Assert =
        // A side that runs straight keeps its two ends and nothing between them; a bend under
        // `Survey.tolerance` goes the same way, and a bend of twenty metres is a corner that
        // stays.
        let straight = line((0.0, 0.0) :: (25.0, 0.0) :: (50.0, 0.0) :: (75.0, 0.0) :: (100.0, 0.0) :: Nil);
        Assert.assertTrue(Survey.simplify(straight, 0, 4) == 0 :: 4 :: Nil);
        let shallow = line((0.0, 0.0) :: (50.0, 0.1) :: (100.0, 0.0) :: Nil);
        Assert.assertTrue(Survey.simplify(shallow, 0, 2) == 0 :: 2 :: Nil);
        let corner = line((0.0, 0.0) :: (50.0, 20.0) :: (100.0, 0.0) :: Nil);
        Assert.assertTrue(Survey.simplify(corner, 0, 2) == 0 :: 1 :: 2 :: Nil)

    @Test
    def testSimplifyTurnsOnTheFirstOfTwoEquallyFarPoints(): Unit \ Assert =
        // Two bends equally far from the line joining the ends: the first is the one turned
        // on, which is what makes two runs over one answer keep the same points.
        let twin = line((0.0, 0.0) :: (25.0, 20.0) :: (50.0, 0.0) :: (75.0, 20.0) :: (100.0, 0.0) :: Nil);
        Assert.assertTrue(Survey.simplify(twin, 0, 4) == 0 :: 1 :: 2 :: 3 :: 4 :: Nil)

    @Test
    def testSimplifyOfALineOfOnePointHoldsItTwice(): Unit \ Assert =
        // The two ends of a line of one point are the same point, and a line joined to
        // another at its end holds that point once: the ends are written before anything is
        // measured between them.
        Assert.assertTrue(Survey.simplify(line((0.0, 0.0) :: Nil), 0, 0) == 0 :: 0 :: Nil)

    @Test
    def testACrestOnAStraightIsKeptWhereThePointsHaveHeights(): Unit \ Assert =
        // Straight on the plan: without heights the middle point goes. A crest a metre up
        // stands off the line in height and stays; a steady grade does not.
        let straight = line((0.0, 0.0) :: (50.0, 0.0) :: (100.0, 0.0) :: Nil);
        Assert.assertTrue(Survey.simplifyOver(straight, None, 0, 2) == 0 :: 2 :: Nil);
        Assert.assertTrue(Survey.simplifyOver(straight, Some(150.0 :: 151.0 :: 150.0 :: Nil), 0, 2) == 0 :: 1 :: 2 :: Nil);
        Assert.assertTrue(Survey.simplifyOver(straight, Some(150.0 :: 155.0 :: 160.0 :: Nil), 0, 2) == 0 :: 2 :: Nil);
        // A rise under `Survey.tolerance` goes, as a bend under it on the plan does.
        Assert.assertTrue(Survey.simplifyOver(straight, Some(150.0 :: 150.2 :: 150.0 :: Nil), 0, 2) == 0 :: 2 :: Nil)

    @Test
    def testDirectionIsWhichWayTheSurveyRuns(): Unit \ Assert =
        // East, then south, then west, then north is clockwise on a drawing whose `y` runs
        // south; the same points in the other order are the race run backwards.
        let forth = line((0.0, 0.0) :: (100.0, 0.0) :: (100.0, 100.0) :: (0.0, 100.0) :: Nil);
        Assert.assertTrue(Survey.turnDirection(forth) == Survey.clockwise());
        Assert.assertTrue(Survey.turnDirection(List.reverse(forth)) == Survey.counterClockwise())

    // ------------------------------------------------------------- the survey end to end

    @Test
    def testTheSquareIsStretchedToTheLengthTheCircuitPublishes(): Unit \ Assert =
        // The survey measures about 1100 m of OpenStreetMap and the circuit publishes
        // 13625.7 m; every metre on the line is the surveyed metre times one factor, which
        // is what ends the lap at the published figure rather than near it.
        let file = written("le_mans", square(2126739));
        says("\"lap_length_m\": 13625.7", file);
        says(",13625.7]", file);
        // The direction the chained survey runs, which is which way a car goes round the
        // drawing.
        says("\"direction\": \"clockwise\"", file);
        // The frame the degrees project through: its origin the north-west corner of every
        // place of both lines, pit lane included.
        says("\"frame\": {\"origin\":{\"lat\":30.05,\"lon\":-97.6}", file)

    @Test
    def testThePitLaneIsDrawnAndNotTimed(): Unit \ Assert =
        let file = written("le_mans", square(2126739));
        // The whole feature, byte for byte: a line with no metres, because nothing times
        // along it, and nothing claimed beside what every centreline claims of itself.
        says(pitFeature(), file);
        // The survey's own length is written as the double it summed to, since that is the
        // figure every metre on the line was multiplied by.
        says("\"surveyed_length_m\"", file)

    /// The pit lane as the file writes it: the degrees it was surveyed at, and four
    /// properties. A fifth would be a claim about a pit lane that nothing measured.
    def pitFeature(): String =
        "    {"
            + "\n      \"type\": \"Feature\","
            + "\n      \"properties\": {"
            + "\n        \"role\": \"pit_lane\","
            + "\n        \"circuit\": \"le_mans\","
            + "\n        \"basis\": \"osm-centreline\","
            + "\n        \"license\": \"ODbL\""
            + "\n      },"
            + "\n      \"geometry\": {\"type\":\"LineString\",\"coordinates\":[[-97.55,30.05],[-97.54,30.05]]}"
            + "\n    }"
    // --------------------------------------------------------------- the survey word

    @Test
    def testParseWantsACircuitAndTakesTheAnswerWhereTheCircuitKeepsIt(): Unit \ Assert =
        match Survey.parse("cota" :: Nil) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "parsed: ${problem}")
            case Ok(asked) =>
                Assert.assertTrue(asked#word == "cota");
                Assert.assertTrue(asked#answer == "circuits/cota/overpass.json");
                // The answer taken from the circuit's directory is not one the reader asked
                // for, which is what tells a circuit nobody has surveyed from a file that
                // cannot be read.
                Assert.assertTrue(not asked#named);
                // The default run reaches no network: it reads the kept answer.
                Assert.assertTrue(not asked#fetch);
                Assert.assertTrue(not asked#write)
        }

    @Test
    def testParseRefusesWhatItCannotSurvey(): Unit \ Assert =
        Assert.assertTrue(argumentRefused("survey reads one circuit", Survey.parse(Nil)));
        Assert.assertTrue(argumentRefused("option '--answer' requires an argument", Survey.parse("--answer" :: Nil)));
        // A flag is no file: `--answer --write` is a reader who meant something else, and
        // the survey that read it as a path would report a file that cannot be opened.
        Assert.assertTrue(argumentRefused("--answer names no file to read", Survey.parse("cota" :: "--answer" :: "--write" :: Nil)));
        Assert.assertTrue(argumentRefused("unrecognized option '--froze'", Survey.parse("cota" :: "--froze" :: Nil)))

    @Test
    def testParseTakesAnAnswerNamedElsewhereAndLaysTheFileDown(): Unit \ Assert =
        match Survey.parse("le_mans" :: "--answer" :: "elsewhere/answer.json" :: "--write" :: Nil) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "parsed: ${problem}")
            case Ok(asked) =>
                Assert.assertTrue(asked#answer == "elsewhere/answer.json");
                // A named answer is one the reader asked for: if it cannot be read, that is
                // the failure, and not a circuit nobody has surveyed yet.
                Assert.assertTrue(asked#named);
                Assert.assertTrue(asked#write)
        }

    /// `--fetch` is the network raised as a flag rather than a command word: the run
    /// keeps its answer where `--answer` points — the circuit's own directory when it
    /// names none — and lays the geometry down only when `--write` says so.
    @Test
    def testFetchRaisesTheNetworkAndKeepsWhereTheAnswerPoints(): Unit \ Assert =
        match Survey.parse("cota" :: "--fetch" :: Nil) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "parsed: ${problem}")
            case Ok(asked) =>
                Assert.assertTrue(asked#word == "cota");
                Assert.assertTrue(asked#fetch);
                // A `--fetch` without `--write` keeps the evidence and answers whether
                // the fresh survey moves the served bytes, laying nothing down.
                Assert.assertTrue(not asked#write);
                Assert.assertTrue(asked#answer == "circuits/cota/overpass.json")
        };
        match Survey.parse("cota" :: "--fetch" :: "--answer" :: "elsewhere.json" :: "--write" :: Nil) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "parsed: ${problem}")
            case Ok(asked) =>
                Assert.assertTrue(asked#answer == "elsewhere.json");
                Assert.assertTrue(asked#fetch);
                Assert.assertTrue(asked#write)
        }

    // ------------------------------------------------------------------ the box

    /// A raceway way: the only thing a box answer holds, and the tag `boxSegments` reads.
    /// The relation fixtures' `way` carries no `highway` because a chain never asks; a box
    /// survey asks nothing else.
    def raceway(id: Int32, oneway: Bool, ids: List[Int32]): String =
        let driven = if (oneway) "yes" else "no";
        "{\"type\":\"way\",\"id\":${id},\"tags\":{\"highway\":\"raceway\",\"oneway\":\"${driven}\"},\"nodes\":${numbers(ids)}}"

    /// The square as a box holds it: the one closed raceway the line stands on, the pit
    /// lane hanging off it at nodes 2 and 3, and whatever a test adds to be refused.
    def boxGround(extra: List[String]): List[String] =
        List.append(
            places(),
            raceway(30, true, 1 :: 2 :: 3 :: 4 :: 1 :: Nil) :: raceway(31, false, 2 :: 5 :: 6 :: 3 :: Nil) :: extra
        )

    /// A circuit surveyed from a box over the square's ground. The line stands on the
    /// lap's first stretch, four tenths from node 1 to node 2 — where no node stands, so
    /// the survey must project and spin, not just find a node. The published lap is the
    /// square's measured 4,149.7 m rounded, which is what the length guard lets stand.
    def boxCircuit(
        pit: Option[List[Int64]],
        timingLine: Option[{place = Place, within = Option[Float64]}]
    ): Circuit = {
        relation = None,
        box = Some({south = 29.98, west = -97.62, north = 30.06, east = -97.53}),
        pit = pit,
        bypassed = None,
        decks = None,
        word = "boxy",
        timedFrom = "",
        timingLine = timingLine,
        elevation = None,
        file = "nowhere.geojson",
        survey = "A square"
    }

    /// The line the square authors: on the first stretch, within the map's crosshair.
    pub def boxLine(): {place = Place, within = Option[Float64]} =
        {place = {lat = 30.0, lon = -97.596}, within = Some(25.0)}

    /// A given config over a given answer: the file it writes, or the sentence it refuses.
    def writtenOf(circuit: Circuit, lap: Float64, text: String): Result[String, String] =
        let figures = {lap = lap, published = None};
        match Overpass.Answer.read(text) {
            case Err(problem) => Err(problem)
            case Ok(reading) => Result.map(geometry -> Geometry.Write.file(circuit, figures, geometry), Survey.geometryOf(reading, circuit, figures))
        }

    def boxWritten(pit: Option[List[Int64]], extra: List[String]): Result[String, String] =
        writtenOf(boxCircuit(pit, Some(boxLine())), 4150.0, answer(boxGround(extra)))

    @Test
    def testABoxSurveysTheClosedWayItsLineStandsOn(): Unit \ Assert =
        match boxWritten(None, Nil) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "the box refused its own square: ${problem}")
            case Ok(file) =>
                // The projection spins the lap to the fall's place between nodes 1 and 2,
                // four tenths along a stretch no node stands on.
                Assert.assertTrue(String.contains({substr = "-97.596"}, file));
                // The way runs east, south, west and home: clockwise, said by the line.
                Assert.assertTrue(String.contains({substr = "\"direction\": \"clockwise\""}, file));
                Assert.assertTrue(String.contains({substr = "pit_lane"}, file))
        }

    @Test
    def testALineWithNoLapUnderItIsRefused(): Unit \ Assert =
        let off = {place = {lat = 29.8, lon = -97.596}, within = Some(25.0)};
        Assert.assertTrue(
            refused(
                "no closed raceway way",
                writtenOf(boxCircuit(None, Some(off)), 4150.0, answer(boxGround(Nil)))
            )
        )

    @Test
    def testTwoClosedWaysUnderTheLineRefuseTheChoice(): Unit \ Assert =
        Assert.assertTrue(
            refused(
                "cannot say which lap is timed on it",
                boxWritten(None, raceway(33, true, 1 :: 2 :: 3 :: 4 :: 1 :: Nil) :: Nil)
            )
        )

    @Test
    def testAWayHangingAtOneEndAloneIsRefusedByName(): Unit \ Assert =
        // A stub to the fields: half a pit lane, whatever the pit names say.
        Assert.assertTrue(
            refused(
                "hang off the lap at one end and not the other",
                writtenOf(
                    boxCircuit(Some(31i64 :: Nil), Some(boxLine())), 4150.0,
                    answer(boxGround(node(7, 29.9, -97.5) :: raceway(34, true, 3 :: 7 :: Nil) :: Nil))
                )
            )
        )

    @Test
    def testTwoHangingLinesAndNoNameRefuse(): Unit \ Assert =
        Assert.assertTrue(
            refused(
                "no one says which is the pit lane",
                boxWritten(None, raceway(35, true, 4 :: 5 :: 6 :: 1 :: Nil) :: Nil)
            )
        )

    @Test
    def testAPitWayTheConfigNamesMustHang(): Unit \ Assert =
        Assert.assertTrue(refused("does not hang off the lap", boxWritten(Some(404i64 :: Nil), Nil)))

    @Test
    def testANamedPitChainsAloneAndLeavesTheOtherHangerOut(): Unit \ Assert =
        // Fuji's ground in miniature: a connector hangs at both ends beside the named
        // pit. It is another line, not half of this one, and the chain takes none of it.
        match boxWritten(Some(31i64 :: Nil), raceway(36, true, 2 :: 5 :: 1 :: Nil) :: Nil) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "the named pit refused: ${problem}")
            case Ok(file) => Assert.assertTrue(String.contains({substr = "pit_lane"}, file))
        }

    @Test
    def testABoxAuthorsNothingWithoutATimingLine(): Unit \ Assert =
        Assert.assertTrue(
            refused(
                "authors no timing line",
                writtenOf(boxCircuit(None, None), 4150.0, answer(boxGround(Nil)))
            )
        )

    /// The square's relation, configured to name no role: the line stands where the box's
    /// does, four tenths along the one-way first stretch, and no member is tagged there.
    pub def turnedRelationCircuit(
        bypassed: Option[List[Int64]],
        timingLine: Option[{place = Place, within = Option[Float64]}]
    ): Circuit = {
        relation = Some(7i64),
        box = None,
        pit = None,
        bypassed = bypassed,
        decks = None,
        word = "turned",
        timedFrom = "",
        timingLine = timingLine,
        elevation = None,
        file = "nowhere.geojson",
        survey = "A square"
    }

    @Test
    def testARelationNamingNoRoleIsTurnedAtTheAuthoredLine(): Unit \ Assert =
        match writtenOf(turnedRelationCircuit(None, Some(boxLine())), 4150.0, square(7)) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "the relation refused its own square: ${problem}")
            case Ok(file) =>
                // The lap opens at the authored place, between nodes 1 and 2, and not at
                // the node the relation tags `start-finish`.
                Assert.assertTrue(String.contains({substr = "\"coordinates\":[[-97.596"}, file));
                Assert.assertTrue(String.contains({substr = "\"direction\": \"clockwise\""}, file))
        }

    @Test
    def testARelationNamingNoRoleAuthorsNothingWithoutATimingLine(): Unit \ Assert =
        Assert.assertTrue(refused("names no role and authors no timing line", writtenOf(turnedRelationCircuit(None, None), 4150.0, square(7))))

    /// A relation that lists ground under no role that the lap no longer runs chains no lap
    /// until the config names it: the chain takes every unroled way, and the way the lap left
    /// behind hangs between two nodes the lap already passed through.
    def aBypassedSquare(): String =
        answer(
            relation(7, List.append(members(), member("way", "", 14) :: Nil))
                :: List.append(
                    places(),
                    List.append(List.append(lapWays(), way(14, true, 2 :: 3 :: Nil) :: Nil), pitWays())
                )
        )

    @Test
    def testAWayTheLapNoLongerRunsIsLeftOutOfTheChainUntilNamed(): Unit \ Assert =
        let asking = aBypassedSquare();
        Assert.assertTrue(
            refused("ways left out of the chain", writtenOf(turnedRelationCircuit(None, Some(boxLine())), 4150.0, asking))
        );
        match writtenOf(turnedRelationCircuit(Some(14i64 :: Nil), Some(boxLine())), 4150.0, asking) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "naming the way did not free the chain: ${problem}")
            case Ok(file) => Assert.assertTrue(String.contains({substr = "\"direction\": \"clockwise\""}, file))
        }

    @Test
    def testABypassedWayTheRelationListsNowhereIsRefused(): Unit \ Assert =
        Assert.assertTrue(
            refused(
                "relation 7 lists no way under no role named 911",
                writtenOf(turnedRelationCircuit(Some(911i64 :: Nil), Some(boxLine())), 4150.0, square(7))
            )
        )

    @Test
    def testAClosedRingIsGroundAndNeverAPitLane(): Unit \ Assert =
        // A kart ring touching the lap at node 1 hangs off it at both its ends — and is
        // still a ring. What is left of a pit after the rings are set aside is nothing,
        // and nothing chains: the survey says so rather than drawing the ring as a pit.
        let ground = List.append(
            places(),
            raceway(30, true, 1 :: 2 :: 3 :: 4 :: 1 :: Nil)
                :: node(8, 30.005, -97.61)
                :: node(9, 30.01, -97.615)
                :: raceway(37, true, 1 :: 8 :: 9 :: 1 :: Nil)
                :: Nil
        );
        match writtenOf(boxCircuit(None, Some(boxLine())), 4150.0, answer(ground)) {
            case Err(problem) => Assert.assertTrue(String.contains({substr = "holds no way at all"}, problem))
            case Ok(file) => Assert.assertTrueWithMsg(false, "wrote a file: ${String.take(200, file)}")
        }

    @Test
    def testALapInflatedToThePublishedLengthIsRefused(): Unit \ Assert =
        // The square measures 4,149.7 m round; a config that published 6,000 for it
        // would draw every metre 45 percent long, and only this guard says so.
        Assert.assertTrue(
            refused(
                "is not within 2 percent of the 6000 m the circuit publishes",
                writtenOf(boxCircuit(None, Some(boxLine())), 6000.0, answer(boxGround(Nil)))
            )
        )

    // ----------------------------------------------------------------------- the parting

    @Test
    def testFirstPartSaysWhereTwoFilesPart(): Unit \ Assert =
        // The reading of a drift is where the bytes part and what each side says there, not
        // the whole file.
        Assert.assertTrue(Survey.firstPart("one\ntwo\n", "one\ntwo\n") == "the two files are the same bytes after all");
        Assert.assertTrue(Survey.firstPart("one\ntwo\n", "one\nthree\n") == "line 2 is \"three\" in the file, \"two\" from the answer");
        Assert.assertTrue(
            Survey.firstPart("one\ntwo\nthree\n", "one\n") == "the files part at line 2, where one of them has nothing left"
        )

    @Test
    def testAPartingQuotesALineOnlyAsFarAsItIsWorthReading(): Unit \ Assert =
        // Two of a geometry's lines are thousands of numbers long; a metre that moved is
        // found by where it moved, not by the eleven thousand digits around it.
        let long = String.repeat(400, "1234");
        let part = Survey.firstPart("${long}\n", "1234\n");
        Assert.assertTrue(String.startsWith({prefix = "line 1 is \"1234\" in the file, \"12341234"}, part));
        Assert.assertTrue(String.endsWith({suffix = "\" from the answer"}, part));
        Assert.assertTrue(String.length(part) < 300)

    /// A refusal that says what the reader asked for, which is the only thing a command can
    /// say to someone at a terminal.
    def argumentRefused(problem: String, asked: Result[Cli.Args.ArgsError, Survey.Named]): Bool =
        match asked {
            case Err(one) => String.contains({substr = problem}, "${one}")
            case Ok(_)    => false
        }

    // ------------------------------------------------------- the word, over a disk

    /// The square as a circuit of its own: the relation turned at the authored line, its
    /// geometry filed where a published one stands.
    pub def filedSquare(): Circuit = {
        relation = Some(7i64),
        box = None,
        pit = None,
        bypassed = None,
        decks = None,
        word = "turned",
        timedFrom = "",
        timingLine = Some(boxLine()),
        elevation = None,
        file = "geometry/turned.geojson",
        survey = "A square"
    }

    /// The square's spec: its lap, and no intermediate lines.
    pub def squareSpec(): String =
        "{\"season\": 2026, \"lengths\": {\"centerline\": {\"metres\": 4150}}}"

    /// The square's inputs, kept where its directory keeps them, and nothing published.
    pub def squareKept(): Map[String, String] =
        Fixture.files(
            (Circuit.specOf(filedSquare()), squareSpec())
                :: (Circuit.keptAnswer(filedSquare()), square(7))
                :: Nil
        )

    /// A run of the survey word over the square: from its kept answer, `--write` or not.
    def asked(write: Bool): Survey.Request =
        {circuit = filedSquare(), answer = Circuit.keptAnswer(filedSquare()), named = false, fetch = false, write = write, json = false}

    /// The word run as `Main` runs it, over a disk of fixtures, with a console that keeps
    /// what it says and an OpenStreetMap that answers nothing.
    def surveyedOver(files: Map[String, String], request: Survey.Request): (Outcome, Fixture.Disk, List[String]) =
        let ((outcome, disk), said) = Fixture.heard(() -> Fixture.unasked(() -> Fixture.onDisk(files, () -> Survey.asking(request))));
        (outcome, disk, said)

    /// The square laid down by `--write`, as its disk stands after.
    pub def squarePublished(): Map[String, String] =
        let (_, disk, _) = surveyedOver(squareKept(), asked(true));
        disk#files

    @Test
    def testWritePublishesTheGeometryAndWritesNothingElse(): Unit \ Assert =
        let (outcome, disk, _) = surveyedOver(squareKept(), asked(true));
        Assert.assertEq(expected = "published geometry/turned.geojson" :: Nil, disk#wrote);
        match outcome {
            case Outcome.Done(lines) => Assert.assertEq(expected = "turned: geometry written from circuits/turned/overpass.json" :: Nil, lines)
            case _ => Assert.assertTrueWithMsg(false, "--write did not lay the square down")
        }

    /// The fence's question over what `--write` laid: the kept answer still draws those
    /// bytes, and the run writes nothing.
    @Test
    def testTheFenceReproducesWhatWriteLaid(): Unit \ Assert =
        let (outcome, disk) = Fixture.onDisk(squarePublished(), () -> Survey.reproduces(asked(false)));
        Assert.assertEq(expected = Nil, disk#wrote);
        match outcome {
            case Outcome.Done(lines) => Assert.assertEq(expected = "turned: reproduces the kept geometry, every point and metre of it" :: Nil, lines)
            case _ => Assert.assertTrueWithMsg(false, "the fence did not reproduce what --write laid")
        }

    /// A published geometry that no longer is what its kept answer draws is the verdict
    /// the fence exists to say, and saying it writes nothing.
    @Test
    def testTheFenceSaysWhenThePublishedBytesMoved(): Unit \ Assert =
        let moved = Map.adjust(text -> String.replace({src = "\"clockwise\""}, {dst = "\"counter_clockwise\""}, text), "geometry/turned.geojson", squarePublished());
        let (outcome, disk) = Fixture.onDisk(moved, () -> Survey.reproduces(asked(false)));
        Assert.assertEq(expected = Nil, disk#wrote);
        match outcome {
            case Outcome.Verdict(lines) => Assert.assertTrue(List.exists(String.contains({substr = "is not what the kept answer draws"}), lines))
            case _ => Assert.assertTrueWithMsg(false, "the fence passed a geometry that moved")
        }

    @Test
    def testACircuitNeverSurveyedIsNoFailure(): Unit \ Assert =
        let (outcome, disk) = Fixture.onDisk(Map.empty(), () -> Survey.reproduces(asked(false)));
        Assert.assertEq(expected = Nil, disk#wrote);
        match outcome {
            case Outcome.Done(lines) => Assert.assertTrue(List.exists(String.contains({substr = "no kept answer yet"}), lines))
            case _ => Assert.assertTrueWithMsg(false, "a circuit never surveyed was a failure")
        }

    @Test
    def testPublishedBytesWithNoAnswerLeftFail(): Unit \ Assert =
        let served = Map.filterWithKey((path, _) -> path == "geometry/turned.geojson", squarePublished());
        let (outcome, _) = Fixture.onDisk(served, () -> Survey.reproduces(asked(false)));
        match outcome {
            case Outcome.Failed(problem) => Assert.assertTrue(String.contains({substr = "no answer left to re-survey them from"}, problem))
            case _ => Assert.assertTrueWithMsg(false, "bytes with no answer behind them passed")
        }

    /// An answer that surveys nothing lays nothing down.
    @Test
    def testAnAnswerThatSurveysNothingWritesNothing(): Unit \ Assert =
        let broken = Map.insert(Circuit.keptAnswer(filedSquare()), "{\"elements\": []}", squareKept());
        let (outcome, disk, _) = surveyedOver(broken, asked(true));
        Assert.assertEq(expected = Nil, disk#wrote);
        match outcome {
            case Outcome.Failed(_) => ()
            case _ => Assert.assertTrueWithMsg(false, "an answer of nothing was laid down")
        }


    // ----------------------------------------------------- the word, asking a runner

    /// A runner that answers the square's survey with the square, and refuses anything
    /// else it is asked.
    pub def squareRunner(question: String): Result[String, String] =
        if (question == Overpass.Query.survey(7i64)) Ok(square(7)) else Err("asked something else: ${question}")

    def fetched(write: Bool): Survey.Request =
        {circuit = filedSquare(), answer = Circuit.keptAnswer(filedSquare()), named = false, fetch = true, write = write, json = false}

    /// `--fetch` run as `Main` runs it, over a disk and a runner of fixtures: what it came
    /// to, the disk after, what it asked and what it said.
    def fetchedOver(files: Map[String, String], runner: String -> Result[String, String], request: Survey.Request): (Outcome, Fixture.Disk, List[String], List[String]) =
        let (((outcome, disk), asked), said) = Fixture.heard(() -> Fixture.answered(runner, () -> Fixture.onDisk(files, () -> Survey.asking(request))));
        (outcome, disk, asked, said)

    /// `--fetch` without `--write` keeps the answer the runner gave and compares what it
    /// draws with what is published; it publishes nothing.
    @Test
    def testFetchKeepsTheAnswerAndPublishesNothing(): Unit \ Assert =
        let unkept = Map.remove(Circuit.keptAnswer(filedSquare()), squarePublished());
        let (outcome, disk, asked, said) = fetchedOver(unkept, squareRunner, fetched(false));
        Assert.assertEq(expected = Overpass.Query.survey(7i64) :: Nil, asked);
        Assert.assertEq(expected = "kept circuits/turned/overpass.json" :: Nil, disk#wrote);
        Assert.assertTrue(List.exists(String.startsWith({prefix = "turned: kept an answer of"}), said));
        match outcome {
            case Outcome.Done(lines) => Assert.assertEq(expected = "turned: reproduces the kept geometry, every point and metre of it" :: Nil, lines)
            case _ => Assert.assertTrueWithMsg(false, "the fresh answer did not reproduce the published square")
        }

    /// `--fetch --write` keeps the answer first, and then publishes what it draws.
    @Test
    def testFetchAndWriteKeepsTheAnswerThenPublishes(): Unit \ Assert =
        let specOnly = Fixture.files((Circuit.specOf(filedSquare()), squareSpec()) :: Nil);
        let (outcome, disk, _, _) = fetchedOver(specOnly, squareRunner, fetched(true));
        Assert.assertEq(expected = "kept circuits/turned/overpass.json" :: "published geometry/turned.geojson" :: Nil, disk#wrote);
        Assert.assertEq(expected = Map.get("geometry/turned.geojson", squarePublished()), Map.get("geometry/turned.geojson", disk#files));
        match outcome {
            case Outcome.Done(_) => ()
            case _ => Assert.assertTrueWithMsg(false, "--fetch --write did not lay the square down")
        }

    /// An answer that surveys nothing is evidence nobody can re-run, and is not kept.
    @Test
    def testAFetchedAnswerThatSurveysNothingIsNotKept(): Unit \ Assert =
        let (outcome, disk, _, _) = fetchedOver(squareKept(), _ -> Ok(answer(Nil)), fetched(true));
        Assert.assertEq(expected = Nil, disk#wrote);
        match outcome {
            case Outcome.Failed(problem) => Assert.assertTrue(String.contains({substr = "the answer surveys nothing"}, problem))
            case _ => Assert.assertTrueWithMsg(false, "an answer of nothing was kept")
        }

    @Test
    def testARunnerThatAnswersNothingKeepsNothing(): Unit \ Assert =
        let (outcome, disk, _, _) = fetchedOver(squareKept(), _ -> Err("every Overpass runner failed"), fetched(true));
        Assert.assertEq(expected = Nil, disk#wrote);
        match outcome {
            case Outcome.Failed(problem) => Assert.assertTrue(String.contains({substr = "every Overpass runner failed"}, problem))
            case _ => Assert.assertTrueWithMsg(false, "a run no runner answered did not fail")
        }

    // ------------------------------------------------- the word, said to a program

    def inJson(request: Survey.Request): Survey.Request = { json = true | request }

    /// Under `--json` the fence's answer is one document on stdout, carrying the sentence
    /// it would have printed: the prose and the data are one answer.
    @Test
    def testJsonSaysTheFenceReproducedBesideItsSentence(): Unit \ Assert =
        let (outcome, disk) = Fixture.onDisk(squarePublished(), () -> Survey.reproduces(inJson(asked(false))));
        Assert.assertEq(expected = Nil, disk#wrote);
        match Fixture.document(outcome) {
            case Some((true, doc)) =>
                Assert.assertEq(expected = Some("reproduces"), Fixture.textAt("came_to" :: Nil, doc));
                Assert.assertEq(expected = Some("turned"), Fixture.textAt("word" :: Nil, doc));
                Assert.assertEq(expected = Some("turned: reproduces the kept geometry, every point and metre of it"), Fixture.textAt("said" :: "0" :: Nil, doc))
            case _ => Assert.assertTrueWithMsg(false, "the fence's answer was not one document on stdout")
        }

    /// Bytes that moved are still the verdict, on stdout at 1, and the document names the
    /// line they part at with each side of it whole.
    @Test
    def testJsonSaysWhereThePublishedBytesParted(): Unit \ Assert =
        let moved = Map.adjust(text -> String.replace({src = "\"clockwise\""}, {dst = "\"counter_clockwise\""}, text), "geometry/turned.geojson", squarePublished());
        let (outcome, _) = Fixture.onDisk(moved, () -> Survey.reproduces(inJson(asked(false))));
        match outcome {
            case Outcome.Verdict(_) => ()
            case _ => Assert.assertTrueWithMsg(false, "bytes that moved were no verdict")
        };
        match Fixture.document(outcome) {
            case Some((true, doc)) =>
                Assert.assertEq(expected = Some("moved"), Fixture.textAt("came_to" :: Nil, doc));
                Assert.assertTrue(Option.nonEmpty(Fixture.numberAt("parted" :: "line" :: Nil, doc)));
                Assert.assertTrue(Fixture.textAt("parted" :: "in_the_file" :: Nil, doc) |> Option.exists(String.contains({substr = "counter_clockwise"})));
                Assert.assertTrue(Fixture.textAt("parted" :: "from_the_answer" :: Nil, doc) |> Option.exists(line -> not String.contains({substr = "counter_clockwise"}, line)))
            case _ => Assert.assertTrueWithMsg(false, "a verdict was not one document on stdout")
        }

    /// A refusal goes to stderr at 1 as a document whose `refusal` carries what the
    /// survey found — here the way the relation names and the answer lacks — beside the
    /// sentence a person would have read.
    @Test
    def testJsonCarriesWhatARefusalFound(): Unit \ Assert =
        let wayless = Map.insert(Circuit.keptAnswer(filedSquare()), answer(relation(7, members()) :: List.append(places(), pitWays())), squarePublished());
        let (outcome, disk) = Fixture.onDisk(wayless, () -> Survey.reproduces(inJson(asked(false))));
        Assert.assertEq(expected = Nil, disk#wrote);
        match Fixture.document(outcome) {
            case Some((false, doc)) =>
                Assert.assertEq(expected = Some("stopped"), Fixture.textAt("came_to" :: Nil, doc));
                Assert.assertEq(expected = Some("missing_way"), Fixture.textAt("refusal" :: "kind" :: Nil, doc));
                Assert.assertEq(expected = Some("7"), Fixture.numberAt("refusal" :: "relation" :: Nil, doc));
                Assert.assertTrue(Option.nonEmpty(Fixture.numberAt("refusal" :: "way" :: Nil, doc)));
                // The sentence is the one the run says without `--json`, word for word.
                let (spoken, _) = Fixture.onDisk(wayless, () -> Survey.reproduces(asked(false)));
                match spoken {
                    case Outcome.Failed(problem) => Assert.assertEq(expected = Some(problem), Fixture.textAt("error" :: Nil, doc))
                    case _ => Assert.assertTrueWithMsg(false, "the refusal said without --json was no failure")
                }
            case _ => Assert.assertTrueWithMsg(false, "a refusal was not one document on stderr")
        }

    /// `--fetch --json` prints nothing before its document: what it kept is a field of it.
    @Test
    def testJsonFetchSaysWhatItKeptInsideTheDocument(): Unit \ Assert =
        let unkept = Map.remove(Circuit.keptAnswer(filedSquare()), squarePublished());
        let (outcome, disk, _, said) = fetchedOver(unkept, squareRunner, inJson(fetched(false)));
        Assert.assertEq(expected = "kept circuits/turned/overpass.json" :: Nil, disk#wrote);
        Assert.assertEq(expected = Nil, said);
        match Fixture.document(outcome) {
            case Some((true, doc)) =>
                Assert.assertEq(expected = Some("reproduces"), Fixture.textAt("came_to" :: Nil, doc));
                Assert.assertTrue(Option.nonEmpty(Fixture.numberAt("kept" :: "elements" :: Nil, doc)));
                Assert.assertTrue(Fixture.textAt("said" :: "0" :: Nil, doc) |> Option.exists(String.startsWith({prefix = "turned: kept an answer of"})))
            case _ => Assert.assertTrueWithMsg(false, "--fetch --json was not one document on stdout")
        }

    @Test
    def testTheSurveyReadsJson(): Unit \ Assert =
        match Survey.parse("suzuka" :: "--json" :: Nil) {
            case Ok(request) => Assert.assertTrue(request#json)
            case Err(_)      => Assert.assertTrue(false)
        };
        match Survey.parse("suzuka" :: Nil) {
            case Ok(request) => Assert.assertTrue(not request#json)
            case Err(_)      => Assert.assertTrue(false)
        }

    /// A word no config answers to is a run that never got to an answer: said on stderr
    /// at 1, naming the words that do, and asking nothing.
    @Test
    def testAWordNoConfigAnswersToIsRefusedWithTheWordsThatDo(): Unit \ Assert = {
        let disk = Map.insert(Circuit.configOfWord("turned"), "{\"survey\": \"The Square\", \"relation\": 7, \"timed_from\": \"finish\"}", squareKept());
        let ((code, written), said) = Fixture.heard(() -> Fixture.unasked(() -> Fixture.onDisk(disk, () -> Survey.exitCode("qatar" :: Nil))));
        Assert.assertEq(expected = 1, code);
        Assert.assertEq(expected = Nil, written#wrote);
        Assert.assertEq(expected = "! Error: no circuit is surveyed under 'qatar': known are turned" :: Nil, said)
    }

}
