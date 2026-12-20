/// A circuit's surroundings as the bytes a consumer reads, written and read back: a
/// GeoJSON FeatureCollection whose profile is README's "The surroundings profile";
/// `read` refuses what it forbids.
///
/// Each area and each road is one line of the file, so a refreshed survey reads in
/// review as the ways that moved.
pub mod Surroundings.File {

    use Circuit.Box
    use Geodesy.Place
    use Surroundings.Lay.Area
    use Surroundings.Lay.Road
    use Surroundings.Lay.Surroundings
    use Util.Json.Json

    /// The copyright every drawing of OpenStreetMap's data says, in the words its
    /// attribution guidelines give.
    pub def attribution(): String = "© OpenStreetMap contributors"

    /// The licence the data is under.
    pub def licence(): String = "ODbL"

    // ------------------------------------------------------------------ the writing

    /// The file as a consumer reads it: the claims about the whole as the collection's
    /// own members, then the areas, widest first, then the roads.
    pub def file(laid: Surroundings): String =
        let stamp = match laid#surveyedAt {
            case None     => ""
            case Some(at) => "  \"surveyed_at\": ${text(at)},\n"
        };
        let features = List.map(area, laid#areas) ++ List.map(road, laid#lines);
        "{\n"
            + "  \"type\": \"FeatureCollection\",\n"
            + "  \"attribution\": ${text(attribution())},\n"
            + "  \"license\": ${text(licence())},\n"
            + stamp
            + "  \"extent\": ${extent(laid#extent)},\n"
            + "  \"features\": ${listed(features)}\n"
            + "}\n"

    def extent(box: Box): String =
        "{\"south\":${degrees(box#south)},\"west\":${degrees(box#west)},\"north\":${degrees(box#north)},\"east\":${degrees(box#east)}}"

    /// A list of features, one to a line; an empty one on the line it opens on.
    def listed(items: List[String]): String =
        if (List.isEmpty(items)) "[]"
        else "[\n${String.intercalate(",\n", List.map(item -> "    ${item}", items))}\n  ]"

    def area(one: Area): String =
        feature(one#kind, "Polygon", "[${points(one#ring)}]")

    def road(one: Road): String =
        feature(one#kind, "LineString", points(one#line))

    def feature(kind: String, shape: String, coordinates: String): String =
        "{\"type\":\"Feature\",\"properties\":{\"kind\":${text(kind)}},\"geometry\":{\"type\":\"${shape}\",\"coordinates\":${coordinates}}}"

    def points(at: List[Place]): String =
        "[${String.intercalate(",", List.map(each -> "[${degrees(each#lon)},${degrees(each#lat)}]", at))}]"

    /// A degree as the file spells it: the sixth decimal it was laid to, the zeros after
    /// its last digit that says something left off — `136.5` and not `136.500000` — and
    /// never an exponent, which Java reaches for under a thousandth and a degree of
    /// longitude near Greenwich, Le Mans's, would otherwise be written in.
    pub def degrees(value: Float64): String =
        let fixed = Util.Format.fixed(6, value);
        let trimmed = String.trimRight(String.dropWhileRight(c -> c == '0', fixed));
        let spelled = if (String.endsWith({suffix = "."}, trimmed)) String.dropRight(1, trimmed) else trimmed;
        if (spelled == "-0") "0" else spelled

    def text(spelled: String): String = Geometry.Write.text(spelled)

    // ------------------------------------------------------------------ the reading

    /// A published file, read back into what was laid, or the first thing in it the
    /// profile forbids. `name` is the file the refusal names.
    pub def read(name: String, spelled: String): Result[String, Surroundings] =
        match Util.Json.parse(spelled) {
            case Err(problem) => Err("${name}: no JSON: ${problem}")
            case Ok(Json.JObject(root)) =>
                let laid = forM(
                    _        <- claimed("type", "FeatureCollection", root);
                    _        <- claimed("attribution", attribution(), root);
                    _        <- claimed("license", licence(), root);
                    box      <- boxOf(root);
                    features <- featuresOf(root);
                    split    <- areasFirst(features);
                    _        <- inOrder(fst(split))
                ) yield {
                    extent     = box,
                    surveyedAt = Geometry.word("surveyed_at", root),
                    areas      = fst(split),
                    lines      = snd(split)
                };
                Result.mapErr(problem -> "${name}: ${problem}", laid)
            case Ok(_) => Err("${name}: the file is no JSON object")
        }

    /// A claim the file must carry as written: the attribution and the licence are the
    /// condition the data is drawn on, and a file that dropped them is not to be served.
    def claimed(key: String, expected: String, root: Map[String, Json]): Result[String, Unit] =
        match Geometry.word(key, root) {
            case Some(spelled) if spelled == expected => Ok(())
            case Some(spelled)                        => Err("its ${key} is \"${spelled}\", not \"${expected}\"")
            case None                                 => Err("it carries no ${key}")
        }

    def boxOf(root: Map[String, Json]): Result[String, Box] =
        match Map.get("extent", root) {
            case Some(Json.JObject(sides)) =>
                let side = name -> Map.get(name, sides) |> Option.flatMap(Geometry.number) |> Option.toOk("its extent gives no ${name}");
                forM(
                    south <- side("south");
                    west  <- side("west");
                    north <- side("north");
                    east  <- side("east")
                ) yield {south = south, west = west, north = north, east = east}
            case _ => Err("it gives no extent")
        }

    /// One feature read: an area where its geometry is a Polygon, a road where it is a
    /// LineString.
    enum Drawn {
        case AnArea(Area)
        case ARoad(Road)
    }

    /// Every feature of the file, read in order; a refusal names the feature's place,
    /// counted from one.
    def featuresOf(root: Map[String, Json]): Result[String, List[Drawn]] =
        match Map.get("features", root) {
            case Some(Json.JArray(items)) =>
                Vector.toList(items)
                    |> List.zip(List.range(1, Vector.length(items) + 1))
                    |> Result.traverse(pair -> match pair {
                        case (at, Json.JObject(members)) => featureOf(members) |> Result.mapErr(problem -> "features item ${at}: ${problem}")
                        case (at, _)                     => Err("features item ${at} is no object")
                    })
            case _ => Err("it gives no features")
        }

    def featureOf(members: Map[String, Json]): Result[String, Drawn] =
        match (Geometry.word("type", members), Map.get("properties", members), Map.get("geometry", members)) {
            case (Some("Feature"), Some(Json.JObject(props)), Some(Json.JObject(shape))) =>
                match (Geometry.word("type", shape), Map.get("coordinates", shape)) {
                    case (Some("Polygon"), Some(Json.JArray(rings))) =>
                        forM(
                            kind <- kindOf(props, Surroundings.Lay.areaKinds());
                            ring <- ringOf(Vector.toList(rings))
                        ) yield Drawn.AnArea({kind = kind, ring = ring})
                    case (Some("LineString"), Some(Json.JArray(positions))) =>
                        forM(
                            kind <- kindOf(props, Surroundings.Lay.lineKinds());
                            line <- Geometry.places("line", Vector.toList(positions));
                            _    <- if (List.length(line) < 2) Err("its line holds fewer than two points") else Ok(())
                        ) yield Drawn.ARoad({kind = kind, line = line})
                    case (Some(other), _) => Err("its geometry is a ${other}, neither a Polygon nor a LineString")
                    case (None, _)        => Err("its geometry names no type")
                }
            case _ => Err("it is no Feature with properties and a geometry")
        }

    /// A Polygon's one ring, as `Surroundings.Lay.ringOf` lays it: closed, four positions
    /// at the least, counter-clockwise. A hole is nothing the laying draws.
    def ringOf(rings: List[Json]): Result[String, List[Place]] =
        match rings {
            case Json.JArray(positions) :: Nil =>
                Geometry.places("ring", Vector.toList(positions)) |> Result.flatMap(at ->
                    if (Option.isEmpty(Surroundings.Lay.ringOf(at))) Err("its ring is not closed over four positions")
                    else if (Surroundings.Lay.turning(at) < 0.0) Err("its ring runs clockwise")
                    else Ok(at))
            case _ => Err("its Polygon holds other than one ring")
        }

    /// A kind a consumer knows. One it does not refuses its whole file there, so it is
    /// refused here first.
    def kindOf(props: Map[String, Json], known: List[String]): Result[String, String] =
        match Geometry.word("kind", props) {
            case Some(kind) if List.memberOf(kind, known) => Ok(kind)
            case Some(kind) => Err("\"${kind}\" is no kind of ${String.intercalate(", ", known)}")
            case None       => Err("it names no kind")
        }

    /// The areas, then the roads: an area after a road would be drawn over it.
    def areasFirst(features: List[Drawn]): Result[String, (List[Area], List[Road])] =
        let areas = List.filterMap(one -> match one { case Drawn.AnArea(a) => Some(a), case _ => None }, features);
        let roads = List.filterMap(one -> match one { case Drawn.ARoad(r) => Some(r), case _ => None }, features);
        let leading = List.length(List.takeWhile(one -> match one { case Drawn.AnArea(_) => true, case _ => false }, features));
        if (leading == List.length(areas)) Ok((areas, roads))
        else Err("features item ${leading + 1} is a road standing before an area, which would be drawn over it")

    /// The areas in the order they are drawn, widest first: one out of that order is
    /// drawn over a narrower area it should stand under.
    def inOrder(areas: List[Area]): Result[String, Unit] =
        let spreads = List.map(one -> Surroundings.Lay.spread(one#ring), areas);
        let steps = List.zip(spreads, List.drop(1, spreads));
        match List.zip(List.range(2, List.length(steps) + 2), steps) |> List.find(step -> match step { case (_, (one, next)) => next > one }) {
            case None          => Ok(())
            case Some((at, _)) => Err("features item ${at} is wider than the area before it, so it would be drawn over it")
        }
}
