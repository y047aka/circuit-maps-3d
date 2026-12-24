/// Filesystem checks for the atomic checkpoint writer. The hard-link check
/// distinguishes an atomic rename from an ordinary overwrite: an ordinary write
/// through the alias would also change the original file.
pub mod TestFiles {

    import java.io.{File => JFile}
    import java.nio.file.{Files => JFiles}
    import java.nio.file.{Paths => JPaths}

    @Test
    def testAtomicWriteReplacesOnlyTheNamedLink(): Unit \ {Assert, IO} =
        let dir = JFiles.createTempDirectory("circuit-maps-files");
        let real = "${dir.toString()}/real.txt";
        let link = "${dir.toString()}/alias.txt";
        let initial = Util.Files.write(real, "old");
        discard JFiles.createLink(JPaths.get(link), JPaths.get(real));
        let atomic = Util.Files.writeAtomic(link, "new");
        let realRead = Util.Files.read(real);
        let aliasRead = Util.Files.read(link);
        let entries = Util.Files.list(dir.toString()) |> Result.map(List.sort);
        discard (new JFile(real)).delete();
        discard (new JFile(link)).delete();
        discard (new JFile(dir.toString())).delete();
        Assert.assertEq(expected = Ok(()), initial);
        Assert.assertEq(expected = Ok(()), atomic);
        Assert.assertEq(expected = Ok("old"), realRead);
        Assert.assertEq(expected = Ok("new"), aliasRead);
        Assert.assertEq(expected = Ok("alias.txt" :: "real.txt" :: Nil), entries)
}
