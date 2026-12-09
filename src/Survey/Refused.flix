/// Why the survey refused an answer, as a value: what each refusal found — a way id,
/// a node, a distance, the limit it was held to — kept apart from the sentence it is
/// said in, so `survey --json` hands a program the figures and the sentences stay
/// what a person reads, word for word what they were when they were strings.
///
/// A refusal that found nothing worth a field is `Said`: its sentence is all it knows.
pub mod Survey.Refused {

    use Util.Json.Json

    pub enum Refusal {
        case Said(String)
        case NoRelation(Int64)
        case NoTimedMember({relation = Int64, role = String})
        case UnplacedLine({role = String, node = Int64})
        case LineAway({role = String, metres = Float64, within = Float64, lines = List[{role = String, metres = Float64}]})
        case UnknownBypassed({relation = Int64, ways = List[Int64]})
        case MissingWay({relation = Int64, way = Int64})
        case Unclosed(Option[Float64])
        case LeftOut(List[Straggler])
        case NoLapAtLine(Float64)
        case LapsAtLine(List[Int64])
        case PitsUnnamed(List[Int64])
        case PitNotHanging(Int64)
        case HalfHanging(List[{way = Int64, metres = Float64, gap = Float64}])
        case LapAway({metres = Float64, within = Float64})
        case LapLength({measured = Float64, percent = Float64, published = Float64})
    }

    /// A way the chain could not take: how long it is, how far its nearer end stands from
    /// where the chain stopped, and whether it is driven one way — what decides its remedy.
    pub type alias Straggler = {
        way    = Int64,
        metres = Float64,
        gap    = Float64,
        oneway = Bool
    }

    /// Nearer than this, a way's end stands *at* where the chain stopped, and a way driven
    /// one way that will not join there is driven the other way.
    def touching(): Float64 = 0.5

    instance ToString[Refusal] {
        pub def toString(refusal: Refusal): String = Survey.Refused.sentence(refusal)
    }

    pub def sentence(refusal: Refusal): String =
        match refusal {
            case Refusal.Said(said) => said
            case Refusal.NoRelation(relation) =>
                "the answer holds no relation ${relation}"
            case Refusal.NoTimedMember(r) =>
                "relation ${r#relation} tags no member with role '${r#role}'"
            case Refusal.UnplacedLine(r) =>
                "role=${r#role} names node ${r#node}, which the answer holds no place for"
            case Refusal.LineAway(r) =>
                let lines = r#lines |> List.map(line -> "role=${line#role} is ${Util.Format.fixed(1, line#metres)} m from it");
                "role=${r#role} is ${Util.Format.fixed(1, r#metres)} m from the published timing line, which is not within ${Util.Format.whole(r#within)} m. The relation's lines: ${String.intercalate("; ", lines)}."
            case Refusal.UnknownBypassed(r) =>
                "relation ${r#relation} lists no way under no role named ${ids(r#ways)}"
            case Refusal.MissingWay(r) =>
                "relation ${r#relation} names way ${r#way}, which the answer does not hold"
            case Refusal.Unclosed(apart) =>
                let spelled = apart |> Option.map(Util.Format.fixed(1)) |> Option.getWithDefault("nothing");
                "the lap does not close: its last point stands ${spelled} m from its first"
            case Refusal.LeftOut(left) =>
                "ways left out of the chain: ${left |> List.map(straggled) |> String.intercalate("; ")}"
            case Refusal.NoLapAtLine(within) =>
                "no closed raceway way in the box passes within ${Util.Format.whole(within)} m of the published timing line"
            case Refusal.LapsAtLine(ways) =>
                "${List.length(ways)} closed raceway ways in the box pass the published timing line; the line cannot say which lap is timed on it"
            case Refusal.PitsUnnamed(ways) =>
                "${List.length(ways)} lines hang off the lap and no one says which is the pit lane: ${ids(ways)}; name the pit's ways in the config"
            case Refusal.PitNotHanging(way) =>
                "the pit way ${way} the config names does not hang off the lap"
            case Refusal.HalfHanging(broken) =>
                let named = broken |> List.map(one -> "${one#way} is ${long(one#metres)} m, nearest end ${Util.Format.fixed(1, one#gap)} m from the lap");
                "ways that hang off the lap at one end and not the other: ${String.intercalate("; ", named)}"
            case Refusal.LapAway(r) =>
                "the lap passes ${Util.Format.fixed(1, r#metres)} m from the published timing line, which is not within ${Util.Format.whole(r#within)} m"
            case Refusal.LapLength(r) =>
                "the lap the line stands on measures ${Util.Format.whole(r#measured)} m, which is not within ${Util.Format.whole(r#percent)} percent of the ${Util.Format.whole(r#published)} m the circuit publishes"
        }

