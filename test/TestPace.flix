pub mod TestPace {

    import java.lang.System

    use Net.HttpRequest
    use Net.HttpResponse
    use Net.Https.Https
    use Time.Clock

    @Test
    def testServicePaceActuallyWaits(): Unit \ {Assert, IO} =
        let elapsed = Time.Clock.runWithIO(() -> {
            let start = System.currentTimeMillis();
            Service.paced(() -> {
                discard Service.send(HttpRequest.get("https://"), "test");
                discard Service.send(HttpRequest.get("https://"), "test")
            });
            System.currentTimeMillis() - start
        });
        Assert.assertTrue(elapsed >= 3000i64)

    @Test
    def testPaceKeepsBanHandling(): Unit \ {Assert, IO} =
        let first = "https://a.example/";
        let second = "https://b.example/";
        let (sent, told) = region rc {
            let sent = Ref.fresh(rc, Nil);
            let told = Ref.fresh(rc, Nil);
            Time.Clock.runWithIO(() -> {
                let execute = req -> {
                    let url = Net.HttpRequest.url(req);
                    Ref.put(url :: Ref.get(sent), sent);
                    let status = if (url == first) 406 else 200;
                    Ok(HttpResponse.HttpResponse({url = url, status = status, headers = Map.empty(), body = Net.Body.Text("{}")}))
                };
                Service.pacedSparingWith(406, url -> Ref.put(url :: Ref.get(told), told), execute, () -> {
                    foreach (url <- first :: second :: first :: Nil)
                        discard Service.send(HttpRequest.get(url), "test")
                });
                (Ref.get(sent), Ref.get(told))
            })
        };
        Assert.assertEq(expected = second :: first :: Nil, sent);
        Assert.assertEq(expected = first :: Nil, told)
}
