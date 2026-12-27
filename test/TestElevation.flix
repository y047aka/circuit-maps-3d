/// The heights, as far as they are readable without asking: the form a batch of places is
/// asked with, the reading of what USGS 3DEP answers, and the kept file written and read
/// back. Which heights a survey's points are given is `TestSurvey`'s.
pub mod TestElevation {

    import java.awt.image.BufferedImage
    import java.awt.image.RenderedImage
    import java.io.ByteArrayOutputStream
    import java.io.OutputStream
    import java.lang.{Double => JDouble}
    import javax.imageio.ImageIO

    use Geodesy.Place
    use Net.HttpRequest
    use Net.HttpResponse
    use Net.Https.Https

    def places(): List[Place] =
        {lat = 30.1335278, lon = -97.6422583} :: {lat = 30.13, lon = -97.64} :: Nil

    def sample(at: Int32, value: String): String =
        "{\"location\":{\"x\":-97.64,\"y\":30.13,\"spatialReference\":{\"wkid\":4326}},\"locationId\":${at},\"value\":\"${value}\",\"rasterId\":116248,\"resolution\":1}"

    def answer(samples: List[String]): String =
        "{\"samples\":[${String.intercalate(",", samples)}]}"

    // ------------------------------------------------------------------ the asking

    @Test
    def testAPlaceIsAskedAtTheDegreesItIsKeptUnder(): Unit \ Assert =
        let form = Elevation.ArcGis.form(places());
        Assert.assertTrue(String.startsWith({prefix = "geometry=%7B%22points%22%3A%5B%5B-97.6422583%2C30.1335278%5D%2C%5B-97.64%2C30.13%5D%5D"}, form));
        Assert.assertTrue(String.contains({substr = "&geometryType=esriGeometryMultipoint&"}, form));
        Assert.assertTrue(String.endsWith({suffix = "&f=json"}, form))

