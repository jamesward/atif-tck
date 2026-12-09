package atif.conformance

import zio.test.*

/** The Lean oracle linked into the runner answers the adapter protocol in-process. */
object OracleSpec extends ZIOSpecDefault:

    def spec = suite("Oracle")(
        test("answers capabilities"):
            val out = Oracle.call(Nil, """{"id":7,"op":"capabilities"}""")
            assertTrue(
                out.exists(_.startsWith("""{"id":7,"ok":true,""")),
                out.exists(_.contains(""""name":"atif-lean"""")),
                out.exists(_.contains(s""""version":"${BuildInfo.version}"""")),
                out.exists(_.contains(""""AMB-010":"accept""""))
            )
        ,
        test("takes atif-lean's arguments"):
            val out = Oracle.call(List("--interp", "AMB-010=reject"), """{"id":1,"op":"capabilities"}""")
            assertTrue(out.exists(_.contains(""""AMB-010":"reject"""")))
        ,
        test("reports a bad argument as an error response"):
            val out = Oracle.call(List("--interp", "AMB-010=maybe"), """{"id":1,"op":"capabilities"}""")
            assertTrue(out.exists(_.contains(""""ok":false""")))
        ,
        test("reports an unreadable file as an error response"):
            val out = Oracle.call(Nil, """{"id":2,"op":"validate","path":"/nonexistent/trajectory.json"}""")
            assertTrue(out.exists(_.startsWith("""{"error":""")) || out.exists(_.contains(""""ok":false""")))
    )

end OracleSpec
