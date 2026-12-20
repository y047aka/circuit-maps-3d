/// The surroundings, as far as they are read without asking: the box round a lap, which
/// kind each way is drawn as, the degrees it is drawn through, the order areas are drawn
/// in, and the file a consumer reads — written, and read back with what the profile
/// refuses. The asking is one call and a network, and is met by a run; what is met here
/// is everything it lays.
pub mod TestSurroundings {

    use Geodesy.Place
    use Surroundings.Lay.Drawn

    /// A fixture spelled with single quotes, as `Overpass.TestAnswer`'s are.
    def json(text: String): String =
        String.replace(src = "'", dst = "\"", text)

    def tagged(pairs: List[(String, String)]): Map[String, String] =
        List.foldLeft((held, pair) -> match pair { case (k, v) => Map.insert(k, v, held) }, Map.empty(), pairs)

    def near(a: Float64, b: Float64): Bool = Float64.abs(a - b) < 0.000000001

    // ------------------------------------------------------------------ the box

    /// The box is the lap's extent widened by 500 m: north and south by the sphere's
    /// degrees, east and west by those scaled at the frame's parallel — at 60° twice as
    /// many — and rounded to the fifth decimal.
    @Test
    def testTheBoxReachesFiveHundredMetresPastTheLap(): Unit \ Assert =
        let lap = {lon = 10.0, lat = 60.0} :: {lon = 10.1, lat = 60.05} :: {lon = 10.05, lat = 60.02} :: Nil;
        match Surroundings.Lay.extentOf(lap, 60.0) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(box) =>
                // 500 m is 0.0044966 degrees of the sphere, and 0.0089932 of longitude at 60°.
                Assert.assertTrue(near(box#south, 59.99550));
                Assert.assertTrue(near(box#north, 60.05450));
                Assert.assertTrue(near(box#west, 9.99101));
                Assert.assertTrue(near(box#east, 10.10899))
        }

    @Test
    def testALapOfNoPointsHasNoBox(): Unit \ Assert =
        Assert.assertTrue(Result.isErr(Surroundings.Lay.extentOf(Nil, 45.0)))

    // ------------------------------------------------------------------ the kinds

    /// The first of building, car park, water and road a way is, is what it is drawn as.
    @Test
    def testAWayIsDrawnAsTheFirstKindItIs(): Unit \ Assert =
        let drawn = tags -> Surroundings.Lay.drawnAs(tagged(tags));
        Assert.assertTrue(drawn(("building", "yes") :: Nil) == Drawn.AsArea("building"));
        Assert.assertTrue(drawn(("building", "grandstand") :: ("amenity", "parking") :: Nil) == Drawn.AsArea("building"));
        Assert.assertTrue(drawn(("highway", "service") :: ("amenity", "parking") :: Nil) == Drawn.AsArea("parking"));
        Assert.assertTrue(drawn(("natural", "water") :: Nil) == Drawn.AsArea("water"));
        Assert.assertTrue(drawn(("natural", "wood") :: Nil) == Drawn.Dropped)

    /// A road is major or minor by its class, a slip road as its class is, and a way a
    /// car is not driven along is no road a drawing of the ground needs.
    @Test
    def testARoadIsMajorOrMinorByItsClass(): Unit \ Assert =
        let drawn = class -> Surroundings.Lay.drawnAs(tagged(("highway", class) :: Nil));
        Assert.assertTrue(drawn("motorway") == Drawn.AsLine("major"));
        Assert.assertTrue(drawn("primary_link") == Drawn.AsLine("major"));
        Assert.assertTrue(drawn("residential") == Drawn.AsLine("major"));
        Assert.assertTrue(drawn("unclassified") == Drawn.AsLine("major"));
        Assert.assertTrue(drawn("service") == Drawn.AsLine("minor"));
        Assert.assertTrue(drawn("track") == Drawn.AsLine("minor"));
        Assert.assertTrue(drawn("footway") == Drawn.Dropped);
        Assert.assertTrue(drawn("steps") == Drawn.Dropped);
        Assert.assertTrue(drawn("raceway") == Drawn.Dropped)

    // ------------------------------------------------------------------ the laying

    /// Degrees are drawn at the sixth decimal, and a point that rounds onto the one
    /// before it is said once.
    @Test
    def testAPointRoundingOntoTheLastIsSaidOnce(): Unit \ Assert =
        let line = {lon = 0.2000004, lat = 47.9} :: {lon = 0.2000001, lat = 47.9000002} :: {lon = 0.2000015, lat = 47.9} :: Nil;
        let drawn = Surroundings.Lay.pointsOf(line);
        Assert.assertTrue(List.length(drawn) == 2);
        Assert.assertTrue(near(List.get(1, drawn)#lon, 0.200002))

    /// An answer laid: the ways it draws by kind, a way of one point dropped, a way of
    /// no kind dropped, and the areas widest first whatever order the answer gave them.
    @Test
    def testAnAnswerIsLaidByKindAndTheWidestAreaFirst(): Unit \ Assert =
        let text = json(
            "{'osm3s': {'timestamp_osm_base': '2026-12-20T14:00:00Z'}, 'elements': ["
                + " {'type': 'way', 'id': 1, 'tags': {'building': 'yes'},"
                + "  'geometry': [ {'lat': 47.0, 'lon': 0.0}, {'lat': 47.0, 'lon': 0.001}, {'lat': 47.001, 'lon': 0.001}, {'lat': 47.0, 'lon': 0.0} ]},"
                + " {'type': 'way', 'id': 2, 'tags': {'amenity': 'parking'},"
                + "  'geometry': [ {'lat': 47.0, 'lon': 0.0}, {'lat': 47.0, 'lon': 0.01}, {'lat': 47.01, 'lon': 0.01}, {'lat': 47.0, 'lon': 0.0} ]},"
                + " {'type': 'way', 'id': 3, 'tags': {'highway': 'service'}, 'geometry': [ {'lat': 47.0, 'lon': 0.0}, {'lat': 47.1, 'lon': 0.0} ]},"
                + " {'type': 'way', 'id': 4, 'tags': {'highway': 'primary'}, 'geometry': [ {'lat': 47.0, 'lon': 0.0} ]},"
                + " {'type': 'way', 'id': 5, 'tags': {'highway': 'footway'}, 'geometry': [ {'lat': 47.0, 'lon': 0.0}, {'lat': 47.1, 'lon': 0.0} ]} ]}"
        );
        match Overpass.Answer.read(text) |> Result.flatMap(Surroundings.Lay.laid({south = 46.9, west = -0.1, north = 47.2, east = 0.1})) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(laid) =>
                Assert.assertTrue(List.map(one -> one#kind, laid#areas) == "parking" :: "building" :: Nil);
                Assert.assertTrue(List.map(one -> one#kind, laid#lines) == "minor" :: Nil);
                Assert.assertTrue(laid#surveyedAt == Some("2026-12-20T14:00:00Z"))
        }

    /// An answer asked of other ground is refused, naming a way that stands wholly
    /// outside the box, rather than published under a box it was never asked of. A way
    /// crossing the box's edge reaches into it, and is ground the box was asked for.
    @Test
    def testAnAnswerOfOtherGroundIsRefused(): Unit \ Assert =
        let box = {south = 47.0, west = 0.0, north = 47.1, east = 0.1};
        let answer = ways -> json("{'elements': [${ways}]}");
        let crossing = "{'type': 'way', 'id': 7, 'tags': {'highway': 'primary'}, 'geometry': [ {'lat': 47.05, 'lon': -0.2}, {'lat': 47.05, 'lon': 0.3} ]}";
        let elsewhere = "{'type': 'way', 'id': 8, 'tags': {'building': 'yes'}, 'geometry': [ {'lat': 48.0, 'lon': 1.0}, {'lat': 48.001, 'lon': 1.001} ]}";
        Assert.assertTrue(Result.isOk(Overpass.Answer.read(answer(crossing)) |> Result.flatMap(Surroundings.Lay.laid(box))));
        match Overpass.Answer.read(answer("${crossing}, ${elsewhere}")) |> Result.flatMap(Surroundings.Lay.laid(box)) {
            case Ok(_)        => Assert.assertTrueWithMsg(false, "an answer of other ground was laid")
            case Err(problem) => Assert.assertTrue(String.contains({substr = "way 8 stands wholly outside 47.0,0.0,47.1,0.1"}, problem))
        }

    /// Two areas as wide keep the order the answer gave them, so a run over the same
    /// answer writes the same bytes.
    @Test
    def testAreasAsWideKeepTheAnswersOrder(): Unit \ Assert =
        let square = (kind, lon) -> {kind = kind, ring = {lon = lon, lat = 1.0} :: {lon = lon + 1.0, lat = 2.0} :: Nil};
        let ordered = Surroundings.Lay.ordered(square("water", 0.0) :: square("building", 5.0) :: square("parking", 9.0) :: Nil);
        Assert.assertTrue(List.map(one -> one#kind, ordered) == "water" :: "building" :: "parking" :: Nil)

    // ------------------------------------------------------------------ the file

    def sample(): Surroundings.Lay.Surroundings = {
        extent     = {south = 47.90893, west = 0.20075, north = 47.96637, east = 0.25059},
        surveyedAt = Some("2026-12-20T14:08:18Z"),
        areas      = {kind = "parking", ring = {lon = 0.2, lat = 47.9} :: {lon = 0.21, lat = 47.91} :: Nil}
                         :: {kind = "building", ring = {lon = 0.2, lat = 47.9} :: {lon = 0.200001, lat = 47.900001} :: Nil}
                         :: Nil,
        lines      = {kind = "major", line = {lon = -0.000001, lat = 47.9} :: {lon = 0.0, lat = 47.95} :: Nil} :: Nil
    }

    /// The keys a consumer's reading asks for, the roads under `lines` and not `roads`,
    /// and the attribution the data is drawn on.
    @Test
    def testTheFileCarriesWhatAConsumerReads(): Unit \ Assert =
        let written = Surroundings.File.file(sample());
        Assert.assertTrue(String.contains({substr = "\"attribution\": \"© OpenStreetMap contributors\""}, written));
        Assert.assertTrue(String.contains({substr = "\"license\": \"ODbL\""}, written));
        Assert.assertTrue(String.contains({substr = "\"surveyedAt\": \"2026-12-20T14:08:18Z\""}, written));
        Assert.assertTrue(String.contains({substr = "\"lines\": ["}, written));
        Assert.assertTrue(not String.contains({substr = "\"roads\""}, written));
        Assert.assertTrue(String.contains({substr = "{\"kind\":\"major\",\"line\":[[-0.000001,47.9],[0,47.95]]}"}, written))

    /// A degree is spelled at the sixth decimal it was laid to, with no zero after its
    /// last digit and never an exponent.
    @Test
    def testADegreeIsSpelledWithNoExponentAndNoTrailingZero(): Unit \ Assert =
        Assert.assertTrue(Surroundings.File.degrees(136.5) == "136.5");
        Assert.assertTrue(Surroundings.File.degrees(0.000123) == "0.000123");
        Assert.assertTrue(Surroundings.File.degrees(-97.6411) == "-97.6411");
        Assert.assertTrue(Surroundings.File.degrees(0.0) == "0");
        Assert.assertTrue(Surroundings.File.degrees(-0.0000001) == "0")

    /// What is written reads back as what was laid.
    @Test
    def testTheFileReadsBackAsWhatWasLaid(): Unit \ Assert =
        match Surroundings.File.read("sample", Surroundings.File.file(sample())) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(read) =>
                Assert.assertTrue(List.length(read#areas) == 2);
                Assert.assertTrue(List.length(read#lines) == 1);
                Assert.assertTrue(read#surveyedAt == Some("2026-12-20T14:08:18Z"));
                Assert.assertTrue(Circuit.extent(read#extent) == Circuit.extent(sample()#extent))
        }

    def refusal(text: String): String =
        match Surroundings.File.read("sample", json(text)) {
            case Ok(_)        => ""
            case Err(problem) => problem
        }

    def whole(areas: String, lines: String): String =
        "{'attribution': '© OpenStreetMap contributors', 'license': 'ODbL',"
            + " 'extent': {'south': 1, 'west': 2, 'north': 3, 'east': 4},"
            + " 'areas': [${areas}], 'lines': [${lines}]}"

    /// What the profile forbids is refused, naming what: a kind no consumer knows, a way
    /// of one point, areas out of their drawing order, a file without its attribution.
    @Test
    def testTheReadingRefusesWhatTheProfileForbids(): Unit \ Assert =
        Assert.assertTrue(refusal(whole("", "")) == "");
        Assert.assertTrue(String.contains({substr = "\"wood\" is no kind"}, refusal(whole("{'kind': 'wood', 'ring': [[0,0],[1,1]]}", ""))));
        Assert.assertTrue(String.contains({substr = "fewer than two points"}, refusal(whole("", "{'kind': 'minor', 'line': [[0,0]]}"))));
        Assert.assertTrue(String.contains(
            {substr = "areas item 2 is wider"},
            refusal(whole("{'kind': 'building', 'ring': [[0,0],[1,1]]}, {'kind': 'parking', 'ring': [[0,0],[2,2]]}", ""))
        ));
        Assert.assertTrue(String.contains({substr = "carries no attribution"}, refusal("{'license': 'ODbL', 'areas': [], 'lines': []}")));
        Assert.assertTrue(String.contains({substr = "gives no lines"}, refusal(String.replace(src = "'lines'", dst = "'roads'", whole("", "")))))
}
