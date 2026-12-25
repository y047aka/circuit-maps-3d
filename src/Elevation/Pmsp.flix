/// The Prefeitura de São Paulo's 2017 LiDAR survey: São Paulo alone.
///
/// It is published as 5,544 LAZ tiles in an S3 bucket, on SIRGAS 2000 / UTM 23S, and as no
/// service a place can be asked of. The tiles are named by the city's map sheets, which
/// are not squares on that grid, so which tile holds a place is read off every tile's own
/// header, whose extent stands at a fixed offset in its first 227 bytes. The tiles a place
/// stands within reach of are then read through, and only their ground returns (class 2)
/// near some place are kept.
///
/// Reading every header takes over four hours at this project's pace, so what they say is
/// kept (`Circuit.keptTiles`), each beside the tag the bucket's listing gives the tile's
/// contents. A run asks for the listing, six pages of it, and reads the headers of the
/// tiles that are new to it or whose tag has changed.
///
/// A place's height is the median of the ground returns within 1 m of it, or within 1.5 m
/// where none stands that near: under a bridge the ground holds no return. The sample's
/// resolution is the radius it was read within.
///
/// A place of the surroundings is mostly a building, and no ground returns from under a
/// roof: three quarters of Interlagos' buildings have none within 1.5 m. Those are read
/// within wider circles, up to 25 m (`wideRadii`), which is a source of its own
/// (`Elevation.Source.PmspLidar2017Wide`) so that a lap is never read that loosely.
pub mod Elevation.Pmsp {

    import com.github.mreutegg.laszip4j.LASReader
    import java.io.InputStream
    import java.lang.{Double => JDouble}
    import java.net.URLEncoder
    import java.nio.charset.StandardCharsets

    use Geodesy.Place
    use Geodesy.Utm.Grid
    use Net.HttpRequest.HttpRequest
    use Net.Https.Https
    use Util.Json.Json
    use Sys.Console

    pub def service(): String = "https://laz-m3dc-pmsp.s3.sa-east-1.amazonaws.com"

    def who(): String = "PMSP LiDAR 2017"

    /// The kept files' name for the wider reading, which the one bucket would not tell apart.
    pub def wideService(): String = "${service()}#ground-within-25m"

    /// How far from a place its ground returns are looked for, nearest first.
    pub def radii(): List[Float64] = 1.0 :: 1.5 :: Nil

    pub def wideRadii(): List[Float64] = List.append(radii(), 3.0 :: 5.0 :: 10.0 :: 25.0 :: Nil)

    def reachOf(radii: List[Float64]): Float64 =
        List.foldLeft(Float64.max, 0.0, radii)

    def ground(): Int16 = 2i16

    /// What a tile's header says of it: where its points stand, and how its stored
    /// integers come to metres.
    pub type alias Tile = {
        name   = String,
        scale  = (Float64, Float64, Float64),
        offset = (Float64, Float64, Float64),
        west   = Float64,
        east   = Float64,
        south  = Float64,
        north  = Float64
    }

    /// A tile as the bucket lists it: its key, and the tag that changes with its contents.
    pub type alias Listed = {
        name = String,
        etag = String
    }

    /// What a tile's header said, and the tag the tile was listed under when it was read.
    pub type alias Indexed = {
        etag = String,
        tile = Tile
    }

    /// One ground return, in metres on the zone.
    pub type alias Return = {
        east  = Float64,
        north = Float64,
        up    = Float64
    }

    pub def sample(places: List[Place]): Result[String, List[Elevation.Sample]] \ { IO, Https } =
        let answer = samplePartial(radii(), places);
        match answer#problem {
            case None    => Ok(answer#samples)
            case Some(p) => Err(p)
        }

    pub def samplePartial(within: List[Float64], places: List[Place]): Elevation.SampleBatch \ { IO, Https } =
        samplePartialWith(within, places, _ -> Ok(()))

