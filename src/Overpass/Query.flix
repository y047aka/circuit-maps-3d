/// The questions this project asks OpenStreetMap, spelled once each.
///
/// Five are asked, two of a relation and three of a box, and each is the shortest answer
/// its reader can work with:
///
///   * `survey` is the one a geometry is drawn from: the relation, then the ways that
///     hold its line with their tags, then the nodes those ways name.
///   * `box` is the same answer asked of ground that holds no relation: every way in
///     the extent tagged as a raceway, with its tags, and the nodes those ways name.
///   * `candidates` is the one asked before a circuit has a config: every relation a box
///     holds that is tagged as a circuit, a motor-sport route or a raceway, with its tags
///     and nothing else. Which of them is the circuit is the next question's answer.
///   * `ways` is the one that decides it: the relation whole and its ways with their
///     geometry, which is the only answer a role's length can be measured out of.
///   * `surroundings` is the one a circuit's surroundings are drawn from: every road,
///     building, car park and stretch of water a box round the lap holds, each way with
///     its tags and its line inline, since nothing is chained out of them.
///
/// Both questions that walk a relation recurse through `way(r)` — the difference between
/// drawing a lap and lengthening one is that only the survey then asks the nodes
/// themselves, which is a chain's work and not a measurement's.
///
/// An extent is `south,west,north,east`, which is what Overpass takes and what the probe
/// echoes back so that a reader can tell what was asked of the ground.
pub mod Overpass.Query {

    /// The question one circuit's survey is answered with. `out body` is the one spelling
    /// that carries a way's node refs and a node's degrees at once, which is what
    /// `Survey` chains a lap out of; `out skel` is enough of a node to chain from.
    pub def survey(relation: Int64): String =
        "[out:json][timeout:120];relation(${relation});out body;way(r);out body;node(w);out skel;"

    /// The question one box-surveyed circuit is answered with: the raceway ways the
    /// ground holds, with their tags — the chain's permission to turn a way is in them —
    /// and the nodes they name, which is the same answer shape a relation's survey
    /// returns and the same one `Survey` chains from.
    pub def box(extent: String): String =
        "[out:json][timeout:120];way[\"highway\"=\"raceway\"](${extent});out body;node(w);out skel;"

    /// Every relation a box holds that could be a circuit, tags only. A road tagged as a
    /// route catches the box too, so the tags are what the reader picks from.
    pub def candidates(extent: String): String =
        let selectors =
            "relation[\"type\"=\"circuit\"](${extent});" ::
            "relation[\"sport\"~\"^motor\"](${extent});" ::
            "relation[\"motorsport\"](${extent});" ::
            "relation[\"route\"~\"^(raceway|motorsport|racing)$\"](${extent});" ::
            "relation[\"highway\"=\"raceway\"](${extent});" :: Nil;
        "[out:json][timeout:90];(${String.intercalate("", selectors)});out tags;"

    /// The relation whole and its ways with their geometry. It stops at the geometry the
    /// runner hands inline — nodes are the survey's question, the one that chains a lap.
    pub def ways(relation: Int64): String =
        "[out:json][timeout:90];relation(${relation});out body;way(r);out geom;"

    /// The ground round a circuit: the ways the surroundings are drawn from, with their
    /// tags — which kind a way is drawn as is read out of them — and their lines inline,
    /// which is all a drawing needs of a way that is never chained. The roads are asked
    /// whole and thinned by `Surroundings.Lay`, so the question stays the one the answer
    /// can be checked against, and a road class added there needs no new question.
    pub def surroundings(extent: String): String =
        let selectors =
            "way[\"highway\"](${extent});" ::
            "way[\"building\"](${extent});" ::
            "way[\"amenity\"=\"parking\"](${extent});" ::
            "way[\"natural\"=\"water\"](${extent});" :: Nil;
        "[out:json][timeout:90];(${String.intercalate("", selectors)});out geom;"
}