    @Test
    def testSamplesAreMatchedByTheIndexTheyWereAskedAt(): Unit \ Assert =
        // The service may answer in any order; a sample belongs to the place it was asked
        // for, not to the place standing where it came back.
        match Elevation.ArcGis.samplesOf("USGS 3DEP", places(), answer(sample(1, "163.531250000") :: sample(0, "154.860992432") :: Nil)) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "the answer was refused: ${problem}")
            case Ok(read) =>
                Assert.assertTrue(List.map(each -> each#metres, read) == 154.860992432 :: 163.53125 :: Nil);
                Assert.assertTrue(List.map(each -> spelled(each#place), read) == List.map(spelled, places()));
                Assert.assertTrue(List.map(each -> each#resolution, read) == 1.0 :: 1.0 :: Nil)
        }

    @Test
    def testAPlaceWithNoHeightRefusesTheBatch(): Unit \ Assert =
        // `NoData` is a place outside the model, and a missing sample a place the service
        // dropped: either is a height the geometry cannot be drawn without.
        Assert.assertTrue(refused("holds no height at [-97.64,30.13]", Elevation.ArcGis.samplesOf("USGS 3DEP", places(), answer(sample(0, "154.8") :: sample(1, "NoData") :: Nil))));
        Assert.assertTrue(refused("answered no sample for [-97.64,30.13]", Elevation.ArcGis.samplesOf("USGS 3DEP", places(), answer(sample(0, "154.8") :: Nil))));
        // ArcGIS refuses a request as 200 with an `error` member.
        Assert.assertTrue(refused("refused the request", Elevation.ArcGis.samplesOf("USGS 3DEP", places(), "{\"error\":{\"code\":400,\"message\":\"Unable to complete operation.\"}}")))

    @Test
    def testAResolutionLeftOutIsNoMissingHeight(): Unit \ Assert =
        let bare = "{\"samples\":[{\"locationId\":0,\"value\":\"154.8\"},{\"locationId\":1,\"value\":\"155.1\"}]}";
        match Elevation.ArcGis.samplesOf("USGS 3DEP", places(), bare) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(read)     => Assert.assertTrue(List.map(each -> each#resolution, read) == 0.0 :: 0.0 :: Nil)
        }

    @Test
    def testAPartialArcGisAnswerKeepsTheOtherHeights(): Unit \ Assert =
        let read = Elevation.ArcGis.samplesPartial("USGS 3DEP", places(), answer(sample(0, "154.8") :: sample(1, "NoData") :: Nil));
        Assert.assertEq(expected = 154.8 :: Nil, List.map(each -> each#metres, read#samples));
        Assert.assertTrue(String.contains({substr = "holds no height"}, Option.getWithDefault("", read#problem)))

    /// Asked round a circuit, a place without a height is told and passed, whether the
    /// answer says so or leaves the place out; but only an answer holding the anchor's
    /// height is taken to say so.
    @Test
    def testAnArcGisModelsHolesAreToldRoundACircuit(): Unit \ Assert =
        let anchor = {lon = 11.7, lat = 44.3};
        let read = samples -> Elevation.ArcGis.samplesAround("RER", anchor, places(), answer(samples));
        let told = batch -> (batchMetres(batch), List.map(Elevation.keyOf, batch#without), batch#problem);
        Assert.assertTrue(told(read(sample(0, "154.8") :: sample(1, "NoData") :: sample(2, "40.2") :: Nil)) == (154.8 :: Nil, "[-97.64,30.13]" :: Nil, None));
        Assert.assertTrue(told(read(sample(2, "40.2") :: sample(0, "154.8") :: Nil)) == (154.8 :: Nil, "[-97.64,30.13]" :: Nil, None));
        let unsure = read(sample(0, "154.8") :: Nil);
        Assert.assertTrue(List.isEmpty(unsure#samples) and List.isEmpty(unsure#without) and Option.nonEmpty(unsure#problem))

    @Test
    def testPlacesASourceLeavesOutAreKeptAndNotAskedAgain(): Unit \ Assert =
        let at = List.map(i -> {lon = Int32.toFloat64(i), lat = 0.0}, List.range(0, 6));
        let have = {samples = {place = {lon = 0.0, lat = 0.0}, metres = 1.0, resolution = 1.0} :: Nil, without = {lon = 1.0, lat = 0.0} :: Nil};
        let odd = (place: Place) -> place#lon == 3.0 or place#lon == 5.0;
        let (outcome, asked) = region rc {
            let asked: Ref[List[Float64], rc] = Ref.fresh(rc, Nil);
            let outcome = Elevation.gatheredAround(at, have, 2, some -> {
                Ref.put(List.append(Ref.get(asked), List.map(place -> place#lon, some)), asked);
                {
                    samples = List.filter(place -> not odd(place), some) |> List.map(place -> {place = place, metres = 2.0, resolution = 1.0}),
                    without = List.filter(odd, some),
                    problem = None
                }
            }, _ -> Ok(()));
            (outcome, Ref.get(asked))
        };
        Assert.assertEq(expected = 2.0 :: 3.0 :: 4.0 :: 5.0 :: Nil, asked);
        match outcome {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(found) =>
                Assert.assertEq(expected = 0.0 :: 2.0 :: 4.0 :: Nil, List.map(each -> each#place#lon, found#samples));
                Assert.assertEq(expected = 1.0 :: 3.0 :: 5.0 :: Nil, List.map(place -> place#lon, found#without));
                // Written and read back, the two are still told apart.
                match Elevation.read(Elevation.writtenFound(Elevation.datasetOf(Elevation.Source.EmiliaRomagnaDtm), found)) {
                    case Err(problem) => Assert.assertTrueWithMsg(false, problem)
                    case Ok(kept)     => Assert.assertEq(expected = List.map(Elevation.keyOf, found#without), List.map(Elevation.keyOf, kept#without))
                }
        }

    @Test
    def testAPartialIgnAnswerKeepsTheOtherHeights(): Unit \ Assert =
        let read = Elevation.Geopf.samplesPartial(places(), "{\"elevations\": [52.92, -99999]}");
        Assert.assertEq(expected = 52.92 :: Nil, List.map(each -> each#metres, read#samples));
        Assert.assertTrue(String.contains({substr = "holds no height"}, Option.getWithDefault("", read#problem)))

    @Test
    def testAKeptDatasetIsKnownByItsService(): Unit \ Assert =
        // The smoothing a kept file is given follows from the source it names, so every
        // source is found again from its own dataset, and no two share a service.
        Assert.assertTrue(List.forAll(source -> Elevation.sourceOf(Elevation.datasetOf(source)) == Some(source), Elevation.sources()));
        Assert.assertTrue(Elevation.sourceOf({name = "n", license = "l", attribution = None, datum = "d", service = "https://example.org"}) == None)

    // ---------------------------------------------------------------- the other sources

    @Test
    def testRequestEstimatesFollowEachProvidersBatching(): Unit \ Assert =
        Assert.assertEq(expected = Some(200), Elevation.requestSize(Elevation.Source.Usgs3dep));
        Assert.assertEq(expected = Some(25), Elevation.requestSize(Elevation.Source.IgnLidarHd));
        Assert.assertEq(expected = Some(1), Elevation.requestSize(Elevation.Source.GsiDem));
        Assert.assertEq(expected = None, Elevation.requestSize(Elevation.Source.PmspLidar2017));
        Assert.assertEq(expected = Some(55), Elevation.requestEstimate(Elevation.Source.Usgs3dep, 10869));
        Assert.assertEq(expected = Some(4287), Elevation.requestEstimate(Elevation.Source.GsiDem, 4287));
        Assert.assertEq(expected = None, Elevation.requestEstimate(Elevation.Source.PmspLidar2017, 100));
        Assert.assertEq(expected = Some(0), Elevation.requestEstimate(Elevation.Source.PmspLidar2017, 0))

    @Test
    def testIgnFranceAnswersOneHeightPerPlaceInOrder(): Unit \ Assert =
        Assert.assertTrue(String.contains({substr = "?lon=-97.6422583%7C-97.64&lat=30.1335278%7C30.13&resource=ign_lidar_hd_mnt_mono_wld"}, Elevation.Geopf.urlOf(places())));
        match Elevation.Geopf.samplesOf(places(), "{\"elevations\": [52.92, 55.39]}") {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(read)     => Assert.assertTrue(List.map(each -> each#metres, read) == 52.92 :: 55.39 :: Nil)
        };
        // A place the model holds nothing for comes back as -99999.
        Assert.assertTrue(refused("holds no height at [-97.64,30.13]", Elevation.Geopf.samplesOf(places(), "{\"elevations\": [52.92, -99999]}")));
        Assert.assertTrue(refused("gave 1 heights for 2 places", Elevation.Geopf.samplesOf(places(), "{\"elevations\": [52.92]}")))

    @Test
    def testGsiAnswersAHeightAndTheModelItWasReadOff(): Unit \ Assert =
        let at = {lat = 35.371955, lon = 138.926737};
        match Elevation.Gsi.sampleOf(at, "{\"elevation\":580.9,\"hsrc\":\"1m\\uff08\\u30ec\\u30fc\\u30b6\\uff09\"}") {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(read)     => Assert.assertTrue(read#metres == 580.9 and read#resolution == 1.0)
        };
        Assert.assertTrue(refused("holds no height", Elevation.Gsi.sampleOf(at, "{\"elevation\":\"-----\",\"hsrc\":\"-----\"}")))

    @Test
    def testIcgcAnswersThePixelAtThePlaceAsLinesOfText(): Unit \ Assert =
        let at = {lat = 41.571101, lon = 2.262122};
        // Latitude first, the place at the middle of a box a thousandth of a degree across.
        Assert.assertTrue(String.contains({substr = "&BBOX=41.5706"}, Elevation.Icgc.urlOf(at)));
        Assert.assertTrue(String.contains({substr = "&WIDTH=101&HEIGHT=101&I=50&J=50&"}, Elevation.Icgc.urlOf(at)));
        match Elevation.Icgc.sampleOf(at, "GetFeatureInfo results:\n\n  Feature 0: \n    x = '2.262122'\n    y = '41.571101'\n    value_0 = '120.43'\n") {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(read)     => Assert.assertTrue(read#metres == 120.43 and read#resolution == 0.5)
        };
        Assert.assertTrue(refused("holds no height", Elevation.Icgc.sampleOf(at, "GetFeatureInfo results:\n\n    value_0 = '-9999'\n")))

    @Test
    def testIcgcHeightsOfAnotherSurveyAreNotReused(): Unit \ Assert =
        // The survey of 2008-2011 was kept under the service's bare address.
        let dataset = Elevation.datasetOf(Elevation.Source.IcgcLidar50cm);
        let older = "{\"source\": \"s\", \"license\": \"l\", \"datum\": \"d\", \"service\": \"${Elevation.Icgc.service()}\", \"samples\": [{\"lon\":2.26,\"lat\":41.57,\"metres\":120.43}]}";
        match Elevation.keptFromText(dataset, older) {
            case Err(problem) => Assert.fail(problem)
            case Ok(samples)  => Assert.assertTrue(List.isEmpty(samples))
        }

    @Test
    def testIcgcNoResultsIsNotRetried(): Unit \ {Assert, IO} =
        let at = {lat = 35.0, lon = 139.0};
        let sent = region rc {
            let sent = Ref.fresh(rc, 0);
            discard run {
                Elevation.Icgc.samplePartial(at :: Nil)
            } with handler Https {
                def request(req, k) =
                    let url = HttpRequest.url(req);
                    let body = "GetFeatureInfo results:\n\n  Search returned no results.\n";
                    Ref.put(Ref.get(sent) + 1, sent);
                    k(Ok(HttpResponse.HttpResponse({url = url, status = 200, headers = Map.empty(), body = Net.Body.Text(body)})))
            };
            Ref.get(sent)
        };
        Assert.assertEq(expected = 1, sent)

    def pixel(value: String, lon: String, lat: String): String =
        "{\"layerId\":0,\"attributes\":{\"Stretch.Pixel Value\":\"${value}\"},\"geometryType\":\"esriGeometryPoint\",\"geometry\":{\"x\":${lon},\"y\":${lat}}}"

    def pixels(results: List[String]): String =
        "{\"results\":[${String.intercalate(",", results)}]}"

    @Test
    def testWallonieIsAskedManyPlacesOnAMapThatHoldsThem(): Unit \ Assert =
        let form = Elevation.Wallonie.form({lat = 50.437, lon = 5.97} :: {lat = 50.4375, lon = 5.971} :: Nil);
        Assert.assertTrue(String.startsWith({prefix = "geometry=%7B%22points%22%3A%5B%5B5.97%2C50.437%5D%2C%5B5.971%2C50.4375%5D%5D"}, form));
        Assert.assertTrue(String.contains({substr = "&geometryType=esriGeometryMultipoint&"}, form));
        Assert.assertTrue(String.contains({substr = "&tolerance=0&mapExtent=5.9695"}, form));
        Assert.assertTrue(String.contains({substr = "&returnGeometry=true&"}, form));
        Assert.assertEq(expected = Some(110), Elevation.requestEstimate(Elevation.Source.WalloniaMnt, 10965))

    @Test
    def testWallonieAnswersThePixelEachPlaceStandsIn(): Unit \ Assert =
        let asked = {lat = 50.437, lon = 5.97} :: {lat = 50.4375, lon = 5.971} :: Nil;
        // The degrees come back through the model's grid.
        let first = pixel("381.567505", "5.9700000000000006", "50.437000000926005");
        let second = pixel("388.463135", "5.971000000000001", "50.437500000926001");
        let whole = Elevation.Wallonie.samplesPartial(asked, pixels(first :: second :: Nil));
        Assert.assertEq(expected = None, whole#problem);
        Assert.assertEq(expected = 381.567505 :: 388.463135 :: Nil, List.map(each -> each#metres, whole#samples));
        Assert.assertTrue(List.forAll(each -> each#resolution == 0.5, whole#samples));
        let refusedAs = (phrase, count, text) -> {
            let read = Elevation.Wallonie.samplesPartial(asked, text);
            List.length(read#samples) == count and Option.exists(String.contains({substr = phrase}), read#problem)
        };
        // A place outside Wallonia ends the answer there: what came before it is kept.
        Assert.assertTrue(refusedAs("holds no height at [5.971,50.4375]", 1, pixels(first :: Nil)));
        Assert.assertTrue(refusedAs("holds no height at [5.97,50.437]", 0, pixels(Nil)));
        // A height read at another place is not taken for this one's.
        Assert.assertTrue(refusedAs("holds no height at [5.97,50.437]", 0, pixels(second :: first :: Nil)));
        Assert.assertTrue(refusedAs("answered no results", 0, "{\"error\":{\"code\":400}}"))

    @Test
    def testAGsiTileIsTheOneAPlaceStandsOn(): Unit \ Assert =
        let suzuka = {lon = 136.524798, lat = 34.841233};
        Assert.assertEq(expected = "https://cyberjapandata.gsi.go.jp/xyz/dem5a_png/15/28810/12996.png", Elevation.GsiTiles.urlOf("dem5a_png", 15, Elevation.GsiTiles.tileOf(15, suzuka)));
        // DEM1A's coarser tile and its own, three of DEM5's and one of DEM10B's.
        Assert.assertEq(expected = Some(6), Elevation.requestsFor(Elevation.Source.GsiTiles, suzuka :: suzuka :: Nil));
        Assert.assertEq(expected = Some(0), Elevation.requestsFor(Elevation.Source.GsiTiles, Nil))

    @Test
    def testAGsiPixelIsAHeightInHundredthsOrNone(): Unit \ Assert =
        Assert.assertEq(expected = Some(33.1), Elevation.GsiTiles.metresOf(0x000cee));
        Assert.assertEq(expected = Some(33.1), Elevation.GsiTiles.metresOf(-16777216 + 0x000cee));
        Assert.assertEq(expected = Some(-0.01), Elevation.GsiTiles.metresOf(0xffffff));
        Assert.assertEq(expected = None, Elevation.GsiTiles.metresOf(0x800000))

    /// A tile painted `colour` all over, as PNG.
    def painted(colour: Int32): Vector[Int8] \ IO =
        let image = new BufferedImage(256, 256, BufferedImage.TYPE_INT_RGB);
        List.range(0, 256 * 256) |> List.forEach((at: Int32) -> image.setRGB(Int32.remainder(at, 256), at / 256, colour));
        let out = new ByteArrayOutputStream();
        let picture: RenderedImage = checked_cast(image);
        let sink: OutputStream = checked_cast(out);
        discard ImageIO.write(picture, "png", sink);
        Array.toVector(out.toByteArray())

    def modelNamed(url: String): String =
        String.stripPrefix({substr = "https://cyberjapandata.gsi.go.jp/xyz/"}, url) |> Option.getWithDefault(url) |> String.takeWhile(c -> c != '/')

    /// The models a place's tiles were asked of, in order, where `store` holds one tile of
    /// each it names, and what was read of `at`.
    def readOffTiles(at: Place, store: Map[String, Vector[Int8]]): (List[String], Elevation.SampleBatch) \ IO =
        region rc {
            let sent = Ref.fresh(rc, Nil);
            let batch = run {
                Elevation.GsiTiles.samplePartial(at :: Nil)
            } with handler Https {
                def request(req, k) = {
                    let url = HttpRequest.url(req);
                    Ref.put(modelNamed(url) :: Ref.get(sent), sent);
                    let (status, body) = match Map.get(modelNamed(url), store) {
                        case Some(bytes) => (200, bytes)
                        case None        => (404, Vector.empty())
                    };
                    k(Ok(HttpResponse.HttpResponse({url = url, status = status, headers = Map.empty(), body = Net.Body.Bytes(body)})))
                }
            };
            (List.reverse(Ref.get(sent)), batch)
        }

    @Test
    def testAGsiPlaceIsReadOffTheBestModelThatHoldsIt(): Unit \ {Assert, IO} =
        let at = {lon = 136.524798, lat = 34.841233};
        // DEM1A does not reach here, DEM5A holds water, and DEM5B is not there either.
        let (asked, batch) = readOffTiles(at, Map#{"dem5a_png" => painted(0x800000), "dem5c_png" => painted(0x000cee)});
        Assert.assertEq(expected = "dem1a_png" :: "dem5a_png" :: "dem5b_png" :: "dem5c_png" :: Nil, asked);
        Assert.assertEq(expected = None, batch#problem);
        Assert.assertTrue(List.map(each -> (each#metres, each#resolution), batch#samples) == (33.1, 5.0) :: Nil);
        // Where every model is without a height, the place is named rather than left out.
        let (_, none) = readOffTiles(at, Map.empty());
        Assert.assertTrue(List.isEmpty(none#samples) and Option.exists(String.contains({substr = "hold no height at [136.524798,34.841233]"}), none#problem))

    @Test
    def testAGsiTileThatIsNoPictureIsRefused(): Unit \ {Assert, IO} =
        let model = {name = "dem5a_png", zoom = 15, resolution = 5.0};
        Assert.assertTrue(refused("no picture", Elevation.GsiTiles.samplesOf(model, Nil, Vector#{1i8, 2i8, 3i8})))

    @Test
    def testUtmIsTheGridSirgas2000WritesSaoPauloOn(): Unit \ Assert =
        // Read off PROJ (EPSG:4326 to EPSG:31983) for the same degrees.
        let near = (grid, east, north) -> Float64.abs(grid#east - east) < 0.001 and Float64.abs(grid#north - north) < 0.001;
        Assert.assertTrue(near(Geodesy.Utm.gridOf(23, true, {lon = -46.7001274, lat = -23.7032239}), 326666.6421, 7377596.0670));
        Assert.assertTrue(near(Geodesy.Utm.gridOf(23, true, {lon = -45.0, lat = -23.0}), 500000.0, 7456480.2365));
        Assert.assertTrue(near(Geodesy.Utm.gridOf(23, true, {lon = -47.9, lat = -20.1}), 196737.2863, 7774813.5480))

    @Test
    def testPmspListsItsTilesAPageAtATime(): Unit \ Assert =
        let page = "<ListBucketResult><NextContinuationToken>1HX+e/l=</NextContinuationToken><Contents><Key>MDS_color_2122-211.laz</Key><ETag>&quot;26-6&quot;</ETag><Size>4</Size></Contents><Contents><Key>readme.txt</Key></Contents><Contents><Key>MDS_color_2122-212.laz</Key><ETag>&quot;96&quot;</ETag></Contents></ListBucketResult>";
        match Elevation.Pmsp.listedOn(page) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(tiles)    => Assert.assertTrue(List.map(each -> (each#name, each#etag), tiles) == ("MDS_color_2122-211.laz", "26-6") :: ("MDS_color_2122-212.laz", "96") :: Nil)
        };
        Assert.assertTrue(refused("lists a.laz without an ETag", Elevation.Pmsp.listedOn("<Contents><Key>a.laz</Key></Contents>")));
        Assert.assertTrue(Elevation.Pmsp.continuationOf(page) == Some("1HX+e/l="));
        Assert.assertTrue(Elevation.Pmsp.continuationOf("<ListBucketResult><Contents><Key>a.laz</Key></Contents></ListBucketResult>") == None)

    @Test
    def testPmspReadsATilesExtentOffItsHeader(): Unit \ Assert =
        let head = header(0.01 :: 0.01 :: 0.001 :: 0.0 :: 0.0 :: 0.0 :: 319339.5 :: 319234.25 :: 7344542.0 :: 7344056.0 :: Nil);
        match Elevation.Pmsp.tileOf("t.laz", head) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(tile) =>
                Assert.assertTrue(tile#west == 319234.25 and tile#east == 319339.5 and tile#south == 7344056.0 and tile#north == 7344542.0);
                Assert.assertTrue(tile#scale == (0.01, 0.01, 0.001))
        };
        Assert.assertTrue(refused("sent 100 bytes of t.laz's header", Elevation.Pmsp.tileOf("t.laz", Vector.repeat(100, 0i8))))

    @Test
    def testPmspReadsAPlaceAsTheMedianOfTheNearestGroundAndWidensUnderABridge(): Unit \ Assert =
        let at = {lon = -46.7001274, lat = -23.7032239};
        let grid = Geodesy.Utm.gridOf(23, true, at);
        let near = (east, north, up) -> {east = grid#east + east, north = grid#north + north, up = up};
        let read = returns -> Elevation.Pmsp.heightAt(Elevation.Pmsp.radii(), Elevation.Pmsp.cellsOf(returns), at, grid);
        // The return 1.2 m off is left out while any stands within 1 m.
        match read(near(0.5, 0.0, 780.0) :: near(0.0, -0.9, 781.0) :: near(0.3, 0.3, 783.5) :: near(0.0, 1.2, 700.0) :: Nil) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(sample)   => Assert.assertTrue(sample#metres == 781.0 and sample#resolution == 1.0)
        };
        match read(near(1.2, 0.0, 760.0) :: near(-1.4, 0.0, 761.0) :: Nil) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(sample)   => Assert.assertTrue(sample#metres == 760.5 and sample#resolution == 1.5)
        };
        Assert.assertTrue(refused("holds no ground return within 1.5 m of [-46.7001274,-23.7032239]", read(near(1.6, 0.0, 760.0) :: Nil)));
        // The surroundings are read further out, off the nearest circle holding any, and no
        // otherwise than the lap where the lap's own circles hold one.
        let wide = returns -> Elevation.Pmsp.heightAt(Elevation.Pmsp.wideRadii(), Elevation.Pmsp.cellsOf(returns), at, grid)
            |> Result.map(sample -> (sample#metres, sample#resolution));
        Assert.assertTrue(wide(near(0.5, 0.0, 780.0) :: near(2.0, 0.0, 700.0) :: Nil) == Ok((780.0, 1.0)));
        Assert.assertTrue(wide(near(-17.0, 17.0, 760.0) :: near(6.9, -6.9, 755.0) :: near(9.9, 0.0, 757.0) :: Nil) == Ok((756.0, 10.0)));
        Assert.assertTrue(wide(near(-17.0, 17.0, 760.0) :: Nil) == Ok((760.0, 25.0)));
        Assert.assertTrue(refused("within 25 m of", wide(near(0.0, 25.1, 760.0) :: Nil)))

    def pmspTile(name: String, grid: Geodesy.Utm.Grid): Elevation.Pmsp.Tile =
        {
            name = name,
            scale = (1.0, 1.0, 1.0),
            offset = (0.0, 0.0, 0.0),
            west = grid#east - 0.1,
            east = grid#east + 0.1,
            south = grid#north - 0.1,
            north = grid#north + 0.1
        }

    /// The headers read for a listing of `listed` where `have` is kept and `failing` cannot
    /// be read: what came of it, the tiles asked for, and the index as each keeping left it.
    def indexing(listed: List[(String, String)], have: List[(String, String)], failing: String): (Result[String, List[String]], List[String], List[List[(String, String)]]) =
        let grid = {east = 0.0, north = 0.0};
        region rc {
            let asked: Ref[List[String], rc] = Ref.fresh(rc, Nil);
            let kept: Ref[List[List[(String, String)]], rc] = Ref.fresh(rc, Nil);
            let outcome = Elevation.Pmsp.indexed(
                List.map(match (name, etag) -> {name = name, etag = etag}, listed),
                List.map(match (name, etag) -> {etag = etag, tile = pmspTile(name, grid)}, have),
                name -> {
                    Ref.put(name :: Ref.get(asked), asked);
                    if (name == failing) Err("no header") else Ok(pmspTile(name, grid))
                },
                index -> {
                    Ref.put(List.map(each -> (each#tile#name, each#etag), index) :: Ref.get(kept), kept);
                    Ok(())
                }
            );
            (Result.map(List.map(tile -> tile#name), outcome), List.reverse(Ref.get(asked)), List.reverse(Ref.get(kept)))
        }

    @Test
    def testPmspReadsOnlyTheHeadersTheBucketHasChanged(): Unit \ Assert =
        let listed = ("a", "1") :: ("b", "2") :: ("c", "3") :: Nil;
        // Nothing moved: nothing is asked and nothing is written.
        Assert.assertTrue(indexing(listed, listed, "") == (Ok("a" :: "b" :: "c" :: Nil), Nil, Nil));
        // One changed, one new, and one gone.
        Assert.assertTrue(indexing(listed, ("a", "1") :: ("b", "0") :: ("z", "9") :: Nil, "")
            == (Ok("a" :: "b" :: "c" :: Nil), "b" :: "c" :: Nil, listed :: Nil));
        Assert.assertTrue(indexing(listed, List.append(listed, ("z", "9") :: Nil), "")
            == (Ok("a" :: "b" :: "c" :: Nil), Nil, listed :: Nil))

    @Test
    def testPmspKeepsTheHeadersReadBeforeOneFails(): Unit \ Assert =
        let listed = List.range(0, 45) |> List.map(i -> ("t${i}", "e"));
        let (outcome, asked, kept) = indexing(listed, Nil, "t42");
        Assert.assertTrue(refused("no header (42 of 45 tile headers are kept", outcome));
        Assert.assertEq(expected = 43, List.length(asked));
        Assert.assertEq(expected = 20 :: 40 :: 42 :: Nil, List.map(List.length, kept));
        // The next run goes on from what was kept.
        let (_, rest, _) = indexing(listed, List.take(42, listed), "");
        Assert.assertEq(expected = "t42" :: "t43" :: "t44" :: Nil, rest)

    @Test
    def testPmspHeadersReadBackAsTheyWereKept(): Unit \ Assert =
        let tile = {name = "a.laz", scale = (0.01, 0.01, 0.001), offset = (0.0, -0.5, 1.0e-4), west = 319234.25, east = 319339.51, south = 7344056.123456789, north = 12345678.912};
        let text = Elevation.Pmsp.writtenIndex({etag = "26-6", tile = tile} :: Nil);
        match Elevation.Pmsp.readIndex(text) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(index) =>
                let said = each -> (each#etag, each#tile#name, each#tile#scale, each#tile#offset, each#tile#west :: each#tile#east :: each#tile#south :: each#tile#north :: Nil);
                Assert.assertTrue(List.map(said, index) == said({etag = "26-6", tile = tile}) :: Nil)
        };
        Assert.assertTrue(refused("tile 1 is not whole", Elevation.Pmsp.readIndex("{\"tiles\": [{\"name\": \"a.laz\"}]}")))

    def pmspReturn(grid: Geodesy.Utm.Grid, up: Float64): Elevation.Pmsp.Return =
        {east = grid#east, north = grid#north, up = up}

    @Test
    def testPmspCheckpointsEachPlaceBeforeALaterTileFails(): Unit \ Assert =
        let at1 = {lon = -46.7001274, lat = -23.7032239};
        let at2 = {lon = -46.7002274, lat = -23.7032239};
        let at3 = {lon = -46.7003274, lat = -23.7032239};
        let grid1 = Geodesy.Utm.gridOf(23, true, at1);
        let grid2 = Geodesy.Utm.gridOf(23, true, at2);
        let grid3 = Geodesy.Utm.gridOf(23, true, at3);
        let tile1 = pmspTile("a.laz", grid1);
        let tile2 = pmspTile("b.laz", grid2);
        let tile3 = pmspTile("c.laz", grid3);
        let readTile: Elevation.Pmsp.Tile -> Result[String, List[Elevation.Pmsp.Return]] = tile -> match tile#name {
            case "a.laz" => Ok(pmspReturn(grid1, 760.0) :: Nil)
            case "b.laz" => Ok(pmspReturn(grid2, 761.0) :: Nil)
            case _       => Err("tile C failed")
        };
        let (outcome, kept, count) = region rc {
            let kept: Ref[List[Float64], rc] = Ref.fresh(rc, Nil);
            let count: Ref[Int32, rc] = Ref.fresh(rc, 0);
            let outcome = Elevation.Pmsp.samplePlacesWithReader(
                Elevation.Pmsp.radii(),
                (at1, grid1) :: (at2, grid2) :: (at3, grid3) :: Nil,
                tile1 :: tile2 :: tile3 :: Nil,
                readTile,
                (samples: List[Elevation.Sample]) -> {
                    Ref.put(List.map(metresOf, samples), kept);
                    Ref.put(Ref.get(count) + 1, count);
                    Ok(())
                }
            );
            (outcome, Ref.get(kept), Ref.get(count))
        };
        Assert.assertEq(expected = 2, count);
        Assert.assertEq(expected = 760.0 :: 761.0 :: Nil, kept);
        Assert.assertEq(expected = Some("tile C failed"), batchProblem(outcome));
        Assert.assertEq(expected = 760.0 :: 761.0 :: Nil, batchMetres(outcome))

    /// A LAS header's opening: zeros, but for the ten little-endian doubles from byte 131 on.
    def header(doubles: List[Float64]): Vector[Int8] =
        let bytes = List.flatMap(x -> {
            let bits = JDouble.doubleToRawLongBits(x);
            List.map(i -> Int32.truncateToInt8(Int64.clampToInt32(min = Int32.minValue(), max = Int32.maxValue(), Int64.bitwiseAnd(Int64.rightShift(bits, 8 * i), 255i64))), List.range(0, 8))
        }, doubles);
        Vector.append(Vector.append(Vector.repeat(131, 0i8), List.toVector(bytes)), Vector.repeat(16, 0i8))

    // ---------------------------------------------------------------- the asking

    /// A refusal is not asked past; a source's own wait is kept to; and a request that
    /// could be mended is asked three times and no more.
    @Test
    def testASourceIsAskedAgainOnlyWhereItLeavesRoomTo(): Unit \ Assert =
        let failed = (status, after) -> {status = status, after = after, problem = "p"};
        let seconds = (failure, attempt) -> Elevation.waitBefore(failure, attempt) |> Option.map(wait -> Time.Duration.toMillis(wait) / 1000i64);
        Assert.assertEq(expected = None, seconds(failed(Some(403), None), 1));
        Assert.assertEq(expected = None, seconds(failed(Some(400), None), 1));
        Assert.assertEq(expected = Some(30i64), seconds(failed(Some(429), None), 1));
        Assert.assertEq(expected = Some(5i64), seconds(failed(Some(429), Some(5)), 1));
        Assert.assertEq(expected = Some(8i64), seconds(failed(Some(429), Some(5)), 2));
        Assert.assertEq(expected = None, seconds(failed(Some(503), Some(3600)), 1));
        Assert.assertEq(expected = Some(4i64), seconds(failed(Some(504), None), 1));
        Assert.assertEq(expected = Some(8i64), seconds(failed(None, None), 2));
        Assert.assertEq(expected = None, seconds(failed(None, None), 3));
        Assert.assertEq(expected = None, seconds(failed(Some(503), Some(-1)), 1))

    @Test
    def testARetryAfterIsReadHoweverItIsSpelled(): Unit \ {Assert, IO} =
        Assert.assertEq(expected = Some(5), Service.retryAfterAt(Map#{"retry-after" => "5" :: Nil}, 0i64));
        Assert.assertEq(expected = Some(5), Service.retryAfterAt(Map#{"Retry-After" => "5" :: Nil}, 0i64));
        Assert.assertEq(expected = Some(60), Service.retryAfterAt(Map#{"Retry-After" => "Wed, 21 Oct 2026 07:28:00 GMT" :: Nil}, 1792567620000i64));
        Assert.assertEq(expected = Some(60), Service.retryAfterAt(Map#{"Retry-After" => "Wed, 21 Oct 2026 07:28:00 GMT" :: Nil}, 1792567620500i64));
        Assert.assertEq(expected = Some(0), Service.retryAfterAt(Map#{"Retry-After" => "Wed, 21 Oct 2026 07:28:00 GMT" :: Nil}, 1792567680000i64));
        Assert.assertEq(expected = None, Service.retryAfterAt(Map#{"Retry-After" => "not a date" :: Nil}, 0i64));
        Assert.assertEq(expected = None, Service.retryAfterAt(Map#{"Retry-After" => "Wednesday, 21-Oct-26 07:28:00 GMT" :: Nil}, 0i64));
        Assert.assertEq(expected = None, Service.retryAfterAt(Map#{"Retry-After" => "Wed Oct 21 07:28:00 2026" :: Nil}, 0i64));
        Assert.assertEq(expected = None, Service.retryAfterAt(Map#{"Retry-After" => "-1" :: Nil}, 0i64));
        Assert.assertEq(expected = Some(Int32.maxValue()), Service.retryAfterAt(Map#{"Retry-After" => "2147483648" :: Nil}, 0i64));
        Assert.assertEq(expected = None, Service.retryAfterAt(Map.empty(), 0i64))

    /// A place whose height is kept is not asked for, and one the survey no longer walks
    /// is not kept on.
    @Test
    def testOnlyAPlaceWithNoHeightIsAskedFor(): Unit \ Assert =
        let old = {place = {lat = 1.0, lon = 1.0}, metres = 9.0, resolution = 1.0};
        let have = old :: List.map(sampled(7.0), List.take(1, places()));
        let got = Elevation.gathered(places(), have, 1, some -> {
            if (List.map(spelled, some) == List.map(spelled, List.drop(1, places())))
                Elevation.sampleBatch(List.map(sampled(8.0), some))
            else
                Elevation.sampleFailure("asked for a place it had", Nil)
        }, _ -> Ok(()));
        Assert.assertEq(expected = Ok(7.0 :: 8.0 :: Nil), Result.map(List.map(each -> each#metres), got))

    /// A run that fails half way has handed on what it was answered, and says so.
    @Test
    def testARunThatFailsHalfWayKeepsWhatItGot(): Unit \ Assert =
        let (got, kept): (Result[String, List[Elevation.Sample]], List[Float64]) = region rc {
            let kept: Ref[List[Float64], rc] = Ref.fresh(rc, Nil);
            let got = Elevation.gathered(places(), Nil, 1, some ->
                if (List.map(spelled, some) == List.map(spelled, List.take(1, places())))
                    Elevation.sampleBatch(List.map(sampled(7.0), some))
                else
                    Elevation.sampleFailure("answered 503", Nil),
                samples -> { Ref.put(List.map(each -> each#metres, samples), kept); Ok(()) });
            (got, Ref.get(kept))
        };
        Assert.assertTrue(refused("answered 503 (1 of 2 places", got));
        Assert.assertEq(expected = 7.0 :: Nil, kept)

    /// A failure inside a multi-place step does not discard the places already answered.
    @Test
    def testARunThatFailsInsideABatchKeepsTheSuccessfulPart(): Unit \ Assert =
        let (got, kept): (Result[String, List[Elevation.Sample]], List[Float64]) = region rc {
            let kept: Ref[List[Float64], rc] = Ref.fresh(rc, Nil);
            let got = Elevation.gathered(places(), Nil, 2, some ->
                Elevation.sampleFailure("answered 503", List.map(sampled(7.0), List.take(1, some))),
                samples -> { Ref.put(List.map(each -> each#metres, samples), kept); Ok(()) });
            (got, Ref.get(kept))
        };
        Assert.assertTrue(refused("answered 503 (1 of 2 places", got));
        Assert.assertEq(expected = 7.0 :: Nil, kept)

    /// What is kept between steps is kept in the order the places were asked in,
    /// not in the order of the map the heights are held in.
    @Test
    def testWhatIsKeptBetweenStepsKeepsTheAskedOrder(): Unit \ Assert =
        let (got, kept): (Result[String, List[Elevation.Sample]], List[Elevation.Sample]) = region rc {
            let kept: Ref[List[Elevation.Sample], rc] = Ref.fresh(rc, Nil);
            let got = Elevation.gathered(places(), Nil, 1, some -> Elevation.sampleBatch(List.map(sampled(7.0), some)),
                samples -> { Ref.put(samples, kept); Ok(()) });
            (got, Ref.get(kept))
        };
        Assert.assertTrue(Result.isOk(got));
        Assert.assertEq(expected = List.map(spelled, places()), List.map(each -> spelled(each#place), kept))

    def sampled(metres: Float64, at: Place): Elevation.Sample = {place = at, metres = metres, resolution = 1.0}

    def metresOf(sample: Elevation.Sample): Float64 = sample#metres

    def batchMetres(batch: Elevation.SampleBatch): List[Float64] = List.map(metresOf, batch#samples)

    def batchProblem(batch: Elevation.SampleBatch): Option[String] = batch#problem

    // ---------------------------------------------------------------- the kept file

    @Test
    def testTheKeptFileReadsBackAsItWasWritten(): Unit \ Assert =
        let samples = List.map(
            at -> {place = at, metres = 154.860992432, resolution = 1.0},
            places()
        );
        let text = Elevation.written(Elevation.datasetOf(Elevation.Source.Usgs3dep), samples);
        // One sample per line, at the degrees the geometry file spells them in.
        Assert.assertTrue(String.contains({substr = "\n{\"lon\":-97.6422583,\"lat\":30.1335278,\"metres\":154.860992432,\"resolution_m\":1},\n"}, text));
        match Elevation.read(text) {
            case Err(problem) => Assert.assertTrueWithMsg(false, "the kept file was refused: ${problem}")
            case Ok(kept) =>
                Assert.assertTrue(kept#dataset#name == Elevation.datasetOf(Elevation.Source.Usgs3dep)#name);
                Assert.assertTrue(kept#dataset#datum == "NAVD88");
                Assert.assertTrue(Map.get("[-97.64,30.13]", kept#heights) == Some(154.860992432))
        }

    /// What a source's terms ask to be said travels in the kept file and the geometry.
    @Test
    def testASentenceTheTermsAskForIsKept(): Unit \ Assert =
        let dataset = Elevation.datasetOf(Elevation.Source.GsiDem);
        Assert.assertTrue(String.contains({substr = "加工して作成"}, Geometry.Write.heightSource(dataset)));
        match Elevation.read(Elevation.written(dataset, Nil)) {
            case Err(problem) => Assert.assertTrueWithMsg(false, problem)
            case Ok(kept)     => Assert.assertTrue(kept#dataset#attribution == dataset#attribution)
        }

    @Test
    def testANonFiniteKeptHeightIsRefused(): Unit \ Assert =
        let text = "{\"source\": \"s\", \"license\": \"l\", \"datum\": \"d\", \"service\": \"u\", \"samples\": [{\"lon\":0,\"lat\":0,\"metres\":1e999}]}";
        Assert.assertTrue(refused("finite", Elevation.read(text)))

    @Test
    def testASampleMissingItsHeightIsRefusedNotSkipped(): Unit \ Assert =
        let text = "{\"source\": \"s\", \"license\": \"l\", \"datum\": \"d\", \"service\": \"u\", \"samples\": [\n{\"lon\":-97.64,\"lat\":30.13}\n]}";
        Assert.assertTrue(refused("sample 1 is not a place and a height", Elevation.read(text)));
        Assert.assertTrue(refused("names no datum", Elevation.read("{\"source\": \"s\", \"license\": \"l\", \"service\": \"u\", \"samples\": []}")))

    @Test
    def testAMalformedKeptFileIsNotAnEmptyDataset(): Unit \ Assert =
        let dataset = Elevation.datasetOf(Elevation.Source.Usgs3dep);
        Assert.assertTrue(refused("no JSON", Elevation.keptFromText(dataset, "not json")))

    def heightAtLon(lon: Float64, metres: Float64): Elevation.Sample =
        {place = {lon = lon, lat = 47.95}, metres = metres, resolution = 0.5}

    /// Past thirty places IGN reads its model coarser, and a height kept of such a request
    /// is not the one its place is answered with again.
    @Test
    def testIgnIsAskedNoMorePlacesThanItReadsOneByOne(): Unit \ Assert =
        Assert.assertTrue(Elevation.Geopf.batch() <= 30)

    @Test
    def testALapHeightIsReusedOnlyAtThePlaceItWasAskedAt(): Unit \ Assert =
        let lap = heightAtLon(0.21, 50.0) :: heightAtLon(0.2200004, 60.0) :: heightAtLon(0.23, 70.0) :: Nil;
        let merged = Surroundings.Height.mergeSamples(heightAtLon(0.23, 71.0) :: Nil, lap);
        Assert.assertEq(expected = 71.0 :: 50.0 :: Nil, List.map(each -> each#metres, merged))

    @Test
    def testTheCheckHoldsAHeightToItsLastFigure(): Unit \ Assert =
        let kept = heightAtLon(0.21, 50.0) :: heightAtLon(0.22, 60.0) :: heightAtLon(0.23, 70.0) :: Nil;
        Assert.assertTrue(Result.isOk(Elevation.Check.verdict("x", kept, kept)));
        let now = heightAtLon(0.21, 50.0) :: heightAtLon(0.22, 60.01) :: heightAtLon(0.23, 69.5) :: Nil;
        Assert.assertTrue(refused("2 of 3", Elevation.Check.verdict("x", kept, now)));
        Assert.assertTrue(refused("[0.23,47.95]: 70.0 m kept, 69.5 m now", Elevation.Check.verdict("x", kept, now)))

    @Test
    def testTheCheckAsksOneInEveryN(): Unit \ Assert =
        let kept = List.map(at -> heightAtLon(Int32.toFloat64(at), 1.0), List.range(0, 7));
        Assert.assertEq(expected = 0.0 :: 3.0 :: 6.0 :: Nil, List.map(each -> each#place#lon, Elevation.Check.thinned(3, kept)));
        Assert.assertEq(expected = 7, List.length(Elevation.Check.thinned(1, kept)));
        Assert.assertTrue(match Elevation.Check.arguments("spa" :: "--every" :: "0" :: Nil) {
            case Cli.Args.Parsed.Refused(_) => true
            case _                          => false
        })

    def spelled(at: Place): String = Geometry.Write.coordinate(at#lon, at#lat)

    def refused(phrase: String, result: Result[String, a]): Bool =
        match result {
            case Err(problem) => String.contains({substr = phrase}, problem)
            case Ok(_)        => false
        }
}
