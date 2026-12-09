/// The layout of this repository's own files, held to one spelling, and a circuit's
/// config read. The pipeline writes into three directories and lists two of them looking
/// for what no config names, so the directories and the names inside them are stated
/// once, in `Circuit.flix`; this is where a config is read and refused, where the configs
/// the repository keeps are held to reading, and how a circuit's spec is read.
///
/// What is not tested here is the bytes a path leads to: that is the byte fence's, which
/// reads the real files.
pub mod TestCircuit {

    use Store.Reading

    // ------------------------------------------------------- the configs kept here

    /// Every config the repository keeps reads, under the word its directory is named
    /// by, with its geometry served under that word; and the copies the tests lay their
    /// fixtures under are the configs as kept. This reads the repository's own files —
    /// reading only — since a config is data, and data a test cannot see is a circuit
    /// only the fence would refuse.
    @Test
    def testEveryKeptConfigReads(): Unit \ { Assert, IO } =
        match Store.runReadingWithIO(() -> Circuit.circuits()) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(circuits) =>
                Assert.assertTrue(not List.isEmpty(circuits));
                foreach (circuit <- circuits) {
                    Assert.assertEq(expected = "${Circuit.servedDir()}/${circuit#word}${Geometry.extension()}", circuit#file);
                    Assert.assertTrue(Circuit.isWord(circuit#word))
                };
                foreach (word <- "cota" :: "le_mans" :: Nil)
                    Assert.assertTrueWithMsg(
                        Option.map(shape, Fixture.circuit(word)) == Option.map(shape, List.find(c -> c#word == word, circuits)),
                        "${word}: the tests' copy of its config is not the config kept"
                    )
        }

    /// A circuit as values a comparison can hold: every field it is configured with.
    def shape(c: Circuit.Circuit): (String, String, Option[Int64], Option[(Float64, Float64, Float64, Float64)], Option[List[Int64]], Option[List[Int64]], Option[List[(Float64, Float64)]], String, Option[(Float64, Float64, Option[Float64])], Option[String], String) =
        (
            c#word, c#survey, c#relation,
            Option.map(b -> (b#south, b#west, b#north, b#east), c#box),
            c#pit, c#bypassed,
            Option.map(List.map(p -> (p#lat, p#lon)), c#decks),
            c#timedFrom,
            Option.map(l -> (l#place#lat, l#place#lon, l#within), c#timingLine),
            Option.map(Elevation.nameOf, c#elevation),
            c#file
        )

    /// The warning that calls out a directory no circuit answers to looks for
    /// `keptNames` in a directory and prints paths under `inputDir`; the evidence
    /// itself is written by `keptAnswer`. That path is made from that name here, so a
    /// name authored a second time — beside the writer of the file, say — is the
    /// directory the warning stops calling out.
    @Test
    def testTheWarningLooksForTheFilesTheBuildersWrite(): Unit \ Assert =
        foreach (circuit <- Option.toList(Fixture.circuit("cota"))) {
            Assert.assertTrue(List.memberOf(Circuit.lastPart(Circuit.keptAnswer(circuit)), Circuit.keptNames()));
            Assert.assertTrue(Circuit.keptAnswer(circuit) == Circuit.keptAnswerOf(circuit#word));
            Assert.assertTrue(Circuit.specOf(circuit) == "${Circuit.inputDir()}/cota/${Circuit.specName()}");
            Assert.assertTrue(Circuit.configOfWord(circuit#word) == "${Circuit.inputDir()}/cota/${Circuit.configName()}");
            Assert.assertTrue(List.memberOf(Circuit.configName(), Circuit.keptNames()));
            Assert.assertTrue(List.memberOf(Circuit.decisionsName(), Circuit.keptNames()))
        }

    /// Kept evidence and served bytes stand apart: no kept name is a served file's.
    @Test
    def testKeptEvidenceIsNamedApartFromWhatIsServed(): Unit \ Assert =
        Assert.assertTrue(List.forAll(name -> not String.endsWith({suffix = Geometry.extension()}, name), Circuit.keptNames()))

    // ------------------------------------------------------------- a config, read

    def config(fields: String): Result[String, Circuit.Circuit] =
        Circuit.configOf("ring", "{\"survey\": \"The Ring\", ${fields}}")

    def refusedWith(phrase: String, read: Result[String, a]): Bool =
        match read {
            case Err(problem) => String.contains({substr = phrase}, problem)
            case Ok(_)        => false
        }

    @Test
    def testAConfigIsReadUnderItsDirectorysWord(): Unit \ Assert =
        match config("\"relation\": 7, \"timed_from\": \"finish\", \"elevation\": \"gsi-dem\", \"timing_line\": {\"lat\": 30.5, \"lon\": -97.25}") {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(ring) =>
                Assert.assertEq(expected = "ring", ring#word);
                Assert.assertEq(expected = "geometry/ring.geojson", ring#file);
                Assert.assertEq(expected = Some(7i64), ring#relation);
                Assert.assertEq(expected = "finish", ring#timedFrom);
                Assert.assertEq(expected = Some("gsi-dem"), Option.map(Elevation.nameOf, ring#elevation));
                Assert.assertEq(expected = Some((30.5, -97.25, None)), Option.map(l -> (l#place#lat, l#place#lon, l#within), ring#timingLine))
        }

    /// Exactly one grounding, and what each grounding takes: a reader dispatching on one
    /// of a pair would resolve a config authoring both, or neither, its own way.
    @Test
    def testAConfigIsGroundedOnceAndTakesWhatItsGroundingTakes(): Unit \ Assert = {
        let box = "\"box\": {\"south\": 1, \"west\": 2, \"north\": 3, \"east\": 4}";
        let line = "\"timing_line\": {\"lat\": 2, \"lon\": 3}";
        Assert.assertTrue(refusedWith("a relation and a box", config("\"relation\": 7, ${box}, ${line}")));
        Assert.assertTrue(refusedWith("neither a relation nor a box", config(line)));
        Assert.assertTrue(refusedWith("a box and no timing_line", config(box)));
        Assert.assertTrue(refusedWith("no timed_from and no timing_line", config("\"relation\": 7")));
        Assert.assertTrue(refusedWith("a pit beside a relation", config("\"relation\": 7, \"timed_from\": \"finish\", \"pit\": [1]")));
        Assert.assertTrue(refusedWith("beside a box", config("${box}, ${line}, \"bypassed\": [1]")));
        Assert.assertTrue(Result.isOk(config("${box}, ${line}, \"pit\": [1]")))
    }

    /// A name misspelled is a field the survey would go without, so it is refused, as is
    /// a value of the wrong kind and a source no one samples.
    @Test
    def testAConfigRefusesWhatItCannotRead(): Unit \ Assert = {
        let timed = "\"relation\": 7, \"timed_from\": \"finish\"";
        Assert.assertTrue(refusedWith("timing-line, which configures nothing", config("${timed}, \"timing-line\": {}")));
        Assert.assertTrue(refusedWith("relation is not a whole id", Circuit.configOf("ring", "{\"survey\": \"x\", \"relation\": 7.5, \"timed_from\": \"f\"}")));
        Assert.assertTrue(refusedWith("names copernicus, which is no height source", config("${timed}, \"elevation\": \"copernicus\"")));
        Assert.assertTrue(refusedWith("timing_line gives no lon", config("${timed}, \"timing_line\": {\"lat\": 1}")));
        Assert.assertTrue(refusedWith("timing_line names height", config("${timed}, \"timing_line\": {\"lat\": 1, \"lon\": 2, \"height\": 3}")));
        Assert.assertTrue(refusedWith("names no survey", Circuit.configOf("ring", "{${timed}}")));
        Assert.assertTrue(refusedWith("is no JSON", Circuit.configOf("ring", "{")));
        Assert.assertTrue(refusedWith("does not open north-east", config("\"box\": {\"south\": 3, \"west\": 2, \"north\": 1, \"east\": 4}, \"timing_line\": {\"lat\": 2, \"lon\": 3}")))
    }

    // --------------------------------------------------- the circuits, off a disk

    /// A disk holding two configured circuits, and a directory of kept files with none.
    def disk(): Map[String, String] =
        Fixture.files(
            ("circuits/ring/config.json", "{\"survey\": \"The Ring\", \"relation\": 7, \"timed_from\": \"finish\"}")
                :: ("circuits/oval/config.json", "{\"survey\": \"The Oval\", \"relation\": 8, \"timed_from\": \"finish\"}")
                :: ("circuits/stray/spec.json", "{}")
                :: Nil
        )

    /// The circuits are the directories that hold a config, sorted; a word no config
    /// answers to is refused with the words that do, and a word spelled as a path is no
    /// word at all.
    @Test
    def testTheCircuitsAreTheDirectoriesThatHoldAConfig(): Unit \ Assert = {
        let (words, _) = Fixture.onDisk(disk(), () -> Circuit.words());
        Assert.assertEq(expected = Ok("oval" :: "ring" :: Nil), words);
        let (ring, _) = Fixture.onDisk(disk(), () -> Circuit.byWord("ring"));
        Assert.assertEq(expected = Ok(Some(7i64)), Result.map(c -> c#relation, ring));
        let (stray, _) = Fixture.onDisk(disk(), () -> Circuit.byWord("stray"));
        Assert.assertEq(expected = Err("no circuit is surveyed under 'stray': known are oval, ring"), Result.map(c -> c#word, stray));
        let (climbing, _) = Fixture.onDisk(disk(), () -> Circuit.byWord("../ring"));
        Assert.assertTrue(Result.isErr(climbing))
    }

    /// A config that will not read fails the walk over every circuit, and names its file.
    @Test
    def testAConfigThatWillNotReadFailsTheWalk(): Unit \ Assert = {
        let broken = Map.insert("circuits/oval/config.json", "{\"survey\": \"The Oval\"}", disk());
        let (walked, _) = Fixture.onDisk(broken, () -> Circuit.circuits());
        match walked {
            case Err(problem) => Assert.assertTrue(String.startsWith({prefix = "circuits/oval/config.json: "}, problem))
            case Ok(_)        => Assert.assertTrueWithMsg(false, "a broken config was walked past")
        }
    }

    /// A record as an F1-style map gives it: the centreline, and the two intermediate lines.
    def record(lines: String): String =
        "{\"circuit\": \"A circuit\", \"season\": 2026, \"lengths\": {\"centerline\": {\"metres\": 13625.70, \"printed\": \"Centerline: 13.625,70 m\"}}, \"lines\": {${lines}}}"

    @Test
    def testTheStretchesAreTheDistancesBetweenTheLinesAsTheMapPrintsThem(): Unit \ Assert =
        let both = "\"intermediate1\": {\"metres\": 1900.70}, \"intermediate2\": {\"metres\": 7672.13}";
        match Circuit.figuresOf(record(both)) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(figures) =>
                Assert.assertTrue(figures#lap == 13625.7);
                // To the hundredth the map prints, not to the double a subtraction leaves.
                Assert.assertTrue(
                    Option.map(published -> published#stretches, figures#published) == Some(1900.7 :: 5771.43 :: 5953.57 :: Nil)
                );
                Assert.assertTrue(
                    Option.map(published -> published#source, figures#published) == Some("the 2026 circuit map")
                )
        }

    @Test
    def testAMapPlacingOneIntermediateLinePublishesNoStretches(): Unit \ Assert =
        match Circuit.figuresOf(record("\"intermediate1\": {\"metres\": 1900.70}")) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(figures)  => Assert.assertTrue(Option.isEmpty(figures#published))
        }

    @Test
    def testAThirdIntermediateLineImpliesAFourthStretch(): Unit \ Assert =
        let three = "\"intermediate1\": {\"metres\": 1658}, \"intermediate2\": {\"metres\": 2594}, \"intermediate3\": {\"metres\": 4724}";
        match Circuit.figuresOf(suzuka(three)) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(figures) =>
                Assert.assertTrue(
                    Option.map(published -> published#stretches, figures#published) == Some(1658.0 :: 936.0 :: 2130.0 :: 1083.0 :: Nil)
                )
        }

    @Test
    def testALineNumberedPastAMissingOneIsRefused(): Unit \ Assert =
        let gap = "\"intermediate1\": {\"metres\": 1658}, \"intermediate3\": {\"metres\": 4724}";
        match Circuit.figuresOf(suzuka(gap)) {
            case Err(problem) => Assert.assertTrue(String.contains({substr = "lines.intermediate2"}, problem))
            case Ok(_)        => Assert.assertTrue(false)
        }

    @Test
    def testAThirdLineOutOfOrderIsRefused(): Unit \ Assert =
        let behind = "\"intermediate1\": {\"metres\": 1658}, \"intermediate2\": {\"metres\": 2594}, \"intermediate3\": {\"metres\": 2000}";
        Assert.assertTrue(Result.isErr(Circuit.figuresOf(suzuka(behind))))

    /// A four-sector record on a 5,807 m lap.
    def suzuka(lines: String): String =
        "{\"circuit\": \"A circuit\", \"season\": 2026, \"lengths\": {\"centerline\": {\"metres\": 5807}}, \"lines\": {${lines}}}"

    @Test
    def testARecordWithNoCentrelineIsRefused(): Unit \ Assert =
        match Circuit.figuresOf("{\"season\": 2026, \"lengths\": {}, \"lines\": {}}") {
            case Err(problem) => Assert.assertTrue(String.contains({substr = "lengths.centerline.metres"}, problem))
            case Ok(_)        => Assert.assertTrue(false)
        }

    @Test
    def testARecordWhoseLinesStandOutOfOrderIsRefused(): Unit \ Assert =
        let swapped = "\"intermediate1\": {\"metres\": 7672.13}, \"intermediate2\": {\"metres\": 1900.70}";
        let past = "\"intermediate1\": {\"metres\": 1900.70}, \"intermediate2\": {\"metres\": 13700.0}";
        Assert.assertTrue(Result.isErr(Circuit.figuresOf(record(swapped))));
        Assert.assertTrue(Result.isErr(Circuit.figuresOf(record(past))))
}
