package atif.conformance

import java.nio.file.{Files, Paths}
import zio.test.*

/** The cases embedded in the runner, and their extraction to a directory adapters can read. */
object BuiltinCasesSpec extends ZIOSpecDefault:

    def extract(dir: String): Either[String, Int] = BuiltinCases.extractNow(dir)

    def spec = suite("BuiltinCases")(
        test("embeds every file of cases/, with its hash"):
            val idx = BuiltinCases.index
            assertTrue(
                idx.contains("v1/generated/manifest.json"),
                idx.contains("v1/candidates/manifest.json"),
                idx.contains("v1/generated/filesystem/image-present/images/a.png"),
                idx == idx.sorted,
                BuildInfo.casesSha256.matches("[0-9a-f]{64}"),
                BuiltinCases.suite == s"built-in sha256:${BuildInfo.casesSha256}"
            )
        ,
        test("extracts the cases byte for byte, and repairs a changed or missing file"):
            val dir      = Files.createTempDirectory("atif-cases-").toString
            val first    = extract(dir)
            val again    = extract(dir)
            val manifest = Paths.get(dir, "v1/generated/manifest.json")
            val original = Files.readAllBytes(manifest)
            Files.write(manifest, "{}".getBytes("UTF-8"))
            Files.delete(Paths.get(dir, "v1/generated/filesystem/image-present/images/a.png"))
            val repaired = extract(dir)
            assertTrue(
                first == Right(BuiltinCases.index.size),
                again == Right(0),
                repaired == Right(2),
                java.util.Arrays.equals(Files.readAllBytes(manifest), original)
            )
        ,
        test("caches under XDG_CACHE_HOME, else the platform's cache directory"):
            def env(m: Map[String, String]): String => Option[String] = m.get
            assertTrue(
                BuiltinCases.cacheBase(env(Map("XDG_CACHE_HOME" -> "/x", "HOME" -> "/h")), mac = false) == Some("/x"),
                BuiltinCases.cacheBase(env(Map("XDG_CACHE_HOME" -> "rel", "HOME" -> "/h")), mac = false) == Some("/h/.cache"),
                BuiltinCases.cacheBase(env(Map("HOME" -> "/h")), mac = true) == Some("/h/Library/Caches"),
                BuiltinCases.cacheBase(env(Map.empty), mac = false) == None
            )
    )

end BuiltinCasesSpec
