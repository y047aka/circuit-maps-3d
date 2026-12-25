/// The IGN's Géoplateforme altimetry service, asked for the heights of its LiDAR HD
/// bare-earth model: France alone, at half a metre.
///
/// One request names up to `batch` places in its query, longitudes and latitudes each
/// joined by `|`, and comes back with one height per place in the order they were named.
/// A place the model holds nothing for comes back as -99999.
pub mod Elevation.Geopf {

    use Geodesy.Place
    use Net.HttpRequest.HttpRequest
    use Net.Https.Https
    use Util.Json.Json

    pub def service(): String =
        "https://data.geopf.fr/altimetrie/1.0/calcul/alti/rest/elevation.json"

    /// The model asked of the service: LiDAR HD's terrain, its holes filled by
    /// interpolation, since a hole under a car park is a place no height is drawn at.
    pub def resource(): String = "ign_lidar_hd_mnt_mono_wld"

    /// The model's resolution, which the service does not answer with.
    pub def resolution(): Float64 = 0.5

    /// Places per request; their degrees travel in the URL. The service takes 5,000, but
    /// past some thirty it reads the model more coarsely, by how far apart the places of
    /// the request stand: scattered over Le Mans's box, up to 4 m off. Up to thirty, each
    /// comes back as it does asked alone, whatever it is asked with, so a height kept is
    /// one a later request answers again. That count is measured, not documented;
    /// `elevation-check` is what notices it moving.
    pub def batch(): Int32 = 25

    pub def sample(places: List[Place]): Result[String, List[Elevation.Sample]] \ { IO, Https } =
        let answer = samplePartial(places);
        match answer#problem {
            case None    => Ok(answer#samples)
            case Some(p) => Err(p)
        }

    /// The same request, retaining successful samples if a later batch or place fails.
    pub def samplePartial(places: List[Place]): Elevation.SampleBatch \ { IO, Https } =
        def go(steps, kept) = match steps {
            case Nil => Elevation.sampleBatch(List.reverse(kept))
            case some :: more =>
                match Elevation.sent(HttpRequest.get(urlOf(some)), "IGN altimetry") {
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

    pub def urlOf(places: List[Place]): String =
        let joined = f -> places |> List.map(at -> Geometry.Write.number(f(at))) |> String.intercalate("|") |> Net.HttpLayer.urlEncode;
        "${service()}?lon=${joined(at -> at#lon)}&lat=${joined(at -> at#lat)}&resource=${resource()}&zonly=true"

    pub def samplesOf(places: List[Place], text: String): Result[String, List[Elevation.Sample]] =
        let answer = samplesPartial(places, text);
        match answer#problem {
            case None    => Ok(answer#samples)
            case Some(p) => Err(p)
        }

    /// Read all usable heights, even when another height is missing or the array has the
    /// wrong length. The problem is returned beside those samples for the checkpoint.
    pub def samplesPartial(places: List[Place], text: String): Elevation.SampleBatch =
        match Util.Json.parse(text) {
            case Ok(Json.JObject(root)) =>
                match Map.get("elevations", root) {
                    case Some(Json.JArray(items)) =>
                        let heights = Vector.toList(items) |> List.map(Geometry.number);
                        let problem =
                            if (List.length(heights) == List.length(places))
                                None
                            else
                                Some("IGN altimetry gave ${List.length(heights)} heights for ${List.length(places)} places");
                        matchHeights(places, heights, Nil, problem)
                    case _ => Elevation.sampleFailure("IGN altimetry answered no elevations", Nil)
                }
            case Ok(_)        => Elevation.sampleFailure("IGN altimetry answered no elevations", Nil)
            case Err(problem) => Elevation.sampleFailure("IGN altimetry: ${problem}", Nil)
        }

    def firstProblem(problem: Option[String], next: String): Option[String] =
        match problem {
            case Some(_) => problem
            case None    => Some(next)
        }

    def matchHeights(places: List[Place], heights: List[Option[Float64]], kept: List[Elevation.Sample], problem: Option[String]): Elevation.SampleBatch =
        match places {
            case Nil => Elevation.sampleOutcome(problem, List.reverse(kept))
            case place :: morePlaces =>
                match heights {
                    case Nil => Elevation.sampleOutcome(problem, List.reverse(kept))
                    case height :: moreHeights =>
                        match height {
                            case Some(metres) if metres > -1000.0 =>
                                let sample = {place = place, metres = metres, resolution = resolution()};
                                matchHeights(morePlaces, moreHeights, sample :: kept, problem)
                            case _ =>
                                let p = "IGN altimetry holds no height at ${Geometry.Write.coordinate(place#lon, place#lat)}";
                                matchHeights(morePlaces, moreHeights, kept, firstProblem(problem, p))
                        }
                }
        }
}
