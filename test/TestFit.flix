/// The drawing laid over the survey by least squares: the placement recovered from
/// matched places, the zero read from drawn lines against their printed distances, a
/// reading that misses refused, and the points file and spec read.
///
/// The drawings here are made from the lap itself: a place round the lap carried back
/// through a known placement into pixels, so the fit has a right answer to come back to.
pub mod TestFit {

    use Cli.Args.Outcome
    use Fit.Pixel
    use Fit.Placement
    use Geodesy.Place
    use Geodesy.Point

    // ---------------------------------------------------------------- a drawn lap

    /// A rectangle of a lap near Fuji's latitude: 600 m east and 300 m south of its
    /// corner, walked clockwise from the corner and closed, 1,800 m round.
    def corners(): List[Place] =
        let north = 35.37;
        let west = 138.92;
        let dLat = 300.0 / (Geodesy.radians() * Geodesy.earthMetres());
        let dLon = 600.0 / (Geodesy.radians() * Geodesy.earthMetres() * Geodesy.cos(north - (dLat / 2.0)));
        {lat = north, lon = west} :: {lat = north, lon = west + dLon} :: {lat = north - dLat, lon = west + dLon}
            :: {lat = north - dLat, lon = west} :: {lat = north, lon = west} :: Nil

    def parallel(): Float64 =
        Option.getWithDefault(0.0, Geodesy.parallelOf(corners()))

    def lapMetres(): List[Float64] =
        Geodesy.cumulative(List.map(Geodesy.projectOn(parallel()), corners()))

    def lap(): List[Apart.Metred] =
        match Apart.line(List.map(Geodesy.projectOn(parallel()), corners()), lapMetres()) {
            case Ok(line) => line
            case Err(_)   => Nil
        }

    /// The drawing's placement: half a metre a pixel, turned 30° — the map drawn
    /// turned, as the series' maps are, to fit its page.
    def drawnBy(): Placement =
        let scale = 0.5;
        {a = scale * Geodesy.cos(30.0), b = scale * Geodesy.cos(60.0), east0 = 12345678.0, south0 = -3900000.0}

