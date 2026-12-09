/// The survey read, the lap chained, and the line stretched to the length the circuit
/// publishes: what stands between an Overpass answer and the geometry this repository publishes.
///
/// A relation lists its ways in no order, may draw a two-way way against the direction of
/// the race, and comes to whatever length OpenStreetMap happens to hold; what the drawing
/// asks for is one closed line that starts at the line the circuit times from, runs in the
/// direction the race does, and ends at the metre the circuit publishes. Every point keeps
/// the degrees it was surveyed at — the metres are this module's working, and a consumer
/// re-derives them from the frame written beside them.
///
/// An answer's text is `Overpass.Answer`'s to read and its question is `Overpass.Query`'s
/// to spell; the metres are `Geodesy`'s to measure. What is here is the walking of a
/// relation's ways into one line and the laying of that line out in the drawing's units.
///
/// The `survey` word is answered here too, over an answer read from disk or asked of
/// OpenStreetMap now; the bytes it lays or compares are `Geometry.Write`'s, which the
/// regeneration fence lays too.
pub mod Survey {

    use Circuit.Circuit
    use Cli.Args.ArgsError
    use Cli.Args.Outcome
    use Cli.Errors.CliError
    use Geodesy.Frame
    use Geodesy.Place
    use Geodesy.Point
    use Geodesy.apart
    use Geodesy.cumulative
    use Geodesy.hypot
    use Geodesy.northWest
    use Geodesy.parallelOf
    use Geodesy.polylineMetres
    use Geodesy.projectOn
    use Geodesy.roundTenth
    use Overpass.Answer.Answer
    use Overpass.Answer.Element
    use Overpass.Answer.Member
    use Overpass.OpenStreetMap
    use Survey.Refused.Refusal
    use Sys.Console
    use Util.GetOpt.ArgDescr
    use Util.GetOpt.OptionDescr

    // ---------------------------------------------------------------- the geometry

    /// The lap, the pit lane and the frame, in the drawing's own metres.
    pub type alias Geometry = {
        centreline     = List[Geodesy.Metred],
        pitLane        = List[Place],
        frame          = Frame,
        direction      = String,
        surveyedAt     = Option[String],
        surveyedLength = Option[Float64],
        elevation      = Option[Elevation.Profile],
        walked         = List[Place]
    }

    /// Which way a car goes round the drawing, as the geometry says it goes.
    pub def clockwise(): String = "clockwise"

    pub def counterClockwise(): String = "counter_clockwise"

    /// Metres a thinned line may stray from the surveyed one, on the plan and in height
    /// alike.
    pub def tolerance(): Float64 = 0.25

    /// The longest stretch a line's heights are left unsampled along: OpenStreetMap puts a
    /// node where a line bends on the plan, and a straight climbing to a crest is held by
    /// its two ends alone.
    pub def spacing(): Float64 = 10.0

    /// An answer read and surveyed: the text a run was handed, the answer it reads as and
    /// the geometry the file is written from. The live survey, the guard a fetched answer
    /// passes before it is kept, and the regeneration fence all travel through here, so an
    /// answer that fails for one of them fails for the other two for the same reason, in
    /// the same words.
    pub type alias Read = {
        text     = String,
        answer   = Answer,
        geometry = Survey.Geometry
    }

    ///
    /// `elevation` is the kept samples' text, where the circuit keeps any: every place
    /// either line runs through is given its height out of them, or the circuit is
    /// refused.
    pub def geometry(text: String, elevation: Option[String], circuit: Circuit, figures: Circuit.Figures): Result[String, Read] =
        surveying(text, elevation, circuit, figures) |> Result.mapErr(Survey.Refused.sentence)

    /// The same, refused as a value: what a refusal found, beside the sentence it is
    /// said in (`Survey.Refused`).
    pub def surveying(text: String, elevation: Option[String], circuit: Circuit, figures: Circuit.Figures): Result[Refusal, Read] =
        forM(
            reading  <- Overpass.Answer.read(text) |> Result.mapErr(Refusal.Said);
            heights  <- keptHeights(elevation) |> Result.mapErr(Refusal.Said);
            surveyed <- heighted(reading, circuit, figures, heights)
        ) yield {text = text, answer = reading, geometry = surveyed}

    def keptHeights(elevation: Option[String]): Result[String, Option[Elevation.Kept]] =
        match elevation {
            case None       => Ok(None)
            case Some(text) => Elevation.read(text) |> Result.map(kept -> Some(kept))
        }

    /// The lap, the pit lane and the frame, chained out of an answer already read. Two
    /// groundings arrive here: a relation's members, and a box's raceway ways.
    pub def geometryOf(reading: Answer, circuit: Circuit, figures: Circuit.Figures): Result[String, Geometry] =
        heightedOf(reading, circuit, figures, None)

    /// The same, with every place given its height out of the kept samples where there are
    /// any.
    pub def heightedOf(reading: Answer, circuit: Circuit, figures: Circuit.Figures, heights: Option[Elevation.Kept]): Result[String, Geometry] =
        heighted(reading, circuit, figures, heights) |> Result.mapErr(Survey.Refused.sentence)

