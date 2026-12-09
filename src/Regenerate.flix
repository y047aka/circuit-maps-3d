/// The regeneration fence: re-run the pipeline over each circuit's kept Overpass
/// answer — the survey a kept geometry was judged from, kept as the runner served
/// it, whose degrees cannot move — and fail unless it reproduces the geometry the
/// repository publishes. Why that is the check no consumer's test can be is `README.md`'s.
///
///     nix run .#geometry -- regenerate [<circuit> ...] [--write | --freeze]
///
/// A run over the answer that does not reproduce the geometry moved the degrees in
/// the code. `--write` re-lays the geometry files from the kept answer — where a
/// changed writer lands its bytes with no survey moved. `--freeze` asks
/// OpenStreetMap now and keeps the answer and the geometry as one reading; a
/// default run reaches the answer by no network at all, since a regeneration that
/// silently answered itself from the frozen survey would stop meaning what it says.
///
/// The comparison is of parsed properties and not of bytes — `-- survey`'s
/// comparison is of bytes and has nothing to exempt. One property stands outside the
/// comparison, `exempt`; every other is asked of both files, including ones no writer
/// claims.
pub mod Regenerate {

    use Circuit.Circuit
    use Cli.Args.ArgsError
    use Cli.Args.Outcome
    use Overpass.OpenStreetMap
    use Sys.Console
    use Util.GetOpt.ArgDescr
    use Util.GetOpt.OptionDescr
    use Util.Json.Json

    /// What a run does with the survey: answer whether the kept geometry is what
    /// the kept answer draws, lay it down over the kept geometry, or ask
    /// OpenStreetMap fresh and keep both.
    pub enum Mode with Eq {
        case Compare
        case Write
        case Freeze
    }

    /// The circuits one run walks, and what it does with each.
    pub type alias Request = {
        circuits = List[Circuit],
        mode     = Mode
    }

    /// The words as given — none for every circuit there is — and what the run does.
    /// Which circuits the words answer to is a reading of the configs, and is the run's
    /// (`resolved`).
    pub type alias Named = {
        words = List[String],
        mode  = Mode
    }

    // ------------------------------------------------------------------- the command

    pub def parse(args: List[String]): Result[ArgsError, Named] =
        match Cli.Args.scan(optionDescrs(), args) {
            case Err(problem) => Err(problem)
            case Ok(scanned)  => completed(scanned)
        }

