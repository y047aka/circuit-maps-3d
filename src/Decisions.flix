/// A circuit's judgements, `circuits/<word>/decisions.json`, read and refused here.
///
/// A config holds figures; a figure that is a reading rather than a fact rests on a
/// judgement, and the judgement is kept beside it: what was judged, what it rests on,
/// what it was checked against, the residuals of that check and how near it leaves the
/// figure, and whether the check stands apart from OpenStreetMap. A question not yet
/// settled is kept `open` with what would settle it, so the next session starts from
/// the evidence rather than from nothing.
///
/// The fence reads every circuit's decisions before it walks them (`Regenerate`): a file
/// that does not read, a key it does not know, an id given twice, an open question with
/// nothing that would settle it, and a config figure no decision is about each fail the
/// run. What a judgement says is a person's to read; that one is there is this module's.
pub mod Decisions {

    use Circuit.Circuit
    use Util.Json.Json

    /// Whether a judgement is taken, or kept open until its evidence comes.
    pub enum Status with Eq, ToString {
        case Settled
        case Open
    }

    pub type alias Decision = {
        id             = String,
        about          = String,
        status         = Status,
        judgement      = String,
        restsOn        = List[String],
        checkedAgainst = List[String],
        residuals      = List[Float64],
        goodTo         = Option[Float64],
        independent    = Option[Bool],
        wouldSettleIt  = Option[String]
    }

    /// The names a decision may give, and no others.
    pub def keys(): List[String] =
        "id" :: "about" :: "status" :: "judgement" :: "rests_on" :: "checked_against" ::
        "residuals_m" :: "good_to_m" :: "independent_of_openstreetmap" :: "would_settle_it" :: Nil

    /// What a decision may be about: a key of the config, or the spec it was read with.
    pub def abouts(): List[String] =
        Circuit.configKeys() ::: ("spec" :: Nil)