    def heighted(reading: Answer, circuit: Circuit, figures: Circuit.Figures, heights: Option[Elevation.Kept]): Result[Refusal, Geometry] =
        match circuit#relation {
            case Some(id) => fromRelation(reading, circuit, figures#lap, heights, id)
            case None     => fromBox(reading, circuit, figures#lap, heights)
        }

    def fromRelation(reading: Answer, circuit: Circuit, lapLength: Float64, heights: Option[Elevation.Kept], relation: Int64): Result[Refusal, Geometry] =
        if (circuit#timedFrom == "")
            turnedRelation(reading, circuit, lapLength, heights, relation)
        else
            let nodes = Overpass.Answer.nodePlaces(reading#elements);
            let ways = reading#elements |> Overpass.Answer.byKind("way");
            forM(
                rel        <- relationOf(reading, relation);
                start      <- lineOf(rel, circuit);
                _          <- standsAtLine(rel#members, nodes, start, circuit);
                lap        <- chained(rel, ways, nodes, start, circuit#bypassed);
                pit        <- pitChained(rel, ways, nodes);
                laid     <- laidOut(reading, nodes, lap, pit, circuit, lapLength, heights)
            ) yield laid

    /// A relation whose config names no role tags no member at the line, so its lap is
    /// chained from the one-way node nearest the authored place and turned at that place,
    /// as a box's lap is.
    def turnedRelation(reading: Answer, circuit: Circuit, lapLength: Float64, heights: Option[Elevation.Kept], relation: Int64): Result[Refusal, Geometry] =
        let nodes = Overpass.Answer.nodePlaces(reading#elements);
        let ways = reading#elements |> Overpass.Answer.byKind("way");
        match circuit#timingLine {
            case None =>
                Err(Refusal.Said("'${circuit#word}' names no role and authors no timing line: nothing says where its lap is measured from"))
            case Some(line) =>
                forM(
                    rel      <- relationOf(reading, relation);
                    segments <- lapSegments(rel, ways, circuit#bypassed);
                    walked   <- chain(segments, nodes, Some(nearestTo(oneWayNodes(segments), nodes, line#place)));
                    turned   <- turnAt(walked, nodes, line);
                    pit      <- pitChained(rel, ways, nodes);
                    laid     <- laidOut(reading, Map.insert(turnedId(), turned#place, nodes), turned#ids, pit, circuit, lapLength, heights)
                ) yield laid
        }

    /// The nodes a chain may open at: a chain opens on a way driven one way only.
    def oneWayNodes(segments: List[Segment]): List[Int64] =
        segments |> List.filter(segment -> segment#oneway) |> List.flatMap(segment -> segment#nodes)

    def relationOf(reading: Answer, relation: Int64): Result[Refusal, Element] =
        match reading#elements |> Overpass.Answer.byKind("relation") |> Map.get(relation) {
            case Some(one) => Ok(one)
            case None      => Err(Refusal.NoRelation(relation))
        }

    /// The relation member the lap is measured from. A circuit says which role tags it, and
    /// getting it wrong moves the whole field down the lap by the distance between two tagged
    /// lines while still drawing fine.
    def lineOf(relation: Element, circuit: Circuit): Result[Refusal, Int64] =
        match List.find(member -> member#role == circuit#timedFrom, relation#members) {
            case Some(member) => Ok(member#ref)
            case None         => Err(Refusal.NoTimedMember({relation = relation#id, role = circuit#timedFrom}))
        }

    /// The line the lap is measured from, checked against where the circuit says it stands.
    /// A refusal lists the lines the relation does tag and how far each stands from the
    /// published place, which is the reading the reader needed in the first place.
    def standsAtLine(members: List[Member], nodes: Map[Int64, Place], start: Int64, circuit: Circuit): Result[Refusal, Float64] =
        match circuit#timingLine {
            case None => Ok(0.0)
            case Some(line) =>
                match Map.get(start, nodes) {
                    case None =>
                        Err(Refusal.UnplacedLine({role = circuit#timedFrom, node = start}))
                    case Some(at) =>
                        let distance = apart(at, line#place);
                        let limit = line#within |> Option.getWithDefault(Circuit.nodeWithin());
                        if (distance > limit)
                            Err(Refusal.LineAway({role = circuit#timedFrom, metres = distance, within = limit, lines = relationLines(members, nodes, line)}))
                        else
                            Ok(distance)
                }
        }

    def relationLines(members: List[Member], nodes: Map[Int64, Place], line: Circuit.TimingLine): List[{role = String, metres = Float64}] =
        List.filterMap(
            member -> Option.map(
                at -> {role = member#role, metres = apart(at, line#place)},
                Map.get(member#ref, nodes)
            ),
            List.filter(member -> member#kind == "node", members)
        )

    // ---------------------------------------------------------------- chaining a lap

    /// One way of a relation, as a chain sees it: the node ids its line runs through, and
    /// whether traffic drives it one way — which is the only permission a chain has to turn a
    /// way around.
    pub type alias Segment = {
        id     = Int64,
        nodes  = List[Int64],
        oneway = Bool
    }

    /// The lap: the ways the relation lists with no role, chained from the line the lap is
    /// measured from, turned to start there, and closed back onto it.
    def chained(relation: Element, ways: Map[Int64, Element], nodes: Map[Int64, Place], start: Int64, bypassed: Option[List[Int64]]): Result[Refusal, List[Int64]] =
        forM(
            segments <- lapSegments(relation, ways, bypassed);
            track    <- chain(segments, nodes, Some(start))
        ) yield List.append(rotate(withoutLast(track), start), start :: Nil)

    /// The pit lane, chained from whichever of its ways begins where no other way ends: a pit
    /// lane is drawn and never timed, so it has no line to start at and no expectation of
    /// closing back onto one.
    def pitChained(relation: Element, ways: Map[Int64, Element], nodes: Map[Int64, Place]): Result[Refusal, List[Int64]] =
        pitSegments(relation, ways)
            |> Result.flatMap(segments -> chain(segments, nodes, None))

    /// The ways a lap is chained from are the ones the relation puts on no line at all, less
    /// the ones the config says the lap no longer runs.
    def lapSegments(relation: Element, ways: Map[Int64, Element], bypassed: Option[List[Int64]]): Result[Refusal, List[Segment]] =
        let unlaid = relation#members
            |> List.filter(member -> member#kind == "way" and member#role == "")
            |> List.map(member -> member#ref);
        let named = Option.getWithDefault(Nil, bypassed);
        let unknown = named |> List.filter(id -> not List.memberOf(id, unlaid));
        if (not List.isEmpty(unknown))
            Err(Refusal.UnknownBypassed({relation = relation#id, ways = unknown}))
        else
            relation#members
                |> List.filter(member -> member#kind == "way" and member#role == "" and not List.memberOf(member#ref, named))
                |> Result.traverse(wayOf(relation, ways))

    /// A pit lane's members are named by their role alone: a relation may tag a node as part
    /// of a pit lane, and that is a member no line can be chained out of.
    def pitSegments(relation: Element, ways: Map[Int64, Element]): Result[Refusal, List[Segment]] =
        relation#members
            |> List.filter(member -> member#role == "pit_lane")
            |> Result.traverse(wayOf(relation, ways))

    def wayOf(relation: Element, ways: Map[Int64, Element], member: Member): Result[Refusal, Segment] =
        match Map.get(member#ref, ways) {
            case Some(way) => Ok({id = way#id, nodes = way#nodes, oneway = Map.get("oneway", way#tags) == Some("yes")})
            case None      => Err(Refusal.MissingWay({relation = relation#id, way = member#ref}))
        }

    /// The walk. The way a lap opens with is the one carrying the line the race times across,
    /// which must be driven the way the race goes round; after it, a way drawn forwards is
    /// taken forwards and a way that is not driven one way may be taken backwards, which is
    /// what closes a lap out of ways each mapper drew in the direction they happened to walk.
    pub def chain(segments: List[Segment], nodes: Map[Int64, Place], start: Option[Int64]): Result[Refusal, List[Int64]] =
        match openedAt(segments, start) {
            case None =>
                if (List.isEmpty(segments))
                    Err(Refusal.Said("nothing is chained: the line the survey picked holds no way at all"))
                else
                    Err(Refusal.Said("no way opens the line: the chain walks from a way driven one way (oneway=yes), and needs one that runs into no other"))
            case Some(first) =>
                let walked = walked(segments, Set.insert(first#id, Set.empty()), first#nodes);
                match leftOver(segments, walked#used, walked#ids, nodes) {
                    case Err(problem) => Err(problem)
                    case Ok(_) =>
                        if (Option.nonEmpty(start) and not closes(nodes, walked#ids))
                            Err(Refusal.Unclosed(unclosed(nodes, walked#ids)))
                        else
                            Ok(walked#ids)
                }
        }

    /// The way the chain opens with. Of a lap it is the way carrying the timed line, which
    /// fixes the direction it is taken in; of a line with no such claim — a pit lane — it is
    /// the way no other way runs into, which fixes the end it starts from.
    def openedAt(segments: List[Segment], start: Option[Int64]): Option[Segment] =
        match start {
            case Some(at) => List.find(segment -> List.memberOf(at, segment#nodes) and segment#oneway, segments)
            case None => List.find(candidate -> not runsIntoOther(candidate, segments), segments)
        }

    /// Whether some other way ends where this one begins, which is what makes a way the
    /// beginning of an open line rather than a link in it.
    def runsIntoOther(candidate: Segment, segments: List[Segment]): Bool =
        List.exists(
            other -> other#id != candidate#id and List.last(other#nodes) == List.head(candidate#nodes),
            segments
        )

    /// The walk over the relation's ways, keeping which have been taken: a way is taken once,
    /// and the ids it adds are its own or its reverse, less the place the chain already stood
    /// at.
    def walked(segments: List[Segment], used: Set[Int64], ids: List[Int64]): {ids = List[Int64], used = Set[Int64]} =
        match List.last(ids) {
            case None      => {ids = ids, used = used}
            case Some(end) =>
                match nextOf(segments, used, end) {
                    case None => {ids = ids, used = used}
                    case Some(next) =>
                        let taken = if (List.head(next#nodes) == Some(end)) next#nodes else List.reverse(next#nodes);
                        walked(segments, Set.insert(next#id, used), List.append(ids, List.drop(1, taken)))
                }
        }

    def nextOf(segments: List[Segment], used: Set[Int64], end: Int64): Option[Segment] =
        match List.find(segment -> not taken(segment, used) and List.head(segment#nodes) == Some(end), segments) {
            case Some(one) => Some(one)
            case None => List.find(segment -> not taken(segment, used) and not segment#oneway and List.last(segment#nodes) == Some(end), segments)
        }

    def taken(segment: Segment, used: Set[Int64]): Bool = Set.memberOf(segment#id, used)

    /// The ways the chain could not take, which is a failure and never a shortened lap.
    /// Every way left out is reported with what decides its remedy — its length, how far its
    /// nearest end stands from where the chain stopped, and whether it is driven one way.
    def leftOver(segments: List[Segment], used: Set[Int64], ids: List[Int64], nodes: Map[Int64, Place]): Result[Refusal, List[Int64]] =
        let left = List.filter(segment -> not taken(segment, used), segments);
        if (List.isEmpty(left))
            Ok(ids)
        else
            match ids |> endPlace(nodes) {
                case None => Err(Refusal.Said("the chain ended at a node the answer does not hold"))
                case Some(stopped) =>
                    Err(Refusal.LeftOut(left |> List.map(segment -> straggled(segment, stopped, nodes))))
            }

    def straggled(segment: Segment, stopped: Place, nodes: Map[Int64, Place]): Survey.Refused.Straggler = {
        let points = segment#nodes |> List.filterMap(id -> Map.get(id, nodes));
        {way = segment#id, metres = polylineMetres(points), gap = nearestGap(stopped, points), oneway = segment#oneway}
    }

    /// How far the nearer end of a way stands from where the chain stopped.
    def nearestGap(stopped: Place, points: List[Place]): Float64 =
        match (List.head(points), List.last(points)) {
            case (Some(first), Some(last)) => Float64.min(apart(stopped, first), apart(stopped, last))
            case _                         => 0.0
        }

    /// Whether the chained ids come back to the place they started from.
    def closes(nodes: Map[Int64, Place], ids: List[Int64]): Bool =
        match (ids |> startPlace(nodes), ids |> endPlace(nodes)) {
            case (Some(first), Some(last)) => samePlace(first, last)
            case _                         => false
        }

    /// The degrees are the equality the survey is measured on.
    def samePlace(a: Place, b: Place): Bool = a#lat == b#lat and a#lon == b#lon

    def startPlace(nodes: Map[Int64, Place], ids: List[Int64]): Option[Place] =
        Map.get(ids |> List.head |> Option.getWithDefault(-1i64), nodes)

    def endPlace(nodes: Map[Int64, Place], ids: List[Int64]): Option[Place] =
        Map.get(ids |> List.last |> Option.getWithDefault(-1i64), nodes)

    /// The distance between a lap's last place and its first, spelled for the sentence that
    /// refuses a lap which does not come back to where it started. A place the answer does
    /// not hold is named as nothing rather than measured from the zero of the map.
    def unclosed(nodes: Map[Int64, Place], ids: List[Int64]): Option[Float64] =
        match (ids |> endPlace(nodes), ids |> startPlace(nodes)) {
            case (Some(last), Some(to)) => Some(apart(last, to))
            case _                      => None
        }

    /// The ids turned to start at the line the lap is measured from, which is where the lap's
    /// own zero stands.
    def rotate(ids: List[Int64], start: Int64): List[Int64] =
        match indexWhere(id -> id == start, ids, 0) {
            case None     => ids
            case Some(at) => List.append(List.drop(at, ids), List.take(at, ids))
        }

    def indexWhere(matching: Int64 -> Bool, ids: List[Int64], at: Int32): Option[Int32] =
        match ids {
            case Nil => None
            case one :: rest => if (matching(one)) Some(at) else indexWhere(matching, rest, at + 1)
        }

    // ------------------------------------------------------------- surveying a box

    /// The id a box survey gives the place it turns the lap at, which no OpenStreetMap
    /// element carries: the answer's ids are positive.
    def turnedId(): Int64 = -1i64

    /// The ceiling of a least distance. `Float64.max` is Flix's two-way maximum, so the
    /// seed of a scan is a distance no survey could measure.
    def beyond(): Float64 = 1.0e12

    /// The lap turned to start and end at the place the line stands on. Nothing in the
    /// survey need stand there: the place is interpolated in degrees between the two
    /// surveyed places it falls between.
    type alias Turn = {
        ids   = List[Int64],
        place = Place
    }

    /// The lap, the pit lane and the frame chained out of a box's raceway ways. A box
    /// names no members, so what a relation's roles would carry — which way is a lap,
    /// which a pit, where the line stands — is read off the ground: the lap is the one
    /// closed way that passes the authored line, the pit is the open ways hanging off
    /// that loop, and what hangs at neither end is another course's ground and stays
    /// out. The zero
    /// turns at the projection of the authored place onto the lap rather than at a
    /// node, because a circuit may cross its own line between two nodes.
    def fromBox(reading: Answer, circuit: Circuit, lapLength: Float64, heights: Option[Elevation.Kept]): Result[Refusal, Geometry] =
        let nodes = Overpass.Answer.nodePlaces(reading#elements);
        let ways = reading#elements |> Overpass.Answer.byKind("way");
        match circuit#timingLine {
            case None =>
                Err(Refusal.Said("'${circuit#word}' is surveyed from a box and authors no timing line: a box names nothing to measure from, so the line's place is all the zero has to stand on"))
            case Some(line) =>
                forM(
                    segments <- boxSegments(ways);
                    lapWay   <- lapOn(segments, nodes, line);
                    pitSegs  <- pitOff(circuit, segments, nodes, lapWay);
                    walked   <- chain(lapWay :: Nil, nodes, Some(nearestTo(lapWay#nodes, nodes, line#place)));
                    turned   <- turnAt(walked, nodes, line);
                    pit      <- chain(pitSegs, nodes, None);
                    laid     <- laidOut(reading, Map.insert(turnedId(), turned#place, nodes), turned#ids, pit, circuit, lapLength, heights)
                ) yield laid
        }

    /// Every raceway way of the answer is a segment: the question asked only raceways,
    /// and the tags carry the chain's one permission, which is the way round a way may
    /// be driven.
    def boxSegments(ways: Map[Int64, Element]): Result[Refusal, List[Segment]] =
        Ok(
            Map.toList(ways)
                |> List.map(pair -> match pair {
                    case (_, way) => way
                })
                |> List.filter(way -> Map.get("highway", way#tags) == Some("raceway"))
                |> List.map(way -> {id = way#id, nodes = way#nodes, oneway = Map.get("oneway", way#tags) == Some("yes")})
        )

    /// The lap is the one closed way that passes the authored place within that place's
    /// crosshair. None is a box that holds no lap; more than one is a line two laps
    /// could ride, which no reading should pick between.
    def lapOn(segments: List[Segment], nodes: Map[Int64, Place], line: Circuit.TimingLine): Result[Refusal, Segment] =
        let limit = line#within |> Option.getWithDefault(Circuit.nodeWithin());
        match List.filter(segment -> loopsItself(segment) and distanceTo(segment, nodes, line#place) <= limit, segments) {
            case one :: Nil => Ok(one)
            case Nil        => Err(Refusal.NoLapAtLine(limit))
            case many       => Err(Refusal.LapsAtLine(List.map(s -> s#id, many)))
        }

    def loopsItself(segment: Segment): Bool =
        match (List.head(segment#nodes), List.last(segment#nodes)) {
            case (Some(first), Some(last)) => first == last
            case _                         => false
        }

    /// How far a place stands from a way's line: the least distance to its stretches,
    /// measured on the plane the way lies on. Distance to the nodes will not do, since
    /// the line may stand between two of them.
    def distanceTo(segment: Segment, nodes: Map[Int64, Place], place: Place): Float64 =
        let points = segment#nodes |> List.filterMap(id -> Map.get(id, nodes));
        match parallelOf(points) {
            case None => beyond()
            case Some(parallel) =>
                let drawn = List.map(projectOn(parallel), points);
                let there = projectOn(parallel, place);
                List.foldLeft(
                    (least, stretch) -> match stretch {
                        case (a, b) => Float64.min(least, toStretch(there, a, b))
                    },
                    beyond(),
                    List.zip(drawn, List.drop(1, drawn))
                )
        }

    def toStretch(there: Point, a: Point, b: Point): Float64 =
        let dx = b#x - a#x;
        let dy = b#y - a#y;
        let square = dx * dx + dy * dy;
        let fall =
            if (square == 0.0)
                0.0
            else
                Float64.min(1.0, Float64.max(0.0, (((there#x - a#x) * dx + (there#y - a#y) * dy) / square)));
        hypot(there#x - (a#x + fall * dx), there#y - (a#y + fall * dy))

    /// The pit lane of a box is what hangs off the lap: the ways that are not it, with
    /// both ends standing on it. A way with one end on the lap and the other in the
    /// fields is half a pit lane and is named and refused, for that is the shape a
    /// chain breaks on. Two lines may hang off one lap at a racing complex, and the
    /// survey reads geometry and one-way tags rather than any way's `name`, so the
    /// config may name the pit's ways outright, as a relation's
    /// members do; unnamed, exactly one hanging line is the pit and more than one is
    /// refused by name.
    def pitOff(circuit: Circuit, segments: List[Segment], nodes: Map[Int64, Place], lap: Segment): Result[Refusal, List[Segment]] =
        let lapPlaces = lap#nodes |> List.filterMap(id -> Map.get(id, nodes));
        // A closed ring touching the lap at one node hangs off it at *both* its ends and
        // would chain as a pit lane closing on itself; a kart ring is ground, not a line.
        let others = List.filter(segment -> segment#id != lap#id and not loopsItself(segment), segments);
        let hanging = List.filter(segment -> hangsOn(segment, nodes, lapPlaces), others);
        match List.filter(segment -> halfHangs(segment, nodes, lapPlaces), others) {
            case Nil =>
                match circuit#pit {
                    case None =>
                        if (List.length(hanging) <= 1)
                            Ok(hanging)
                        else
                            Err(Refusal.PitsUnnamed(List.map(s -> s#id, hanging)))
                    case Some(names) =>
                        List.foldLeft(
                            (chosen, id) -> Result.flatMap(
                                picked -> match List.find(s -> s#id == id, hanging) {
                                    case None    => Err(Refusal.PitNotHanging(id))
                                    case Some(one) => Ok(List.append(picked, one :: Nil))
                                },
                                chosen
                            ),
                            Ok(Nil),
                            names
                        )
                }
            case broken => Err(Refusal.HalfHanging(List.map(segment -> standApart(segment, nodes, lapPlaces), broken)))
        }

    def hangsOn(segment: Segment, nodes: Map[Int64, Place], lapPlaces: List[Place]): Bool =
        endsOn(segment, nodes, lapPlaces) == 2

    def halfHangs(segment: Segment, nodes: Map[Int64, Place], lapPlaces: List[Place]): Bool =
        endsOn(segment, nodes, lapPlaces) == 1

    /// How many of a way's ends stand on the lap.
    def endsOn(segment: Segment, nodes: Map[Int64, Place], lapPlaces: List[Place]): Int32 =
        match (List.head(segment#nodes), List.last(segment#nodes)) {
            case (Some(first), Some(last)) =>
                (if (onTheLap(Map.get(first, nodes), lapPlaces)) 1 else 0) + (if (onTheLap(Map.get(last, nodes), lapPlaces)) 1 else 0)
            case _ => 0
        }

    def onTheLap(at: Option[Place], lapPlaces: List[Place]): Bool =
        match at {
            case None        => false
            case Some(place) => List.exists(other -> apart(place, other) <= Circuit.nodeWithin(), lapPlaces)
        }

    /// How a stray way is named: its length, and how far its nearest end stands from
    /// the lap.
    def standApart(segment: Segment, nodes: Map[Int64, Place], lapPlaces: List[Place]): {way = Int64, metres = Float64, gap = Float64} =
        let points = segment#nodes |> List.filterMap(id -> Map.get(id, nodes));
        let gap = match (List.head(points), List.last(points)) {
            case (Some(first), Some(last)) => Float64.min(nearestTo_away(first, lapPlaces), nearestTo_away(last, lapPlaces))
            case _                         => 0.0
        };
        {way = segment#id, metres = polylineMetres(points), gap = gap}

    def nearestTo_away(at: Place, places: List[Place]): Float64 =
        List.foldLeft((least, other) -> Float64.min(least, apart(at, other)), beyond(), places)

    /// The surveyed place of the lap nearest the line: the node the chain opens at. Any
    /// node would close the lap; this choice only says where the walk begins, and the
    /// nearest begins it nearest the line the lap will be spun to stand at.
    def nearestTo(ids: List[Int64], nodes: Map[Int64, Place], place: Place): Int64 =
        match ids {
            case Nil => turnedId()
            case first :: more =>
                List.foldLeft(
                    (best, id) ->
                        match (Map.get(best, nodes), Map.get(id, nodes)) {
                            case (Some(at), Some(other)) => if (apart(place, other) < apart(place, at)) id else best
                            case _                       => best
                        },
                    first,
                    more
                )
        }

    /// The closed lap turned to start and end at the line's place: the stretch the place
    /// falls on is found on the lap's own plane, the fall is required to stand within
    /// the line's crosshair, and the lap is spun to open there. The place itself is the
    /// two surveyed places either side interpolated at the fall's fraction — degrees
    /// the survey did not hold are never invented, only asked between.
    def turnAt(ids: List[Int64], nodes: Map[Int64, Place], line: Circuit.TimingLine): Result[Refusal, Turn] =
        let limit = line#within |> Option.getWithDefault(Circuit.nodeWithin());
        let closed = withoutLast(ids);
        let places = List.filterMap(id -> Map.get(id, nodes), closed);
        if (List.length(places) != List.length(closed))
            Err(Refusal.Said("the chain ran through a node the answer holds no place for"))
        else
            match parallelOf(places) {
                case None => Err(Refusal.Said("the lap holds no place to lay a parallel on"))
                case Some(parallel) =>
                    let drawn = List.map(projectOn(parallel), places);
                    let there = projectOn(parallel, line#place);
                    let heads = List.append(drawn, List.take(1, drawn));
                    let tails = List.append(List.drop(1, drawn), List.take(1, drawn));
                    let froms = List.append(places, List.take(1, places));
                    let tos = List.append(List.drop(1, places), List.take(1, places));
                    match scanFor(there, heads, tails, froms, tos, 0, (beyond(), 0, 0.0, line#place)) {
                        case (distance, at, _, dropped) =>
                            if (distance > limit)
                                Err(Refusal.LapAway({metres = distance, within = limit}))
                            else
                                Ok({
                                    ids = List.append(turnedId() :: List.append(List.drop(at + 1, closed), List.take(at + 1, closed)), turnedId() :: Nil),
                                    place = dropped
                                })
                    }
            }

    /// The stretch of the lap the place falls nearest, with how far and where it falls:
    /// heads and tails walk the closed line once round, and froms and tos name the
    /// degrees each end was surveyed at.
    def scanFor(
        there: Point,
        heads: List[Point],
        tails: List[Point],
        froms: List[Place],
        tos: List[Place],
        at: Int32,
        best: (Float64, Int32, Float64, Place)
    ): (Float64, Int32, Float64, Place) =
        match (heads, tails, froms, tos) {
            case (a :: hs, b :: ts, f :: fs, t :: os) =>
                let dx = b#x - a#x;
                let dy = b#y - a#y;
                let square = dx * dx + dy * dy;
                let fall =
                    if (square == 0.0)
                        0.0
                    else
                        Float64.min(1.0, Float64.max(0.0, (((there#x - a#x) * dx + (there#y - a#y) * dy) / square)));
                let distance = hypot(there#x - (a#x + fall * dx), there#y - (a#y + fall * dy));
                let dropped = {lat = f#lat + fall * (t#lat - f#lat), lon = f#lon + fall * (t#lon - f#lon)};
                let was = match best { case (w, _, _, _) => w };
                let next = if (distance < was) (distance, at, fall, dropped) else best;
                scanFor(there, hs, ts, fs, os, at + 1, next)
            case _ => best
        }

    // --------------------------------------------------- metres, direction, thinning

    /// The answer's degrees into the drawing's metres: one parallel for both lines, the lap
    /// stretched to the length the circuit publishes, the direction the survey runs, and the
    /// line thinned to `tolerance`.
    ///
    /// A line with heights is walked at places `spacing` apart (`densified`), its heights
    /// `despiked` and `smoothed`, and thinned over those places on the plan and in height,
    /// so that a crest or a dip on a line straight on the plan is a point the drawing keeps.
    /// Its length and its nodes' metres are measured over the nodes, as a line without
    /// heights is.
    def laidOut(reading: Answer, nodes: Map[Int64, Place], lap: List[Int64], pit: List[Int64], circuit: Circuit, lapLength: Float64, heights: Option[Elevation.Kept]): Result[Refusal, Geometry] = {
        let lapNodes = List.filterMap(id -> Map.get(id, nodes), lap);
        let pitNodes = List.filterMap(id -> Map.get(id, nodes), pit);
        let both = List.append(lapNodes, pitNodes);
        let lapDense = densified(lapNodes);
        let pitDense = densified(pitNodes);
        let placesOf = List.map((each: Between) -> each#place);
        match heightsAlong(circuit, heights, placesOf(lapDense), placesOf(pitDense)) {
            case Err(problem) => Err(problem)
            case Ok(lines) =>
                let walking = match lines {
                    case None    => {lap = asNodes(lapNodes), pit = asNodes(pitNodes)}
                    case Some(_) => {lap = lapDense, pit = pitDense}
                };
                laidWith(reading, lapNodes, pitNodes, both, circuit, lapLength, lines, walking)
                    |> Result.map(laid -> {walked = List.append(placesOf(lapDense), placesOf(pitDense)) | laid})
        }
    }

    /// A place of a line as the thinning walks it: the node it stands at or after, and how
    /// far on from that node towards the next it stands.
    pub type alias Between = {
        place = Place,
        node  = Int32,
        fall  = Float64
    }

    def asNodes(places: List[Place]): List[Between] =
        List.mapWithIndex((at, place) -> {place = place, node = at, fall = 0.0}, places)

    /// A line's nodes, with places between any two standing further apart than
    /// `spacing`, evenly, on the straight line joining them in degrees.
    pub def densified(places: List[Place]): List[Between] =
        let stretches = List.zip(places, List.drop(1, places));
        let between = List.mapWithIndex((at, pair) -> match pair {
            case (a, b) =>
                let steps = Int32.max(1, Float64.truncateToInt32(Float64.ceil(apart(a, b) / spacing())));
                List.map(k -> {
                    let fall = Int32.toFloat64(k) / Int32.toFloat64(steps);
                    if (k == 0)
                        {place = a, node = at, fall = 0.0}
                    else
                        {place = {lat = a#lat + fall * (b#lat - a#lat), lon = a#lon + fall * (b#lon - a#lon)}, node = at, fall = fall}
                }, List.range(0, steps))
        }, stretches);
        List.append(List.flatten(between), asNodes(places) |> List.drop(List.length(places) - 1))

    /// Each line's heights, where the circuit keeps samples of them.
    type alias Heights = {
        dataset = Elevation.Dataset,
        lap     = List[Float64],
        pit     = List[Float64]
    }

    def heightsAlong(circuit: Circuit, heights: Option[Elevation.Kept], lapNodes: List[Place], pitNodes: List[Place]): Result[Refusal, Option[Heights]] =
        match heights {
            case None => Ok(None)
            case Some(kept) =>
                forM(
                    lap <- Elevation.heightsOf(circuit, kept, lapNodes) |> Result.mapErr(Refusal.Said);
                    pit <- Elevation.heightsOf(circuit, kept, pitNodes) |> Result.mapErr(Refusal.Said)
                ) yield Some({dataset = kept#dataset, lap = lap, pit = pit})
        }

    def laidWith(reading: Answer, lapNodes: List[Place], pitNodes: List[Place], both: List[Place], circuit: Circuit, lapLength: Float64, lines: Option[Heights], walking: {lap = List[Between], pit = List[Between]}): Result[Refusal, Geometry] = {
        match parallelOf(both) {
            case None =>
                Err(Refusal.Said("the answer holds no place of this lap, so there is no parallel to lay either line on"))
            case Some(parallel) =>
                let lapPoints = lapNodes |> List.map(projectOn(parallel));
                let pitPoints = pitNodes |> List.map(projectOn(parallel));
                let surveyed = cumulative(lapPoints);
                let measured = surveyed |> List.last |> Option.getWithDefault(0.0);
                // Only a box picks its lap by standing near the line alone, so only a
                // box is held to what its pick measures; a relation's roles picked its
                // lap before anything was measured.
                if (circuit#relation == None and Float64.abs(measured - lapLength) > lapLength * Circuit.lengthTolerance())
                    Err(Refusal.LapLength({measured = measured, percent = Circuit.lengthTolerance() * 100.0, published = lapLength}))
                else
                    let stretch = lapLength / measured;
                    let metres = List.map(each -> each * stretch, surveyed);
                    // The published metre each surveyed place stands at, in one list: the degrees
                    // and the metre are one pair from here on, and never looked up apart.
                    let lapAt = List.toVector(lapPoints);
                    let pitAt = List.toVector(pitPoints);
                    let metresAt = List.toVector(metres);
                    let walkedLap = List.map(pointOf(lapAt), walking#lap);
                    let walkedPit = List.map(pointOf(pitAt), walking#pit);
                    let lapMetres = Geodesy.together(List.map(each -> each#place, walking#lap), List.map(metreOf(metresAt), walking#lap));
                    let half = midpointOf(walking#lap, List.length(lapPoints) / 2);
                    let lapAlong = List.map(metreOf(metresAt), walking#lap);
                    let pitAlong = cumulative(walkedPit);
                    let despikedLines = Option.map(each -> {
                        dataset = each#dataset,
                        lap = roundTheLap((along, heights) -> smoothed(Some(lapLength), along, sigmaOf(each#dataset), despiked(Some(lapLength), along, bridged(lapLength, Option.getWithDefault(Nil, List.init(walkedLap)), decksOf(circuit, parallel), along, heights))), lapAlong, each#lap),
                        pit = smoothed(None, pitAlong, sigmaOf(each#dataset), despiked(None, pitAlong, each#pit))
                    }, lines);
                    let lapHeights = Option.map(each -> each#lap, despikedLines);
                    let pitHeights = Option.map(each -> each#pit, despikedLines);
                    let kept = thinned(walkedLap, lapHeights, half);
                    let keptPit = simplifyOver(walkedPit, pitHeights, 0, lastIndex(walkedPit));
                    Ok({
                        centreline = List.map(at -> metred(at, lapMetres), kept),
                        pitLane = List.filterMap(at -> List.nth(at, walking#pit) |> Option.map(each -> each#place), keptPit),
                        frame = {origin = northWest(both), parallel = parallel},
                        direction = turnDirection(lapPoints),
                        surveyedAt = reading#surveyedAt,
                        surveyedLength = Some(measured),
                        elevation = Option.map(each -> {
                            dataset = each#dataset,
                            outline = List.filterMap(at -> List.nth(at, each#lap), kept),
                            pitLane = List.filterMap(at -> List.nth(at, each#pit), keptPit)
                        }, despikedLines),
                        walked = Nil
                    })
        }
    }

    /// How far the kept heights are smoothed: by what their own dataset is, rather than by
    /// what the circuit's config names, since a config may name a source its kept heights
    /// were not yet sampled from.
    def sigmaOf(dataset: Elevation.Dataset): Float64 =
        Elevation.sourceOf(dataset) |> Option.map(Elevation.smoothingOf) |> Option.getWithDefault(0.0)

    /// A lap's heights through a filter that reads round the lap: the lap's closing place
    /// is its first again, at the lap's own length, and read twice it would weigh twice
    /// in every reading round the finish line; it is left out and given the first's height.
    def roundTheLap(filter: (List[Float64], List[Float64]) -> List[Float64], along: List[Float64], heights: List[Float64]): List[Float64] =
        match (List.init(along), List.init(heights)) {
            case (Some(open), Some(read)) =>
                let filtered = filter(open, read);
                List.append(filtered, List.take(1, filtered))
            case _ => heights
        }

    // ------------------------------------------------------- where the lap crosses itself

    /// Where the lap's line is judged from either side of a place it crosses itself at:
    /// from this far along it...
    pub def deckFrom(): Float64 = 60.0

    /// ...to this far, either way. Suzuka's bridge is 37 m long and its approaches level.
    pub def deckTo(): Float64 = 110.0

    /// How far beyond the stretch a deck spans its ends are read: two cells of the coarsest
    /// model sampled, the 5 m GSI's. A place one cell out still reads a cell half over the
    /// gap, too little to count in the sag, and an end read there tilts the deck down to it.
    pub def deckMargin(): Float64 = 10.0

    /// A lap's heights with a deck laid where the lap crosses over itself. A terrain model
    /// reads the ground under a bridge, so where a lap passes over its own track — Suzuka's
    /// figure of eight — the upper line reads the lower one's height, a pit too wide for
    /// `despiked` to fill: its medians stand in the pit and pull the approaches down to it.
    ///
    /// At each place the lap's line crosses itself on the plan, each of its two passes is
    /// laid against the line joining the medians of its heights `deckFrom` to `deckTo`
    /// before and after it; the pass whose height there sags more than `spikeTolerance`
    /// below that line is the upper one, and the lower, which reads its own ground, is left
    /// as it was sampled. The upper pass's heights are its own out to where they stop
    /// sagging, and a straight line between the heights `deckMargin` beyond that inside —
    /// the deck. The crossings are read off the line rather than off a `bridge` tag, as
    /// `despiked` reads its spikes.
    ///
    /// Where the lap passes over something else — a road in a tunnel under it — no
    /// crossing stands on its own line, and the circuit's config names the place (`decks`):
    /// the lap is decked at its nearest metre to it as an upper pass is, if it sags there.
    ///
    /// `points` and `along` are the open lap's places on the plan and how far round it each
    /// stands, `over` the authored places on the same plan, and `length` the lap's, which
    /// the last place runs round to the first by.
    pub def bridged(length: Float64, points: List[Point], over: List[Point], along: List[Float64], heights: List[Float64]): List[Float64] =
        let n = List.length(points);
        if (n < 4 or List.length(along) != n or List.length(heights) != n)
            heights
        else
            let at = List.toVector(points);
            let metres = List.toVector(along);
            let crossed = crossingsOf(length, at, metres)
                |> List.foldLeft((laid, crossing) -> match crossing {
                    case (first, second) => deckAt(length, metres, laid, first, second)
                }, List.toVector(heights));
            over
                |> List.map(place -> metreNearest(length, at, metres, place))
                |> List.foldLeft((laid, metre) -> deckOn(length, metres, laid, metre), crossed)
                |> Vector.toList

    /// The places a circuit's config says the lap passes over, on the drawing's plane.
    def decksOf(circuit: Circuit, parallel: Float64): List[Point] =
        circuit#decks |> Option.getWithDefault(Nil) |> List.map(projectOn(parallel))

    /// The metre round the lap of its line's nearest point to a place on the plan.
    def metreNearest(length: Float64, at: Vector[Point], metres: Vector[Float64], place: Point): Float64 =
        let n = Vector.length(at);
        List.range(0, n)
            |> List.filterMap(i -> segmentOf(at, i) |> Option.map(pair -> match pair {
                case (a, b) =>
                    let dx = b#x - a#x;
                    let dy = b#y - a#y;
                    let span = dx * dx + dy * dy;
                    let t = if (span <= 0.0) 0.0 else Float64.max(0.0, Float64.min(1.0, ((place#x - a#x) * dx + (place#y - a#y) * dy) / span));
                    (hypot(a#x + t * dx - place#x, a#y + t * dy - place#y), metreOn(length, metres, i, t))
            }))
            |> List.foldLeft((best, each) -> if (fst(each) < fst(best)) each else best, (Float64.maxValue(), 0.0))
            |> snd

    /// Every place the open lap's line crosses itself on the plan, as the two metres round
    /// the lap it stands at. A segment runs from each place to the next, and the last from
    /// the last place round to the first; neighbouring segments share a place and are not
    /// crossings.
    pub def crossingsOf(length: Float64, at: Vector[Point], metres: Vector[Float64]): List[(Float64, Float64)] =
        let n = Vector.length(at);
        List.range(0, n)
            |> List.flatMap(i -> List.range(i + 2, n) |> List.filterMap(j ->
                if (i == 0 and j == n - 1)
                    None
                else
                    match (segmentOf(at, i), segmentOf(at, j)) {
                        case (Some((a, b)), Some((c, d))) =>
                            crossed(a, b, c, d) |> Option.map(pair -> match pair {
                                case (t, u) => (metreOn(length, metres, i, t), metreOn(length, metres, j, u))
                            })
                        case _ => None
                    }))

    def segmentOf(at: Vector[Point], i: Int32): Option[(Point, Point)] =
        let n = Vector.length(at);
        match (Vector.nth(i, at), Vector.nth(if (i + 1 == n) 0 else i + 1, at)) {
            case (Some(a), Some(b)) => Some((a, b))
            case _                  => None
        }

    /// How far along each of two segments they cross, if they do. A segment holds its first
    /// place and not its last, which is the next segment's, so a crossing at a place is one.
    def crossed(a: Point, b: Point, c: Point, d: Point): Option[(Float64, Float64)] =
        let rx = b#x - a#x;
        let ry = b#y - a#y;
        let sx = d#x - c#x;
        let sy = d#y - c#y;
        let across = rx * sy - ry * sx;
        if (Float64.abs(across) < 1.0e-9)
            None
        else
            let t = ((c#x - a#x) * sy - (c#y - a#y) * sx) / across;
            let u = ((c#x - a#x) * ry - (c#y - a#y) * rx) / across;
            if (t >= 0.0 and t < 1.0 and u >= 0.0 and u < 1.0) Some((t, u)) else None

    /// The metre `t` of the way along segment `i`.
    def metreOn(length: Float64, metres: Vector[Float64], i: Int32, t: Float64): Float64 =
        let n = Vector.length(metres);
        let start = nthOf(metres, i);
        let to = if (i + 1 == n) nthOf(metres, 0) + length else nthOf(metres, i + 1);
        let metre = start + t * (to - start);
        if (metre >= length) metre - length else metre

    def nthOf(values: Vector[Float64], i: Int32): Float64 =
        Vector.nth(i, values) |> Option.getWithDefault(0.0)

    /// How far round the lap `there` stands from `here`, the shorter way, ahead positive.
    def roundFrom(length: Float64, here: Float64, there: Float64): Float64 =
        let d = there - here;
        if (d > length / 2.0) d - length else if (d <= 0.0 - length / 2.0) d + length else d

    /// The line a pass is judged against at `crossing`: the height it draws at a place so
    /// far from the crossing, from the medians either side of it.
    def judgedAt(length: Float64, metres: Vector[Float64], heights: Vector[Float64], crossing: Float64): Option[Float64 -> Float64] =
        let near = List.range(0, Vector.length(metres))
            |> List.map(k -> (roundFrom(length, crossing, nthOf(metres, k)), nthOf(heights, k)));
        let within = (lo, hi) -> List.filter(pair -> fst(pair) >= lo and fst(pair) <= hi, near);
        let before = within(0.0 - deckTo(), 0.0 - deckFrom());
        let after = within(deckFrom(), deckTo());
        match (medianOf(List.map(fst, before)), medianOf(List.map(snd, before)), medianOf(List.map(fst, after)), medianOf(List.map(snd, after))) {
            case (Some(db), Some(hb), Some(da), Some(ha)) => Some(off -> hb + (off - db) / (da - db) * (ha - hb))
            case _ => None
        }

    /// The place of the lap nearest to a metre round it.
    def placeNearest(length: Float64, metres: Vector[Float64], metre: Float64): Int32 =
        List.range(0, Vector.length(metres))
            |> List.foldLeft((best, k) ->
                if (Float64.abs(roundFrom(length, metre, nthOf(metres, k))) < Float64.abs(roundFrom(length, metre, nthOf(metres, best)))) k else best, 0)

    /// How far a pass sags below its line at the crossing, or nothing where it has too few
    /// heights either side to draw one.
    def sagAt(length: Float64, metres: Vector[Float64], heights: Vector[Float64], crossing: Float64): Option[Float64] =
        judgedAt(length, metres, heights, crossing)
            |> Option.map(line -> {
                let k = placeNearest(length, metres, crossing);
                line(roundFrom(length, crossing, nthOf(metres, k))) - nthOf(heights, k)
            })

    /// A deck laid on whichever of the two passes sags at their crossing, if either does.
    def deckAt(length: Float64, metres: Vector[Float64], heights: Vector[Float64], first: Float64, second: Float64): Vector[Float64] =
        let sag = metre -> sagAt(length, metres, heights, metre) |> Option.getWithDefault(0.0);
        deckOn(length, metres, heights, if (sag(first) >= sag(second)) first else second)

    /// A deck laid at a metre round the lap, if the lap sags there.
    def deckOn(length: Float64, metres: Vector[Float64], heights: Vector[Float64], upper: Float64): Vector[Float64] =
        if ((sagAt(length, metres, heights, upper) |> Option.getWithDefault(0.0)) <= spikeTolerance())
            heights
        else
            match judgedAt(length, metres, heights, upper) {
                case None => heights
                case Some(line) => deckOver(length, metres, heights, upper, line)
            }

    /// The upper pass's heights, a straight line between the places `deckMargin` beyond the
    /// stretch either side of the crossing that sags below its line.
    def deckOver(length: Float64, metres: Vector[Float64], heights: Vector[Float64], crossing: Float64, line: Float64 -> Float64): Vector[Float64] =
        let n = Vector.length(metres);
        let step = (k, by) -> { let next = k + by; if (next < 0) next + n else if (next >= n) next - n else next };
        let sags = k -> line(roundFrom(length, crossing, nthOf(metres, k))) - nthOf(heights, k) > spikeTolerance();
        let centre = placeNearest(length, metres, crossing);
        let edge = by -> walkWhile(k -> sags(step(k, by)), k -> step(k, by), centre, n);
        let lo = edge(-1);
        let hi = edge(1);
        let apartFrom = (a, b) -> Float64.abs(roundFrom(length, nthOf(metres, a), nthOf(metres, b)));
        let before = walkWhile(k -> apartFrom(k, lo) < deckMargin(), k -> step(k, -1), step(lo, -1), n);
        let after = walkWhile(k -> apartFrom(k, hi) < deckMargin(), k -> step(k, 1), step(hi, 1), n);
        let span = roundAhead(length, nthOf(metres, before), nthOf(metres, after));
        let low = nthOf(heights, before);
        let high = nthOf(heights, after);
        Vector.mapWithIndex((k, height) -> {
            let on = roundAhead(length, nthOf(metres, before), nthOf(metres, k));
            if (on > 0.0 and on < span) low + on / span * (high - low) else height
        }, heights)

    /// How far ahead round the lap `there` stands from `here`.
    def roundAhead(length: Float64, here: Float64, there: Float64): Float64 =
        let d = there - here;
        if (d < 0.0) d + length else d

    /// The place reached by stepping from `k` while `going` holds, at most `limit` steps.
    def walkWhile(going: Int32 -> Bool, next: Int32 -> Int32, k: Int32, limit: Int32): Int32 =
        if (limit <= 0 or not going(k)) k else walkWhile(going, next, next(k), limit - 1)

    /// How far along a line the heights a spike is judged against reach, either way: wide
    /// enough for the pit 60 m long Le Mans reads at 11.9 km, and at 80 m already cutting
    /// COTA's crest at turn 1.
    pub def spikeReach(): Float64 = 50.0

    /// How far a height may stand off the line its neighbours draw before it is a spike.
    pub def spikeTolerance(): Float64 = 1.0

    /// A line's heights with its spikes taken out. Each height is laid against the line
    /// joining the median of the heights within `spikeReach` before it to the median of
    /// those within `spikeReach` after it, each at the median of their distances; one
    /// standing further than `spikeTolerance` off that line is that line's height there,
    /// and every other is its own. A terrain model reads the ground under a bridge where the
    /// road crosses it, a pit some metres deep and a place or two wide, and OpenStreetMap
    /// tags one of Monza's four such crossings, so the heights are read rather than the
    /// tags. A slope or a crest stands on the line its neighbours draw, and is left as it
    /// was sampled. `along` is
    /// how far along the line each height stands; a lap's distances run round to its own
    /// `length` again, and the ends of an open line are left as they were sampled.
    pub def despiked(length: Option[Float64], along: List[Float64], heights: List[Float64]): List[Float64] =
        let offset = (here, there) -> {
            let d = there - here;
            match length {
                case Some(lap) => if (d > lap / 2.0) d - lap else if (d <= -lap / 2.0) d + lap else d
                case None      => d
            }
        };
        let pairs = List.zip(along, heights);
        List.zip(along, heights) |> List.map(own -> match own {
            case (here, height) =>
                let near = pairs
                    |> List.map(pair -> match pair { case (there, h) => (offset(here, there), h) })
                    |> List.filter(pair -> match pair { case (d, _) => d != 0.0 and Float64.abs(d) <= spikeReach() });
                let before = List.filter(pair -> fst(pair) < 0.0, near);
                let after = List.filter(pair -> fst(pair) > 0.0, near);
                match (medianOf(List.map(fst, before)), medianOf(List.map(snd, before)), medianOf(List.map(fst, after)), medianOf(List.map(snd, after))) {
                    case (Some(db), Some(hb), Some(da), Some(ha)) =>
                        let line = hb + (0.0 - db) / (da - db) * (ha - hb);
                        if (Float64.abs(height - line) > spikeTolerance()) line else height
                    case _ => height
                }
        })

    /// A line's heights smoothed by a Gaussian of `sigma` metres along it, reaching three
    /// of them either way: each height is the mean of those around it, weighed by how near
    /// they stand. At an end of an open line the weights are those of the heights there
    /// are. A `sigma` of nought is the heights as they came.
    pub def smoothed(length: Option[Float64], along: List[Float64], sigma: Float64, heights: List[Float64]): List[Float64] =
        if (sigma <= 0.0)
            heights
        else
            let pairs = List.zip(along, heights);
            let apartBy = (a, b) -> {
                let d = Float64.abs(a - b);
                match length {
                    case Some(lap) => Float64.min(d, lap - d)
                    case None      => d
                }
            };
            List.map(here -> {
                let weighed = pairs
                    |> List.filter(pair -> apartBy(here, fst(pair)) <= 3.0 * sigma)
                    |> List.map(pair -> {
                        let d = apartBy(here, fst(pair));
                        let w = Float64.exp(0.0 - (d * d) / (2.0 * sigma * sigma));
                        (w, w * snd(pair))
                    });
                let total = List.foldLeft((sum, each) -> sum + fst(each), 0.0, weighed);
                List.foldLeft((sum, each) -> sum + snd(each), 0.0, weighed) / total
            }, along)

    def medianOf(values: List[Float64]): Option[Float64] =
        let sorted = List.toVector(List.sort(values));
        let n = Vector.length(sorted);
        if (n == 0)
            None
        else if (Int32.remainder(n, 2) == 1)
            Vector.nth(n / 2, sorted)
        else
            Option.flatMap(a -> Option.map(b -> (a + b) / 2.0, Vector.nth(n / 2, sorted)), Vector.nth(n / 2 - 1, sorted))

    /// Where a walked place stands on the drawing's plane: its node's point, or as far on
    /// towards the next node's as it stands in degrees.
    def pointOf(points: Vector[Point], at: Between): Point =
        match (Vector.nth(at#node, points), Vector.nth(at#node + 1, points)) {
            case (Some(a), _) if at#fall == 0.0 => a
            case (Some(a), Some(b))             => {x = a#x + at#fall * (b#x - a#x), y = a#y + at#fall * (b#y - a#y)}
            case _                              => Geodesy.zero()
        }

    /// The published metre a walked place stands at, as far on between its two nodes'.
    def metreOf(metres: Vector[Float64], at: Between): Float64 =
        match (Vector.nth(at#node, metres), Vector.nth(at#node + 1, metres)) {
            case (Some(a), _) if at#fall == 0.0 => a
            case (Some(a), Some(b))             => a + at#fall * (b - a)
            case _                              => 0.0
        }

    /// The index of the walked place standing at the node the lap is split at for its
    /// thinning, so that a line walked over its nodes alone is split where it always was.
    def midpointOf(walk: List[Between], node: Int32): Int32 =
        nodeAt(walk, node, 0)

    def nodeAt(walk: List[Between], node: Int32, at: Int32): Int32 =
        match walk {
            case Nil => node
            case one :: more => if (one#node == node and one#fall == 0.0) at else nodeAt(more, node, at + 1)
        }

    /// One kept point: the degrees it was surveyed at, and the published metre it stands
    /// at — both from the one place the lap's zipped metres are looked up at. A kept
    /// index runs over `lapPoints`, which is `lapMetres` projected, so every index lands.
    def metred(at: Int32, lap: List[Geodesy.Metred]): Geodesy.Metred =
        match List.nth(at, lap) {
            case Some(each) => {place = each#place, metre = roundTenth(each#metre)}
            case None       => {place = {lat = 0.0, lon = 0.0}, metre = 0.0}
        }

    /// The lap thinned: split at its own middle, so that the place the lap starts and ends at
    /// is not the pivot of both halves at once, and the halves joined at their meeting point
    /// rather than holding it twice.
    def thinned(points: List[Point], heights: Option[List[Float64]], half: Int32): List[Int32] =
        List.append(withoutLast(simplifyOver(points, heights, 0, half)), simplifyOver(points, heights, half, lastIndex(points)))

    /// Ramer–Douglas–Peucker over indices, so a kept point keeps the distance it was
    /// surveyed at rather than the shorter one the thinned line would give it. Of two
    /// points equally far, the first is the one turned on.
    pub def simplify(points: List[Point], lo: Int32, hi: Int32): List[Int32] =
        simplifyOver(points, None, lo, hi)

    /// The same over points with a height each, where a point is kept that stands further
    /// than `tolerance` off the line on the plan or above or below it, the larger of the
    /// two distances being the one weighed.
    pub def simplifyOver(points: List[Point], heights: Option[List[Float64]], lo: Int32, hi: Int32): List[Int32] =
        match (List.nth(lo, points), List.nth(hi, points)) {
            case (Some(a), Some(b)) =>
                let dx = b#x - a#x;
                let dy = b#y - a#y;
                let norm = hypot(dx, dy);
                match furthest(points, heights, lo, hi, a, b, dx, dy, norm, 0.0, -1, lo + 1) {
                    case (best, at) =>
                        if (best <= tolerance() or at < 0) lo :: hi :: Nil
                        else List.append(withoutLast(simplifyOver(points, heights, lo, at)), simplifyOver(points, heights, at, hi))
                }
            case _ => Nil
        }

    /// The point of the stretch furthest from the line joining its ends, and how far it
    /// stands: the distance is the cross product over the line's own length, which is the
    /// height of the triangle and not the hypotenuse of anything.
    def furthest(
        points: List[Point],
        heights: Option[List[Float64]],
        lo: Int32,
        hi: Int32,
        a: Point,
        b: Point,
        dx: Float64,
        dy: Float64,
        norm: Float64,
        best: Float64,
        at: Int32,
        every: Int32
    ): (Float64, Int32) =
        if (every >= hi)
            (best, at)
        else
            match List.nth(every, points) {
                case None => (best, at)
                case Some(p) =>
                    let distance = match heights {
                        case None    => offLine(p, a, b, dx, dy, norm)
                        case Some(z) =>
                            Float64.max(
                                offLine(p, a, b, dx, dy, norm),
                                offHeight(p, a, dx, dy, norm, heightAt(every, z), heightAt(lo, z), heightAt(hi, z))
                            )
                    };
                    if (distance > best)
                        furthest(points, heights, lo, hi, a, b, dx, dy, norm, distance, every, every + 1)
                    else
                        furthest(points, heights, lo, hi, a, b, dx, dy, norm, best, at, every + 1)
            }

    def offLine(p: Point, a: Point, b: Point, dx: Float64, dy: Float64, norm: Float64): Float64 =
        if (norm == 0.0)
            hypot(p#x - a#x, p#y - a#y)
        else
            Float64.abs((dy * p#x) - (dx * p#y) + (b#x * a#y) - (b#y * a#x)) / norm

    /// How far a point stands above or below the line through two others: its height
    /// against the line's height where the point falls along it on the plan.
    def offHeight(p: Point, a: Point, dx: Float64, dy: Float64, norm: Float64, zp: Float64, za: Float64, zb: Float64): Float64 =
        let fall = if (norm == 0.0) 0.0 else ((p#x - a#x) * dx + (p#y - a#y) * dy) / (norm * norm);
        Float64.abs(zp - (za + fall * (zb - za)))

    def heightAt(at: Int32, heights: List[Float64]): Float64 =
        List.nth(at, heights) |> Option.getWithDefault(0.0)

    /// Which way the closed line runs, from the shoelace sum in the drawing's own metres:
    /// positive is clockwise, because this projection's `y` runs south.
    pub def turnDirection(points: List[Point]): String =
        if (shoelace(points) > 0.0) clockwise() else counterClockwise()

    def shoelace(points: List[Point]): Float64 =
        List.foldLeft(
            (total, pair) -> match pair {
                case (a, b) => total + ((a#x * b#y) - (b#x * a#y))
            },
            0.0,
            List.zip(points, List.append(List.drop(1, points), List.take(1, points)))
        )

    // --------------------------------------------------------------- the lists at hand

    /// Everything but the last of a list, so a line joined to another at their meeting
    /// point holds that point once.
    def withoutLast(points: List[a]): List[a] =
        points |> List.init |> Option.getWithDefault(Nil)

    def lastIndex(points: List[a]): Int32 =
        Int32.max(0, List.length(points) - 1)

    // --------------------------------------------------------------- the survey word

    /// One circuit, the answer it is surveyed from, and whether the file is laid down.
    /// `named` says whether the answer was named on the command line or taken from the
    /// circuit's directory, which is what tells a missing survey from an unreadable one.
    pub type alias Request = {
        circuit = Circuit,
        answer  = String,
        named   = Bool,
        fetch   = Bool,
        write   = Bool,
        json    = Bool
    }

    /// The arguments as given: the word, and the answer it is surveyed from, named or
    /// where the word's directory keeps it. Which circuit the word answers to is a reading
    /// of the circuits' configs, and is the run's (`resolved`).
    pub type alias Named = {
        word    = String,
        answer  = String,
        named   = Bool,
        fetch   = Bool,
        write   = Bool,
        json    = Bool
    }

    pub def parse(args: List[String]): Result[ArgsError, Named] =
        match Cli.Args.scan(optionDescrs(), args) {
            case Err(problem) => Err(problem)
            case Ok(scanned)  => completed(scanned)
        }

    def completed(scanned: Cli.Args.Scanned[Setting]): Result[ArgsError, Named] =
        complete(
            scanned#words,
            Cli.Args.lastNamed(answerNamed, scanned#options),
            List.exists(isFetched, scanned#options),
            List.exists(isWriting, scanned#options),
            List.memberOf(Setting.Json, scanned#options)
        )

    enum Setting with Eq {
        case Answer(String)
        case Fetch
        case Help
        case Json
        case Writing
    }

    def optionDescrs(): List[OptionDescr[Setting]] =
        Cli.Args.helpDescr(Setting.Help) ::
        {
            optionIds     = Nil,
            optionNames   = "answer" :: Nil,
            argDescriptor = ArgDescr.ReqArg(path -> Some(Setting.Answer(path)), "OVERPASS.JSON"),
            explanation   = "survey the answer kept here instead of the circuit's own"
        } ::
        {
            optionIds     = Nil,
            optionNames   = "fetch" :: Nil,
            argDescriptor = ArgDescr.NoArg(Setting.Fetch),
            explanation   = "ask OpenStreetMap now and keep the answer at --answer\nor beside the circuit instead of reading the kept one"
        } ::
        {
            optionIds     = Nil,
            optionNames   = "write" :: Nil,
            argDescriptor = ArgDescr.NoArg(Setting.Writing),
            explanation   = "lay the geometry file down instead of answering whether\nthe survey still draws the kept bytes"
        } ::
        Cli.Args.jsonDescr(Setting.Json) :: Nil

    def isHelp(setting: Setting): Bool =
        setting == Setting.Help

    /// A flag is no file: `--answer --write` is a reader who meant something else,
    /// and a survey that read it as a path would report a file that cannot be
    /// opened rather than an argument it was not given. GetOpt hands the argument
    /// over as it came; it is the completing that refuses one.
    def complete(named: List[String], answer: Option[String], fetch: Bool, write: Bool, json: Bool): Result[ArgsError, Named] =
        match answer {
            case Some(path) if Cli.Args.isFlag(path) =>
                Err(ArgsError.ParseErrors("--answer names no file to read" :: Nil))
            case _ =>
                match named {
                    case Nil => Err(ArgsError.ParseErrors("survey reads one circuit." :: Nil))
                    case one :: _ =>
                        Ok({
                            word = one,
                            answer = answer |> Option.getWithDefault(Circuit.keptAnswerOf(one)),
                            named = Option.nonEmpty(answer),
                            fetch = fetch,
                            write = write,
                            json = json
                        })
                }
        }

    def answerNamed(setting: Setting): Option[String] =
        match setting {
            case Setting.Answer(path) => Some(path)
            case _                    => None
        }

    def isFetched(setting: Setting): Bool =
        match setting {
            case Setting.Fetch => true
            case _             => false
        }

    def isWriting(setting: Setting): Bool =
        match setting {
            case Setting.Writing => true
            case _               => false
        }

    pub def usage(): String =
        Util.GetOpt.usageInfo(
            "usage: nix run .#geometry -- survey <circuit> [--answer <overpass.json>] [--fetch] [--write] [--json]",
            optionDescrs()
        )

    /// The exit code the survey comes to: `--help` and a wrong argument are answered
    /// out of the flag table, and everything else by the readings below — an answer
    /// that is not there, a survey that would not chain, a file that would not write.
    pub def exitCode(args: List[String]): Int32 \ { Store.Reading, Store.Keeping, Store.Publishing, OpenStreetMap, Console } =
        Cli.Args.comeTo(arguments(args), resolved)

    /// The arguments as far as the flag table reads them, before this module asks
    /// which circuit a word answers to.
    pub def arguments(args: List[String]): Cli.Args.Parsed[Named] =
        Cli.Args.prepare(optionDescrs(), usage(), isHelp, completed, args)

    /// The word read as the circuit its config configures, and asked. A word no config
    /// answers to is a run that never got to an answer.
    def resolved(named: Named): Outcome \ { Store.Reading, Store.Keeping, Store.Publishing, OpenStreetMap, Console } =
        match Circuit.byWord(named#word) {
            case Err(problem) =>
                if (named#json) Cli.Json.failed(problem, ("word", Cli.Json.text(named#word)) :: Nil) else Outcome.Failed(problem)
            case Ok(circuit) =>
                asking({circuit = circuit, answer = named#answer, named = named#named, fetch = named#fetch, write = named#write, json = named#json})
        }

    /// The asking: the answer read — from a runner, from the file `--answer` names,
    /// or from the answer the circuit keeps — surveyed once, kept where a runner gave
    /// it, and then laid or compared however `--write` says. Each way a run can go is a
    /// function typed with what it reaches, and the fence's own, `reproduces`, reaches
    /// nothing but a reading of the disk.
    pub def asking(asked: Request): Outcome \ { Store.Reading, Store.Keeping, Store.Publishing, OpenStreetMap, Console } =
        if (asked#fetch)
            refetched(asked)
        else if (asked#write)
            relaid(asked)
        else
            reproduces(asked)

    /// The fence's question: whether the kept answer still draws the bytes this
    /// repository publishes. It reads and does nothing else — no runner is asked and no
    /// file is written — and its type is what says so.
    pub def reproduces(asked: Request): Outcome \ Store.Reading =
        told(asked, {kept = None, came = fromKept(asked, compared(asked))})

    /// The kept answer laid down as the published geometry.
    def relaid(asked: Request): Outcome \ { Store.Reading, Store.Publishing } =
        told(asked, {kept = None, came = fromKept(asked, published(asked))})

    /// A runner asked now, its answer kept once it surveys, then laid or compared
    /// however `--write` says. The line saying what was kept is printed before what the
    /// run came to, as it was kept before anything was laid.
    def refetched(asked: Request): Outcome \ { Store.Reading, Store.Keeping, Store.Publishing, OpenStreetMap, Console } = {
        let ran = match fetchedAndKept(asked) {
            case Err(stopped)        => {kept = None, came = Came.Stopped(stopped)}
            case Ok((spelled, kept)) =>
                {kept = Some(kept), came = if (asked#write) published(asked, spelled) else compared(asked, spelled)}
        };
        if (asked#json)
            ()
        else
            foreach (kept <- ran#kept) Console.println(keptLine(asked, kept));
        told(asked, ran)
    }

    /// What a run came to, before it is said: the answer it kept, if it asked for one,
    /// and where it ended.
    pub type alias Ran = {
        kept = Option[Kept],
        came = Came
    }

    /// An answer kept: how many elements it holds and when OpenStreetMap says it was
    /// surveyed.
    pub type alias Kept = {
        elements   = Int32,
        surveyedAt = Option[String]
    }

    pub enum Came {
        case NeverSurveyed
        case Reproduces
        case Moved(String, String)
        case Written
        case Stopped(Stopped)
    }

    /// Why a run stopped short of an answer: a file or a runner that would not answer,
    /// or a survey that refused what it was given.
    pub enum Stopped {
        case Unread(CliError)
        case Refused({answer = String, lead = String, refusal = Refusal})
    }

    instance ToString[Stopped] {
        pub def toString(stopped: Stopped): String = match stopped {
            case Stopped.Unread(problem) => "${problem}"
            case Stopped.Refused(r)      => "${r#answer}: ${r#lead}${r#refusal}"
        }
    }

    def unread(problem: String): Came = Came.Stopped(Stopped.Unread(CliError.Reading(problem)))

    /// The answer a runner gives now, kept where `--answer` points — the circuit's own
    /// directory when it names none — once the survey has read it with no heights. It
    /// is kept before anything is laid, since an answer that surveys nothing is evidence
    /// nobody can re-run.
    def fetchedAndKept(asked: Request): Result[Stopped, (String, Kept)] \ { Store.Reading, Store.Keeping, OpenStreetMap } =
        forM(
            spelled <- Overpass.askSurvey(asked#circuit) |> Result.mapErr(problem -> Stopped.Unread(CliError.Reading("${asked#circuit#word}: ${problem}")));
            figures <- Spec.read(asked#circuit) |> Result.mapErr(problem -> Stopped.Unread(CliError.Reading(problem)));
            read    <- surveyed(asked, spelled, None, figures);
            _       <- Cli.Errors.keepFile(asked#answer, read#text) |> Result.mapErr(Stopped.Unread)
        ) yield (spelled, {elements = List.length(read#answer#elements), surveyedAt = read#answer#surveyedAt})

    /// The kept answer — or the one `--answer` names — handed to `lay`. Finding nothing
    /// is the one reading with two right answers, which is why it is told apart here:
    /// `--answer` naming nothing is a mistake to report, while a circuit with no kept
    /// answer and no served geometry has simply never been surveyed.
    def fromKept(asked: Request, lay: String -> Came \ ef): Came \ ef + Store.Reading =
        match keptAnswerText(asked) {
            case Err(problem)      => Came.Stopped(Stopped.Unread(problem))
            case Ok(None)          => Came.NeverSurveyed
            case Ok(Some(spelled)) => lay(spelled)
        }

    def keptAnswerText(asked: Request): Result[CliError, Option[String]] \ Store.Reading =
        match Store.Reading.exists(asked#answer) {
            case Err(problem) => Err(CliError.Reading("${asked#answer}: ${problem}"))
            case Ok(false)    =>
                if (asked#named)
                    Err(CliError.Reading("${asked#answer}: no answer to read there"))
                else
                    unexamined(asked)
            case Ok(true) =>
                Cli.Errors.readFile(asked#answer)
                    |> Result.map(spelled -> Some(spelled))
        }

    /// Which of the two a circuit with no answer to read is. A served file says the
    /// bytes have no answer left to re-survey them from — which is what the fence
    /// exists to catch — and no served file says nobody has surveyed this circuit yet.
    def unexamined(asked: Request): Result[CliError, Option[String]] \ Store.Reading =
        match Store.Reading.exists(asked#circuit#file) {
            case Err(problem) => Err(CliError.Reading("${asked#circuit#word}: ${problem}"))
            case Ok(true)     => Err(CliError.Reading("${asked#circuit#word}: ${asked#circuit#file} is served but ${asked#answer} is not kept — these bytes have no answer left to re-survey them from"))
            case Ok(false)    => Ok(None)
        }

    def neverSurveyed(asked: Request): String =
        "${asked#circuit#word}: no kept answer yet — asking OpenStreetMap is `--fetch`'s"

    /// What an answer draws, read with the circuit's spec and kept heights, as the bytes
    /// a geometry file is written in.
    def drawn(asked: Request, spelled: String): Result[Stopped, String] \ Store.Reading =
        forM(
            figures <- Spec.read(asked#circuit) |> Result.mapErr(problem -> Stopped.Unread(CliError.Reading(problem)));
            heights <- Elevation.keptText(asked#circuit) |> Result.mapErr(problem -> Stopped.Unread(CliError.Reading(problem)));
            read    <- surveyed(asked, spelled, heights, figures)
        ) yield Geometry.Write.file(asked#circuit, figures, read#geometry)

    /// The survey every answer travels through, however its text arrived, which is
    /// what makes a live survey and a comparison of a kept one fail and reproduce in
    /// the same words, so a runner's HTML page, a reply stopped half way through its
    /// JSON and an answer whose relation will not chain into a lap are each met in the
    /// words the survey itself would say them in.
    ///
    /// A fetched answer is surveyed twice: with no heights, to say it surveys at all
    /// before it is kept, and then with the kept heights, to lay it. The kept heights
    /// cannot guard the keeping, since a node OpenStreetMap moved has none until
    /// `elevation --fetch` samples the kept answer, and it samples nothing else.
    def surveyed(asked: Request, spelled: String, heights: Option[String], figures: Circuit.Figures): Result[Stopped, Read] =
        match surveying(spelled, heights, asked#circuit, figures) {
            case Ok(read) => Ok(read)
            case Err(refusal) =>
                let lead = match (asked#fetch, heights) {
                    case (true, None)    => "the answer surveys nothing: "
                    case (true, Some(_)) => "the answer is kept, and "
                    case _               => ""
                };
                Err(Stopped.Refused({answer = asked#answer, lead = lead, refusal = refusal}))
        }

    /// What the asking left beside the circuit.
    def keptLine(asked: Request, kept: Kept): String =
        let stamp = match kept#surveyedAt {
            case None     => ""
            case Some(at) => ", surveyed at ${at}"
        };
        "${asked#circuit#word}: kept an answer of ${kept#elements} elements${stamp} at ${asked#answer}"

    /// What the answer draws laid against the kept geometry.
    def compared(asked: Request, spelled: String): Came \ Store.Reading =
        match drawn(asked, spelled) {
            case Err(stopped) => Came.Stopped(stopped)
            case Ok(written)  =>
                match Store.Reading.exists(asked#circuit#file) {
                    case Err(problem) => unread(problem)
                    case Ok(false)    => unread("${asked#circuit#file}: no geometry to compare against — --write lays one")
                    case Ok(true) =>
                        match Cli.Errors.readFile(asked#circuit#file) {
                            case Err(problem)  => Came.Stopped(Stopped.Unread(problem))
                            case Ok(served)    => against(written, served)
                        }
                }
        }

    /// What the answer draws, published as the circuit's geometry.
    def published(asked: Request, spelled: String): Came \ { Store.Reading, Store.Publishing } =
        match drawn(asked, spelled) {
            case Err(stopped) => Came.Stopped(stopped)
            case Ok(written)  =>
                match Cli.Errors.publishFile(asked#circuit#file, written) {
                    case Err(problem) => Came.Stopped(Stopped.Unread(problem))
                    case Ok(_)        => Came.Written
                }
        }

    /// Whether the bytes the survey draws are the bytes this repository publishes. That they are
    /// not is the answer the run was asked for rather than a run that failed.
    def against(written: String, served: String): Came =
        if (written == served) Came.Reproduces else Came.Moved(written, served)

    // ------------------------------------------------------------------ the saying

    /// What a run came to, said: sentences, or with `--json` one document. That the
    /// bytes moved is said on stdout and exits 1; a run that stopped short is said on
    /// stderr.
    def told(asked: Request, ran: Ran): Outcome =
        if (asked#json) inJson(asked, ran) else spoken(asked, ran#came)

    def spoken(asked: Request, came: Came): Outcome =
        match came {
            case Came.NeverSurveyed    => Outcome.Done(neverSurveyed(asked) :: Nil)
            case Came.Reproduces       => Outcome.Done(reproducesLine(asked) :: Nil)
            case Came.Moved(w, served) => Outcome.Verdict(movedLines(asked, w, served))
            case Came.Written          => Outcome.Done(writtenLine(asked) :: Nil)
            case Came.Stopped(stopped) => Outcome.Failed("${stopped}")
        }

    def reproducesLine(asked: Request): String =
        "${asked#circuit#word}: reproduces the kept geometry, every point and metre of it"

    def writtenLine(asked: Request): String =
        "${asked#circuit#word}: geometry written from ${asked#answer}"

    def movedLines(asked: Request, written: String, served: String): List[String] =
        "${asked#circuit#word}: the kept geometry is not what the kept answer draws"
            :: "  ${firstPart(written, served)}"
            :: Nil

    /// The run as one document: the circuit, the answer it read, what it came to, the
    /// answer it kept, and the sentences it would have said. Where the bytes moved, the
    /// line they part at and each side of it; where the survey refused, the refusal with
    /// what it found.
    def inJson(asked: Request, ran: Ran): Outcome = {
        let common =
            ("word", Cli.Json.text(asked#circuit#word))
            :: ("answer", Cli.Json.text(asked#answer))
            :: ("geometry", Cli.Json.text(asked#circuit#file))
            :: ("kept", Cli.Json.maybe(keptJson, ran#kept))
            :: Nil;
        let keptSaid = ran#kept |> Option.map(keptLine(asked)) |> Option.toList;
        let saying = (outcome, more) -> ("came_to", Cli.Json.text(outcome)) :: List.append(more, common);
        let done = (outcome, said) -> Cli.Json.object(("said", Cli.Json.texts(List.append(keptSaid, said))) :: saying(outcome, Nil));
        match ran#came {
            case Came.NeverSurveyed => Cli.Json.answered(false, done("never_surveyed", neverSurveyed(asked) :: Nil))
            case Came.Reproduces    => Cli.Json.answered(false, done("reproduces", reproducesLine(asked) :: Nil))
            case Came.Written       => Cli.Json.answered(false, done("written", writtenLine(asked) :: Nil))
            case Came.Moved(written, served) =>
                Cli.Json.answered(true, Cli.Json.object(
                    ("said", Cli.Json.texts(List.append(keptSaid, movedLines(asked, written, served))))
                    :: saying("moved", ("parted", partedJson(written, served)) :: Nil)
                ))
            case Came.Stopped(stopped) =>
                let refusal = match stopped {
                    case Stopped.Refused(r) => ("refusal", Survey.Refused.json(r#refusal)) :: Nil
                    case Stopped.Unread(_)  => Nil
                };
                Cli.Json.failed("${stopped}", ("said", Cli.Json.texts(keptSaid)) :: saying("stopped", refusal))
        }
    }

    def keptJson(kept: Kept): Util.Json.Json =
        Cli.Json.object(
            ("elements", Cli.Json.count(kept#elements))
            :: ("surveyed_at", Cli.Json.maybe(Cli.Json.text, kept#surveyedAt))
            :: Nil
        )

    /// Where the drawn bytes and the published ones part: the line, counted from one,
    /// and each side of it whole, or null where that side has nothing left.
    def partedJson(written: String, served: String): Util.Json.Json = {
        let (at, mine, theirs) = partOf(String.lines(written), String.lines(served), 1);
        Cli.Json.object(
            ("line", Cli.Json.count(at))
            :: ("in_the_file", Cli.Json.maybe(Cli.Json.text, theirs))
            :: ("from_the_answer", Cli.Json.maybe(Cli.Json.text, mine))
            :: Nil
        )
    }

    def partOf(written: List[String], kept: List[String], at: Int32): (Int32, Option[String], Option[String]) =
        match (written, kept) {
            case (one :: more, only :: rest) =>
                if (one == only) partOf(more, rest, at + 1) else (at, Some(one), Some(only))
            case _ => (at, List.head(written), List.head(kept))
        }

    /// Where two files part: the line they part at, and what each of them says there, cut
    /// short.
    pub def firstPart(written: String, kept: String): String =
        parted(String.lines(written), String.lines(kept), 1)

    def parted(written: List[String], kept: List[String], at: Int32): String =
        match (written, kept) {
            case (one :: more, only :: rest) =>
                if (one == only) parted(more, rest, at + 1) else partedAt(at, one, only)
            case (Nil, Nil) => "the two files are the same bytes after all"
            case _ => "the files part at line ${at}, where one of them has nothing left"
        }

    def partedAt(at: Int32, written: String, kept: String): String =
        "line ${at} is ${shown(kept)} in the file, ${shown(written)} from the answer"

    /// A line of a file as far as it is worth reading.
    pub def shown(line: String): String = {
        let cut = 100;
        let body = String.take(cut, line);
        let ends = if (String.length(line) > cut) "…" else "";
        "\"${String.trim(body)}${ends}\""
    }
}
