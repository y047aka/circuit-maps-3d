/// The Institut Cartogràfic i Geològic de Catalunya's terrain model at 0.5 m, from its LiDAR
/// survey of 2021-2023: Catalonia alone.
///
/// The model is served as a WMS and as nothing a place can be asked of directly, so a
/// place is asked by `GetFeatureInfo` at the middle pixel of a map drawn round it, one
/// place per request, and comes back as lines of text, one of them `value_0 = '120.43'`.
pub mod Elevation.Icgc {

    use Geodesy.Place
    use Net.HttpRequest.HttpRequest
    use Net.Https.Https

    pub def service(): String =
        "https://geoserveis.icgc.cat/servei/catalunya/elevacions-territorial/wms"

    def layer(): String = "model-elevacions-terreny-catalunya-lidar-50cm-2021-2023"

    /// The model as a kept file names it. The one address serves every model ICGC has
    /// surveyed, so it is told apart by its layer: heights kept of another are not its own.
    pub def dataset(): String = "${service()}?LAYERS=${layer()}"

    pub def resolution(): Float64 = 0.5

    pub def sample(places: List[Place]): Result[String, List[Elevation.Sample]] \ { IO, Https } =
        let batch = samplePartial(places);
        match batch#problem {
            case None    => Ok(batch#samples)
            case Some(p) => Err(p)
        }

    /// Ask one place at a time, returning earlier answers if a later place fails. The
    /// holding is the response heading, not `value_0`: a valid response with no results
    /// must reach `sampleOf` and be refused without being retried as a transport failure.
    pub def samplePartial(places: List[Place]): Elevation.SampleBatch \ { IO, Https } =
        def go(rest, kept) = match rest {
            case Nil => Elevation.sampleBatch(List.reverse(kept))
            case at :: more =>
                match Elevation.sentHolding(HttpRequest.get(urlOf(at)), "ICGC terrain model", "GetFeatureInfo results") |> Result.flatMap(sampleOf(at)) {
                    case Ok(sample) => go(more, sample :: kept)
                    case Err(problem) => Elevation.sampleFailure(problem, List.reverse(kept))
                }
        };
        go(places, Nil)

    /// A map 101 pixels square, a thousandth of a degree across, centred on the place: its
    /// middle pixel, the 51st, is the one whose centre stands at the place. WMS 1.3.0 lays
    /// EPSG:4326 latitude first.
    pub def urlOf(at: Place): String =
        let n = Geometry.Write.number;
        let half = 0.0005;
        "${service()}?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetFeatureInfo&LAYERS=${layer()}&QUERY_LAYERS=${layer()}&CRS=EPSG:4326&BBOX=${n(at#lat - half)},${n(at#lon - half)},${n(at#lat + half)},${n(at#lon + half)}&WIDTH=101&HEIGHT=101&I=50&J=50&INFO_FORMAT=text/plain&STYLES="

    pub def sampleOf(at: Place, text: String): Result[String, Elevation.Sample] =
        let height = match String.splitOn({substr = "value_0 = '"}, text) {
            case _ :: rest :: _ => Float64.fromString(String.takeWhile(c -> c != '\'', rest))
            case _              => None
        };
        match height {
            case Some(metres) if metres > -1000.0 => Ok({place = at, metres = metres, resolution = resolution()})
            case _ => Err("ICGC terrain model holds no height at ${Geometry.Write.coordinate(at#lon, at#lat)}")
        }
}
