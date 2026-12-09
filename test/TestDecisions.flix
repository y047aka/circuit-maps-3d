/// A circuit's judgements read and refused: the shape of a `decisions.json`, the
/// figures of a config it must answer for, and the files the repository keeps held to
/// both.
pub mod TestDecisions {

    use Decisions.Status

    // ------------------------------------------------------- the decisions kept here

    /// Every circuit the repository keeps has decisions that read and answer for every
    /// figure of its config that is a reading. This reads the repository's own files —
    /// reading only — as `TestCircuit` reads its configs.
    @Test
    def testEveryKeptCircuitsDecisionsReadAndAnswerForItsConfig(): Unit \ { Assert, IO } =
        match Store.runReadingWithIO(() -> Circuit.circuits() |> Result.flatMap(Result.traverse(Decisions.judged))) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(judged)   => Assert.assertTrue(List.forAll(decisions -> not List.isEmpty(decisions), judged))
        }

    // ------------------------------------------------------------- a file, read

    def settled(): String =
        "{\"id\": \"timing-line-place\", \"about\": \"timing_line\", \"status\": \"settled\", \"judgement\": \"read off the map\", \"rests_on\": [\"the map\"]"

    def file(items: List[String]): String =
        "{\"decisions\": [${String.intercalate(", ", items)}]}"

    @Test
    def testADecisionReadsWithEveryFieldItGives(): Unit \ Assert =
        let text = file("{\"id\": \"sector-3-end\", \"about\": \"spec\", \"status\": \"open\", \"judgement\": \"the printed lengths\", \"rests_on\": [\"the guide\"], \"checked_against\": [\"the drawing\"], \"residuals_m\": [111, -0.5], \"good_to_m\": 20, \"independent_of_openstreetmap\": true, \"would_settle_it\": \"sector times\"}" :: Nil);
        match Decisions.decisionsOf(text) {
            case Ok(d :: Nil) =>
                Assert.assertEq(expected = ("sector-3-end", "spec", "Open", "the printed lengths"), (d#id, d#about, "${d#status}", d#judgement));
                Assert.assertEq(expected = ("the guide" :: Nil, "the drawing" :: Nil, 111.0 :: -0.5 :: Nil), (d#restsOn, d#checkedAgainst, d#residuals));
                Assert.assertEq(expected = (Some(20.0), Some(true), Some("sector times")), (d#goodTo, d#independent, d#wouldSettleIt))
            case other => Assert.assertTrueWithMsg(false, "read as ${Result.map(List.length, other)}")
        }

    @Test
    def testLeftOutFieldsReadAsNothingGiven(): Unit \ Assert =
        match Decisions.decisionsOf(file("${settled()}}" :: Nil)) {
            case Ok(d :: Nil) =>
                Assert.assertEq(expected = (Nil, Nil, None, None, None), (d#checkedAgainst, d#residuals, d#goodTo, d#independent, d#wouldSettleIt));
                Assert.assertTrue(d#status == Status.Settled)
            case _ => Assert.assertTrue(false)
        }

    /// What a decisions file is refused for, by the words it is refused with.
    def refusedWith(text: String): String =
        match Decisions.decisionsOf(text) {
            case Err(problem) => problem
            case Ok(_)        => "read"
        }

    def says(fragment: String, text: String): Unit \ Assert =
        let problem = refusedWith(text);
        Assert.assertTrueWithMsg(String.contains(substr = fragment, problem), problem)

    @Test
    def testAFileThatIsNoListOfDecisionsIsRefused(): Unit \ Assert =
        says("no JSON", "{");
        says("no JSON object", "[]");
        says("nothing else", "{\"decisions\": [], \"notes\": 1}");
        says("nothing else", "{\"decisions\": {}}")

    @Test
    def testAKeyADecisionDoesNotTakeIsRefused(): Unit \ Assert =
        says("residuals, which it does not take", file("${settled()}, \"residuals\": [1]}" :: Nil))

    @Test
    def testAnIdGivenTwiceIsRefused(): Unit \ Assert =
        says("timing-line-place more than once", file("${settled()}}" :: "${settled()}}" :: Nil))

    @Test
    def testAnIdNotSpelledAsWordsIsRefused(): Unit \ Assert =
        says("is not lower-case words", file("{\"id\": \"Timing_Line\"}" :: Nil));
        Assert.assertTrue(Decisions.isId("sector-3-end"));
        Assert.assertFalse(Decisions.isId("sector--3"));
        Assert.assertFalse(Decisions.isId("-end"))

    @Test
    def testAStatusNeitherSettledNorOpenIsRefused(): Unit \ Assert =
        says("has status done", file("{\"id\": \"a\", \"about\": \"box\", \"status\": \"done\"}" :: Nil))

    @Test
    def testADecisionAboutNoKeyOfTheConfigIsRefused(): Unit \ Assert =
        says("is about lap, which is no key", file("{\"id\": \"a\", \"about\": \"lap\", \"status\": \"settled\"}" :: Nil))

    @Test
    def testADecisionRestingOnNothingIsRefused(): Unit \ Assert =
        says("rests on nothing", file("{\"id\": \"a\", \"about\": \"box\", \"status\": \"settled\", \"judgement\": \"j\"}" :: Nil));
        says("gives no judgement", file("{\"id\": \"a\", \"about\": \"box\", \"status\": \"settled\", \"judgement\": \"\", \"rests_on\": [\"x\"]}" :: Nil))

    @Test
    def testAnOpenQuestionNamesWhatWouldSettleIt(): Unit \ Assert =
        says("is open and says nothing would settle it", file("{\"id\": \"a\", \"about\": \"spec\", \"status\": \"open\", \"judgement\": \"j\", \"rests_on\": [\"x\"]}" :: Nil));
        says("is settled and still says", file("${settled()}, \"would_settle_it\": \"more\"}" :: Nil))

    @Test
    def testAFigureOfTheWrongKindIsRefused(): Unit \ Assert =
        says("residuals_m is not a list of numbers", file("${settled()}, \"residuals_m\": 3}" :: Nil));
        says("good_to_m is not a number", file("${settled()}, \"good_to_m\": \"20\"}" :: Nil));
        says("independent_of_openstreetmap is not true or false", file("${settled()}, \"independent_of_openstreetmap\": 1}" :: Nil));
        says("rests_on holds something not text", file("{\"id\": \"a\", \"about\": \"box\", \"status\": \"settled\", \"judgement\": \"j\", \"rests_on\": [1]}" :: Nil))

    // ------------------------------------------------- what a config's figures want

    @Test
    def testARelationWantsItsTimedFromAndLineAnswered(): Unit \ Assert =
        match Fixture.circuit("cota") {
            case Some(cota) => Assert.assertEq(expected = "timed_from" :: "timing_line" :: Nil, Decisions.wanted(cota))
            case None       => Assert.assertTrue(false)
        }

    @Test
    def testAFigureNoDecisionIsAboutIsRefused(): Unit \ Assert =
        match (Fixture.circuit("cota"), Decisions.decisionsOf(file("${settled()}}" :: Nil))) {
            case (Some(cota), Ok(decisions)) =>
                match Decisions.answered(cota, decisions) {
                    case Err(problem) => Assert.assertTrueWithMsg(String.contains(substr = "no decision is about timed_from", problem), problem)
                    case Ok(_)        => Assert.assertTrue(false)
                }
            case _ => Assert.assertTrue(false)
        }

    @Test
    def testAnOpenQuestionIsSaidWithWhatWouldSettleIt(): Unit \ Assert =
        match Decisions.decisionsOf(file("${settled()}}" :: "{\"id\": \"s3\", \"about\": \"spec\", \"status\": \"open\", \"judgement\": \"j\", \"rests_on\": [\"x\"], \"would_settle_it\": \"race data\"}" :: Nil)) {
            case Ok(decisions) => Assert.assertEq(expected = "suzuka: open: s3 (spec) — race data" :: Nil, Decisions.openLines("suzuka", decisions))
            case Err(problem)  => Assert.assertTrueWithMsg(false, problem)
        }

    @Test
    def testAMissingDecisionsFileFailsTheReading(): Unit \ Assert =
        match Fixture.circuit("cota") {
            case Some(cota) =>
                let (judged, _) = Fixture.onDisk(Fixture.files(Nil), () -> Decisions.judged(cota));
                Assert.assertTrue(Result.isErr(judged))
            case None => Assert.assertTrue(false)
        }

}
