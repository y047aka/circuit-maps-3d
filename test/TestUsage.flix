/// The one flag every word takes. `--help` rides in each command's own
/// descriptor list, so the flag table is the proof: a command that stopped
/// declaring it loses it from its usage too, and the usage that answers the flag
/// is built from the same list. Which of its three answers a run of tokens comes
/// to is read here rather than run, `Cli.Args.Parsed` handing `--help` and a wrong
/// argument back as values and printing neither.
pub mod TestUsage {

    def saysHelp(usage: String): Bool =
        String.contains({substr = "--help"}, usage)

    def saysUsage(parsed: Cli.Args.Parsed[a]): Bool =
        match parsed {
            case Cli.Args.Parsed.Help(_)    => true
            case Cli.Args.Parsed.Refused(_) => false
            case Cli.Args.Parsed.Asked(_)   => false
        }

    def refusedWith(usage: String, parsed: Cli.Args.Parsed[a]): Bool =
        match parsed {
            case Cli.Args.Parsed.Refused({problem = _, usage = said}) => said == usage
            case _                                                   => false
        }

    @Test
    def testEveryGeometryWordDeclaresItsHelpFlag(): Unit \ Assert =
        Assert.assertTrue(saysHelp(Survey.usage()));
        Assert.assertTrue(saysHelp(Diff.usage()));
        Assert.assertTrue(saysHelp(Regenerate.usage()));
        Assert.assertTrue(saysHelp(Probe.usage()));
        Assert.assertTrue(saysHelp(Elevation.usage()));
        Assert.assertTrue(saysHelp(Elevation.Check.usage()));
        Assert.assertTrue(saysHelp(Surroundings.usage()));
        Assert.assertTrue(saysHelp(Surroundings.Height.usage()))

    /// The survey's usage is the one place a reader learns the flag that raises the
    /// network: a descriptor dropped from the flag table drops
    /// out of the help too, and the help line names the word it belongs to.
    @Test
    def testTheSurveyUsageNamesTheFlagThatRaisesTheNetwork(): Unit \ Assert =
        Assert.assertTrue(String.contains({substr = "-- survey <circuit>"}, Survey.usage()));
        Assert.assertTrue(String.contains({substr = "[--fetch]"}, Survey.usage()))

    /// One dialect at every usage: a reader who mistypes a word is answered with all
    /// of them at once, so they should read as one command's help rather than as five
    /// programs'.
    @Test
    def testEveryUsageLineOpensTheSameWay(): Unit \ Assert =
        foreach (
            usage <-
                Survey.usage() ::
                    Diff.usage() ::
                    Probe.usage() ::
                    Regenerate.usage() ::
                    Elevation.usage() ::
                    Elevation.Check.usage() ::
                    Surroundings.usage() ::
                    Surroundings.Height.usage() ::
                    Nil
        )
            Assert.assertTrue(String.startsWith({prefix = "usage: nix run .#geometry -- "}, usage))

    /// Every word answers `--help` before its own completing reads a word, which is
    /// what makes `survey --help` the help and not the refusal of a run that named no
    /// circuit, and `probe --help` the help and not the refusal of a run that named no
    /// place.
    @Test
    def testEveryWordAnswersHelpBeforeItReadsAWordOfItsOwn(): Unit \ Assert =
        Assert.assertTrue(saysUsage(Survey.arguments("--help" :: Nil)));
        Assert.assertTrue(saysUsage(Diff.arguments("--help" :: Nil)));
        Assert.assertTrue(saysUsage(Probe.arguments("--help" :: Nil)));
        Assert.assertTrue(saysUsage(Regenerate.arguments("--help" :: Nil)));
        Assert.assertTrue(saysUsage(Elevation.arguments("--help" :: Nil)));
        Assert.assertTrue(saysUsage(Elevation.Check.arguments("--help" :: Nil)));
        Assert.assertTrue(saysUsage(Surroundings.arguments("--help" :: Nil)));
        Assert.assertTrue(saysUsage(Surroundings.Height.arguments("--help" :: Nil)))

    /// Two flags that cannot answer for one run are judged after `--help`, so a run
    /// that raised `--write` against `--freeze` and asked for help as well is
    /// answered rather than refused.
    @Test
    def testHelpIsAnsweredWhereTwoFlagsContradict(): Unit \ Assert =
        Assert.assertTrue(saysUsage(Regenerate.arguments("--write" :: "--freeze" :: "--help" :: Nil)))

    /// A wrong argument is refused with the usage of the command it was given to,
    /// which is the one naming the flags that were not typed. A refusal naming
    /// another command's usage is a reader told to look at the wrong program.
    @Test
    def testAWrongArgumentIsRefusedWithItsOwnUsage(): Unit \ Assert =
        Assert.assertTrue(refusedWith(Survey.usage(), Survey.arguments("cota" :: "--froze" :: Nil)));
        Assert.assertTrue(refusedWith(Regenerate.usage(), Regenerate.arguments("cota" :: "--serve" :: Nil)))

