/// A circuit's surroundings, laid out of an answer: the box round the lap they are asked
/// of, which kind each way is drawn as, and the degrees each is drawn through. The kinds
/// a consumer reads are README's "The surroundings profile".
///
/// This is the reading only — it opens nothing.
///
/// OpenStreetMap data is © OpenStreetMap contributors, under the ODbL; what is laid here
/// is a derivative of their ways.
pub mod Surroundings.Lay {

    use Circuit.Box
    use Geodesy.Place
    use Overpass.Answer.Answer
    use Overpass.Answer.Element
    use Overpass.Answer.Tags

    /// One filled shape: what kind of ground it is, and its ring in degrees.
    pub type alias Area = {
        kind = String,
        ring = List[Place],
        // One representative ground height, repeated at each ring position. Areas keep
        // their original ring; roads carry a height for every position of their line.
        elevation = Option[List[Float64]]
    }

    /// One road: how much of a road it is, and its line in degrees.
    pub type alias Road = {
        kind = String,
        line = List[Place],
        // One height per position of `line`, aligned by index.
        elevation = Option[List[Float64]]
    }

    /// The ground round one circuit: the box it was asked of, the moment of the map the
    /// answer surveyed, and what the box held.
    pub type alias Surroundings = {
        extent     = Box,
        surveyedAt = Option[String],
        areas      = List[Area],
        lines      = List[Road],
        // The terrain dataset shared by every height in this collection. `None` is the
        // original, height-less surroundings profile.
        elevation  = Option[Elevation.Dataset]
    }

    /// What one way is drawn as, if it is drawn at all.
    pub enum Drawn with Eq {
        case AsArea(String)
        case AsLine(String)
        case Dropped
    }

    // ------------------------------------------------------------------ the box

    /// How far past the lap the box reaches on every side, in metres: enough for the
    /// roads and car parks a paddock opens onto, and no town besides.
    pub def margin(): Float64 = 500.0

