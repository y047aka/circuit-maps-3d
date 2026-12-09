/// Where a geometry may be published. The `Publishing` handler writes nowhere else, so a
/// write typed as publishing that names another path — a kept answer, a file beside the
/// repository — is refused before the disk is asked, rather than landing where no
/// consumer reads it and no fence compares it.
///
/// What the handlers do to the disk is not tested here: that is the fence's, which
/// reads the real files.
pub mod TestStore {

    /// A circuit's own geometry, as its config is read, is a path a geometry may be
    /// published at.
    @Test
    def testEveryCircuitsGeometryIsPublishable(): Unit \ Assert =
        foreach (word <- "cota" :: "le_mans" :: "sao_paulo" :: Nil)
            foreach (circuit <- Option.toList(Fixture.circuit(word)) ++ (Circuit.configOf(word, "{\"survey\": \"x\", \"relation\": 1, \"timed_from\": \"f\"}") |> Result.toList))
                Assert.assertEq(expected = Ok(()), Store.publishable(circuit#file))

    /// A kept input, a path outside the published directory, one climbing out of it and
    /// one into a directory below it are all refused.
    @Test
    def testAPathOutsideThePublishedDirectoryIsRefused(): Unit \ Assert = {
        let refused = path -> Result.isErr(Store.publishable(path));
        Assert.assertTrue(refused("circuits/suzuka/overpass.json"));
        Assert.assertTrue(refused("suzuka.geojson"));
        Assert.assertTrue(refused("/tmp/geometry/suzuka.geojson"));
        Assert.assertTrue(refused("geometry/../circuits/suzuka/overpass.json"));
        Assert.assertTrue(refused("geometry/old/suzuka.geojson"));
        Assert.assertTrue(refused("geometry/"));
        Assert.assertTrue(refused("geometry/.."))
    }

}