    /// Arguments the command can ask with reach the run as the asking they are, which
    /// is the one case that is neither usage.
    @Test
    def testGoodArgumentsReachTheRun(): Unit \ Assert =
        Assert.assertTrue(
            match Survey.arguments("cota" :: "--write" :: Nil) {
                case Cli.Args.Parsed.Asked(asked) => asked#write and asked#circuit#word == "cota"
                case _                            => false
            }
        )

    /// The surroundings lay a file from an answer, and an answer is one circuit's: a run
    /// writing with no answer to lay from, or naming one answer for two circuits, is
    /// refused before it asks anything; no word walks every circuit.
    @Test
    def testTheSurroundingsLayFromOneCircuitsAnswer(): Unit \ Assert =
        Assert.assertTrue(refusedWith(Surroundings.usage(), Surroundings.arguments("cota" :: "--write" :: Nil)));
        Assert.assertTrue(refusedWith(Surroundings.usage(), Surroundings.arguments("cota" :: "spa" :: "--answer" :: "a.json" :: Nil)));
        Assert.assertTrue(refusedWith(Surroundings.usage(), Surroundings.arguments("nowhere" :: Nil)));
        Assert.assertTrue(
            match Surroundings.arguments(Nil) {
                case Cli.Args.Parsed.Asked(asked) => List.length(asked#circuits) == List.length(Circuit.circuits()) and not asked#fetch
                case _                            => false
            }
        );
        Assert.assertTrue(
            match Surroundings.arguments("spa" :: "--fetch" :: "--write" :: Nil) {
                case Cli.Args.Parsed.Asked(asked) => asked#fetch and asked#write
                case _                            => false
            }
        )

    @Test
    def testTheSurroundingsElevationTakesOneCircuitAndItsOptions(): Unit \ Assert =
        Assert.assertTrue(
            match Surroundings.Height.arguments("cota" :: "--fetch" :: "--write" :: Nil) {
                case Cli.Args.Parsed.Asked(asked) => asked#fetch and asked#write and asked#circuit#word == "cota"
                case _ => false
            }
        );
        Assert.assertTrue(
            match Surroundings.Height.arguments("cota" :: "--answer" :: "a.json" :: Nil) {
                case Cli.Args.Parsed.Asked(asked) => asked#answer == Some("a.json") and not asked#fetch and not asked#write
                case _ => false
            }
        );
        Assert.assertTrue(
            match Surroundings.Height.arguments("cota" :: "--plan" :: Nil) {
                case Cli.Args.Parsed.Asked(asked) => asked#plan and not asked#fetch and Option.isEmpty(asked#maxRequests)
                case _ => false
            }
        );
        Assert.assertTrue(
            match Surroundings.Height.arguments("cota" :: "--fetch" :: "--max-requests" :: "50" :: Nil) {
                case Cli.Args.Parsed.Asked(asked) => asked#fetch and asked#maxRequests == Some(50)
                case _ => false
            }
        );
        Assert.assertTrue(refusedWith(Surroundings.Height.usage(), Surroundings.Height.arguments("cota" :: "--plan" :: "--fetch" :: Nil)));
        Assert.assertTrue(refusedWith(Surroundings.Height.usage(), Surroundings.Height.arguments("cota" :: "--max-requests" :: "50" :: Nil)));
        Assert.assertTrue(refusedWith(Surroundings.Height.usage(), Surroundings.Height.arguments("cota" :: "--fetch" :: "--max-requests" :: "0" :: Nil)));
        Assert.assertTrue(refusedWith(Surroundings.Height.usage(), Surroundings.Height.arguments(Nil)));
        Assert.assertTrue(refusedWith(Surroundings.Height.usage(), Surroundings.Height.arguments("nowhere" :: Nil)));
        Assert.assertTrue(refusedWith(Surroundings.Height.usage(), Surroundings.Height.arguments("cota" :: "--answer" :: "--write" :: Nil)))

    /// `--question` prints one circuit's question and does nothing else: beside an
    /// answer, a fetch or a write, or for two circuits, it is refused.
    @Test
    def testTheSurroundingsQuestionGoesAlone(): Unit \ Assert =
        Assert.assertTrue(refusedWith(Surroundings.usage(), Surroundings.arguments("spa" :: "--question" :: "--fetch" :: Nil)));
        Assert.assertTrue(refusedWith(Surroundings.usage(), Surroundings.arguments("spa" :: "--question" :: "--answer" :: "a.json" :: Nil)));
        Assert.assertTrue(refusedWith(Surroundings.usage(), Surroundings.arguments("cota" :: "spa" :: "--question" :: Nil)));
        Assert.assertTrue(
            match Surroundings.arguments("spa" :: "--question" :: Nil) {
                case Cli.Args.Parsed.Asked(asked) => asked#question and not asked#fetch
                case _                            => false
            }
        )
}
