/// Kept files that answer to no config — the counterpart to the CLI's
/// `Cli.Load.Unlisted`, which reports CSVs no calendar entry names. A circuit's
/// directory whose config is missing or misspelled keeps its answer out of every
/// fence quietly: the fence walks the configs, and a directory no config names is
/// walked past.
pub mod Regenerate.Unlisted {

    /// The names `found` that `claimed` answers to none of.
    pub def detect(claimed: List[String], found: List[String]): List[String] =
        found |> List.filter(name -> not List.memberOf(name, claimed))

    /// The geometry files the configured words publish, by name.
    pub def drawn(words: List[String]): List[String] =
        List.map(word -> "${word}${Geometry.extension()}", words)
}
