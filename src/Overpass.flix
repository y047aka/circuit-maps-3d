/// The asking of OpenStreetMap, written once and asked two questions: the survey's,
/// which a kept geometry is drawn from, and the probe's, which decides — before a
/// circuit has a config — which relation a circuit is.
///
/// Three runners answer one query because a busy one answers 502 or 504, or answers 200
/// with a remark that it stopped short (`Overpass.Answer.complete`). What a failure is
/// followed by is read off its status (`next`): a busy runner is asked a second time
/// after a rest, one that stopped short is left for the next (`onward`), one that banned
/// this client is not asked again in the run (`paced`), and a question no runner can read
/// ends the walk.
///
/// What is asked is `Overpass.Query`'s and what comes back is `Overpass.Answer`'s; this
/// module is the walking of the runners. The pace between the asks and the reading of
/// what a runner answered with are `Service`'s, shared with every other service asked.
///
/// OpenStreetMap data is © OpenStreetMap contributors, under the ODbL; an answer read
/// here is a derivative of their tags.
pub mod Overpass {

    use Circuit.Circuit
    use Net.HttpRequest.HttpRequest
    use Net.Https.Https
    use Overpass.Answer.Answer
    use Sys.Console
    use Time.Clock
    use Time.Duration

    /// Each runner, in the order a run walks them. The first answers slowly when
    /// everyone else does too; the second, once named overpass.kumi.systems, answers the
    /// same query off another machine, behind which stand databases some months apart, so
    /// its answers can be stamped months before the others'; the third, VK's mirror,
    /// answers the larger boxes when neither of the others will.
    pub def runners(): List[String] =
        "https://overpass-api.de/api/interpreter" ::
        "https://overpass.private.coffee/api/interpreter" ::
        "https://maps.mail.ru/osm/tools/overpass/api/interpreter" :: Nil

    /// How many times each runner is asked before the walk gives up on it.
    pub def tries(): Int32 = 2

    /// How long a run rests after a failure that asking again could mend. The operators
    /// of overpass-api.de ask for at least 30 seconds after a 429, and ban the address
    /// that ignores it: https://github.com/drolbr/Overpass-API/issues/791
    pub def rest(): Duration = Duration.of(30, Time.TimeUnit.Seconds)

    /// How long a runner is given to begin its answer: longer than the longest `timeout`
    /// a question names (`Overpass.Query`) and the 15 seconds a runner may hold a question
    /// before it starts, so that only a runner gone silent is given up on.
    pub def patience(): Duration = Duration.of(300, Time.TimeUnit.Seconds)

    /// What a walk does after a failure.
    pub enum Next with Eq, ToString {
        case Again
        case Onward
        case Stop
    }

    /// What a failure is followed by, read off the status it came with, if it came with
    /// one. 400, 429 and 504 are documented at
    /// https://dev.overpass-api.de/command_line.html; 406 is what the operators of
    /// overpass-api.de answer a client they banned by hand.
    ///
    /// A 400 ends the walk with no other runner asked: every runner would refuse the
    /// question alike. A ban is one operator's, so a 406 leaves that runner for the next,
    /// and `paced` keeps the run's later questions from it.
    pub def next(status: Option[Int32]): Next =
        match status {
            case None                 => Next.Again
            case Some(400)            => Next.Stop
            case Some(429)            => Next.Again
            case Some(s) if s >= 500  => Next.Again
            case Some(_)              => Next.Onward
        }

    /// What a status means where Overpass gives it a meaning of its own, for the reader
    /// of a failed run.
    pub def meaning(status: Option[Int32]): String =
        match status {
            case Some(400) => " (the question has a syntax error)"
            case Some(406) => " (this client is banned, or its User-Agent refused: ask the runner's operator, and do not ask the runner again before)"
            case Some(429) => " (too many questions from this address)"
            case Some(504) => " (too busy to take the question on: try again later)"
            case _         => ""
        }

    // ------------------------------------------------------------------- the asking

    /// The handlers one run asks its questions through, wrapped once round all of them.
    /// A runner that answers 406 is reported and not asked again before the run is over:
    /// a client that goes on asking past a ban has its address banned too.
    pub def paced(asking: Unit -> a \ ef): a \ (ef - Https) + { IO, Clock } =
        Service.paced(() -> Service.sparing(406, banned, asking))

