/// The Geospatial Information Authority of Japan's elevation tiles: the models its
/// elevation API (`Elevation.Gsi`) answers from, a tile of 256 pixels square at a time
/// rather than a place at a time. GSI shuts an address out of the API for asking too much
/// of it, and a circuit's surroundings are some ten thousand places on a few dozen tiles.
///
/// A place's height is that of the pixel it stands in, off the most accurate model that
/// holds one there: the API's own reading, which it answers rounded to 0.1 m (1 m off
/// DEM10B). It is not interpolated between pixels, since that is a different height — up to
/// 1.3 m off the API's along Suzuka's lap. Every height of the laps of Fuji and Suzuka that
/// the API answered is within that rounding of the pixel read here.
///
/// A tile no model covers is answered 404, and a pixel without a height (mostly water) is
/// painted `(128, 0, 0)`; either way the place is read off the next model.
/// https://maps.gsi.go.jp/development/hyokochi.html says how the models are ordered, and
/// https://maps.gsi.go.jp/development/demtile.html how a height is painted.
pub mod Elevation.GsiTiles {

    import java.io.ByteArrayInputStream
    import java.lang.Math
    import java.lang.Throwable
    import javax.imageio.ImageIO

    use Geodesy.Place
    use Net.HttpRequest.HttpRequest
    use Net.Https.Https

    pub def service(): String = "https://cyberjapandata.gsi.go.jp/xyz"

    def who(): String = "GSI elevation tiles"

    /// One model as it is tiled: its name in the address, the zoom it is finest at, and the
    /// metres between its heights.
    pub type alias Model = {
        name       = String,
        zoom       = Int32,
        resolution = Float64
    }

    /// A tile's column and row at its model's zoom.
    pub type alias Tile = (Int32, Int32)

    /// The models, the most accurate first.
    pub def models(): List[Model] =
        dem1a() ::
        {name = "dem5a_png", zoom = 15, resolution = 5.0} ::
        {name = "dem5b_png", zoom = 15, resolution = 5.0} ::
        {name = "dem5c_png", zoom = 15, resolution = 5.0} ::
        {name = "dem_png", zoom = 14, resolution = 10.0} :: Nil

    def dem1a(): Model = {name = "dem1a_png", zoom = 17, resolution = 1.0}