    /// The box the surroundings are asked of: the lap's own extent, widened by `margin`
    /// on every side — north and south by the sphere's degrees, east and west by those
    /// scaled at the geometry's own `parallel`, the one the drawing projects through —
    /// and rounded to the fifth decimal, about a metre, so the box is spelled the same
    /// on every run that reads the same lap.
    pub def extentOf(outline: List[Place], parallel: Float64): Result[String, Box] =
        match outline {
            case Nil => Err("the outline holds no points to draw a box round")
            case first :: rest =>
                let widest = List.foldLeft(
                    (box, at) -> {
                        south = Float64.min(box#south, at#lat),
                        west  = Float64.min(box#west, at#lon),
                        north = Float64.max(box#north, at#lat),
                        east  = Float64.max(box#east, at#lon)
                    },
                    {south = first#lat, west = first#lon, north = first#lat, east = first#lon},
                    rest
                );
                let northSouth = margin() / (Geodesy.radians() * Geodesy.earthMetres());
                let eastWest = northSouth / Geodesy.cos(parallel);
                Ok({
                    south = fifth(widest#south - northSouth),
                    west  = fifth(widest#west - eastWest),
                    north = fifth(widest#north + northSouth),
                    east  = fifth(widest#east + eastWest)
                })
        }

    def fifth(degrees: Float64): Float64 = rounded(100000.0, degrees)

    // ------------------------------------------------------------------ the kinds

    /// The kinds an area is drawn as. A consumer's reading refuses any other, so a kind
    /// added here is a kind every consumer is taught first.
    pub def areaKinds(): List[String] = "building" :: "parking" :: "water" :: Nil

    /// The kinds a road is drawn as.
    pub def lineKinds(): List[String] = "major" :: "minor" :: Nil

    /// The `highway` classes drawn as a `major` road: every road a car can be routed
    /// along, from the motorway down to a residential street.
    pub def majorRoads(): List[String] =
        "motorway" :: "trunk" :: "primary" :: "secondary" :: "tertiary" ::
        "unclassified" :: "residential" :: Nil

    /// The `highway` classes drawn as a `minor` road: the paddock's service roads, and the
    /// tracks round a circuit's fields.
    pub def minorRoads(): List[String] = "service" :: "track" :: Nil

    /// Which kind one way's tags draw it as: the first of building, car park, water and
    /// road it is, so a car park's service road tagged `amenity=parking` is the car park.
    /// A slip road, `<class>_link`, is drawn as its class is.
    pub def drawnAs(tags: Tags): Drawn =
        if (Map.memberOf("building", tags))
            Drawn.AsArea("building")
        else if (Map.get("amenity", tags) == Some("parking"))
            Drawn.AsArea("parking")
        else if (Map.get("natural", tags) == Some("water"))
            Drawn.AsArea("water")
        else
            match Map.get("highway", tags) {
                case None => Drawn.Dropped
                case Some(spelled) =>
                    let class = if (String.endsWith({suffix = "_link"}, spelled)) String.dropRight(5, spelled) else spelled;
                    if (List.memberOf(class, majorRoads())) Drawn.AsLine("major")
                    else if (List.memberOf(class, minorRoads())) Drawn.AsLine("minor")
                    else Drawn.Dropped
            }

    // ------------------------------------------------------------------ the laying

    /// An answer laid: every way drawn as its kind (`drawnAs`) through its degrees
    /// (`pointsOf`); a road left with fewer than two points is dropped whole, and so is
    /// an area that is no Polygon ring (`ringOf`). A node comes in an `out geom` answer
    /// only where a way names it, inline, so an answer's nodes and relations are nothing
    /// to lay.
    ///
    /// The file claims `extent` as the box it was asked of, so an answer holding a way
    /// that stands wholly outside it — Overpass answers a box only with ways that reach
    /// into it — was asked of other ground, and is refused rather than stamped with this
    /// box. An answer asked of a box inside this one passes: it holds no such way.
    pub def laid(extent: Box, answer: Answer): Result[String, Surroundings] =
        let ways = List.filter(each -> each#kind == "way", answer#elements);
        match List.find(way -> not reaches(extent, way#line), ways) {
            case Some(way) =>
                Err("way ${way#id} stands wholly outside ${Circuit.extent(extent)}: the answer was asked of other ground")
            case None =>
                let drawn = List.filterMap(wayOf, ways);
                Ok({
                    extent     = extent,
                    surveyedAt = answer#surveyedAt,
                    areas      = ordered(List.filterMap(each -> match each { case (Drawn.AsArea(kind), at) => Some({kind = kind, ring = at, elevation = None}), case _ => None }, drawn)),
                    lines      = List.filterMap(each -> match each { case (Drawn.AsLine(kind), at) => Some({kind = kind, line = at, elevation = None}), case _ => None }, drawn),
                    elevation  = None
                })
        }

    /// Whether a way's line could reach into the box: the box round the line meets it.
    /// That is all Overpass's own test can have answered, and a line of no points — a way
    /// the answer gave no geometry — reaches nowhere.
    def reaches(extent: Box, line: List[Place]): Bool =
        match line {
            case Nil => false
            case _   =>
                List.exists(at -> at#lon >= extent#west, line) and List.exists(at -> at#lon <= extent#east, line) and
                List.exists(at -> at#lat >= extent#south, line) and List.exists(at -> at#lat <= extent#north, line)
        }

    def wayOf(way: Element): Option[(Drawn, List[Place])] =
        match drawnAs(way#tags) {
            case Drawn.Dropped => None
            case Drawn.AsArea(kind) => ringOf(pointsOf(way#line)) |> Option.map(ring -> (Drawn.AsArea(kind), ring))
            case kind =>
                let at = pointsOf(way#line);
                if (List.length(at) < 2) None else Some((kind, at))
        }

    /// A ring as a GeoJSON Polygon holds one: closed, four positions at the least, and
    /// running counter-clockwise, as RFC 7946 asks of an exterior ring. A way that does
    /// not close — a part of a lake mapped as a relation's member — bounds no area, and
    /// a closed way that rounded down to a line or a point covers none.
    pub def ringOf(at: List[Place]): Option[List[Place]] =
        match (List.head(at), List.last(at)) {
            case (Some(first), Some(last)) if List.length(at) >= 4 and first#lon == last#lon and first#lat == last#lat =>
                Some(if (turning(at) < 0.0) List.reverse(at) else at)
            case _ => None
        }

    /// Twice the area a ring encloses, in degrees east by degrees north: positive where it
    /// runs counter-clockwise, negative where it runs clockwise. Taken about the ring's
    /// first point, so a building's square metres are not lost against the hundred-odd
    /// degrees of its longitude.
    pub def turning(ring: List[Place]): Float64 =
        match ring {
            case Nil => 0.0
            case origin :: _ =>
                List.zip(ring, List.drop(1, ring))
                    |> List.foldLeft((sum, pair) -> match pair {
                        case (a, b) => sum + ((a#lon - origin#lon) * (b#lat - origin#lat) - (b#lon - origin#lon) * (a#lat - origin#lat))
                    }, 0.0)
        }

    /// A way's degrees as they are drawn: each rounded to the sixth decimal, and a point
    /// rounding onto the one before it said once.
    pub def roundPlace(at: Place): Place =
        let lon = sixth(at#lon);
        let lat = sixth(at#lat);
        {lon = if (lon == 0.0) 0.0 else lon, lat = if (lat == 0.0) 0.0 else lat}

    pub def pointsOf(line: List[Place]): List[Place] =
        line
            |> List.map(roundPlace)
            |> List.foldLeft((kept, at) -> match kept {
                case last :: _ if last#lon == at#lon and last#lat == at#lat => kept
                case _                                                       => at :: kept
            }, Nil)
            |> List.reverse

    def sixth(degrees: Float64): Float64 = rounded(1000000.0, degrees)

    /// A number rounded to the nearest `1 / scale`, a half rounding up — the rounding
    /// JavaScript's `Math.round` states, so a box and a point round as the consumer's own
    /// arithmetic would.
    def rounded(scale: Float64, degrees: Float64): Float64 =
        Float64.floor(degrees * scale + 0.5) / scale

    /// The areas in the order they are drawn: the widest first, so a building is drawn
    /// over the car park it stands in rather than under it. Wide is the box round a
    /// ring, in degrees east by degrees north, which is all a drawing order needs; two
    /// rings as wide keep the order the answer gave them.
    pub def ordered(areas: List[Area]): List[Area] =
        areas
            |> List.zip(List.range(0, List.length(areas)))
            |> List.map(pair -> match pair { case (at, area) => (spread(area#ring), at, area) })
            |> List.sortWith((a, b) -> match (a, b) {
                case ((wide, at, _), (other, otherAt, _)) =>
                    match other <=> wide {
                        case Comparison.EqualTo => at <=> otherAt
                        case unequal            => unequal
                    }
            })
            |> List.map(triple -> match triple { case (_, _, area) => area })

    /// How wide a ring stands: the box round it, east by north, in degrees.
    pub def spread(ring: List[Place]): Float64 =
        match ring {
            case Nil => 0.0
            case first :: rest =>
                let box = List.foldLeft(
                    (held, at) -> {
                        south = Float64.min(held#south, at#lat),
                        west  = Float64.min(held#west, at#lon),
                        north = Float64.max(held#north, at#lat),
                        east  = Float64.max(held#east, at#lon)
                    },
                    {south = first#lat, west = first#lon, north = first#lat, east = first#lon},
                    rest
                );
                (box#east - box#west) * (box#north - box#south)
        }
}
