package atif.conformance

import java.io.InputStream
import java.nio.file.{Files, Path as JPath, Paths, StandardCopyOption}
import kyo.*

/** The cases embedded in the binary (build.sbt copies cases/ to the resources under atif-cases/, with an INDEX).
  *
  * Adapters read cases as files, so they are extracted to a directory named by their SHA-256, under the user's cache
  * directory. Every run compares each extracted file with the embedded one and rewrites any that differ or are
  * missing, so an edited or partly deleted cache cannot change a result. To run cases from elsewhere, use --cases.
  */
object BuiltinCases:

    val root = "/atif-cases"

    /** How reports name the built-in suite. */
    def suite: String = s"built-in sha256:${BuildInfo.casesSha256}"

    /** $XDG_CACHE_HOME, else ~/Library/Caches on macOS and ~/.cache elsewhere. */
    def cacheBase(env: String => Option[String], mac: Boolean): Option[String] =
        env("XDG_CACHE_HOME").filter(_.startsWith("/")).orElse {
            env("HOME").filter(_.nonEmpty).map(h => if mac then s"$h/Library/Caches" else s"$h/.cache")
        }

    def defaultDir: Option[String] =
        val mac = java.lang.System.getProperty("os.name", "").toLowerCase.contains("mac")
        cacheBase(k => Option(java.lang.System.getenv(k)), mac).map(b => s"$b/atif-tck/cases-${BuildInfo.casesSha256.take(16)}")

    private def resource(rel: String): Option[Array[Byte]] =
        val in: InputStream = getClass.getResourceAsStream(s"$root/$rel")
        if in == null then None
        else
            try Some(in.readAllBytes())
            finally in.close()

    /** The paths of the embedded files, relative to the cases directory. */
    def index: List[String] =
        resource("INDEX").toList.flatMap(b => new String(b, "UTF-8").linesIterator.filter(_.nonEmpty).toList)

    /** Writes the embedded cases to `dir`, leaving files that already match; returns how many it wrote. */
    def extractTo(dir: String)(using Frame): Int < (Sync & Abort[String]) =
        Sync.defer(extractNow(dir)).map {
            case Right(n)  => n
            case Left(msg) => Abort.fail(msg)
        }

    /** extractTo, outside Kyo. */
    def extractNow(dir: String): Either[String, Int] =
        val files = index
        if files.isEmpty then Left("this build has no built-in cases: use --cases DIR")
        else
            try
                val base    = Paths.get(dir)
                val written = files.count { rel =>
                    val bytes  = resource(rel).getOrElse(throw new IllegalStateException(s"built-in case file $rel is missing"))
                    val target = base.resolve(rel)
                    val same   = Files.isRegularFile(target) && java.util.Arrays.equals(Files.readAllBytes(target), bytes)
                    if !same then writeFile(target, bytes)
                    !same
                }
                Right(written)
            catch case e: Exception => Left(s"cannot extract the built-in cases to $dir: $e")
        end if
    end extractNow

    /** Writes via a temporary file and a rename, so a concurrent run never reads a half-written case. */
    private def writeFile(target: JPath, bytes: Array[Byte]): Unit =
        Files.createDirectories(target.getParent)
        val tmp = Files.createTempFile(target.getParent, ".extract-", ".tmp")
        try
            Files.write(tmp, bytes)
            Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        finally
            Files.deleteIfExists(tmp): Unit

    /** Extracts the built-in cases to the cache directory and returns it. */
    def extract(using Frame): String < (Sync & Abort[String]) =
        defaultDir match
            case Some(dir) => extractTo(dir).map(_ => dir)
            case None      => Abort.fail("cannot find a cache directory for the built-in cases (set HOME or XDG_CACHE_HOME), or use --cases DIR")

end BuiltinCases