    /// The models whose tiles are asked for first at a coarser zoom, and that zoom. A coarser
    /// tile is averaged from the finer ones, so where it is missing they all are: one 404
    /// says that DEM1A does not reach Suzuka, instead of 152.
    def surveyedAt(model: Model): Option[Int32] =
        if (model#name == dem1a()#name) Some(14) else None

    // ---------------------------------------------------------------- where a place stands

    /// The pixel a place stands in at `zoom`, counted from the north-west of the world's
    /// Web Mercator square.
    pub def pixelOf(zoom: Int32, at: Place): (Int32, Int32) =
        let across = Int32.toFloat64(256 * Int32.pow({base = 2}, zoom));
        let tangent = unsafe IO { Math.tan(at#lat * Geodesy.radians()) };
        let north = unsafe IO { Math.log(tangent + Math.sqrt(tangent * tangent + 1.0)) };
        (
            Float64.truncateToInt32((at#lon + 180.0) / 360.0 * across),
            Float64.truncateToInt32((1.0 - north / Math.PI) / 2.0 * across)
        )

    pub def tileOf(zoom: Int32, at: Place): Tile =
        let (x, y) = pixelOf(zoom, at);
        (x / 256, y / 256)

    pub def urlOf(name: String, zoom: Int32, tile: Tile): String =
        let (x, y) = tile;
        "${service()}/${name}/${zoom}/${x}/${y}.png"

    /// The places on each tile, in the order they were given.
    def byTile(zoom: Int32, places: List[Place]): List[(Tile, List[Place])] =
        List.foldRight((at, tiles) -> Map.insertWith(one -> before -> List.append(one, before), tileOf(zoom, at), at :: Nil, tiles), Map.empty(), places)
            |> Map.toList

    /// The most requests `places` can take before retries: every tile of every model. A
    /// place read off one model is not asked of the next, so a run asks for far fewer.
    pub def requestsAtMost(places: List[Place]): Int32 =
        models()
            |> List.map(model -> {
                let coarse = match surveyedAt(model) {
                    case Some(zoom) => List.length(byTile(zoom, places))
                    case None       => 0
                };
                coarse + List.length(byTile(model#zoom, places))
            })
            |> List.sum

    // ---------------------------------------------------------------- the asking

    /// Every place read off the best model that holds it. A tile that fails ends the run
    /// with the heights read before it; a place no model holds does not, and is named once
    /// every other place has been read.
    pub def samplePartial(places: List[Place]): Elevation.SampleBatch \ { IO, Https } =
        def go(rest: List[Model], wanting: List[Place], kept: List[Elevation.Sample]) = match (rest, wanting) {
            case (_, Nil) => Elevation.sampleBatch(kept)
            case (Nil, at :: _) =>
                Elevation.sampleFailure("${who()} hold no height at ${Geometry.Write.coordinate(at#lon, at#lat)}", kept)
            case (model :: more, _) =>
                match readOff(model, wanting) {
                    case (read, Some(problem)) => Elevation.sampleFailure(problem, List.append(read, kept))
                    case (read, None) =>
                        let held = read |> List.map(each -> Elevation.keyOf(each#place)) |> List.toSet;
                        let left = List.filter(at -> not Set.memberOf(Elevation.keyOf(at), held), wanting);
                        go(more, left, List.append(read, kept))
                }
        };
        go(models(), places, Nil)

    /// The heights one model holds of `places`, and what stopped the reading if anything did.
    def readOff(model: Model, places: List[Place]): (List[Elevation.Sample], Option[String]) \ { IO, Https } =
        def go(rest, kept) = match rest {
            case Nil => (kept, None)
            case (tile, standing) :: more =>
                match Elevation.sentPng(HttpRequest.get(urlOf(model#name, model#zoom, tile)), who()) {
                    case Err(problem)     => (kept, Some(problem))
                    case Ok(None)         => go(more, kept)
                    case Ok(Some(picture)) =>
                        match samplesOf(model, standing, picture) {
                            case Err(problem) => (kept, Some(problem))
                            case Ok(read)     => go(more, List.append(read, kept))
                        }
                }
        };
        match reached(model, places) {
            case Err(problem) => (Nil, Some(problem))
            case Ok(standing) => go(byTile(model#zoom, standing), Nil)
        }

    /// The places a model may reach: all of them, or those whose coarser tile is there.
    def reached(model: Model, places: List[Place]): Result[String, List[Place]] \ { IO, Https } =
        match surveyedAt(model) {
            case None => Ok(places)
            case Some(zoom) =>
                byTile(zoom, places)
                    |> Result.traverse(match (tile, standing) ->
                        Elevation.sentPng(HttpRequest.get(urlOf(model#name, zoom, tile)), who())
                            |> Result.map(found -> if (Option.isEmpty(found)) Nil else standing))
                    |> Result.map(List.flatten)
        }

    // ---------------------------------------------------------------- the reading

    /// The heights a tile's picture holds of the places that stand on it, less those whose
    /// pixel holds none.
    pub def samplesOf(model: Model, places: List[Place], picture: Vector[Int8]): Result[String, List[Elevation.Sample]] \ IO =
        try {
            let image = ImageIO.read(new ByteArrayInputStream(picture));
            if (Object.isNull(image))
                Err("${who()} sent a ${model#name} tile that is no picture")
            else if (image.getWidth() != 256 or image.getHeight() != 256)
                Err("${who()} sent a ${model#name} tile that is not 256 pixels square")
            else
                Ok(places
                    |> List.map(at -> {
                        let (x, y) = pixelOf(model#zoom, at);
                        (at, metresOf(image.getRGB(Int32.remainder(x, 256), Int32.remainder(y, 256))))
                    })
                    |> List.filterMap(match (at, height) ->
                        Option.map(metres -> {place = at, metres = metres, resolution = model#resolution}, height)))
        } catch {
            case e: Throwable => Err("${who()} sent a ${model#name} tile that does not read: ${e.getMessage()}")
        }

    /// The height a pixel is painted with, in hundredths of a metre over its 24 bits of
    /// colour, the upper half of them below zero and the one between holding no height.
    pub def metresOf(argb: Int32): Option[Float64] =
        let colour = Int32.bitwiseAnd(argb, 0xffffff);
        if (colour == 8388608) None
        else if (colour < 8388608) Some(Int32.toFloat64(colour) / 100.0)
        else Some(Int32.toFloat64(colour - 16777216) / 100.0)
}