    def banned(url: String): Unit \ IO =
        Console.runWithIO(() -> Console.eprintln("warning: ${url} answered 406${meaning(Some(406))}. This run asks it nothing more."))

    /// One query, asked. The failure carries the last thing any runner said, which is
    /// the only thing a run knows about them.
    pub def ask(question: String): Result[String, String] \ { IO, Https } =
        walk(attempts(), question, "no runner was reached")

    /// One circuit's relation, asked, as its text: the survey
    /// keeps those bytes as the runner spelled them.
    pub def askRelation(relation: Int64): Result[String, String] \ { IO, Https } =
        ask(Overpass.Query.survey(relation))

    /// One box's raceway ground, asked.
    pub def askBox(extent: String): Result[String, String] \ { IO, Https } =
        ask(Overpass.Query.box(extent))

    /// One circuit's survey, asked of whichever ground its config names — the relation
    /// it chains from, or the box whose raceway ways it reads. Asked once from here so
    /// the live survey, `--fetch`'s guard and the freeze fence ask the same question.
    pub def askSurvey(circuit: Circuit): Result[String, String] \ { IO, Https } =
        match (circuit#relation, circuit#box) {
            case (Some(id), _)    => askRelation(id)
            case (None, Some(at)) => askBox(Circuit.extent(at))
            case (None, None)     => Err("no ground was authored for '${circuit#word}': a circuit surveys from a relation or from a box")
        }

    /// One query, asked and read: the walk, the pace and the fence a body passes before
    /// it is an answer are above; the shape an answer comes in is `Overpass.Answer`'s.
    pub def read(question: String): Result[String, Answer] \ { IO, Https } =
        ask(question) |> Result.flatMap(Overpass.Answer.read)

    def attempts(): List[(String, Int32)] =
        runners()
            |> List.flatMap(url -> List.map(attempt -> (url, attempt), List.range(1, tries() + 1)))

    def walk(tried: List[(String, Int32)], question: String, failure: String): Result[String, String] \ { IO, Https } =
        match tried {
            case Nil => Err("every Overpass runner failed: ${failure}")
            case entry :: left =>
                match entry {
                    case (url, _) =>
                        match Service.sendTelling(post(url, question), "Overpass") {
                            case Err(failed) =>
                                let status = failed#status;
                                let problem = "${url}: ${failed#problem}${meaning(status)}";
                                match next(status) {
                                    case Next.Again  => again(left, question, problem)
                                    case Next.Onward => walk(onward(url, left), question, problem)
                                    case Next.Stop   => Err(problem)
                                }
                            case Ok(body) =>
                                match Overpass.Answer.complete(body) {
                                    case Overpass.Answer.Body.Whole(answer)         => Ok(answer)
                                    case Overpass.Answer.Body.Broken(problem)       => again(left, question, "${url}: ${problem}")
                                    case Overpass.Answer.Body.StoppedShort(problem) => walk(onward(url, left), question, "${url}: ${problem}")
                                }
                        }
                }
        }

    /// A runner that failed for a moment — a 429, a 502, a 504, a body cut off on the way
    /// — is left alone for the rest, and the walk goes on at the next attempt, its own
    /// second or the next runner's first. The rest is kept before the next runner too:
    /// the run's next question starts over at the first.
    def again(left: List[(String, Int32)], question: String, problem: String): Result[String, String] \ { IO, Https } =
        if (not List.isEmpty(left))
            Net.HttpLayer.sleep(Duration.toMillis(rest()))
        else
            ();
        walk(left, question, problem)

    /// The attempts left once a runner has remarked that it stopped short, or refused
    /// this client: the next runner's, at once. A query that ran out
    /// of time or memory runs out of it again on the same runner, a whole timeout later.
    pub def onward(url: String, left: List[(String, Int32)]): List[(String, Int32)] =
        List.filter(entry -> fst(entry) != url, left)

    /// One query as a form post, which is what Overpass reads rather than a query in a
    /// URL: an answer of tens of thousands of points is no URL.
    def post(url: String, question: String): HttpRequest =
        HttpRequest.postWith(url, "data=${Net.HttpLayer.urlEncode(question)}")
            |> Net.HttpRequest.withTimeout(patience())
}