    /// A place on the plane carried back into the drawing's pixels.
    def pixelOf(placement: Placement, point: Point): Pixel =
        let ex = point#x - placement#east0;
        let sy = point#y - placement#south0;
        let n = (placement#a * placement#a) + (placement#b * placement#b);
        {x = ((placement#a * ex) + (placement#b * sy)) / n, y = ((placement#a * sy) - (placement#b * ex)) / n}

    /// The pixel a drawing puts a place `metres` round the lap at: a place behind the
    /// zero is most of a lap on.
    def drawnAt(metres: Float64): Pixel =
        pixelOf(drawnBy(), Apart.interpolate(lap(), if (metres < 0.0) metres + 1800.0 else metres))

    def matched(): List[Fit.Matched] =
        corners() |> List.take(4) |> List.zip(List.range(0, 4)) |> List.map(match (n, place) ->
            {what = "corner ${n}", pixel = pixelOf(drawnBy(), Geodesy.projectOn(parallel(), place)), ground = place})

    def printed(): Map[String, Float64] =
        Map#{"finish" => 0.0, "pitOut" => 500.0, "intermediate1" => 1100.0}

    /// The drawing of a map whose finish line stands `zero` metres round the published
    /// lap, each line at its printed distance from it, and `pitOut` drawn `slip` metres
    /// further on than it should be.
    def points(zero: Float64, slip: Float64): Fit.Points = {
        drawing = "a test drawing",
        matched = matched(),
        lines =
            {name = "finish", pixel = drawnAt(zero)}
            :: {name = "pitOut", pixel = drawnAt(zero + 500.0 + slip)}
            :: {name = "intermediate1", pixel = drawnAt(zero + 1100.0)}
            :: Nil
    }

    def near(expected: Float64, actual: Float64): Bool =
        Float64.abs(expected - actual) < 0.01

    // ---------------------------------------------------------------- the placement

    @Test
    def testThePlacementComesBackFromThePlacesItCarried(): Unit \ Assert =
        match Fit.placementOf(List.map(m -> (m#pixel, Geodesy.projectOn(parallel(), m#ground)), matched())) {
            case Ok(placement) =>
                Assert.assertTrue(near(0.5, Fit.metresPerPixel(placement)));
                Assert.assertTrue(near(30.0, Fit.turnedBy(placement)))
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
        }

    @Test
    def testPlacesAtOnePixelPlaceNothing(): Unit \ Assert =
        let one = {x = 3.0, y = 4.0};
        Assert.assertTrue(Result.isErr(Fit.placementOf((one, {x = 0.0, y = 0.0}) :: (one, {x = 10.0, y = 0.0}) :: Nil)))

    // ---------------------------------------------------------------------- the fit

    @Test
    def testTheZeroIsFoundWhereTheDrawingPutsIt(): Unit \ Assert =
        match Fit.fitOf(points(12.0, 0.0), printed(), corners(), lapMetres()) {
            case Ok(fitted) =>
                Assert.assertTrue(near(1800.0, fitted#lap));
                Assert.assertTrueWithMsg(near(12.0, fitted#zero), "zero at ${fitted#zero}");
                Assert.assertTrue(List.forAll(r -> near(0.0, r#residual) and near(0.0, r#offLap), fitted#read));
                Assert.assertTrue(List.forAll(m -> near(0.0, m#metres), fitted#missed));
                let at = Geodesy.projectOn(parallel(), fitted#zeroAt);
                Assert.assertTrueWithMsg(near(12.0, at#x - Geodesy.projectOn(parallel(), {lat = 35.37, lon = 138.92})#x), "the zero's place")
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
        }

    /// A finish line drawn just before the published zero is read as a little back
    /// round the lap, not most of a lap on.
    @Test
    def testAZeroBeforeThePublishedOneReadsAsBehindIt(): Unit \ Assert =
        match Fit.fitOf(points(-20.0, 0.0), printed(), corners(), lapMetres()) {
            case Ok(fitted) => Assert.assertTrueWithMsg(near(-20.0, fitted#zero), "zero at ${fitted#zero}")
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
        }

    @Test
    def testALineDrawnOutOfPlaceShowsInEveryResidual(): Unit \ Assert =
        match Fit.fitOf(points(0.0, 30.0), printed(), corners(), lapMetres()) {
            case Ok(fitted) =>
                // The mean takes a third of the slip; the line that slipped keeps the rest.
                Assert.assertTrueWithMsg(near(10.0, fitted#zero), "zero at ${fitted#zero}");
                let residuals = List.map(r -> (r#name, Float64.round(r#residual)), fitted#read);
                Assert.assertEq(expected = ("finish", -10.0) :: ("pitOut", 20.0) :: ("intermediate1", -10.0) :: Nil, residuals);
                Assert.assertEq(expected = ("pitOut's residual", 20.0), (fst(Fit.worstOf(fitted)), Float64.round(snd(Fit.worstOf(fitted)))))
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
        }

    @Test
    def testAReadingMissingByMoreThanAllowedIsRefused(): Unit \ Assert =
        match Fit.fitOf(points(0.0, 45.0), printed(), corners(), lapMetres()) {
            case Ok(fitted) =>
                let said = Fit.spoken("test", points(0.0, 45.0), fitted, 25.0);
                Assert.assertTrueWithMsg(String.startsWith({prefix = "refused: pitOut's residual misses by 30.0 m"}, Option.getWithDefault("", List.last(said))), "${List.last(said)}")
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
        }

    @Test
    def testALineTheSpecPrintsNoDistanceForIsRefused(): Unit \ Assert =
        let unknown = {drawing = "d", matched = matched(), lines = {name = "speedTrap", pixel = drawnAt(0.0)} :: {name = "finish", pixel = drawnAt(0.0)} :: Nil};
        match Fit.fitOf(unknown, printed(), corners(), lapMetres()) {
            case Err(problem) => Assert.assertTrueWithMsg(String.contains(substr = "prints no distance for speedTrap", problem), problem)
            case Ok(_)        => Assert.assertTrue(false)
        }

    @Test
    def testADistanceRoundTheLapIsTakenTheShorterWay(): Unit \ Assert =
        Assert.assertEq(expected = -20.0, Fit.wrapped(1800.0, 1780.0));
        Assert.assertEq(expected = 20.0, Fit.wrapped(1800.0, -1780.0));
        Assert.assertEq(expected = 300.0, Fit.wrapped(1800.0, 300.0))

    // ------------------------------------------------------------ the files, read

    def says(fragment: String, text: String): Unit \ Assert =
        match Fit.pointsOf(text) {
            case Err(problem) => Assert.assertTrueWithMsg(String.contains(substr = fragment, problem), problem)
            case Ok(_)        => Assert.assertTrueWithMsg(false, "read: ${text}")
        }

    def place(what: String): String = "{\"what\": \"${what}\", \"x\": 1, \"y\": 2, \"lat\": 35.3, \"lon\": 138.9}"

    def line(name: String): String = "{\"name\": \"${name}\", \"x\": 1, \"y\": 2}"

    @Test
    def testPointsFilesAreRefusedForWhatTheyLack(): Unit \ Assert =
        says("no JSON", "{");
        says("which they do not take", "{\"drawing\": \"d\", \"matched\": [], \"lines\": [], \"image\": \"map.png\"}");
        says("say no drawing", "{\"matched\": [], \"lines\": []}");
        says("match 1 place(s)", "{\"drawing\": \"d\", \"matched\": [${place("a")}], \"lines\": [${line("finish")}, ${line("pitIn")}]}");
        says("draw 1 line(s)", "{\"drawing\": \"d\", \"matched\": [${place("a")}, ${place("b")}], \"lines\": [${line("finish")}]}");
        says("draw finish more than once", "{\"drawing\": \"d\", \"matched\": [${place("a")}, ${place("b")}], \"lines\": [${line("finish")}, ${line("finish")}]}");
        says("gives no lon", "{\"drawing\": \"d\", \"matched\": [{\"what\": \"a\", \"x\": 1, \"y\": 2, \"lat\": 35.3}], \"lines\": []}")

    @Test
    def testAPointsFileReads(): Unit \ Assert =
        match Fit.pointsOf("{\"drawing\": \"d\", \"matched\": [${place("a")}, ${place("b")}], \"lines\": [${line("finish")}, ${line("pitIn")}]}") {
            case Ok(points) => Assert.assertEq(expected = ("d", 2, "finish" :: "pitIn" :: Nil), (points#drawing, List.length(points#matched), List.map(l -> l#name, points#lines)))
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
        }

    @Test
    def testTheSpecPrintsTheFinishAtNoughtAndEveryLineAtItsMetres(): Unit \ Assert =
        match Fit.printedOf("{\"lines\": {\"start\": {\"metres\": 309, \"printed\": \"x\"}, \"pitIn\": {\"metres\": 5707}}}") {
            case Ok(found) => Assert.assertEq(expected = ("finish", 0.0) :: ("pitIn", 5707.0) :: ("start", 309.0) :: Nil, Map.toList(found))
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
        }

    // --------------------------------------------------------- the word, over a disk

    /// The square of the survey's tests, published, with points drawn off its own lap
    /// and kept where the word reads them: its finish line drawn `zero` metres round the
    /// published lap, its start line 100 m after.
    def squareDisk(zero: Float64): Map[String, String] =
        let published = TestSurvey.squarePublished();
        let geometry = Option.getWithDefault("", Map.get("geometry/turned.geojson", published));
        let outline = Geometry.outline("turned", geometry);
        let coords = Result.getWithDefault(Nil, Result.map(o -> o#coords, outline));
        let lapMetresOf = Result.getWithDefault(Nil, Result.map(o -> o#metres, outline));
        let onParallel = Option.getWithDefault(0.0, Geodesy.parallelOf(coords));
        let line = Result.getWithDefault(Nil, Apart.line(List.map(Geodesy.projectOn(onParallel), coords), lapMetresOf));
        let at = metres -> pixelOf(drawnBy(), Apart.interpolate(line, metres));
        let ground = metres -> Fit.unprojected(onParallel, Apart.interpolate(line, metres));
        let placeJson = metres -> {
            let pixel = at(metres);
            let place = ground(metres);
            "{\"what\": \"${metres} m\", \"x\": ${pixel#x}, \"y\": ${pixel#y}, \"lat\": ${place#lat}, \"lon\": ${place#lon}}"
        };
        let lineJson = (name, metres) -> {
            let pixel = at(metres);
            "{\"name\": \"${name}\", \"x\": ${pixel#x}, \"y\": ${pixel#y}}"
        };
        let fit = "{\"drawing\": \"the square drawn\", \"matched\": [${placeJson(500.0)}, ${placeJson(1500.0)}, ${placeJson(3000.0)}], \"lines\": [${lineJson("finish", zero)}, ${lineJson("start", zero + 100.0)}]}";
        let spec = "{\"season\": 2026, \"lengths\": {\"centerline\": {\"metres\": 4150}}, \"lines\": {\"start\": {\"metres\": 100}}}";
        published
            |> Map.insert(Circuit.configOfWord("turned"), "{\"survey\": \"The Square\", \"relation\": 7, \"timed_from\": \"finish\"}")
            |> Map.insert(Circuit.fitOfWord("turned"), fit)
            |> Map.insert(Circuit.specOf(TestSurvey.filedSquare()), spec)

    @Test
    def testTheWordFitsTheKeptPointsToThePublishedLap(): Unit \ Assert =
        let (outcome, written) = Fixture.onDisk(squareDisk(0.0), () -> Fit.asking({word = "turned", points = None, within = 25.0, json = false}));
        Assert.assertEq(expected = Nil, written#wrote);
        match outcome {
            case Outcome.Done(said) =>
                Assert.assertTrueWithMsg(List.exists(String.startsWith({prefix = "the zero stands 0.0 m round the 4150.0 m lap"}), said), "${said}");
                Assert.assertTrueWithMsg(String.startsWith({prefix = "good to 0.0 m"}, Option.getWithDefault("", List.last(said))), "${said}")
            case _ => Assert.assertTrueWithMsg(false, "the fit did not answer")
        }

    /// The fence passes a kept fit that agrees with the published zero and fails one
    /// that puts the finish line elsewhere; a circuit keeping no points is passed
    /// unsaid.
    @Test
    def testTheFenceHoldsAKeptFitToThePublishedZero(): Unit \ Assert =
        let square = TestSurvey.filedSquare();
        let (agrees, _) = Fixture.onDisk(squareDisk(0.0), () -> Fit.held(square));
        Assert.assertEq(expected = Ok(Some("turned: the kept fit puts the zero 0.0 m from the published zero, good to 0.0 m")), agrees);
        let (away, _) = Fixture.onDisk(squareDisk(40.0), () -> Fit.held(square));
        Assert.assertEq(expected = Err("turned: the kept fit puts the zero 40.0 m from the published zero, more than the 25 m allowed"), away);
        let (unkept, _) = Fixture.onDisk(Map.remove(Circuit.fitOfWord("turned"), squareDisk(0.0)), () -> Fit.held(square));
        Assert.assertEq(expected = Ok(None), unkept)

    @Test
    def testTheWordWithoutKeptPointsFailsNamingTheFile(): Unit \ Assert =
        let disk = Map.insert(Circuit.configOfWord("turned"), "{\"survey\": \"The Square\", \"relation\": 7, \"timed_from\": \"finish\"}", TestSurvey.squarePublished());
        let (outcome, _) = Fixture.onDisk(disk, () -> Fit.asking({word = "turned", points = None, within = 25.0, json = false}));
        match outcome {
            case Outcome.Failed(problem) => Assert.assertTrueWithMsg(String.contains(substr = "circuits/turned/fit.json", problem), problem)
            case _                       => Assert.assertTrue(false)
        }

}
