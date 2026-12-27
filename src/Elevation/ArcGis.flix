/// An ArcGIS ImageServer asked through its `getSamples`: the height of an elevation model
/// at each place. USGS 3DEP, Regione Lombardia's DTM 5x5 and Regione Emilia-Romagna's DTM
/// 2022 are all served this way.
///
/// One request carries a multipoint of up to `batch` places and comes back with one
/// sample per place, matched to it by `locationId`, the index it was sent at. A height
/// comes as a string, and as `NoData` where the model holds none.
pub mod Elevation.ArcGis {

    use Geodesy.Place
    use Net.HttpRequest.HttpRequest
    use Net.Https.Https
    use Util.Json.Json

    /// Places per request.
    pub def batch(): Int32 = 200

    /// Every place sampled off the image server at `service`, a batch at a time, in the
    /// order the places were given. `who` is the name a failure is said in.
    pub def sample(service: String, who: String, places: List[Place]): Result[String, List[Elevation.Sample]] \ { IO, Https } =
        let answer = samplePartial(service, who, places);
        match answer#problem {
            case None    => Ok(answer#samples)
            case Some(p) => Err(p)
        }

    /// The same request, but with successful samples from a failed batch kept alongside
    /// its problem. A later run can therefore reuse them instead of asking again.
    pub def samplePartial(service: String, who: String, places: List[Place]): Elevation.SampleBatch \ { IO, Https } =
        def go(steps, kept) = match steps {
            case Nil => Elevation.sampleBatch(List.reverse(kept))
            case some :: more =>
                match Elevation.sent(request(service, some), who) {
                    case Err(problem) => Elevation.sampleFailure(problem, List.reverse(kept))
                    case Ok(text) =>
                        let answer = samplesPartial(who, some, text);
                        let now = List.append(List.reverse(answer#samples), kept);
                        match answer#problem {
                            case Some(problem) => Elevation.sampleFailure(problem, List.reverse(now))
                            case None          => go(more, now)
                        }
                }
        };
        go(Elevation.batches(batch(), places), Nil)

    /// The same round a circuit whose model stops short of its surroundings: a place it holds
    /// no height at is told and passed (`samplesAround`). `anchor` is a place it does hold
    /// one at, asked along with every batch.
    pub def sampleAround(service: String, who: String, anchor: Place, places: List[Place]): Elevation.SampleBatch \ { IO, Https } =
        let told = (kept, without, problem) -> {samples = List.reverse(kept), without = without, problem = problem};
        def go(steps, kept, without) = match steps {
            case Nil => told(kept, without, None)
            case some :: more =>
                match Elevation.sent(request(service, List.append(some, anchor :: Nil)), who) {
                    case Err(problem) => told(kept, without, Some(problem))
                    case Ok(text) =>
                        let answer = samplesAround(who, anchor, some, text);
                        let now = List.append(List.reverse(answer#samples), kept);
                        let none = List.append(without, answer#without);
                        match answer#problem {
                            case Some(problem) => told(now, none, Some(problem))
                            case None          => go(more, now, none)
                        }
                }
        };
        go(Elevation.batches(batch(), places), Nil, Nil)

    /// A batch asked with `anchor` after its places. The service leaves a place outside its
    /// model out of the answer without a word, and refuses a request with no place inside it
    /// as malformed, so an answer says a place has no height only where it holds the
    /// anchor's; one without it is a failure, and says nothing of any place.
    pub def samplesAround(who: String, anchor: Place, places: List[Place], text: String): Elevation.SampleBatch =
        let answer = samplesPartial(who, List.append(places, anchor :: Nil), text);
        let answered = answer#samples |> List.map(each -> Elevation.keyOf(each#place)) |> List.toSet;
        let asked = places |> List.map(Elevation.keyOf) |> List.toSet;
        if (Set.memberOf(Elevation.keyOf(anchor), answered))
            {
                samples = List.filter(each -> Set.memberOf(Elevation.keyOf(each#place), asked), answer#samples),
                without = List.filter(at -> not Set.memberOf(Elevation.keyOf(at), answered), places),
                problem = None
            }
        else
            Elevation.sampleFailure(Option.getWithDefault("${who} answered nothing", answer#problem), Nil)

    def request(service: String, places: List[Place]): HttpRequest =
        HttpRequest.postWith("${service}/getSamples", form(places))
            |> HttpRequest.withHeader("Content-Type", "application/x-www-form-urlencoded")

    /// The form one batch is asked with. The degrees are spelled as the geometry file
    /// spells them, so a place is asked at exactly the degrees it is kept under.
    pub def form(places: List[Place]): String =
        let points = places |> List.map(at -> Geometry.Write.coordinate(at#lon, at#lat)) |> String.intercalate(",");
        let geometry = "{\"points\":[${points}],\"spatialReference\":{\"wkid\":4326}}";
        "geometry=${Net.HttpLayer.urlEncode(geometry)}&geometryType=esriGeometryMultipoint&returnFirstValueOnly=true&interpolation=RSP_BilinearInterpolation&f=json"

    /// One batch's answer, read against the places it was asked for: a sample for every
    /// place, or the sentence naming the first that has none. ArcGIS answers a request
    /// it refuses as 200 with an `error` member.
    pub def samplesOf(who: String, places: List[Place], text: String): Result[String, List[Elevation.Sample]] =
        let answer = samplesPartial(who, places, text);
        match answer#problem {
            case None    => Ok(answer#samples)
            case Some(p) => Err(p)
        }

    /// The successful part of a batch answer is retained even when another place has no
    /// height or a sample is malformed.
    pub def samplesPartial(who: String, places: List[Place], text: String): Elevation.SampleBatch =
        match Util.Json.parse(text) {
            case Err(problem) => Elevation.sampleFailure("${who}: ${problem}", Nil)
            case Ok(Json.JObject(root)) =>
                match (Map.get("error", root), Map.get("samples", root)) {
                    case (Some(error), _) => Elevation.sampleFailure("${who} refused the request: ${Util.Json.toCompactString(error)}", Nil)
                    case (None, Some(Json.JArray(items))) =>
                        let (read, problem) = readSamples(who, Vector.toList(items), Nil, None);
                        matchPlaces(who, places, 0, List.toMap(read), Nil, problem)
                    case _ => Elevation.sampleFailure("${who} answered no samples", Nil)
                }
            case Ok(_) => Elevation.sampleFailure("${who} answered no samples", Nil)
        }

    /// One sample: the index it was asked at, and its height and resolution where the
    /// model holds one. A resolution the service leaves out is nought, an unknown one,
    /// rather than a place with no height.
    def sampleOf(who: String, json: Json): Result[String, (Int32, Option[(Float64, Float64)])] =
        match json {
            case Json.JObject(members) =>
                let at = Map.get("locationId", members) |> Option.flatMap(whole);
                let height = match Map.get("value", members) {
                    case Some(Json.JString(spelled)) => Float64.fromString(spelled)
                    case _                           => None
                };
                let resolution = Map.get("resolution", members) |> Option.flatMap(Geometry.number) |> Option.getWithDefault(0.0);
                match at {
                    case None     => Err("${who} answered a sample with no locationId")
                    case Some(id) => Ok((id, Option.map(h -> (h, resolution), height)))
                }
            case _ => Err("${who} answered a sample that is no object")
        }

    def whole(json: Json): Option[Int32] =
        match json {
            case Json.JNumber(spelled) => Int32.fromString(BigDecimal.toPlainString(spelled))
            case _                     => None
        }

    def firstProblem(problem: Option[String], next: String): Option[String] =
        match problem {
            case Some(_) => problem
            case None    => Some(next)
        }

    def readSamples(who: String, rest: List[Json], valid: List[(Int32, Option[(Float64, Float64)])], problem: Option[String]): (List[(Int32, Option[(Float64, Float64)])], Option[String]) =
        match rest {
            case Nil => (valid, problem)
            case one :: more =>
                match sampleOf(who, one) {
                    case Ok(pair) => readSamples(who, more, pair :: valid, problem)
                    case Err(p)   => readSamples(who, more, valid, firstProblem(problem, p))
                }
        }

    def matchPlaces(who: String, places: List[Place], at: Int32, read: Map[Int32, Option[(Float64, Float64)]], kept: List[Elevation.Sample], problem: Option[String]): Elevation.SampleBatch =
        match places {
            case Nil => Elevation.sampleOutcome(problem, List.reverse(kept))
            case place :: more =>
                match Map.get(at, read) {
                    case Some(Some((height, resolution))) =>
                        let sample = {place = place, metres = height, resolution = resolution};
                        matchPlaces(who, more, at + 1, read, sample :: kept, problem)
                    case Some(None) =>
                        let p = "${who} holds no height at ${Geometry.Write.coordinate(place#lon, place#lat)}";
                        matchPlaces(who, more, at + 1, read, kept, firstProblem(problem, p))
                    case None =>
                        let p = "${who} answered no sample for ${Geometry.Write.coordinate(place#lon, place#lat)}";
                        matchPlaces(who, more, at + 1, read, kept, firstProblem(problem, p))
                }
        }
}