    /// Read each tile once in this run, and every place off them within the nearest of the
    /// `radii` that holds a ground return. If a later tile or place fails, earlier heights
    /// are returned beside the problem; they are handed to `checkpoint` before each further
    /// tile is read, a tile being what a run that stops would lose.
    pub def samplePartialWith(radii: List[Float64], places: List[Place], checkpoint: List[Elevation.Sample] -> Result[String, Unit] \ ef): Elevation.SampleBatch \ { IO, Https, ef } =
        let grids = List.map(Geodesy.Utm.gridOf(23, true), places);
        let reach = reachOf(radii);
        let cells = List.foldLeft((kept, at) -> List.foldLeft((acc, cell) -> Set.insert(cell, acc), kept, around(reach, 1, at)), Set.empty(), grids);
        let setup = forM(
            have   <- keptIndex();
            listed <- listing(None, Nil);
            tiles  <- indexed(listed, have, opened, keepIndex(List.length(listed)))
        ) yield tiles;
        match setup {
            case Err(problem) => Elevation.sampleFailure(problem, Nil)
            case Ok(tiles) =>
                let wanted = List.filter(tile -> List.exists(within(reach, tile), grids), tiles);
                // A tile is streamed past the handler that paces every other request, so
                // the pace is kept here, before each.
                let readTile = tile -> {
                    Net.HttpLayer.sleep(Time.Duration.toMillis(Service.pace()));
                    Service.streamed(urlOf(tile#name), who(), groundNear(tile, reach, cells))
                };
                samplePlacesWithReader(radii, List.zip(places, grids), wanted, readTile, checkpoint)
        }

    /// Calculate places with a caller-supplied tile reader. Keeping the reader separate
    /// from the bucket setup lets a caller supply tiles already read, or a mock that
    /// fails on a later tile, without changing the checkpointing path.
    pub def samplePlacesWithReader(radii: List[Float64], pairs: List[(Place, Grid)], wanted: List[Tile], readTile: Tile -> Result[String, List[Return]] \ ef1, checkpoint: List[Elevation.Sample] -> Result[String, Unit] \ ef2): Elevation.SampleBatch \ ef1 + ef2 =
        def ensured(toRead, ground, kept) = match toRead {
            case Nil => Ok(ground)
            case tile :: more =>
                if (Set.memberOf(tile#name, ground#read)) ensured(more, ground, kept)
                else {
                    let saved = if (List.isEmpty(kept)) Ok(()) else checkpoint(List.reverse(kept));
                    match saved |> Result.flatMap(_ -> readTile(tile)) {
                        case Err(problem) => Err(problem)
                        case Ok(returns)  => ensured(more, {read = Set.insert(tile#name, ground#read), byCell = sorted(returns, ground#byCell)}, kept)
                    }
                }
        };
        def go(rest, ground, kept) = match rest {
            case Nil => Elevation.sampleBatch(List.reverse(kept))
            case (at, grid) :: more =>
                let needed = List.filter(tile -> within(reachOf(radii), tile, grid), wanted);
                match ensured(needed, ground, kept) {
                    case Err(problem) => Elevation.sampleFailure(problem, List.reverse(kept))
                    case Ok(now) =>
                        match heightAt(radii, now#byCell, at, grid) {
                            case Err(problem) => Elevation.sampleFailure(problem, List.reverse(kept))
                            case Ok(sample)   => go(more, now, sample :: kept)
                        }
                }
        };
        go(pairs, {read = Set.empty(), byCell = Map.empty()}, Nil)

    def urlOf(name: String): String = "${service()}/${name}"

    // ---------------------------------------------------------------- the bucket

    /// Every tile, a page of the bucket's listing at a time.
    def listing(token: Option[String], kept: List[Listed]): Result[String, List[Listed]] \ { IO, Https } =
        let url = match token {
            case None        => "${service()}/?list-type=2"
            case Some(after) => "${service()}/?list-type=2&continuation-token=${URLEncoder.encode(after, StandardCharsets.UTF_8)}"
        };
        match Elevation.sentHolding(HttpRequest.get(url), who(), "<ListBucketResult") {
            case Err(problem) => Err(problem)
            case Ok(page) =>
                match listedOn(page) {
                    case Err(problem) => Err(problem)
                    case Ok(some) =>
                        let tiles = List.append(kept, some);
                        match continuationOf(page) {
                            case None        => Ok(tiles)
                            case Some(after) => listing(Some(after), tiles)
                        }
                }
        }

    /// The LAZ tiles a page of an S3 listing names, in its order. A tile listed without a
    /// tag is refused: nothing would say when its kept header had gone out of date.
    pub def listedOn(page: String): Result[String, List[Listed]] =
        let valueOf = (tag, entry) -> match String.splitOn({substr = "<${tag}>"}, entry) {
            case _ :: rest :: _ => Some(String.takeWhile(c -> c != '<', rest))
            case _              => None
        };
        String.splitOn({substr = "<Contents>"}, page)
            |> List.drop(1)
            |> List.filterMap(entry -> valueOf("Key", entry) |> Option.map(name -> (name, entry)))
            |> List.filter(match (name, _) -> String.endsWith({suffix = ".laz"}, name))
            |> Result.traverse(match (name, entry) -> match valueOf("ETag", entry) {
                case Some(tag) => Ok({name = name, etag = String.replace(src = "&quot;", dst = "", tag)})
                case None      => Err("${who()} lists ${name} without an ETag")
            })

    /// The token a truncated listing hands on, if the listing was truncated.
    pub def continuationOf(page: String): Option[String] =
        match String.splitOn({substr = "<NextContinuationToken>"}, page) {
            case _ :: rest :: _ => Some(String.takeWhile(c -> c != '<', rest))
            case _              => None
        }

    // ---------------------------------------------------------------- the kept headers

    /// How many headers are read between two keepings: a minute's.
    def between(): Int32 = 20

    /// Every listed tile's header, in the listing's order: the one `have` holds under the
    /// same tag, or else the one `open` reads. The headers read so far are handed to `keep`
    /// every `between`, and when the reading ends or fails, so the next run reads only the
    /// rest. A tile the bucket no longer lists is dropped.
    pub def indexed(listed: List[Listed], have: List[Indexed], open: String -> Result[String, Tile] \ ef1, keep: List[Indexed] -> Result[String, Unit] \ ef2): Result[String, List[Tile]] \ ef1 + ef2 =
        let tags = listed |> List.map(each -> (each#name, each#etag)) |> List.toMap;
        let current = have |> List.filter(each -> Map.get(each#tile#name, tags) == Some(each#etag));
        let ordered = held -> List.filterMap(each -> Map.get(each#name, held), listed);
        def go(rest, held, fresh) = match rest {
            case Nil => Ok(held)
            case one :: more =>
                match open(one#name) {
                    case Err(problem) =>
                        let said = "${problem} (${Map.size(held)} of ${List.length(listed)} tile headers are kept: the same command again reads the rest)";
                        match keep(ordered(held)) {
                            case Err(unkept) => Err("${said}; and they could not be kept: ${unkept}")
                            case Ok(_)       => Err(said)
                        }
                    case Ok(tile) =>
                        let now = Map.insert(one#name, {etag = one#etag, tile = tile}, held);
                        if (fresh + 1 < between())
                            go(more, now, fresh + 1)
                        else
                            match keep(ordered(now)) {
                                case Err(problem) => Err(problem)
                                case Ok(_)        => go(more, now, 0)
                            }
                }
        };
        let start = current |> List.map(each -> (each#tile#name, each)) |> List.toMap;
        let wanting = List.filter(each -> not Map.memberOf(each#name, start), listed);
        match go(wanting, start, 0) {
            case Err(problem) => Err(problem)
            case Ok(held) =>
                let all = ordered(held);
                let tiles = List.map(each -> each#tile, all);
                if (List.isEmpty(wanting) and List.length(current) == List.length(have))
                    Ok(tiles)
                else
                    keep(all) |> Result.map(_ -> tiles)
        }

    /// A tile's header, asked of the bucket.
    def opened(name: String): Result[String, Tile] \ { IO, Https } =
        Elevation.sentOpening(HttpRequest.get(urlOf(name)), who(), 227) |> Result.flatMap(tileOf(name))

    /// The kept headers, or none where none are kept yet. A malformed file is refused, as a
    /// malformed file of heights is.
    def keptIndex(): Result[String, List[Indexed]] \ IO =
        let path = Circuit.keptTiles();
        match Util.Files.exists(path) {
            case Err(problem) => Err("${path}: ${problem}")
            case Ok(false)    => Ok(Nil)
            case Ok(true) =>
                Cli.Errors.readFile(path)
                    |> Result.mapErr(problem -> "${problem}")
                    |> Result.flatMap(text -> readIndex(text) |> Result.mapErr(problem -> "${path}: ${problem}; repair or remove it"))
        }

    def keepIndex(total: Int32, index: List[Indexed]): Result[String, Unit] \ IO =
        Cli.Errors.writeFileAtomic(Circuit.keptTiles(), writtenIndex(index))
            |> Result.mapErr(problem -> "${problem}")
            |> Result.map(_ -> Console.runWithIO(() -> Console.eprintln("${who()}: ${List.length(index)} / ${total} tile headers kept")))

    /// The kept headers as they are written: whose they are, then a tile a line.
    pub def writtenIndex(index: List[Indexed]): String =
        let dataset = Elevation.datasetOf(Elevation.Source.PmspLidar2017);
        let text = Geometry.Write.text;
        let numbers = values -> "[${values |> List.map(Geometry.Write.number) |> String.intercalate(",")}]";
        let three = match (x, y, z) -> numbers(x :: y :: z :: Nil);
        let line = each -> {
            let tile = each#tile;
            "{\"name\":${text(tile#name)},\"etag\":${text(each#etag)},\"scale\":${three(tile#scale)},\"offset\":${three(tile#offset)},\"extent\":${numbers(tile#west :: tile#south :: tile#east :: tile#north :: Nil)}}"
        };
        "{\"source\": ${text(dataset#name)}, \"license\": ${text(dataset#license)}, \"service\": ${text(dataset#service)}, \"tiles\": [\n${index |> List.map(line) |> String.intercalate(",\n")}\n]}\n"

    /// The kept headers, read. A tile missing any of its parts is a file edited by hand, and
    /// is refused rather than skipped.
    pub def readIndex(text: String): Result[String, List[Indexed]] =
        match Util.Json.parse(text) {
            case Err(problem) => Err("the kept tile headers are no JSON: ${problem}")
            case Ok(Json.JObject(root)) =>
                match Map.get("tiles", root) {
                    case Some(Json.JArray(items)) =>
                        List.zip(List.range(1, Vector.length(items) + 1), Vector.toList(items))
                            |> Result.traverse(match (at, json) -> Option.toOk("the kept tile headers' tile ${at} is not whole", indexedOf(json)))
                    case _ => Err("the kept tile headers hold no tiles")
                }
            case Ok(_) => Err("the kept tile headers are no JSON object")
        }

    def indexedOf(json: Json): Option[Indexed] =
        match json {
            case Json.JObject(members) =>
                let numbers = key -> match Map.get(key, members) {
                    case Some(Json.JArray(items)) => Vector.toList(items) |> Option.traverse(Geometry.number)
                    case _                        => None
                };
                match (Geometry.word("name", members), Geometry.word("etag", members), numbers("scale"), numbers("offset"), numbers("extent")) {
                    case (Some(name), Some(etag), Some(sx :: sy :: sz :: Nil), Some(ox :: oy :: oz :: Nil), Some(west :: south :: east :: north :: Nil)) =>
                        Some({etag = etag, tile = {name = name, scale = (sx, sy, sz), offset = (ox, oy, oz), west = west, east = east, south = south, north = north}})
                    case _ => None
                }
            case _ => None
        }

    // ---------------------------------------------------------------- a tile's header

    /// A tile's header read off its opening bytes, which every LAS version lays out alike
    /// up to the extent: scale factors at 131, offsets at 155, then max x, min x, max y and
    /// min y at 179, each a little-endian double.
    pub def tileOf(name: String, head: Vector[Int8]): Result[String, Tile] =
        if (Vector.length(head) < 211)
            Err("${who()} sent ${Vector.length(head)} bytes of ${name}'s header")
        else {
            let read = i -> doubleAt(head, i);
            Ok({
                name   = name,
                scale  = (read(131), read(139), read(147)),
                offset = (read(155), read(163), read(171)),
                east   = read(179),
                west   = read(187),
                north  = read(195),
                south  = read(203)
            })
        }

    def doubleAt(bytes: Vector[Int8], start: Int32): Float64 =
        let bits = List.foldRight(
            (i, acc) -> Int64.bitwiseOr(Int64.leftShift(acc, 8), Int64.bitwiseAnd(Int8.toInt64(Vector.get(start + i, bytes)), 255i64)),
            0i64,
            List.range(0, 8)
        );
        JDouble.longBitsToDouble(bits)

    def within(reach: Float64, tile: Tile, at: Grid): Bool =
        at#east >= tile#west - reach and at#east <= tile#east + reach and
        at#north >= tile#south - reach and at#north <= tile#north + reach

    // ---------------------------------------------------------------- the points

    /// The width of the cells the returns are sorted into, in metres.
    def cell(): Float64 = 1.5

    /// A cell of a grid `width` metres wide.
    def cellOf(width: Float64, east: Float64, north: Float64): Int64 =
        let column = Float64.tryToInt64(Float64.floor(east / width)) |> Option.getWithDefault(0i64);
        let row = Float64.tryToInt64(Float64.floor(north / width)) |> Option.getWithDefault(0i64);
        column * 100000000i64 + row

    /// The cell a place stands in and the `rings` round it: every return within
    /// `rings * width` metres of the place stands in one of them.
    def around(width: Float64, rings: Int32, at: Grid): List[Int64] =
        let centre = cellOf(width, at#east, at#north);
        let steps = List.range(-rings, rings + 1) |> List.map(Int32.toInt64);
        List.flatMap(column -> List.map(row -> centre + column * 100000000i64 + row, steps), steps)

    /// The ground returns of one tile that stand in a cell, `reach` metres wide, some place
    /// is read from.
    def groundNear(tile: Tile, reach: Float64, cells: Set[Int64], stream: InputStream): Result[String, List[Return]] \ IO =
        let (xScale, yScale, zScale) = tile#scale;
        let (xOffset, yOffset, zOffset) = tile#offset;
        let walk = LASReader.getPoints(stream).iterator();
        def next(kept: List[Return]): List[Return] \ IO =
            if (not walk.hasNext())
                kept
            else {
                let point = walk.next();
                if (point.getClassification() != ground())
                    next(kept)
                else {
                    let east = Int32.toFloat64(point.getX()) * xScale + xOffset;
                    let north = Int32.toFloat64(point.getY()) * yScale + yOffset;
                    if (Set.memberOf(cellOf(reach, east, north), cells))
                        next({east = east, north = north, up = Int32.toFloat64(point.getZ()) * zScale + zOffset} :: kept)
                    else
                        next(kept)
                }
            };
        Ok(next(Nil))

    pub def cellsOf(returns: List[Return]): Map[Int64, List[Return]] =
        sorted(returns, Map.empty())

    /// More returns sorted in among those already sorted.
    def sorted(returns: List[Return], byCell: Map[Int64, List[Return]]): Map[Int64, List[Return]] =
        List.foldLeft((acc, one) -> Map.insertWith((more, have) -> List.append(more, have), cellOf(cell(), one#east, one#north), one :: Nil, acc), byCell, returns)

    // ---------------------------------------------------------------- a place's height

    /// The median of the ground returns within the nearest radius any stands within.
    pub def heightAt(radii: List[Float64], byCell: Map[Int64, List[Return]], at: Place, grid: Grid): Result[String, Elevation.Sample] =
        let read = radii |> List.findMap(radius -> {
            let rings = Float64.truncateToInt32(Float64.ceil(radius / cell()));
            let near = around(cell(), rings, grid) |> List.flatMap(each -> Map.getWithDefault(each, Nil, byCell));
            let inside = List.filter(one -> square(one#east - grid#east) + square(one#north - grid#north) <= square(radius), near);
            if (List.isEmpty(inside)) None
            else Some({place = at, metres = millimetres(median(List.map(one -> one#up, inside))), resolution = radius})
        });
        match read {
            case Some(sample) => Ok(sample)
            case None         => Err("${who()} holds no ground return within ${Geometry.Write.number(reachOf(radii))} m of ${Geometry.Write.coordinate(at#lon, at#lat)}")
        }

    def square(x: Float64): Float64 = x * x

    def median(heights: List[Float64]): Float64 =
        let sorted = List.sort(heights);
        let count = List.length(sorted);
        let at = i -> List.drop(i, sorted) |> List.head |> Option.getWithDefault(0.0);
        if (Int32.remainder(count, 2) == 1) at(count / 2)
        else (at(count / 2 - 1) + at(count / 2)) / 2.0

    def millimetres(metres: Float64): Float64 = Float64.round(metres * 1000.0) / 1000.0
}
