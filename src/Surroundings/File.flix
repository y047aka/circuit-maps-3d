/// A circuit's surroundings as the bytes a consumer reads, written and read back.
///
/// The profile is the one elm-motorsport-analysis's reading takes, and what it requires
/// is kept as it is:
///
///     {
///       "attribution": "© OpenStreetMap contributors",
///       "license": "ODbL",
///       "surveyedAt": "<the answer's osm3s.timestamp_osm_base>",
///       "extent": {"south": …, "west": …, "north": …, "east": …},
///       "areas": [ {"kind": "building" | "parking" | "water", "ring": [[lon, lat], …]}, … ],
///       "lines": [ {"kind": "major" | "minor", "line": [[lon, lat], …]}, … ]
///     }
///
/// `areas`, `lines` and `attribution` are what that reading asks for, and a kind it does
/// not know refuses the file there; the roads are `lines`, not `roads`. `extent` is the
/// box the answer was asked of, which a consumer's reading passes over and the check
/// reads, and `surveyedAt` is absent where the answer carried no stamp.
///
/// Degrees are written lon before lat, as GeoJSON gives them, at the sixth decimal they
/// were laid to, with no zero after the last digit that says something. Each area and
/// each road is one line of the file, so a refreshed survey reads in review as the ways
/// that moved.
///
/// `read` is the one reading of a published file here, and refuses what the profile
/// forbids: a kind no consumer knows, a way of fewer than two points, areas out of the
/// order they are drawn in, a file that does not carry the ODbL attribution.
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

    /// The file as a consumer reads it.
    pub def file(laid: Surroundings): String =
        let stamp = match laid#surveyedAt {
            case None     => ""
            case Some(at) => "  \"surveyedAt\": ${text(at)},\n"
        };
        "{\n"
            + "  \"attribution\": ${text(attribution())},\n"
            + "  \"license\": ${text(licence())},\n"
            + stamp
            + "  \"extent\": ${extent(laid#extent)},\n"
            + "  \"areas\": ${listed(List.map(area, laid#areas))},\n"
            + "  \"lines\": ${listed(List.map(road, laid#lines))}\n"
            + "}\n"

    def extent(box: Box): String =
        "{\"south\":${degrees(box#south)},\"west\":${degrees(box#west)},\"north\":${degrees(box#north)},\"east\":${degrees(box#east)}}"

    /// A list of ways, one to a line; an empty one on the line it opens on.
    def listed(items: List[String]): String =
        if (List.isEmpty(items)) "[]"
        else "[\n${String.intercalate(",\n", List.map(item -> "    ${item}", items))}\n  ]"

    def area(one: Area): String =
        "{\"kind\":${text(one#kind)},\"ring\":${points(one#ring)}}"

    def road(one: Road): String =
        "{\"kind\":${text(one#kind)},\"line\":${points(one#line)}}"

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
                    _      <- claimed("attribution", attribution(), root);
                    _      <- claimed("license", licence(), root);
                    box    <- boxOf(root);
                    areas  <- each("areas", root, areaOf);
                    lines  <- each("lines", root, roadOf);
                    _      <- inOrder(areas)
                ) yield {
                    extent     = box,
                    surveyedAt = Geometry.word("surveyedAt", root),
                    areas      = areas,
                    lines      = lines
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

    /// Every item of one of the file's lists, read by the reading that knows what an
    /// item of it is; a refusal names the list and the item's place in it, counted from
    /// one.
    def each(key: String, root: Map[String, Json], reading: Map[String, Json] -> Result[String, a]): Result[String, List[a]] =
        match Map.get(key, root) {
            case Some(Json.JArray(items)) =>
                Vector.toList(items)
                    |> List.zip(List.range(1, Vector.length(items) + 1))
                    |> Result.traverse(pair -> match pair {
                        case (at, Json.JObject(members)) => reading(members) |> Result.mapErr(problem -> "${key} item ${at}: ${problem}")
                        case (at, _)                     => Err("${key} item ${at} is no object")
                    })
            case _ => Err("it gives no ${key}")
        }

    def areaOf(members: Map[String, Json]): Result[String, Area] =
        forM(
            kind <- kindOf(members, Surroundings.Lay.areaKinds());
            ring <- placesOf("ring", members)
        ) yield {kind = kind, ring = ring}

    def roadOf(members: Map[String, Json]): Result[String, Road] =
        forM(
            kind <- kindOf(members, Surroundings.Lay.lineKinds());
            line <- placesOf("line", members)
        ) yield {kind = kind, line = line}

    /// A kind a consumer knows. One it does not refuses its whole file there, so it is
    /// refused here first.
    def kindOf(members: Map[String, Json], known: List[String]): Result[String, String] =
        match Geometry.word("kind", members) {
            case Some(kind) if List.memberOf(kind, known) => Ok(kind)
            case Some(kind) => Err("\"${kind}\" is no kind of ${String.intercalate(", ", known)}")
            case None       => Err("it names no kind")
        }

    /// A way's degrees, read as every position in this project is read, and enough of
    /// them to draw.
    def placesOf(key: String, members: Map[String, Json]): Result[String, List[Place]] =
        match Map.get(key, members) {
            case Some(Json.JArray(items)) =>
                Geometry.places(key, Vector.toList(items))
                    |> Result.flatMap(at -> if (List.length(at) < 2) Err("its ${key} holds fewer than two points") else Ok(at))
            case _ => Err("it gives no ${key}")
        }

    /// The areas in the order they are drawn, widest first: one out of that order is
    /// drawn over a narrower area it should stand under.
    def inOrder(areas: List[Area]): Result[String, Unit] =
        let spreads = List.map(one -> Surroundings.Lay.spread(one#ring), areas);
        let steps = List.zip(spreads, List.drop(1, spreads));
        match List.zip(List.range(2, List.length(steps) + 2), steps) |> List.find(step -> match step { case (_, (one, next)) => next > one }) {
            case None          => Ok(())
            case Some((at, _)) => Err("areas item ${at} is wider than the one before it, so it would be drawn over it")
        }
}
