/// The arguments of `nix run .#geometry -- probe`: which places to ask about, how far
/// round each to look, and which flags are not the probe's. `TestOverpass` and
/// `TestCandidates` drive the readings these select. The generic parser dialect —
/// a foreign flag refused rather than absorbed, the last of a repeated flag winning —
/// is read once for every word in `TestSurvey`'s parsing; what is read here is the
/// probe's own: a place kept as it was named, and a radius that means kilometres.
pub mod TestProbe {

    use Probe.{defaultRadius, parse}

    /// A place as the report is asked for one: a centre, and the box it opened.
    def centre(): List[String] = "47.9661,0.2086" :: Nil

    /// A place is kept as it was named and read as a box by the reading, not by the
    /// arguments: what `north` is wrong about is said when the box is opened. More
    /// than one place is more than one report, each asked of the same runners; a box
    /// is still one place.
    @Test
    def testEveryPlaceIsKeptAsItWasNamedAndTheProbeNeedsOne(): Unit \ Assert =
        Assert.assertTrue(Result.isErr(parse(Nil)));
        match parse("north" :: centre()) {
            case Ok(request) => Assert.assertTrue(List.get(0, request#places) == "north")
            case Err(_)      => Assert.assertTrue(false)
        };
        match parse("47.9661,0.2086,47.9925,0.2405" :: Nil) {
            case Ok(request) => Assert.assertTrue(List.length(request#places) == 1)
            case Err(_)      => Assert.assertTrue(false)
        };
        match parse("47.9661,0.2086" :: "30.13,31.42" :: Nil) {
            case Ok(request) => Assert.assertTrue(List.length(request#places) == 2)
            case Err(_)      => Assert.assertTrue(false)
        }

    /// The radius defaults, is read with `=` as the usage prints it, and the last
    /// of a repeated flag is the one the reader meant.
    @Test
    def testTheRadiusIsReadAndTheLastSpellingWins(): Unit \ Assert =
        match parse(centre()) {
            case Ok(request) =>
                Assert.assertTrue(request#radius == defaultRadius());
                Assert.assertTrue(request#places == centre())
            case Err(_) => Assert.assertTrue(false)
        };
        match parse("--radius=2.5" :: centre()) {
            case Ok(request) => Assert.assertTrue(request#radius == 2.5)
            case Err(_)      => Assert.assertTrue(false)
        };
        match parse("--radius" :: "1" :: "--radius" :: "9" :: centre()) {
            case Ok(request) => Assert.assertTrue(request#radius == 9.0)
            case Err(_)      => Assert.assertTrue(false)
        }

    /// A radius of nought widens a centre into a box that does not open, and a
    /// reader who typed one meant a distance.
    @Test
    def testTheRadiusIsADistanceAndNotNought(): Unit \ Assert =
        Assert.assertTrue(complains("is not a radius", parse("--radius" :: "0" :: centre())));
        Assert.assertTrue(complains("is not a radius", parse("--radius" :: "-3" :: centre())));
        Assert.assertTrue(complains("is not a radius", parse("--radius" :: "far" :: centre())))

    def complains(problem: String, asked: Result[Cli.Args.ArgsError, Probe.Request]): Bool =
        match asked {
            case Err(e)       => String.contains({substr = problem}, "${e}")
            case Ok(_)        => false
        }

    // ------------------------------------------------------- the asking, of fixtures

    /// A box OpenStreetMap holds no circuit in is said to hold none, after one question.
    @Test
    def testABoxHoldingNoCircuitSaysSo(): Unit \ Assert =
        let ((outcome, asked), said) = Fixture.heard(() -> Fixture.answered(_ -> Ok("{\"elements\": []}"), () -> Probe.asking({radius = 2.0, places = "30.0,-97.6" :: Nil, json = false})));
        Assert.assertEq(expected = 1, List.length(asked));
        Assert.assertTrue(List.exists(String.contains({substr = "nothing tagged as a circuit"}), said));
        match outcome {
            case Cli.Args.Outcome.Done(_) => ()
            case _ => Assert.assertTrueWithMsg(false, "a box holding nothing was a failure")
        }

    @Test
    def testAQuestionNoRunnerAnswersEndsTheRun(): Unit \ Assert =
        let ((outcome, _), _) = Fixture.heard(() -> Fixture.answered(_ -> Err("every Overpass runner failed"), () -> Probe.asking({radius = 2.0, places = "30.0,-97.6" :: "31.0,-97.6" :: Nil, json = false})));
        match outcome {
            case Cli.Args.Outcome.Failed(problem) => Assert.assertTrue(String.contains({substr = "every Overpass runner failed"}, problem))
            case _ => Assert.assertTrueWithMsg(false, "a question no runner answered did not end the run")
        }

    // ---------------------------------------------- the asking, said to a program

    /// A relation tagged as a circuit, with one unroled way 1 km long, answered to both
    /// questions the probe asks.
    def oneCircuit(question: String): Result[String, String] =
        let relation = "{\"type\": \"relation\", \"id\": 7, \"tags\": {\"type\": \"circuit\", \"name\": \"Ring\"}, \"members\": [{\"type\": \"way\", \"ref\": 70, \"role\": \"\"}]}";
        let way = "{\"type\": \"way\", \"id\": 70, \"nodes\": [1, 2], \"geometry\": [{\"lat\": 30.0, \"lon\": -97.6}, {\"lat\": 30.009, \"lon\": -97.6}]}";
        if (question == Overpass.Query.ways(7i64))
            Ok("{\"elements\": [${relation}, ${way}]}")
        else
            Ok("{\"elements\": [${relation}]}")

    /// Under `--json` the probe prints nothing as it goes: one document on stdout holds
    /// every place, each relation's tags whole and its ways measured.
    @Test
    def testJsonHoldsEveryRelationMeasured(): Unit \ Assert =
        let ((outcome, _), said) = Fixture.heard(() -> Fixture.answered(oneCircuit, () -> Probe.asking({radius = 2.0, places = "30.0,-97.6" :: Nil, json = true})));
        Assert.assertEq(expected = Nil, said);
        match Fixture.document(outcome) {
            case Some((true, doc)) =>
                Assert.assertEq(expected = Some("30.0,-97.6"), Fixture.textAt("places" :: "0" :: "place" :: Nil, doc));
                Assert.assertEq(expected = Some("7"), Fixture.numberAt("places" :: "0" :: "relations" :: "0" :: "id" :: Nil, doc));
                Assert.assertEq(expected = Some("Ring"), Fixture.textAt("places" :: "0" :: "relations" :: "0" :: "tags" :: "name" :: Nil, doc));
                Assert.assertEq(expected = Some("measured"), Fixture.textAt("places" :: "0" :: "relations" :: "0" :: "probed" :: Nil, doc));
                Assert.assertEq(expected = Some("1"), Fixture.numberAt("places" :: "0" :: "relations" :: "0" :: "measured" :: "lap" :: "ways" :: Nil, doc));
                Assert.assertTrue(Fixture.numberAt("places" :: "0" :: "relations" :: "0" :: "measured" :: "lap" :: "metres" :: Nil, doc) |> Option.exists(m -> m == "1001" or m == "1000" or m == "1002"))
            case _ => Assert.assertTrueWithMsg(false, "the probe's answer was not one document on stdout")
        }

    /// The sentences without `--json` are what the document's `said` holds.
    @Test
    def testJsonSaysWhatTheSentencesSay(): Unit \ Assert =
        let ((_, _), spoken) = Fixture.heard(() -> Fixture.answered(oneCircuit, () -> Probe.asking({radius = 2.0, places = "30.0,-97.6" :: Nil, json = false})));
        let ((outcome, _), _) = Fixture.heard(() -> Fixture.answered(oneCircuit, () -> Probe.asking({radius = 2.0, places = "30.0,-97.6" :: Nil, json = true})));
        match Fixture.document(outcome) {
            case Some((_, doc)) =>
                let held = List.filterMap(i -> Fixture.textAt("places" :: "0" :: "said" :: Int32.toString(i) :: Nil, doc), List.range(0, 10));
                Assert.assertEq(expected = List.drop(1, spoken), held)
            case None => Assert.assertTrueWithMsg(false, "no document")
        }

    /// A question no runner answers ends the run with a document on stderr.
    @Test
    def testJsonSaysOnStderrWhyTheRunEnded(): Unit \ Assert =
        let ((outcome, _), _) = Fixture.heard(() -> Fixture.answered(_ -> Err("every Overpass runner failed"), () -> Probe.asking({radius = 2.0, places = "30.0,-97.6" :: Nil, json = true})));
        match Fixture.document(outcome) {
            case Some((false, doc)) => Assert.assertTrue(Fixture.textAt("error" :: Nil, doc) |> Option.exists(String.contains({substr = "every Overpass runner failed"})))
            case _ => Assert.assertTrueWithMsg(false, "the failure was not one document on stderr")
        }

}