    def completed(scanned: Cli.Args.Scanned[Setting]): Result[ArgsError, Named] =
        complete(scanned#words, List.exists(isWriting, scanned#options), List.exists(isFreeze, scanned#options))

    enum Setting with Eq {
        case Help
        case Writing
        case Freeze
    }

    def optionDescrs(): List[OptionDescr[Setting]] =
        Cli.Args.helpDescr(Setting.Help) ::
        {
            optionIds     = Nil,
            optionNames   = "write" :: Nil,
            argDescriptor = ArgDescr.NoArg(Setting.Writing),
            explanation   = "re-lay the geometry files from the kept answers"
        } ::
        {
            optionIds     = Nil,
            optionNames   = "freeze" :: Nil,
            argDescriptor = ArgDescr.NoArg(Setting.Freeze),
            explanation   = "ask OpenStreetMap now and keep the answer and the\ngeometry as one reading"
        } :: Nil

    def isHelp(setting: Setting): Bool =
        setting == Setting.Help

    def isWriting(setting: Setting): Bool =
        setting == Setting.Writing

    def isFreeze(setting: Setting): Bool =
        setting == Setting.Freeze

    def complete(named: List[String], write: Bool, freeze: Bool): Result[ArgsError, Named] =
        if (write and freeze)
            Err(ArgsError.ParseErrors("--write and --freeze ask for opposite things: the kept answer, and a fresh survey." :: Nil))
        else
            Ok({
                words = named,
                mode = if (freeze) Mode.Freeze else if (write) Mode.Write else Mode.Compare
            })

    /// The circuits a run walks: the reader's own words in the order they typed
    /// them, or every circuit configured, in the order their words sort. A word no
    /// circuit answers to fails the whole run before it walks any of them.
    pub def picked(words: List[String]): Result[String, List[Circuit]] \ Store.Reading =
        if (List.isEmpty(words))
            Circuit.circuits()
        else
            Result.traverse(Circuit.byWord, words)

    pub def usage(): String =
        Util.GetOpt.usageInfo(
            "usage: nix run .#geometry -- regenerate [<circuit> ...] [--write | --freeze]",
            optionDescrs()
        )

    /// The exit code the fence comes to: 1 for a word no circuit answers to, two
    /// opposite flags, a run that could not ask, survey or write, and a drawing
    /// that moved.
    pub def exitCode(args: List[String]): Int32 \ { Store.Reading, Store.Keeping, Store.Publishing, OpenStreetMap, Console } =
        Cli.Args.comeTo(arguments(args), resolved)

    /// The arguments as far as the flag table reads them, before the fence asks which
    /// words answer to circuits.
    pub def arguments(args: List[String]): Cli.Args.Parsed[Named] =
        Cli.Args.prepare(optionDescrs(), usage(), isHelp, completed, args)

    /// The words read as the circuits their configs configure, and walked.
    def resolved(named: Named): Outcome \ { Store.Reading, Store.Keeping, Store.Publishing, OpenStreetMap, Console } =
        match picked(named#words) {
            case Err(problem)  => Outcome.Failed(problem)
            case Ok(circuits)  => asking({circuits = circuits, mode = named#mode})
        }

    /// Every circuit, in the order the reader named them — or every circuit this
    /// project surveys, named in the order it surveys them — each read and judged as
    /// it comes. A circuit the run could not ask, survey or write ends the walk; a
    /// drawing that moved is a verdict and not a failure, so the circuits beside it
    /// are walked.
    ///
    /// Before any is walked, every circuit's decisions are read (`Decisions.judged`): a
    /// figure no judgement answers for fails the run, and each question still open is
    /// said on stderr, as the warning is — it changes no verdict. So are the points a
    /// circuit keeps from its map (`Fit.held`): a fit that misses, or that puts the
    /// zero away from the published one, fails the run.
    def asking(asked: Request): Outcome \ { Store.Reading, Store.Keeping, Store.Publishing, OpenStreetMap, Console } =
        let heard = forM(
            unlisted <- warnUnlisted();
            open     <- asked#circuits |> Result.traverse(circuit -> Decisions.judged(circuit) |> Result.map(Decisions.openLines(circuit#word)));
            fits     <- asked#circuits |> Result.traverse(Fit.held)
        ) yield unlisted ::: List.flatten(open) ::: List.filterMap(identity, fits);
        match heard {
            case Err(problem) => Outcome.Failed(problem)
            case Ok(lines) =>
                foreach (line <- lines)
                    Console.eprintln(line);
                asked#circuits
                    |> Result.traverse(check(asked#mode))
                    |> Result.map(verdictOf)
                    |> Cli.Args.outcomeOf
        }

    /// Kept evidence and served geometry that answer to no config, in the lines the CLI
    /// prints its unlisted CSVs in — a warning that changes no verdict, and which
    /// circuits the run names changes nothing here: the disk holds what it holds. The
    /// looking is a `Result` because these lines' absence is what says there is nothing to
    /// warn about: a directory this cannot look in fails the run rather than passing it.
    def warnUnlisted(): Result[String, List[String]] \ Store.Reading =
        forM(
            evidence <- unwordedEvidence();
            served   <- undrawn()
        ) yield
            List.map(word -> "${Circuit.inputDir()}/${word}: kept inputs for no circuit — is its word misspelled?", evidence)
                ++ List.map(file -> "${Circuit.servedDir()}/${file}: geometry no config draws", served)

    /// Directories under the evidence directory that hold a kept answer under a name no
    /// config is authored for. A directory holding none —
    /// the project's own sources among them — keeps no evidence, and says nothing.
    def unwordedEvidence(): Result[String, List[String]] \ Store.Reading =
        forM(
            configured <- Circuit.words();
            names      <- listed(Circuit.inputDir());
            keeps      <- Result.traverse(keepsEvidence, names)
        ) yield
            Regenerate.Unlisted.detect(
                configured,
                List.flatten(keeps)
            )

    /// The names inside one of this project's own directories, missed under the directory
    /// they were asked of.
    def listed(dir: String): Result[String, List[String]] \ Store.Reading =
        Store.Reading.list(dir) |> Result.mapErr(problem -> "${dir}: ${problem}")

    /// The names under the evidence directory that keep a kept answer, each in a list of
    /// its own. A plain file among them — this project's own
    /// README, its config — keeps no evidence, which is what asking whether it is a
    /// directory answers; listing it and reading the failure for an empty directory would
    /// say the same thing for the wrong reason.
    def keepsEvidence(name: String): Result[String, List[String]] \ Store.Reading =
        let at = "${Circuit.inputDir()}/${name}";
        if (String.startsWith({prefix = "."}, name))
            Ok(Nil)
        else
            match forM(
                holds <- Store.Reading.isDirectory(at);
                files <- if (holds) Store.Reading.list(at) else Ok(Nil)
            ) yield files {
                case Err(problem) => Err("${at}: ${problem}")
                case Ok(files) =>
                    if (List.exists(entry -> List.memberOf(entry, Circuit.keptNames()), files))
                        Ok(name :: Nil)
                    else
                        Ok(Nil)
            }

    /// Geometry files in the served directory whose name no config's `file` is.
    def undrawn(): Result[String, List[String]] \ Store.Reading =
        forM(
            configured <- Circuit.words();
            files      <- listed(Circuit.servedDir())
        ) yield
            Regenerate.Unlisted.detect(
                Regenerate.Unlisted.drawn(configured),
                List.filter(file -> String.endsWith({suffix = Geometry.extension()}, file), files)
            )

    /// One circuit's answer, as the walk leaves it, each one printed where it was
    /// found and none of them enough on its own for the exit code.
    pub enum Verdict with Eq {
        /// The kept geometry is what the kept answer draws.
        case Reproduced
        /// It is not: the verdict the fence is run in order to be able to say.
        case Drifted
        /// `--write` re-laid the file, which leaves nothing to judge.
        case Rewritten
        /// No kept answer to survey — a circuit never surveyed, not a failure.
        case Unsurveyed
    }

    def isDrifted(verdict: Verdict): Bool =
        verdict == Verdict.Drifted

    /// The walk over every circuit: a drawing that moved anywhere is the run's
    /// answer, and each drift was printed where it was found, so the exit code is all
    /// that is left to say.
    def verdictOf(verdicts: List[Verdict]): Outcome =
        if (List.exists(isDrifted, verdicts))
            Outcome.Verdict(Nil)
        else
            Outcome.Done(Nil)

    /// One circuit's verdict: `Drifted` where the drawing has moved,
    /// `Reproduced` where the kept geometry is what the kept answer draws, and a
    /// failure where the run itself did not happen. Each mode is a function typed with
    /// what it reaches, and the fence's own, `reproduced`, reaches nothing but a reading
    /// of the disk.
    pub def check(mode: Mode, circuit: Circuit): Result[String, Verdict] \ { Store.Reading, Store.Keeping, Store.Publishing, OpenStreetMap, Console } =
        match mode {
            case Mode.Compare => reproduced(circuit)
            case Mode.Write   => relaid(circuit)
            case Mode.Freeze  => refrozen(circuit)
        }

    /// The fence's question for one circuit: whether its kept answer still draws the
    /// geometry this repository publishes. It reads and prints, and its type is what
    /// says it does nothing else: no runner is asked and no file is written.
    pub def reproduced(circuit: Circuit): Result[String, Verdict] \ { Store.Reading, Console } =
        fromKept(circuit, answer -> drawn(circuit, answer, false) |> Result.flatMap(fenced(circuit)))

    /// The kept answer laid down as the published geometry.
    def relaid(circuit: Circuit): Result[String, Verdict] \ { Store.Reading, Store.Publishing, Console } =
        fromKept(circuit, answer -> drawn(circuit, answer, false) |> Result.flatMap(writing(circuit, "the kept answer")))

    /// OpenStreetMap asked now, and the answer and the geometry kept as one reading.
    def refrozen(circuit: Circuit): Result[String, Verdict] \ { Store.Reading, Store.Keeping, Store.Publishing, OpenStreetMap, Console } =
        forM(
            answer  <- Overpass.askSurvey(circuit) |> Result.mapErr(problem -> "${circuit#word}: ${problem}");
            _       <- frozen(circuit, answer);
            written <- drawn(circuit, answer, true);
            verdict <- writing(circuit, "a fresh survey", written)
        ) yield verdict

    /// The kept answer handed to `lay`, or the verdict that there is none to hand.
    def fromKept(circuit: Circuit, lay: String -> Result[String, Verdict] \ ef): Result[String, Verdict] \ ef + { Store.Reading, Console } =
        match Store.Reading.exists(Circuit.keptAnswer(circuit)) {
            case Err(problem) => Err("${circuit#word}: ${problem}")
            case Ok(false)    => skipped(circuit)
            case Ok(true) =>
                Cli.Errors.readFile(Circuit.keptAnswer(circuit))
                    |> Result.mapErr(problem -> "${circuit#word}: ${problem}")
                    |> Result.flatMap(lay)
        }

    /// A circuit with no kept answer has not been surveyed yet, which is not a
    /// failure of a run over every circuit — the same reading `survey` makes of
    /// the same missing file, from the same reason.
    def skipped(circuit: Circuit): Result[String, Verdict] \ Console = {
        Console.println("${circuit#word}: no kept answer yet — --freeze asks OpenStreetMap and keeps one.");
        Ok(Verdict.Unsurveyed)
    }

    /// What an answer draws, as the bytes a geometry file is written in. The reading is
    /// the survey command's own, so a live survey and a fence over a kept answer fail in
    /// the same words; `fresh` says the answer was just kept by a freeze.
    def drawn(circuit: Circuit, answer: String, fresh: Bool): Result[String, String] \ Store.Reading =
        let written = forM(
            figures <- Spec.read(circuit);
            heights <- Elevation.keptText(circuit);
            read    <- Survey.geometry(answer, heights, circuit, figures) |> Result.mapErr(problem -> if (fresh) "the fresh answer is kept, and ${problem}" else problem)
        ) yield Geometry.Write.file(circuit, figures, read#geometry);
        Result.mapErr(problem -> "${circuit#word}: ${problem}", written)

    /// A freeze's answer, kept before the geometry is laid: a freeze keeps one reading of
    /// OpenStreetMap, and a geometry whose answer did not reach disk would be evidence for
    /// no future run. It is kept once it surveys with no heights, since a node
    /// OpenStreetMap moved has none until `elevation --fetch` samples the kept answer.
    def frozen(circuit: Circuit, answer: String): Result[String, Unit] \ { Store.Reading, Store.Keeping } =
        let kept = forM(
            figures <- Spec.read(circuit);
            _       <- Survey.geometry(answer, None, circuit, figures);
            _       <- Cli.Errors.keepFile(Circuit.keptAnswer(circuit), answer) |> Result.mapErr(problem -> "${problem}")
        ) yield ();
        Result.mapErr(problem -> "${circuit#word}: ${problem}", kept)

    def writing(circuit: Circuit, source: String, written: String): Result[String, Verdict] \ { Store.Publishing, Console } =
        match Cli.Errors.publishFile(circuit#file, written) {
            case Err(problem) => Err("${problem}")
            case Ok(_) =>
                Console.println("${circuit#word}: geometry written from ${source}");
                Ok(Verdict.Rewritten)
        }

    /// The question the fence answers: is the kept geometry what the kept answer
    /// draws? Every drift is printed. Whether a geometry is served at all is asked before
    /// either answer is given, since "nothing stands here to compare against" and "the
    /// kept geometry would not read" are different answers, and a read's failure is
    /// evidence only of the second.
    def fenced(circuit: Circuit, written: String): Result[String, Verdict] \ { Store.Reading, Console } =
        match Store.Reading.exists(circuit#file) {
            case Err(problem) => Err("${circuit#word}: ${problem}")
            case Ok(false)    => Err("${circuit#file}: no geometry to compare against — --write lays one")
            case Ok(true) =>
                match Cli.Errors.readFile(circuit#file) {
                    case Err(problem) => Err("${circuit#word}: ${problem}")
                    case Ok(kept) =>
                        match driftOf(written, kept) {
                            case Err(problem) => Err(problem)
                            case Ok(Nil) =>
                                Console.println("${circuit#word}: reproduces the kept geometry, every fenced property exactly");
                                Ok(Verdict.Reproduced)
                            case Ok(drift) =>
                                Console.println("${circuit#word}: the kept geometry is not what the kept answer draws");
                                foreach (line <- drift)
                                    Console.println("  ${line}");
                                Ok(Verdict.Drifted)
                        }
                }
        }

    // ---------------------------------------------------------- the comparison

    /// The properties that answer for the drawing: the writer's own list, in the
    /// writer's own order, less the fence's one exemption. The order is not cosmetic —
    /// a drift line is reported in it, and a claim the fence had to name for itself
    /// would land in `askedOf`'s unordered tail instead. A property a file carries that
    /// no writer claims is still asked of it, by `askedOf`.
    pub def compared(): List[String] =
        List.filter(name -> name != exempt(), Geometry.Write.claims())

    /// The one property outside the comparison: it stamps which answer a file was
    /// written from rather than what the drawing is made of, and it is the one property
    /// a live regeneration must move while every degree stands still.
    pub def exempt(): String =
        "surveyed_at"

    /// How one geometry file's data answers to another's, feature by feature and
    /// property by property: the reading the fence judges, stated without opening
    /// either file. `fresh` is what the survey would write, `kept` what is
    /// published; each drift line names the feature, the thing that moved, and what
    /// each side says.
    pub def driftOf(fresh: String, kept: String): Result[String, List[String]] =
        match (Util.Json.parse(fresh), Util.Json.parse(kept)) {
            case (Err(problem), _) => Err("the regenerated file does not parse: ${problem}")
            case (_, Err(problem)) => Err("the kept file does not parse: ${problem}")
            case (Ok(fromAnswer), Ok(fromFile)) =>
                let roles = held(Nil, rolesOf(fromAnswer) ++ rolesOf(fromFile));
                Ok(List.flatMap(role -> about(role, Geometry.featuresOf(fromAnswer), Geometry.featuresOf(fromFile)), roles))
        }

    /// The roles the two files hold, each named once, in the order the files hold
    /// them — the order the report walks.
    def held(seen: List[Option[String]], rest: List[Option[String]]): List[Option[String]] =
        match rest {
            case Nil         => seen
            case one :: more => held(if (List.memberOf(one, seen)) seen else seen ++ (one :: Nil), more)
        }

    def rolesOf(file: Json): List[Option[String]] =
        List.map(roleOf, Geometry.featuresOf(file))

    def roleOf(feature: Geometry.Feature): Option[String] =
        Geometry.word("role", Geometry.propertiesOf(feature))

    /// What a feature with no role is called in a drift line.
    def named(role: Option[String]): String =
        Option.getWithDefault("nothing", role)

    def about(role: Option[String], fresh: List[Geometry.Feature], kept: List[Geometry.Feature]): List[String] =
        let mine = List.filter(hasRole(role), fresh);
        let theirs = List.filter(hasRole(role), kept);
        match (List.head(mine), List.head(theirs)) {
            case (Some(one), Some(only)) => feature(named(role), one, only)
            case (Some(_), None)         => "${named(role)}: only the regeneration holds it" :: Nil
            case (None, Some(_))         => "${named(role)}: only the kept file holds it" :: Nil
            case (None, None)            => Nil
        }

    def hasRole(role: Option[String], feature: Geometry.Feature): Bool =
        roleOf(feature) == role

    def feature(role: String, fresh: Geometry.Feature, kept: Geometry.Feature): List[String] =
        points(role, fresh, kept) ++ properties(role, fresh, kept)

    /// The degrees first: a line whose points differ is reported at the point it
    /// differs at. A difference in anything else the geometry member holds — its
    /// type, a coordinate that is not a pair — is reported too, naming that the
    /// coordinates themselves did not part.
    def points(role: String, fresh: Geometry.Feature, kept: Geometry.Feature): List[String] =
        if (same(geometryOf(fresh), geometryOf(kept)))
            Nil
        else
            match firstDiff(coordinatesOf(fresh), coordinatesOf(kept)) {
                case None => "${role}: the line's geometry differs where its points do not part" :: Nil
                case Some(at) => "${role}: the line's points differ at point ${at}" :: Nil
            }

    /// Each property the pair is asked about, in the order the fence asks — the
    /// writer's claims in the writer's order, then whatever else either file
    /// carries. A property one side holds and the other does not is drift, quoted
    /// as `absent` on the side that holds nothing.
    def properties(role: String, fresh: Geometry.Feature, kept: Geometry.Feature): List[String] =
        let mine = Geometry.propertiesOf(fresh);
        let theirs = Geometry.propertiesOf(kept);
        List.foldLeft(
            (drift, key) ->
                match (Map.get(key, mine), Map.get(key, theirs)) {
                    case (one, only) =>
                        if (sameOption(one, only))
                            drift
                        else
                            drift ++ ("${role}: ${key} is ${shown(only)} in the file, ${shown(one)} from the answer" :: Nil)
                },
            Nil,
            askedOf(mine, theirs)
        )

    /// Which properties a pair is asked about. The claimed ones first, in the order the
    /// writer lays them, so the report reads like the file; then any other key either
    /// file carries, which is an added claim or one a writer left behind. The exempt
    /// property is asked of no pair.
    def askedOf(fresh: Map[String, Json], kept: Map[String, Json]): List[String] =
        let claimed = compared();
        let other =
            Set.union(Map.keysOf(fresh), Map.keysOf(kept))
                |> Set.toList
                |> List.filter(key -> key != exempt() and not List.memberOf(key, claimed));
        claimed ++ other

    /// The point the two lines' coordinates first part at, or nothing where they walk
    /// together to the end — one line shorter than the other differs where it stops,
    /// and they walk together to the end when the geometry members differ in shape
    /// and not in position.
    pub def firstDiff(fresh: List[Json], kept: List[Json]): Option[Int32] =
        parted(fresh, kept, 0)

    def parted(fresh: List[Json], kept: List[Json], at: Int32): Option[Int32] =
        match (fresh, kept) {
            case (Nil, Nil) => None
            case (one :: more, only :: rest) =>
                if (same(one, only)) parted(more, rest, at + 1) else Some(at)
            case _ => Some(at)
        }

    /// What a feature's `geometry` member holds, JSON-null where it holds nothing.
    def geometryOf(feature: Geometry.Feature): Json =
        Map.get("geometry", feature) |> Option.getWithDefault(Json.JNull)

    /// A feature's coordinates as the file gives them, one JSON pair per place.
    def coordinatesOf(feature: Geometry.Feature): List[Json] =
        match geometryOf(feature) {
            case Json.JObject(members) =>
                match Map.get("coordinates", members) {
                    case Some(Json.JArray(items)) => Vector.toList(items)
                    case _                        => Nil
                }
            case _ => Nil
        }

    /// Two JSON values answering for the same thing. Numbers are compared by value
    /// and not by spelling: a metre one writer spelled `5515` and another spelled
    /// `5515.0` is the metre the fence measures twice.
    pub def same(fresh: Json, kept: Json): Bool =
        match (fresh, kept) {
            case (Json.JNumber(one), Json.JNumber(only)) => BigDecimal.numericEquals(one, only)
            case (Json.JArray(one), Json.JArray(only))   => sameAll(Vector.toList(one), Vector.toList(only))
            case (Json.JObject(one), Json.JObject(only)) => sameMap(one, only)
            case (one, only)                             => one == only
        }

    def sameAll(fresh: List[Json], kept: List[Json]): Bool =
        match (fresh, kept) {
            case (Nil, Nil) => true
            case (one :: more, only :: rest) => same(one, only) and sameAll(more, rest)
            case _ => false
        }

    def sameMap(fresh: Map[String, Json], kept: Map[String, Json]): Bool =
        let mine = Set.toList(Map.keysOf(fresh));
        let theirs = Set.toList(Map.keysOf(kept));
        List.foldLeft((holds, key) -> holds and sameOption(Map.get(key, fresh), Map.get(key, kept)), true, mine) and
        List.foldLeft((holds, key) -> holds and Map.memberOf(key, fresh), true, theirs)

    def sameOption(fresh: Option[Json], kept: Option[Json]): Bool =
        match (fresh, kept) {
            case (Some(one), Some(only)) => same(one, only)
            case (None, None)            => true
            case _                       => false
        }

    /// A property as a drift line quotes it: JSON's own compact spelling, and
    /// `absent` where one side claims something the other does not.
    pub def shown(spelled: Option[Json]): String =
        match spelled {
            case None       => "absent"
            case Some(json) => Util.Json.toCompactString(json)
        }
}
