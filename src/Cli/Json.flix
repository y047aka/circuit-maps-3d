/// What a word says under `--json`: one JSON document in place of the sentences, for
/// a reader that is a program — an agent reading a way id, a length or a distance off
/// the answer rather than out of the prose.
///
/// The document goes where the sentences would have gone, so the stream still says
/// what the run came to: stdout for an answer, the verdict included, and stderr for a
/// run that never got to one, as `{"error": ...}` with whatever the run knew by then.
/// The exit codes are the sentences' own. A wrong argument and `--help` are answered
/// before any word reads `--json`, so they stay sentences on their own streams.
///
/// Every document carries `said`, the sentences the run would have printed, so the
/// prose and the data are never two answers to one question.
///
/// A distance is written as the sentences round it — `metres(1, ...)` is the figure a
/// sentence prints at one decimal — never as the binary expansion of a `Float64`.
pub mod Cli.Json {

    use Util.Json.Json

    /// An object whose fields are named in the order given; JSON keeps no order, and
    /// this writer sorts the names.
    pub def object(fields: List[(String, Json)]): Json =
        Json.JObject(List.foldLeft((held, field) -> match field {
            case (name, value) => Map.insert(name, value, held)
        }, Map.empty(), fields))

    pub def text(said: String): Json = Json.JString(said)

    pub def flag(held: Bool): Json = Json.JBool(held)

    pub def list(each: a -> Json, items: List[a]): Json =
        Json.JArray(List.toVector(List.map(each, items)))

    pub def texts(said: List[String]): Json = list(text, said)

    pub def count(n: Int32): Json = Json.JNumber(Int32.toBigDecimal(n))

    /// An OpenStreetMap id: a way, a node, a relation.
    pub def id(n: Int64): Json = Json.JNumber(Int64.toBigDecimal(n))

    /// A figure at so many decimals, as `Util.Format.fixed` spells it.
    pub def metres(digits: Int32, figure: Float64): Json = number(Util.Format.fixed(digits, figure))

    /// A figure as it was meant, as `Util.Format.spelled` spells it.
    pub def spelled(figure: Float64): Json = number(Util.Format.spelled(figure))

    /// A degree as it was named: nothing rounded off a place.
    pub def degrees(figure: Float64): Json = number("${figure}")

    def number(spelled: String): Json =
        match BigDecimal.fromString(spelled) {
            case Some(n) => Json.JNumber(n)
            case None    => Json.JString(spelled)
        }

    pub def maybe(each: a -> Json, held: Option[a]): Json =
        match held {
            case None    => Json.JNull
            case Some(x) => each(x)
        }

    /// The document as printed: two spaces a level, one line per field.
    pub def printed(document: Json): String =
        Util.Json.toPrettyString(2, document)

    /// What a run that never got to an answer says under `--json`, on stderr: why,
    /// beside whatever else it had found.
    pub def failed(why: String, found: List[(String, Json)]): Cli.Args.Outcome =
        Cli.Args.Outcome.Unanswered(printed(object(("error", text(why)) :: found)) :: Nil)

    /// An answer under `--json`, on stdout: a verdict when `verdict` says it is one.
    pub def answered(verdict: Bool, document: Json): Cli.Args.Outcome =
        if (verdict)
            Cli.Args.Outcome.Verdict(printed(document) :: Nil)
        else
            Cli.Args.Outcome.Done(printed(document) :: Nil)
}