    def straggled(one: Straggler): String = {
        let near = one#gap < touching();
        let drive = if (not one#oneway) "" else if (near) ", driven the other way" else ", oneway";
        let stands = if (near) "at" else "${Util.Format.fixed(1, one#gap)} m from";
        "${one#way} is ${long(one#metres)} m, nearest end ${stands} where the chain stopped${drive}"
    }

    /// A way's length as the sentence quotes it: whole metres, rounded as `Float64.round`
    /// rounds.
    def long(metres: Float64): String = metres |> Float64.round |> Util.Format.whole

    def ids(ways: List[Int64]): String =
        ways |> List.map(Int64.toString) |> String.intercalate(", ")

    // ------------------------------------------------------------------ as data

    /// The refusal as `survey --json` writes it: its `kind`, its sentence as `said`, and
    /// what it found, in the figures its sentence prints.
    pub def json(refusal: Refusal): Json = {
        let (kind, found) = match refusal {
            case Refusal.Said(_)              => ("said", Nil)
            case Refusal.NoRelation(relation) => ("no_relation", ("relation", Cli.Json.id(relation)) :: Nil)
            case Refusal.NoTimedMember(r)     => ("no_timed_member", ("relation", Cli.Json.id(r#relation)) :: ("role", Cli.Json.text(r#role)) :: Nil)
            case Refusal.UnplacedLine(r)      => ("unplaced_line", ("role", Cli.Json.text(r#role)) :: ("node", Cli.Json.id(r#node)) :: Nil)
            case Refusal.LineAway(r) =>
                ("line_away",
                    ("role", Cli.Json.text(r#role)) :: ("metres", Cli.Json.metres(1, r#metres)) :: ("within_m", Cli.Json.spelled(r#within))
                    :: ("lines", Cli.Json.list(line -> Cli.Json.object(("role", Cli.Json.text(line#role)) :: ("metres", Cli.Json.metres(1, line#metres)) :: Nil), r#lines))
                    :: Nil)
            case Refusal.UnknownBypassed(r) => ("unknown_bypassed", ("relation", Cli.Json.id(r#relation)) :: ("ways", Cli.Json.list(Cli.Json.id, r#ways)) :: Nil)
            case Refusal.MissingWay(r)      => ("missing_way", ("relation", Cli.Json.id(r#relation)) :: ("way", Cli.Json.id(r#way)) :: Nil)
            case Refusal.Unclosed(apart)    => ("unclosed", ("apart_m", Cli.Json.maybe(Cli.Json.metres(1), apart)) :: Nil)
            case Refusal.LeftOut(left) =>
                ("left_out", ("ways", Cli.Json.list(one -> Cli.Json.object(
                    ("way", Cli.Json.id(one#way)) :: ("metres", Cli.Json.metres(0, Float64.round(one#metres)))
                    :: ("gap_m", Cli.Json.metres(1, one#gap)) :: ("oneway", Cli.Json.flag(one#oneway))
                    :: ("at_the_stop", Cli.Json.flag(one#gap < touching())) :: Nil), left)) :: Nil)
            case Refusal.NoLapAtLine(within) => ("no_lap_at_line", ("within_m", Cli.Json.spelled(within)) :: Nil)
            case Refusal.LapsAtLine(ways)    => ("laps_at_line", ("ways", Cli.Json.list(Cli.Json.id, ways)) :: Nil)
            case Refusal.PitsUnnamed(ways)   => ("pits_unnamed", ("ways", Cli.Json.list(Cli.Json.id, ways)) :: Nil)
            case Refusal.PitNotHanging(way)  => ("pit_not_hanging", ("way", Cli.Json.id(way)) :: Nil)
            case Refusal.HalfHanging(broken) =>
                ("half_hanging", ("ways", Cli.Json.list(one -> Cli.Json.object(
                    ("way", Cli.Json.id(one#way)) :: ("metres", Cli.Json.metres(0, Float64.round(one#metres)))
                    :: ("gap_m", Cli.Json.metres(1, one#gap)) :: Nil), broken)) :: Nil)
            case Refusal.LapAway(r)   => ("lap_away", ("metres", Cli.Json.metres(1, r#metres)) :: ("within_m", Cli.Json.spelled(r#within)) :: Nil)
            case Refusal.LapLength(r) =>
                ("lap_length", ("measured_m", Cli.Json.metres(0, r#measured)) :: ("within_percent", Cli.Json.spelled(r#percent)) :: ("published_m", Cli.Json.spelled(r#published)) :: Nil)
        };
        Cli.Json.object(("kind", Cli.Json.text(kind)) :: ("said", Cli.Json.text(sentence(refusal))) :: found)
    }
}
