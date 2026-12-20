/// A circuit's surroundings, laid out of an answer: the box round the lap they are asked
/// of, which kind each way is drawn as, and the degrees each is drawn through.
///
/// What a drawing puts under a lap is four kinds of ground, and nothing else is kept:
///
///   * areas — a `building`, a car park (`amenity=parking`), a stretch of water
///     (`natural=water`) — drawn filled, in the order `ordered` gives;
///   * lines — the roads, `major` or `minor` by their `highway` class. A footway, a
///     step, a cycle path or a raceway is no road a drawing of the ground needs, and is
///     dropped; the lap itself is the geometry's to draw.
///
/// A way tagged as more than one is drawn as the first of building, car park, water and
/// road it is: a car park's service road tagged `amenity=parking` is the car park.
///
/// This is the reading only — it opens nothing. The asking is `Surroundings`', the
/// question `Overpass.Query.surroundings`, and the bytes `Surroundings.File`'s.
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
        ring = List[Place]
    }

    /// One road: how much of a road it is, and its line in degrees.
    pub type alias Road = {
        kind = String,
        line = List[Place]
    }

    /// The ground round one circuit: the box it was asked of, the moment of the map the
    /// answer surveyed, and what the box held.
    pub type alias Surroundings = {
        extent     = Box,
        surveyedAt = Option[String],
        areas      = List[Area],
        lines      = List[Road]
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

    /// Which kind one way's tags draw it as. A slip road, `<class>_link`, is drawn as its
    /// class is.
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

    /// An answer laid: every way drawn as its kind, through its degrees at the sixth
    /// decimal — a tenth of a metre — with a point that rounds onto the one before it
    /// dropped, and a way left with fewer than two points dropped whole. A node comes
    /// in an `out geom` answer only where a way names it, inline, so an answer's nodes
    /// and relations are nothing to lay.
    pub def laid(extent: Box, answer: Answer): Surroundings =
        let ways = List.filter(each -> each#kind == "way", answer#elements);
        let drawn = List.filterMap(wayOf, ways);
        {
            extent     = extent,
            surveyedAt = answer#surveyedAt,
            areas      = ordered(List.filterMap(each -> match each { case (Drawn.AsArea(kind), at) => Some({kind = kind, ring = at}), case _ => None }, drawn)),
            lines      = List.filterMap(each -> match each { case (Drawn.AsLine(kind), at) => Some({kind = kind, line = at}), case _ => None }, drawn)
        }

    def wayOf(way: Element): Option[(Drawn, List[Place])] =
        match drawnAs(way#tags) {
            case Drawn.Dropped => None
            case kind =>
                let at = pointsOf(way#line);
                if (List.length(at) < 2) None else Some((kind, at))
        }

    /// A way's degrees as they are drawn: each rounded to the sixth decimal, and a point
    /// rounding onto the one before it said once.
    pub def pointsOf(line: List[Place]): List[Place] =
        line
            |> List.map(at -> {lon = sixth(at#lon), lat = sixth(at#lat)})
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
