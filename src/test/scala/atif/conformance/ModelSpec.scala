package atif.conformance

import kyo.{Json, Result}
import zio.test.*

object ModelSpec extends ZIOSpecDefault:

    def spec = suite("Model")(
        test("a manifest case gets the documented defaults"):
            val decoded = Json.decode[Case]("""{"id":"a","input":"a.json","status":"candidate"}""")
            val expected = Case(id = "a", input = "a.json", status = CaseStatus.Candidate, version = None, expect = None, adjudication = None, notes = None)
            assertTrue(decoded == Result.Success(expected), expected.profiles == List("core"))
        ,
        test("every case status round-trips"):
            val all = CaseStatus.values.toList
            assertTrue(all.map(s => Json.decode[CaseStatus](Json.encode(s))) == all.map(Result.Success(_)))
        ,
        test("an unknown case status does not decode"):
            assertTrue(!Json.decode[CaseStatus](""""final"""").isSuccess)
        ,
        // Pins the report's wire format: outcomes, statuses and agreement are plain strings.
        test("report wire format"):
            val run    = CaseRun("lean", Outcome.SkipProfile, None, Nil, Nil, Nil, None)
            val report = CaseReport("a", CaseStatus.Proposed, None, Map.empty, List(run), Agreement.NotApplicable)
            val json   = Json.encode(report)
            assertTrue(
                json.contains(""""outcome":"SkipProfile""""),
                json.contains(""""status":"proposed""""),
                json.contains(""""agreement":"n/a""""),
                Json.decode[CaseReport](json) == Result.Success(report)
            )
    )

end ModelSpec
