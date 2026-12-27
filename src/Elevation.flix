/// A circuit's surveyed places sampled for their height: the samples kept beside the
/// Overpass answer they were asked for, and the heights a geometry carries point for
/// point beside its degrees.
///
/// The lap's places are `placesOf`'s; surroundings use `Surroundings.Height.places` with
/// the same providers. A height is a source's reading at one of those places, never one
/// interpolated here between two of them. ICGC and GSI answer one place per request, so
/// sampling Barcelona takes some forty minutes and Fuji an hour; a place whose height is
/// kept is not asked again.
///
/// The samples are keyed by the degrees they were asked at, spelled as the geometry file
/// spells them. An answer re-fetched with a node moved leaves that node unsampled, and the
/// survey refuses the circuit by name rather than drawing the old height at the new place.
///
///     nix run .#geometry -- elevation <circuit> [--fetch]
pub mod Elevation {

    use Circuit.Circuit
    use Cli.Args.ArgsError
    use Cli.Args.Outcome
    use Geodesy.Place
    use Overpass.Answer.Answer
    use Sys.Console
    use Time.Clock
    use Util.GetOpt.ArgDescr
    use Util.GetOpt.OptionDescr
    use Util.Json.Json

    /// The sources a circuit's places can be sampled from: each a terrain model of the
    /// bare earth, and each covering one country or one region of it. A model of surfaces
    /// (Copernicus GLO-30) reads grandstands and trees into the lap, and summed COTA's
    /// climbing to 92 m against 3DEP's 66; IGN España's MDT05 is served in whole metres,
    /// terraces a metre high that read as bumps on a level road, so Barcelona's is ICGC's.
    pub enum Source with Eq {
        case Usgs3dep
        case IgnLidarHd
        case IcgcLidar50cm
        case LombardiaDtm5
        case GsiDem
        case GsiTiles
        case WalloniaMnt
        case EmiliaRomagnaDtm
        case PmspLidar2017
        case PmspLidar2017Wide
    }

    /// What a source says of itself, in the kept file and, less the service, in the
    /// geometry. `attribution` is the sentence a source's terms ask for where they ask for
    /// more than its name and its licence.
    pub type alias Dataset = {
        name        = String,
        license     = String,
        attribution = Option[String],
        datum       = String,
        service     = String
    }

    /// Every source, in no order a reader depends on.
    pub def sources(): List[Source] =
        Source.Usgs3dep :: Source.IgnLidarHd :: Source.IcgcLidar50cm :: Source.LombardiaDtm5 :: Source.GsiDem :: Source.GsiTiles :: Source.WalloniaMnt :: Source.EmiliaRomagnaDtm :: Source.PmspLidar2017 :: Source.PmspLidar2017Wide :: Nil

