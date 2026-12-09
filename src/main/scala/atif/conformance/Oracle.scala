package atif.conformance

import scala.scalanative.libc.stdlib
import scala.scalanative.unsafe.*

/** The Lean oracle, linked into the runner (`lean/Atif/Adapter.lean`, through
  * `resources/scala-native/atif_oracle.c`).
  */
@extern
object OracleNative:
    def atif_oracle_call(args: CString, line: CString): CString = extern

object Oracle:

    /** Answers one adapter-protocol request line, as `atif-lean ARGS...` would on stdin/stdout. None if the oracle could
      * not start or threw. The oracle reports the runner's version (`--tck-version`): it ships in it.
      */
    def call(args: List[String], line: String): Option[String] =
        Zone.acquire { implicit z =>
            val r = OracleNative.atif_oracle_call(toCString(("--tck-version" :: BuildInfo.version :: args).mkString("\n")), toCString(line))
            if r == null then None
            else
                try Some(fromCString(r))
                finally stdlib.free(r)
        }

end Oracle