    /// The config keys a circuit's decisions must answer for: every figure that is a
    /// reading of the ground rather than its tags. A relation's `timed_from` is a
    /// reading whether it names a member or, naming none, says why none is the line.
    pub def wanted(circuit: Circuit): List[String] =
        let filled = (key, held) -> if (held) key :: Nil else Nil;
        filled("box", Option.nonEmpty(circuit#box)) :::
        filled("pit", Option.nonEmpty(circuit#pit)) :::
        filled("bypassed", Option.nonEmpty(circuit#bypassed)) :::
        filled("decks", Option.nonEmpty(circuit#decks)) :::
        filled("timed_from", Option.nonEmpty(circuit#relation)) :::
        filled("timing_line", Option.nonEmpty(circuit#timingLine))

    /// A circuit's decisions as its directory keeps them, refused unless they answer for
    /// every figure `wanted` names.
    pub def judged(circuit: Circuit): Result[String, List[Decision]] \ Store.Reading =
        let path = Circuit.decisionsOfWord(circuit#word);
        forM(
            text      <- Cli.Errors.readFile(path) |> Result.mapErr(problem -> "${problem}");
            decisions <- decisionsOf(text) |> Result.mapErr(problem -> "${path}: ${problem}");
            _         <- answered(circuit, decisions) |> Result.mapErr(problem -> "${path}: ${problem}")
        ) yield decisions

    /// The open questions among a circuit's decisions, each as one line naming it and
    /// what would settle it.
    pub def openLines(word: String, decisions: List[Decision]): List[String] =
        decisions
            |> List.filter(decision -> decision#status == Status.Open)
            |> List.map(decision -> "${word}: open: ${decision#id} (${decision#about}) — ${Option.getWithDefault("", decision#wouldSettleIt)}")

    /// Refused unless some decision is about every figure the circuit's config holds
    /// that is a reading.
    pub def answered(circuit: Circuit, decisions: List[Decision]): Result[String, Unit] =
        let about = decisions |> List.map(decision -> decision#about);
        match wanted(circuit) |> List.filter(key -> not List.memberOf(key, about)) {
            case Nil     => Ok(())
            case missing => Err("no decision is about ${String.intercalate(", ", missing)}, which the config holds: say what each rests on")
        }

    // ---------------------------------------------------------------- the file, read

    /// A `decisions.json`, read: an object holding `decisions` and nothing else, a list of
    /// decisions whose ids are each given once.
    pub def decisionsOf(text: String): Result[String, List[Decision]] =
        match Util.Json.parse(text) {
            case Err(problem) => Err("the decisions are no JSON: ${problem}")
            case Ok(Json.JObject(fields)) =>
                match (Map.keysOf(fields) |> Set.toList, Map.get("decisions", fields)) {
                    case ("decisions" :: Nil, Some(Json.JArray(items))) =>
                        items |> Vector.toList |> Result.traverse(decisionOf) |> Result.flatMap(once)
                    case _ => Err("the decisions are not an object holding a list under decisions and nothing else")
                }
            case Ok(_) => Err("the decisions are no JSON object")
        }

    def once(decisions: List[Decision]): Result[String, List[Decision]] =
        let ids = decisions |> List.map(decision -> decision#id);
        match ids |> List.filter(id -> List.count(seen -> seen == id, ids) > 1) |> List.distinct {
            case Nil  => Ok(decisions)
            case twice => Err("the decisions give ${String.intercalate(", ", twice)} more than once")
        }

    def decisionOf(json: Json): Result[String, Decision] =
        match json {
            case Json.JObject(fields) =>
                match Map.keysOf(fields) |> Set.toList |> List.filter(key -> not List.memberOf(key, keys())) {
                    case Nil    => fromFields(fields)
                    case strays => Err("a decision names ${String.intercalate(", ", strays)}, which it does not take (a decision names ${String.intercalate(", ", keys())})")
                }
            case _ => Err("a decision is not an object")
        }

    def fromFields(fields: Map[String, Json]): Result[String, Decision] =
        forM(
            id        <- textAt("id", fields) |> Result.flatMap(Option.toOk("a decision gives no id"));
            _         <- if (isId(id)) Ok(()) else Err("a decision's id '${id}' is not lower-case words joined by hyphens");
            refused   =  problem -> "${id}: ${problem}";
            about     <- textAt("about", fields) |> Result.flatMap(Option.toOk("gives nothing it is about")) |> Result.mapErr(refused);
            _         <- (if (List.memberOf(about, abouts())) Ok(()) else Err("is about ${about}, which is no key of the config nor the spec")) |> Result.mapErr(refused);
            status    <- textAt("status", fields) |> Result.flatMap(statusOf) |> Result.mapErr(refused);
            judgement <- textAt("judgement", fields) |> Result.flatMap(said -> said |> Option.filter(text -> not String.isEmpty(text)) |> Option.toOk("gives no judgement")) |> Result.mapErr(refused);
            restsOn   <- textsAt("rests_on", fields) |> Result.mapErr(refused);
            _         <- (if (List.isEmpty(restsOn)) Err("rests on nothing: name what the judgement was read from") else Ok(())) |> Result.mapErr(refused);
            checked   <- textsAt("checked_against", fields) |> Result.mapErr(refused);
            residuals <- numbersAt("residuals_m", fields) |> Result.mapErr(refused);
            goodTo    <- numberAt("good_to_m", fields) |> Result.mapErr(refused);
            apart     <- flagAt("independent_of_openstreetmap", fields) |> Result.mapErr(refused);
            settle    <- textAt("would_settle_it", fields) |> Result.mapErr(refused);
            _         <- settledAsSaid(status, settle) |> Result.mapErr(refused)
        ) yield {
            id = id, about = about, status = status, judgement = judgement, restsOn = restsOn,
            checkedAgainst = checked, residuals = residuals, goodTo = goodTo,
            independent = apart, wouldSettleIt = settle
        }

    /// An open question names what would settle it, and a settled one names nothing
    /// still to come.
    def settledAsSaid(status: Status, settle: Option[String]): Result[String, Unit] =
        match (status, settle) {
            case (Status.Open, None)    => Err("is open and says nothing would settle it")
            case (Status.Settled, Some(_)) => Err("is settled and still says what would settle it")
            case _                      => Ok(())
        }

    def statusOf(said: Option[String]): Result[String, Status] =
        match said {
            case Some("settled") => Ok(Status.Settled)
            case Some("open")    => Ok(Status.Open)
            case Some(other)     => Err("has status ${other}, where a decision is settled or open")
            case None            => Err("gives no status")
        }

    /// An id is lower-case letters and digits, in words joined by single hyphens.
    pub def isId(id: String): Bool =
        let words = String.split({regex = "-"}, id);
        not String.isEmpty(id) and List.forAll(word -> not String.isEmpty(word) and String.forAll(c -> (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9'), word), words)

    def textAt(key: String, fields: Map[String, Json]): Result[String, Option[String]] =
        match Map.get(key, fields) {
            case None                     => Ok(None)
            case Some(Json.JString(said)) => Ok(Some(said))
            case Some(_)                  => Err("its ${key} is not text")
        }

    def textsAt(key: String, fields: Map[String, Json]): Result[String, List[String]] =
        match Map.get(key, fields) {
            case None => Ok(Nil)
            case Some(Json.JArray(items)) =>
                items |> Vector.toList |> Result.traverse(item -> match item {
                    case Json.JString(said) => Ok(said)
                    case _                  => Err("its ${key} holds something not text")
                })
            case Some(_) => Err("its ${key} is not a list of text")
        }

    def numberOf(key: String, json: Json): Result[String, Float64] =
        match json {
            case Json.JNumber(spelled) =>
                Float64.fromString(BigDecimal.toPlainString(spelled)) |> Option.toOk("its ${key} is a number no double reads")
            case _ => Err("its ${key} is not a number")
        }

    def numberAt(key: String, fields: Map[String, Json]): Result[String, Option[Float64]] =
        match Map.get(key, fields) {
            case None       => Ok(None)
            case Some(json) => numberOf(key, json) |> Result.map(Some)
        }

    def numbersAt(key: String, fields: Map[String, Json]): Result[String, List[Float64]] =
        match Map.get(key, fields) {
            case None                     => Ok(Nil)
            case Some(Json.JArray(items)) => items |> Vector.toList |> Result.traverse(numberOf(key))
            case Some(_)                  => Err("its ${key} is not a list of numbers")
        }

    def flagAt(key: String, fields: Map[String, Json]): Result[String, Option[Bool]] =
        match Map.get(key, fields) {
            case None                  => Ok(None)
            case Some(Json.JBool(yes)) => Ok(Some(yes))
            case Some(_)               => Err("its ${key} is not true or false")
        }

}