    /// The source a kept dataset was sampled from, known by its service.
    pub def sourceOf(dataset: Dataset): Option[Source] =
        List.find(source -> datasetOf(source)#service == dataset#service, sources())

    pub def datasetOf(source: Source): Dataset = match source {
        case Source.Usgs3dep => {
            name        = "USGS 3D Elevation Program (3DEP), best available",
            license     = "public domain",
            attribution = None,
            datum       = "NAVD88",
            service     = "https://elevation.nationalmap.gov/arcgis/rest/services/3DEPElevation/ImageServer"
        }
        // The licence asks for the source and the date of its last update, or a link to it;
        // the service states no date.
        case Source.IgnLidarHd => {
            name        = "IGN LiDAR HD, MNT (© IGN)",
            license     = "Licence Ouverte 2.0",
            attribution = Some("Source : IGN, LiDAR HD (https://geoservices.ign.fr/lidarhd), données transformées par circuit-maps-3d"),
            datum       = "NGF-IGN69",
            service     = Elevation.Geopf.service()
        }
        case Source.IcgcLidar50cm => {
            name        = "Model d'elevacions del terreny 50 cm, LiDAR 2021-2023 (© Institut Cartogràfic i Geològic de Catalunya)",
            license     = "CC BY 4.0",
            attribution = None,
            datum       = "mean sea level at Alicante",
            service     = Elevation.Icgc.dataset()
        }
        case Source.LombardiaDtm5 => {
            name        = "DTM 5x5 (© Regione Lombardia)",
            license     = "CC BY 4.0",
            attribution = None,
            datum       = "Genova 1942",
            service     = "https://www.cartografia.servizirl.it/arcgis2/rest/services/BaseMap/DTM5_RL_img/ImageServer"
        }
        case Source.GsiDem => {
            name        = "GSI digital elevation model (© 国土地理院)",
            license     = "PDL1.0 (CC BY 4.0 compatible)",
            attribution = Some("出典：「標高API」（国土地理院）（https://maps.gsi.go.jp/development/elevation_s.html）、PDL1.0（https://www.digital.go.jp/resources/open_data/public_data_license_v1.0）。circuit-maps-3d が加工して作成"),
            datum       = "Tokyo Bay mean sea level",
            service     = Elevation.Gsi.service()
        }
        // The same models as `GsiDem`, read off their tiles rather than asked of the API.
        case Source.GsiTiles => {
            name        = "GSI elevation tiles (© 国土地理院)",
            license     = "PDL1.0 (CC BY 4.0 compatible)",
            attribution = Some("出典：「地理院タイル（標高タイル）」（国土地理院）（https://maps.gsi.go.jp/development/ichiran.html）、PDL1.0（https://www.digital.go.jp/resources/open_data/public_data_license_v1.0）。circuit-maps-3d が加工して作成"),
            datum       = "Tokyo Bay mean sea level",
            service     = Elevation.GsiTiles.service()
        }
        case Source.WalloniaMnt => {
            name        = "Relief de la Wallonie, MNT 2021-2022 (© SPW)",
            license     = "CC BY 4.0",
            attribution = None,
            datum       = "Deuxième Nivellement Général",
            service     = Elevation.Wallonie.service()
        }
        // Its metadata (MetasfERa `r_emiro:2022-07-04T145319`) names no vertical datum.
        case Source.EmiliaRomagnaDtm => {
            name        = "DTM 0,5x0,5m - RER 2022 (© Regione Emilia-Romagna)",
            license     = "CC BY 4.0",
            attribution = None,
            datum       = "unstated",
            service     = "https://servizigis.regione.emilia-romagna.it/arcgis/rest/services/public/DtmRER2022/ImageServer"
        }
        // Its licence and vertical datum are not yet confirmed.
        case Source.PmspLidar2017 => {
            name        = "Mapa 3D Digital da Cidade, LiDAR 2017, ground returns (© Prefeitura de São Paulo)",
            license     = "unconfirmed",
            attribution = None,
            datum       = "unstated",
            service     = Elevation.Pmsp.service()
        }
        case Source.PmspLidar2017Wide => {service = Elevation.Pmsp.wideService() | datasetOf(Source.PmspLidar2017)}
    }

    /// How far, in metres, a source's heights are smoothed along a line before it is
    /// thinned (`Survey.smoothed`): nothing, but for a model that stays uneven by a metre
    /// along a level road once its spikes are out. Regione Lombardia's DTM 5x5 is pieced
    /// together from LiDAR, a 20 m model and the topographic database's triangles, and its
    /// seams and triangles read as bumps along Monza's straights.
    pub def smoothingOf(source: Source): Float64 = match source {
        case Source.LombardiaDtm5 => 10.0
        case _                    => 0.0
    }

    /// One place's height above the datum, and the resolution of the model it was read
    /// off, in metres.
    pub type alias Sample = {
        place      = Place,
        metres     = Float64,
        resolution = Float64
    }

    /// A batch of samples, including the samples answered before a failure. Keeping the
    /// partial answer is what lets a later run ask only for the places still missing.
    ///
    /// `without` is the places the source answered it holds no height at, where it was
    /// asked by a reading that leaves them out rather than stopping at the first.
    pub type alias SampleBatch = {
        samples = List[Sample],
        without = List[Place],
        problem = Option[String]
    }

    /// What is known of some places: the heights, and the places the source holds none at.
    pub type alias Found = {
        samples = List[Sample],
        without = List[Place]
    }

    pub def sampleOutcome(problem: Option[String], samples: List[Sample]): SampleBatch =
        {samples = samples, without = Nil, problem = problem}

    pub def sampleBatch(samples: List[Sample]): SampleBatch =
        sampleOutcome(None, samples)

    pub def sampleFailure(problem: String, samples: List[Sample]): SampleBatch =
        sampleOutcome(Some(problem), samples)

    /// The kept samples, read: as they are kept, and their heights by the degrees they
    /// were asked at. `without` is the degrees the source answered it holds no height at.
    pub type alias Kept = {
        dataset = Dataset,
        samples = List[Sample],
        without = List[Place],
        heights = Map[String, Float64]
    }

    /// The heights a geometry carries, one per point of each line: the ones the thinning
    /// kept, since a height is a reason the thinning keeps a point.
    pub type alias Profile = {
        dataset = Dataset,
        outline = List[Float64],
        pitLane = List[Float64]
    }

    // ---------------------------------------------------------------- the places

    /// The places a circuit is sampled at: the answer's nodes in the order it holds them,
    /// then every place the survey walks that no node stands at — the zero a turned lap
    /// opens at, and the places it walks between two nodes `Survey.spacing` apart — each
    /// once.
    pub def placesOf(reading: Answer, geometry: Survey.Geometry): List[Place] =
        let nodes = reading#elements |> List.filter(each -> each#kind == "node") |> List.filterMap(each -> each#at);
        distinctPlaces(List.append(nodes, geometry#walked))

    /// Places in the order they were first asked for, without duplicates. Surroundings
    /// use the same keying as a survey so a shared road and building place is sampled once.
    pub def distinctPlaces(places: List[Place]): List[Place] =
        distinct(places, Set.empty(), Nil)

    def distinct(places: List[Place], seen: Set[String], kept: List[Place]): List[Place] =
        match places {
            case Nil => List.reverse(kept)
            case one :: more =>
                let key = keyOf(one);
                if (Set.memberOf(key, seen)) distinct(more, seen, kept)
                else distinct(more, Set.insert(key, seen), one :: kept)
        }

    pub def keyOf(place: Place): String =
        Geometry.Write.coordinate(place#lon, place#lat)

    /// The height kept for one place, if the kept file has it.
    pub def heightAt(kept: Kept, place: Place): Option[Float64] =
        Map.get(keyOf(place), kept#heights)

    // ---------------------------------------------------------------- the heights

    /// The height of every place a line runs through, out of the kept samples.
    pub def heightsOf(circuit: Circuit, kept: Kept, places: List[Place]): Result[String, List[Float64]] =
        match List.filter(at -> not Map.memberOf(keyOf(at), kept#heights), places) {
            case Nil => Ok(List.filterMap(at -> Map.get(keyOf(at), kept#heights), places))
            case wanting =>
                let first = List.head(wanting) |> Option.map(keyOf) |> Option.getWithDefault("");
                Err(
                    "the kept elevation holds no height for ${List.length(wanting)} of the places the survey walks, the first at ${first}: the answer has moved since it was sampled, and `elevation ${circuit#word} --fetch` samples it again"
                )
        }

    // ---------------------------------------------------------------- the kept file

    /// The kept samples' text, or nothing where the circuit keeps none: a circuit with no
    /// samples is drawn without heights, which is not a failure.
    pub def keptText(circuit: Circuit): Result[String, Option[String]] \ IO =
        let path = Circuit.keptElevation(circuit);
        match Util.Files.exists(path) {
            case Err(problem) => Err("${path}: ${problem}")
            case Ok(false)    => Ok(None)
            case Ok(true)     => Cli.Errors.readFile(path) |> Result.mapErr(problem -> "${problem}") |> Result.map(text -> Some(text))
        }

    /// The kept file as it is written: what the source says of itself, then one sample
    /// per line, in the order the places were asked in.
    pub def written(dataset: Dataset, samples: List[Sample]): String =
        writtenFound(dataset, {samples = samples, without = Nil})

    /// The same with the places the source holds no height at, where there are any, so
    /// that they are told apart from places it was never asked for.
    pub def writtenFound(dataset: Dataset, found: Found): String =
        let attribution = match dataset#attribution {
            case Some(sentence) => "\"attribution\": ${Geometry.Write.text(sentence)}, "
            case None           => ""
        };
        let head = "{\"source\": ${Geometry.Write.text(dataset#name)}, \"license\": ${Geometry.Write.text(dataset#license)}, ${attribution}\"datum\": ${Geometry.Write.text(dataset#datum)}, \"service\": ${Geometry.Write.text(dataset#service)}, \"samples\": [\n";
        let lines = List.map(sampleLine, found#samples) |> String.intercalate(",\n");
        let without =
            if (List.isEmpty(found#without)) ""
            else ", \"without\": [\n${List.map(keyOf, found#without) |> String.intercalate(",\n")}\n]";
        "${head}${lines}\n]${without}}\n"

    def sampleLine(sample: Sample): String =
        let n = Geometry.Write.number;
        "{\"lon\":${n(sample#place#lon)},\"lat\":${n(sample#place#lat)},\"metres\":${n(sample#metres)},\"resolution_m\":${n(sample#resolution)}}"

    /// The kept file, read. Every sample needs its degrees and a finite height; a sample
    /// missing either, or carrying a non-finite height, is a file edited by hand, and is
    /// refused rather than skipped.
    pub def read(text: String): Result[String, Kept] =
        match Util.Json.parse(text) {
            case Err(problem) => Err("the kept elevation is no JSON: ${problem}")
            case Ok(Json.JObject(root)) =>
                forM(
                    name    <- wordAt("source", root);
                    license <- wordAt("license", root);
                    datum   <- wordAt("datum", root);
                    service <- wordAt("service", root);
                    samples <- samplesAt(root);
                    without <- withoutAt(root)
                ) yield {
                    dataset = {name = name, license = license, attribution = Geometry.word("attribution", root), datum = datum, service = service},
                    samples = samples,
                    without = without,
                    heights = samples |> List.map(each -> (keyOf(each#place), each#metres)) |> List.toMap
                }
            case Ok(_) => Err("the kept elevation is no JSON object")
        }

    def wordAt(key: String, root: Map[String, Json]): Result[String, String] =
        Option.toOk("the kept elevation names no ${key}", Geometry.word(key, root))

    def samplesAt(root: Map[String, Json]): Result[String, List[Sample]] =
        match Map.get("samples", root) {
            case Some(Json.JArray(items)) =>
                List.zip(List.range(1, Vector.length(items) + 1), Vector.toList(items))
                    |> Result.traverse(pair -> match pair { case (at, json) => keptSample(at, json) })
            case _ => Err("the kept elevation holds no samples")
        }

    def withoutAt(root: Map[String, Json]): Result[String, List[Place]] =
        match Map.get("without", root) {
            case None                     => Ok(Nil)
            case Some(Json.JArray(items)) => Geometry.places("the kept elevation's without", Vector.toList(items))
            case Some(_)                  => Err("the kept elevation's without is no list")
        }

    def keptSample(at: Int32, json: Json): Result[String, Sample] =
        match json {
            case Json.JObject(members) =>
                let number = key -> Map.get(key, members) |> Option.flatMap(Geometry.number);
                match (number("lon"), number("lat"), number("metres")) {
                    case (Some(lon), Some(lat), Some(metres)) =>
                        if (Geometry.finite(metres))
                            Ok({place = {lon = lon, lat = lat}, metres = metres, resolution = number("resolution_m") |> Option.getWithDefault(0.0)})
                        else
                            Err("the kept elevation's sample ${at} is not a finite height")
                    case _ => Err("the kept elevation's sample ${at} is not a place and a height")
                }
            case _ => Err("the kept elevation's sample ${at} is not a place and a height")
        }

    // ---------------------------------------------------------------- the asking

    /// The height of each of `places`: the one `have` holds, or else the source's, asked a
    /// step at a time. Both a complete step and the successful part of a failed step are
    /// handed to `keep`, so that a run that fails half way has its answers kept and the
    /// next asks only for the rest. Samples are written in the order the places were asked
    /// in, rather than in the map's order.
    pub def gathered(places: List[Place], have: List[Sample], step: Int32, sample: List[Place] -> SampleBatch \ ef1, keep: List[Sample] -> Result[String, Unit] \ ef2): Result[String, List[Sample]] \ ef1 + ef2 =
        let held = samples -> samples |> List.map(each -> (keyOf(each#place), each)) |> List.toMap;
        let kept = held(have);
        let wanting = List.filter(at -> not Map.memberOf(keyOf(at), kept), places);
        def go(steps, all) = match steps {
            case Nil => Ok(all)
            case some :: more =>
                let batch = sample(some);
                let now = Map.union(held(batch#samples), all);
                let ordered = List.filterMap(at -> Map.get(keyOf(at), now), places);
                let complete = merged -> match batch#problem {
                    case Some(problem) =>
                        let got = List.count(at -> Map.memberOf(keyOf(at), merged), places);
                        Err("${problem} (${got} of ${List.length(places)} places have a height kept: `--fetch` again asks for the rest)")
                    case None => go(more, merged)
                };
                if (List.isEmpty(ordered))
                    complete(now)
                else
                    match keep(ordered) {
                        case Err(problem) => Err(problem)
                        case Ok(_)        => complete(now)
                    }
        };
        go(batches(step, wanting), kept)
            |> Result.map(all -> List.filterMap(at -> Map.get(keyOf(at), all), places))

    /// Whether a source's model is known to leave part of a circuit's surroundings out, so
    /// that they are drawn without a height there. A lap is never read so: a place on it
    /// without a height stops the run whatever the source.
    ///
    /// Regione Emilia-Romagna's model stops short of a third of the box round Imola.
    pub def leavesOut(source: Source): Bool = match source {
        case Source.EmiliaRomagnaDtm => true
        case _                       => false
    }

    /// `gathered`, going on past the places the source holds no height at. They are handed
    /// to `keep` beside the samples, and are not asked for again.
    pub def gatheredAround(places: List[Place], have: Found, step: Int32, sample: List[Place] -> SampleBatch \ ef1, keep: Found -> Result[String, Unit] \ ef2): Result[String, Found] \ ef1 + ef2 =
        let start = {
            held = have#samples |> List.map(each -> (keyOf(each#place), each)) |> List.toMap,
            none = have#without |> List.map(keyOf) |> List.toSet
        };
        let found = known -> {
            samples = List.filterMap(at -> Map.get(keyOf(at), known#held), places),
            without = List.filter(at -> Set.memberOf(keyOf(at), known#none), places)
        };
        def go(steps, known) = match steps {
            case Nil => Ok(found(known))
            case some :: more =>
                let batch = sample(some);
                let now = {
                    held = List.foldLeft((acc, each) -> Map.insert(keyOf(each#place), each, acc), known#held, batch#samples),
                    none = List.foldLeft((acc, at) -> Set.insert(keyOf(at), acc), known#none, batch#without)
                };
                match (keep(found(now)), batch#problem) {
                    case (Err(problem), _) => Err(problem)
                    case (_, Some(problem)) =>
                        let told = found(now);
                        let count = List.length(told#samples) + List.length(told#without);
                        Err("${problem} (${count} of ${List.length(places)} places are answered: `--fetch` again asks for the rest)")
                    case (_, None) => go(more, now)
                }
        };
        let wanting = List.filter(at -> not (Map.memberOf(keyOf(at), start#held) or Set.memberOf(keyOf(at), start#none)), places);
        go(batches(step, wanting), start)

    /// São Paulo calculates many places from one set of tiles. Its source can therefore
    /// checkpoint before each further tile, while this IO-specific loop keeps the ordinary
    /// `gathered` callback usable by pure callers and tests.
    def gatheredIo(places: List[Place], have: List[Sample], step: Int32, sample: (List[Place], List[Sample] -> Result[String, Unit] \ IO) -> SampleBatch \ {IO, Net.Https.Https}, keep: List[Sample] -> Result[String, Unit] \ IO): Result[String, List[Sample]] \ {IO, Net.Https.Https} =
        let held = samples -> samples |> List.map(each -> (keyOf(each#place), each)) |> List.toMap;
        let kept = held(have);
        let wanting = List.filter(at -> not Map.memberOf(keyOf(at), kept), places);
        def go(steps, all) = match steps {
            case Nil => Ok(all)
            case some :: more =>
                let checkpoint = samples -> {
                    let now = Map.union(held(samples), all);
                    let ordered = List.filterMap(at -> Map.get(keyOf(at), now), places);
                    keep(ordered)
                };
                let batch = sample(some, checkpoint);
                let now = Map.union(held(batch#samples), all);
                let ordered = List.filterMap(at -> Map.get(keyOf(at), now), places);
                let complete = merged -> match batch#problem {
                    case Some(problem) =>
                        let got = List.count(at -> Map.memberOf(keyOf(at), merged), places);
                        Err("${problem} (${got} of ${List.length(places)} places have a height kept: `--fetch` again asks for the rest)")
                    case None => go(more, merged)
                };
                if (List.isEmpty(ordered))
                    complete(now)
                else
                    match keep(ordered) {
                        case Err(problem) => Err(problem)
                        case Ok(_)        => complete(now)
                    }
        };
        go(batches(step, wanting), kept)
            |> Result.map(all -> List.filterMap(at -> Map.get(keyOf(at), all), places))

    /// The places asked for between two keepings: a request's worth of a source that takes
    /// many at once, a minute's of one that takes one, and all of São Paulo's and of GSI's
    /// tiles, which are read through once however many places stand on them. São Paulo also checkpoints
    /// inside that single step, before each further tile.
    def stepOf(source: Source): Int32 = match source {
        case Source.Usgs3dep         => Elevation.ArcGis.batch()
        case Source.LombardiaDtm5    => Elevation.ArcGis.batch()
        case Source.EmiliaRomagnaDtm => Elevation.ArcGis.batch()
        case Source.IgnLidarHd       => Elevation.Geopf.batch()
        case Source.IcgcLidar50cm      => 40
        case Source.GsiDem           => 40
        case Source.GsiTiles         => Int32.maxValue()
        case Source.WalloniaMnt      => Elevation.Wallonie.batch()
        case Source.PmspLidar2017    => Int32.maxValue()
        case Source.PmspLidar2017Wide => Int32.maxValue()
    }

    /// How many places one request of `source` can carry. `None` is a source read by the
    /// tile, São Paulo's and GSI's, whose request count depends on where the places stand
    /// rather than on how many there are.
    pub def requestSize(source: Source): Option[Int32] = match source {
        case Source.PmspLidar2017    => None
        case Source.PmspLidar2017Wide => None
        case Source.GsiTiles         => None
        case Source.Usgs3dep         => Some(Elevation.ArcGis.batch())
        case Source.LombardiaDtm5    => Some(Elevation.ArcGis.batch())
        case Source.EmiliaRomagnaDtm => Some(Elevation.ArcGis.batch())
        case Source.IgnLidarHd       => Some(Elevation.Geopf.batch())
        case Source.IcgcLidar50cm      => Some(1)
        case Source.GsiDem           => Some(1)
        case Source.WalloniaMnt      => Some(Elevation.Wallonie.batch())
    }

    /// The requests a fresh sample of `count` places needs, before retries. `None`
    /// means that the source is tile-dependent and no honest fixed estimate exists.
    pub def requestEstimate(source: Source, count: Int32): Option[Int32] =
        if (count <= 0)
            Some(0)
        else
            requestSize(source) |> Option.map(size -> ceilDiv(count, size))

    /// The requests a fresh sample of `places` needs, before retries: `requestEstimate`'s,
    /// or for GSI's tiles, which the places themselves name, the most it can take.
    pub def requestsFor(source: Source, places: List[Place]): Option[Int32] = match source {
        case Source.GsiTiles => Some(Elevation.GsiTiles.requestsAtMost(places))
        case _               => requestEstimate(source, List.length(places))
    }

    def ceilDiv(count: Int32, size: Int32): Int32 =
        let quotient = count / size;
        if (Int32.remainder(count, size) == 0) quotient else quotient + 1

    /// Some places asked of the circuit's source. A source returns the successful part of
    /// a failed batch alongside its problem, so `gathered` can checkpoint it.
    def ask(source: Source, places: List[Place]): SampleBatch \ { IO, Net.Https.Https } =
        match source {
            case Source.Usgs3dep         => Elevation.ArcGis.samplePartial(datasetOf(source)#service, "USGS 3DEP", places)
            case Source.LombardiaDtm5    => Elevation.ArcGis.samplePartial(datasetOf(source)#service, "Lombardia DTM 5x5", places)
            case Source.IgnLidarHd       => Elevation.Geopf.samplePartial(places)
            case Source.IcgcLidar50cm      => Elevation.Icgc.samplePartial(places)
            case Source.GsiDem           => Elevation.Gsi.samplePartial(places)
            case Source.GsiTiles         => Elevation.GsiTiles.samplePartial(places)
            case Source.WalloniaMnt      => Elevation.Wallonie.samplePartial(places)
            case Source.EmiliaRomagnaDtm => Elevation.ArcGis.samplePartial(datasetOf(source)#service, "RER DTM 2022", places)
            case Source.PmspLidar2017    => Elevation.Pmsp.samplePartial(Elevation.Pmsp.radii(), places)
            case Source.PmspLidar2017Wide => Elevation.Pmsp.samplePartial(Elevation.Pmsp.wideRadii(), places)
        }

    /// The same of a source that leaves some places out, which are told and not refused.
    /// Regione Emilia-Romagna's is asked along with Imola's finish line, which it holds.
    def askAround(source: Source, places: List[Place]): SampleBatch \ { IO, Net.Https.Https } =
        match source {
            case Source.EmiliaRomagnaDtm => Elevation.ArcGis.sampleAround(datasetOf(source)#service, "RER DTM 2022", {lon = 11.7168418, lat = 44.3440472}, places)
            case _                       => ask(source, places)
        }

    /// How many times a request is asked before the run gives up: a source answers 504
    /// for minutes at a time.
    pub def tries(): Int32 = 3

    /// How long a source that just failed is left alone for, longer each time it is asked
    /// again.
    pub def backoff(attempt: Int32): Time.Duration = Time.Duration.of(4000 * attempt, Time.TimeUnit.Milliseconds)

    /// How long a source is left alone for before it is asked again, or nothing where it
    /// is not to be: a refusal (any 4xx but a 429) is an answer, and asking past one is what
    /// gets an address shut out. A source that names its own wait is given it, unless it
    /// is longer than a run should stand still for; a 429 that names none is given the
    /// longest of the rests used here.
    pub def waitBefore(failure: Service.Failure, attempt: Int32): Option[Time.Duration] =
        let mendable = match failure#status {
            case None    => true
            case Some(s) => s == 429 or s >= 500
        };
        let named = match (failure#after, failure#status) {
            case (Some(seconds), _) => seconds
            case (None, Some(429))  => 30
            case _                  => 0
        };
        if (attempt >= tries() or not mendable or named < 0 or named > 300)
            None
        else if (Int32.toInt64(named) * 1000i64 > Time.Duration.toMillis(backoff(attempt)))
            Some(Time.Duration.of(named, Time.TimeUnit.Seconds))
        else
            Some(backoff(attempt))

    /// One request, asked again after a failure that asking again could mend.
    pub def sent(request: Net.HttpRequest.HttpRequest, who: String): Result[String, String] \ { IO, Net.Https.Https } =
        retried(() -> Service.send(request, who), 1)

    /// The same, of a service answering in text that holds `holding`.
    pub def sentHolding(request: Net.HttpRequest.HttpRequest, who: String, holding: String): Result[String, String] \ { IO, Net.Https.Https } =
        retried(() -> Service.sendHolding(request, who, holding), 1)

    /// The same, of a file store asked for one picture: nothing where it holds none at that
    /// address, which a 404 says and is no failure.
    pub def sentPng(request: Net.HttpRequest.HttpRequest, who: String): Result[String, Option[Vector[Int8]]] \ { IO, Net.Https.Https } =
        retried(() -> match Service.sendPng(request, who) {
            case Ok(bytes)                                      => Ok(Some(bytes))
            case Err(failure) if failure#status == Some(404)    => Ok(None)
            case Err(failure)                                   => Err(failure)
        }, 1)

    /// The same, of a file store asked for a file's first `count` bytes.
    pub def sentOpening(request: Net.HttpRequest.HttpRequest, who: String, count: Int32): Result[String, Vector[Int8]] \ { IO, Net.Https.Https } =
        retried(() -> Service.sendOpening(request, who, count), 1)

    def retried(asking: Unit -> Result[Service.Failure, a] \ { IO, Net.Https.Https }, attempt: Int32): Result[String, a] \ { IO, Net.Https.Https } =
        match asking() {
            case Ok(answer) => Ok(answer)
            case Err(failure) =>
                match waitBefore(failure, attempt) {
                    case None => Err(failure#problem)
                    case Some(wait) =>
                        Net.HttpLayer.sleep(Time.Duration.toMillis(wait));
                        retried(asking, attempt + 1)
                }
        }

    /// The places in batches of `size`, in order.
    pub def batches(size: Int32, places: List[a]): List[List[a]] =
        if (List.isEmpty(places))
            Nil
        else
            List.take(size, places) :: batches(size, List.drop(size, places))

    // ---------------------------------------------------------------- the word

    pub type alias Request = {
        circuit = Circuit,
        fetch   = Bool
    }

    enum Setting with Eq {
        case Fetch
        case Help
    }

    def optionDescrs(): List[OptionDescr[Setting]] =
        Cli.Args.helpDescr(Setting.Help) ::
        {
            optionIds     = Nil,
            optionNames   = "fetch" :: Nil,
            argDescriptor = ArgDescr.NoArg(Setting.Fetch),
            explanation   = "ask the circuit's elevation source now and keep the samples\nbeside its answer instead of reading the kept ones"
        } :: Nil

    def isHelp(setting: Setting): Bool =
        setting == Setting.Help

    def completed(scanned: Cli.Args.Scanned[Setting]): Result[ArgsError, Request] =
        match scanned#words {
            case Nil => Err(ArgsError.ParseErrors("elevation reads one circuit." :: Nil))
            case one :: _ =>
                match Circuit.byWord(one) {
                    case None          => Err(ArgsError.ParseErrors(Circuit.unknown(one) :: Nil))
                    case Some(circuit) => Ok({circuit = circuit, fetch = List.memberOf(Setting.Fetch, scanned#options)})
                }
        }

    pub def usage(): String =
        Util.GetOpt.usageInfo(
            "usage: nix run .#geometry -- elevation <circuit> [--fetch]",
            optionDescrs()
        )

    pub def exitCode(args: List[String]): Int32 \ { IO, Clock, Console } =
        Cli.Args.comeTo(arguments(args), asking)

    pub def arguments(args: List[String]): Cli.Args.Parsed[Request] =
        Cli.Args.prepare(optionDescrs(), usage(), isHelp, completed, args)

    /// The kept answer surveyed, then its places asked of the source and kept, or the
    /// kept samples laid against the survey. Samples that no longer cover the survey are
    /// the answer a run without `--fetch` is asked for, said at 1.
    def asking(asked: Request): Outcome \ { IO, Clock } =
        let circuit = asked#circuit;
        match keptInputs(circuit) {
            case Err(problem) => Outcome.Failed("${circuit#word}: ${problem}")
            case Ok((text, figures)) =>
                if (asked#fetch)
                    match fetched(circuit, text, figures) {
                        case Err(problem) => Outcome.Failed("${circuit#word}: ${problem}")
                        case Ok(lines)    => Outcome.Done(lines)
                    }
                else
                    match keptText(circuit) {
                        case Err(problem) => Outcome.Failed(problem)
                        case Ok(None)     => Outcome.Done("${circuit#word}: no kept elevation yet — asking a source is `--fetch`'s" :: Nil)
                        case Ok(Some(heights)) =>
                            match Survey.geometry(text, Some(heights), circuit, figures) {
                                case Err(problem)    => Outcome.Verdict("${circuit#word}: ${problem}" :: Nil)
                                case Ok(surveyed)    => Outcome.Done(described(circuit, surveyed#geometry))
                            }
                    }
        }

    /// Sample `places` from `source`, reusing `have` and checkpointing every successful
    /// step. The caller chooses the kept file, so a survey and its surroundings can share
    /// the providers without sharing a cache.
    pub def gatheredForSource(source: Source, places: List[Place], have: List[Sample], keep: List[Sample] -> Result[String, Unit] \ IO): Result[String, List[Sample]] \ {IO, Clock} =
        Service.paced(() -> match source {
            case Source.PmspLidar2017 =>
                gatheredIo(places, have, stepOf(source), (some, checkpoint) -> Elevation.Pmsp.samplePartialWith(Elevation.Pmsp.radii(), some, checkpoint), keep)
            case Source.PmspLidar2017Wide =>
                gatheredIo(places, have, stepOf(source), (some, checkpoint) -> Elevation.Pmsp.samplePartialWith(Elevation.Pmsp.wideRadii(), some, checkpoint), keep)
            case _ =>
                gathered(places, have, stepOf(source), some -> ask(source, some), keep)
        })

    /// The same for a circuit's surroundings, which go on without the heights a source
    /// that leaves some out (`leavesOut`) does not hold.
    pub def gatheredAroundForSource(source: Source, places: List[Place], have: Found, keep: Found -> Result[String, Unit] \ IO): Result[String, Found] \ {IO, Clock} =
        if (leavesOut(source))
            Service.paced(() -> gatheredAround(places, have, stepOf(source), some -> askAround(source, some), keep))
        else
            gatheredForSource(source, places, have#samples, samples -> keep({samples = samples, without = Nil}))
                |> Result.map(samples -> {samples = samples, without = Nil})

    /// The kept answer and the map's figures, which every survey of the circuit is laid
    /// from.
    def keptInputs(circuit: Circuit): Result[String, (String, Circuit.Figures)] \ IO =
        forM(
            figures <- Spec.read(circuit);
            text    <- Cli.Errors.readFile(Circuit.keptAnswer(circuit)) |> Result.mapErr(problem -> "${problem}")
        ) yield (text, figures)

    /// The places the answer surveyed with no heights keeps are what is sampled, less the
    /// ones already kept from the same service; then the answer is surveyed again with
    /// them, as the survey and the fence will survey it.
    def fetched(circuit: Circuit, text: String, figures: Circuit.Figures): Result[String, List[String]] \ { IO, Clock } =
        match circuit#elevation {
            case None => Err("no elevation source is authored for this circuit")
            case Some(source) =>
                let dataset = datasetOf(source);
                forM(
                    plain    <- Survey.geometry(text, None, circuit, figures);
                    have     <- keptFrom(circuit, dataset);
                    samples  <- gatheredForSource(source, placesOf(plain#answer, plain#geometry), have, keep(circuit, dataset));
                    _        <- keep(circuit, dataset, samples);
                    surveyed <- Survey.geometry(text, Some(written(dataset, samples)), circuit, figures)
                ) yield
                    "${circuit#word}: kept ${List.length(samples)} heights from ${dataset#name} at ${Circuit.keptElevation(circuit)}"
                        :: described(circuit, surveyed#geometry)
        }

    def keep(circuit: Circuit, dataset: Dataset, samples: List[Sample]): Result[String, Unit] \ IO =
        Cli.Errors.writeFileAtomic(Circuit.keptElevation(circuit), written(dataset, samples)) |> Result.mapErr(problem -> "${problem}")

    /// Read the samples a kept file offers for `dataset`. A malformed file is an error,
    /// never an empty dataset: callers must not turn damage into a fresh full fetch.
    pub def keptFromText(dataset: Dataset, text: String): Result[String, List[Sample]] =
        foundFromText(dataset, text) |> Result.map(found -> found#samples)

    /// The same with the places the source holds no height at.
    pub def foundFromText(dataset: Dataset, text: String): Result[String, Found] =
        read(text) |> Result.map(kept ->
            if (kept#dataset#service == dataset#service) {samples = kept#samples, without = kept#without}
            else {samples = Nil, without = Nil})

    /// The samples a circuit keeps of `dataset`: none where it keeps no file, or one read
    /// off another service, whose heights are not to stand among this one's. A malformed
    /// kept file is refused rather than silently discarded: `--fetch` leaves it in place
    /// so it can be repaired or removed deliberately.
    def keptFrom(circuit: Circuit, dataset: Dataset): Result[String, List[Sample]] \ IO =
        keptText(circuit) |> Result.flatMap(found -> match found {
            case None => Ok(Nil)
            case Some(text) =>
                keptFromText(dataset, text)
                    |> Result.mapErr(problem -> "the kept elevation ${Circuit.keptElevation(circuit)} is malformed: ${problem}; repair or remove it before `--fetch`")
        })

    /// What the heights say of the lap: its lowest and highest points, and where round
    /// the lap each stands.
    def described(circuit: Circuit, geometry: Survey.Geometry): List[String] =
        match geometry#elevation {
            case None          => "${circuit#word}: the survey carries no heights" :: Nil
            case Some(profile) => describedBy(circuit, geometry, profile)
        }

    def describedBy(circuit: Circuit, geometry: Survey.Geometry, profile: Profile): List[String] =
        let metres = List.map(each -> each#metre, geometry#centreline);
        let along = List.zip(profile#outline, metres);
        let lowest = List.foldLeft((best, each) -> if (fst(each) < fst(best)) each else best, (1.0e12, 0.0), along);
        let highest = List.foldLeft((best, each) -> if (fst(each) > fst(best)) each else best, (-1.0e12, 0.0), along);
        "  lowest ${Util.Format.fixed(1, fst(lowest))} m at ${Util.Format.whole(snd(lowest))} m round the lap, highest ${Util.Format.fixed(1, fst(highest))} m at ${Util.Format.whole(snd(highest))} m: ${Util.Format.fixed(1, fst(highest) - fst(lowest))} m apart (${profile#dataset#datum})"
            :: "  ${circuit#word}: ${List.length(profile#outline)} outline and ${List.length(profile#pitLane)} pit lane points carry a height"
            :: Nil
}
