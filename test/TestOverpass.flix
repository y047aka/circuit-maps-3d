/// The asking, as far as it is testable without asking: which runners, in which order,
/// under what name, what a failure is followed by and after how long, and the text a
/// runner's body is kept as. The walk itself is one call and a network, and is met by a
/// run rather than by a fixture; what is met here is everything the walk spells.
///
/// The questions it asks are `Overpass.TestQuery`'s and the answer it hands back is
/// `Overpass.TestAnswer`'s.
pub mod TestOverpass {

    use Net.HttpRequest
    use Net.HttpResponse
    use Net.Https.Https
    use Overpass.{Next, meaning, next, patience, rest, runners, tries}
    use Service.{pace, userAgent}
    use Time.Duration

    /// Which runners, in which order, over https — the `Https` effect refuses a URL
    /// that is not https, so a runner spelled `http://` fails the walk rather than
    /// sending a survey over the open.
    @Test
    def testEveryRunnerIsWalkedInOrder(): Unit \ Assert =
        Assert.assertTrue(List.length(runners()) == 3);
        Assert.assertTrue(List.get(0, runners()) == "https://overpass-api.de/api/interpreter");
        Assert.assertTrue(List.get(1, runners()) == "https://overpass.private.coffee/api/interpreter");
        Assert.assertTrue(List.get(2, runners()) == "https://maps.mail.ru/osm/tools/overpass/api/interpreter");
        Assert.assertTrue(tries() == 2)

    /// A run is not anonymous: a runner's operator reads a log.
    @Test
    def testARunCallsItself(): Unit \ Assert =
        Assert.assertTrue(String.startsWith({prefix = "circuit-maps-3d/"}, userAgent()))

    /// The rest is no shorter than the 30 seconds the operators ask for after a 429, and
    /// a runner is waited for longer than the longest `timeout` a question names.
    @Test
    def testARunnerIsRestedAndWaitedForAsItsOperatorsAsk(): Unit \ Assert =
        Assert.assertTrue(Duration.toMillis(rest()) >= 30000i64);
        Assert.assertTrue(Duration.toMillis(patience()) > 135000i64);
        Assert.assertTrue(String.contains({substr = "[timeout:120]"}, Overpass.Query.survey(1i64)));
        Assert.assertTrue(Duration.toMillis(pace()) == 1500i64)

    /// A busy runner is asked again; a runner with nothing at its address is left for the
    /// next, and so is one that banned this client; a question no runner can read ends the
    /// walk.
    @Test
    def testAFailureIsFollowedByWhatItsStatusAsksFor(): Unit \ Assert =
        Assert.assertEq(expected = Next.Stop, next(Some(400)));
        Assert.assertEq(expected = Next.Onward, next(Some(403)));
        Assert.assertEq(expected = Next.Onward, next(Some(404)));
        Assert.assertEq(expected = Next.Onward, next(Some(406)));
        Assert.assertEq(expected = Next.Again, next(Some(429)));
        Assert.assertEq(expected = Next.Again, next(Some(500)));
        Assert.assertEq(expected = Next.Again, next(Some(504)));
        Assert.assertEq(expected = Next.Again, next(None))

    /// A ban is the reader's to settle, so the run says what the bare number does not.
    @Test
    def testABanIsReportedAsOne(): Unit \ Assert =
        Assert.assertTrue(String.contains({substr = "banned"}, meaning(Some(406))));
        Assert.assertTrue(meaning(Some(502)) == "")

    /// A runner that bans this client is sent one question of the run and no more, and is
    /// told of once; the others go on being asked.
    @Test
    def testARunnerThatBannedTheRunIsNotAskedAgain(): Unit \ Assert =
        let (first, second) = ("https://a.example/", "https://b.example/");
        let (sent, told) = region rc {
            let sent = Ref.fresh(rc, Nil);
            let told = Ref.fresh(rc, Nil);
            run {
                Service.sparing(406, url -> Ref.put(url :: Ref.get(told), told), () -> {
                    foreach (url <- first :: second :: first :: second :: first :: Nil)
                        discard Service.sendTelling(HttpRequest.get(url), "Overpass")
                })
            } with handler Https {
                def request(req, k) =
                    let url = HttpRequest.url(req);
                    Ref.put(url :: Ref.get(sent), sent);
                    let status = if (url == first) 406 else 200;
                    k(Ok(HttpResponse.HttpResponse({url = url, status = status, headers = Map.empty(), body = Net.Body.Text("{}")})))
            };
            (Ref.get(sent), Ref.get(told))
        };
        Assert.assertEq(expected = second :: second :: first :: Nil, sent);
        Assert.assertEq(expected = first :: Nil, told)

    /// A banned question still gets its answer: the walk goes on at the next runner.
    @Test
    def testAWalkPassesABanOnToTheNextRunner(): Unit \ { Assert, IO } =
        let answer = "{\"elements\": []}";
        let banning = List.head(runners());
        let asked = run {
            Overpass.ask("node(1);out;")
        } with handler Https {
            def request(req, k) =
                let url = HttpRequest.url(req);
                let status = if (Some(url) == banning) 406 else 200;
                k(Ok(HttpResponse.HttpResponse({url = url, status = status, headers = Map.empty(), body = Net.Body.Text(answer)})))
        };
        Assert.assertEq(expected = Ok(answer), asked)

    /// A runner that stopped short is not asked its second time: the walk goes on at the
    /// next runner's first, and a runner that answered nothing keeps its second.
    @Test
    def testARunnerThatStoppedShortIsLeftForTheNext(): Unit \ Assert =
        let first = "https://overpass-api.de/api/interpreter";
        let second = "https://overpass.private.coffee/api/interpreter";
        let rest = (first, 2) :: (second, 1) :: (second, 2) :: Nil;
        Assert.assertEq(expected = (second, 1) :: (second, 2) :: Nil, Overpass.onward(first, rest))

    /// An answer is kept as the runner spelled it, once it is JSON at all — and an
    /// HTML page behind a 200 is not. The refusal names the service that said it.
    @Test
    def testABodyIsKeptAsTheRunnerSpelledIt(): Unit \ Assert =
        let answer = "{\"elements\": []}";
        match Service.kept(answer, "Overpass") {
            case Ok(text) => Assert.assertTrue(text == answer)
            case Err(_)   => Assert.assertTrue(false)
        };
        match Service.kept("<html><body>504 Gateway Timeout</body></html>", "Overpass") {
            case Ok(_)        => Assert.assertTrue(false)
            case Err(problem) => Assert.assertTrue(problem == "Overpass answered with something that is not JSON")
        }
}
