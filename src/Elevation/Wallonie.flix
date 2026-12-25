/// The Service public de Wallonie's terrain model at 0.5 m (MNT 2021-2022), from its LiDAR
/// survey: Wallonia alone.
///
/// The model is served as an ArcGIS MapServer and as no ImageServer, so its places are asked
/// by `identify`, up to `batch` in one multipoint, and come back in the order they were sent
/// as the pixel each stands in, with the place it was read at:
/// `{"results":[{..., "attributes":{"Stretch.Pixel Value":"414.223145"}, "geometry":{"x":...,"y":...}}]}`.
/// A place outside Wallonia ends the answer: neither it nor any place after it comes back,
/// and nothing says so. Each result is therefore held to the place it stands for.
pub mod Elevation.Wallonie {

    use Geodesy.Place
    use Net.HttpRequest.HttpRequest
    use Net.Https.Https
    use Util.Json.Json

    pub def service(): String =
        "https://geoservices.wallonie.be/arcgis/rest/services/RELIEF/WALLONIE_MNT_2021_2022/MapServer"

    def who(): String = "SPW MNT 2021-2022"

    pub def resolution(): Float64 = 0.5

    /// Places per request.
    pub def batch(): Int32 = 100

    pub def sample(places: List[Place]): Result[String, List[Elevation.Sample]] \ { IO, Https } =
        let batch = samplePartial(places);
        match batch#problem {
            case None    => Ok(batch#samples)
            case Some(p) => Err(p)
        }

    /// The same, a batch at a time, returning earlier answers if a later place fails.
    pub def samplePartial(places: List[Place]): Elevation.SampleBatch \ { IO, Https } =
        def go(steps, kept) = match steps {
            case Nil => Elevation.sampleBatch(List.reverse(kept))
            case some :: more =>
                match Elevation.sent(request(some), who()) {
                    case Err(problem) => Elevation.sampleFailure(problem, List.reverse(kept))
                    case Ok(text) =>
                        let answer = samplesPartial(some, text);
                        let now = List.append(List.reverse(answer#samples), kept);
                        match answer#problem {
                            case Some(problem) => Elevation.sampleFailure(problem, List.reverse(now))
                            case None          => go(more, now)
                        }
                }
        };
        go(Elevation.batches(batch(), places), Nil)

    def request(places: List[Place]): HttpRequest =
        HttpRequest.postWith("${service()}/identify", form(places))
            |> HttpRequest.withHeader("Content-Type", "application/x-www-form-urlencoded")

    /// `identify` reads the map it would be drawn on as well as the places: a map a little
    /// wider than they are, with no tolerance, answers the one pixel each stands in.
    pub def form(places: List[Place]): String =
        let n = Geometry.Write.number;
        let margin = 0.0005;
        let points = places |> List.map(at -> Geometry.Write.coordinate(at#lon, at#lat)) |> String.intercalate(",");
        let geometry = "{\"points\":[${points}],\"spatialReference\":{\"wkid\":4326}}";
        let reach = (of, best, start) -> places |> List.map(of) |> List.foldLeft(best, start);
        let west = reach(at -> at#lon, Float64.min, 180.0) - margin;
        let south = reach(at -> at#lat, Float64.min, 90.0) - margin;
        let east = reach(at -> at#lon, Float64.max, -180.0) + margin;
        let north = reach(at -> at#lat, Float64.max, -90.0) + margin;
        "geometry=${Net.HttpLayer.urlEncode(geometry)}&geometryType=esriGeometryMultipoint&sr=4326&layers=all:0&tolerance=0&mapExtent=${n(west)},${n(south)},${n(east)},${n(north)}&imageDisplay=1000,1000,96&returnGeometry=true&f=json"

    /// The heights of the places the answer holds, up to the first it does not.
    pub def samplesPartial(places: List[Place], text: String): Elevation.SampleBatch =
        match Util.Json.parse(text) {
            case Ok(Json.JObject(root)) =>
                match Map.get("results", root) {
                    case Some(Json.JArray(results)) => matched(places, Vector.toList(results), Nil)
                    case _ => Elevation.sampleFailure("${who()} answered no results", Nil)
                }
            case Ok(_)        => Elevation.sampleFailure("${who()} answered no results", Nil)
            case Err(problem) => Elevation.sampleFailure("${who()}: ${problem}", Nil)
        }

    def matched(places: List[Place], results: List[Json], kept: List[Elevation.Sample]): Elevation.SampleBatch =
        match places {
            case Nil => Elevation.sampleBatch(List.reverse(kept))
            case at :: more =>
                match List.head(results) |> Option.flatMap(heightAt(at)) {
                    case Some(height) =>
                        matched(more, List.drop(1, results), {place = at, metres = height, resolution = resolution()} :: kept)
                    case None =>
                        Elevation.sampleFailure("${who()} holds no height at ${Geometry.Write.coordinate(at#lon, at#lat)}", List.reverse(kept))
                }
        }

    /// A result's height, where it was read at `at`: its degrees come back through the
    /// model's own grid, some 1e-9 off the ones it was asked at.
    def heightAt(at: Place, result: Json): Option[Float64] =
        let near = (a, b) -> Float64.abs(a - b) < 0.0000005;
        let read = forM(
            members    <- objectOf(result);
            attributes <- Map.get("attributes", members) |> Option.flatMap(objectOf);
            stood      <- Map.get("geometry", members) |> Option.flatMap(objectOf);
            lon        <- Map.get("x", stood) |> Option.flatMap(Geometry.number);
            lat        <- Map.get("y", stood) |> Option.flatMap(Geometry.number);
            height     <- Geometry.word("Stretch.Pixel Value", attributes) |> Option.flatMap(Float64.fromString)
        ) yield (lon, lat, height);
        match read {
            case Some((lon, lat, height)) if near(lon, at#lon) and near(lat, at#lat) => Some(height)
            case _ => None
        }

    def objectOf(json: Json): Option[Map[String, Json]] = match json {
        case Json.JObject(members) => Some(members)
        case _                     => None
    }
}
