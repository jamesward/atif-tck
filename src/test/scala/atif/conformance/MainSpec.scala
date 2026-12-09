package atif.conformance

import zio.test.*

object MainSpec extends ZIOSpecDefault:

    def spec = suite("Main")(
        suite("parse")(
            test("runs the oracle alone without an adapter"):
                assertTrue(Main.parse(Nil, Config()) == Right(Config()))
            ,
            test("requires an adapter with --no-oracle"):
                assertTrue(Main.parse(List("--no-oracle"), Config()).left.exists(_.contains("--no-oracle")))
            ,
            test("reads every option"):
                val args = List(
                    "--cases", "cs", "--adapter", "lean=bin/lean --x=1", "--adapter", "harbor=run.sh",
                    "--emulate", "harbor:lean", "--report", "r.json", "--filter", "rfc/", "--verbose", "--no-oracle"
                )
                val expected = Config(
                    cases = Some("cs"),
                    adapters = List(AdapterSpec("lean", Launch.Process("bin/lean --x=1")), AdapterSpec("harbor", Launch.Process("run.sh"))),
                    emulate = List("harbor" -> "lean"),
                    report = Some("r.json"),
                    filter = Some("rfc/"),
                    verbose = true,
                    oracle = false
                )
                assertTrue(Main.parse(args, Config()) == Right(expected))
            ,
            test("rejects an adapter without a command"):
                assertTrue(Main.parse(List("--adapter", "lean="), Config()).left.exists(_.contains("NAME=COMMAND")))
            ,
            test("rejects an unknown argument"):
                assertTrue(Main.parse(List("--nope"), Config()).left.exists(_.contains("unknown argument '--nope'")))
        ),
        test("render lists failures, candidates and disagreements"):
            val fail = CaseRun("harbor", Outcome.Fail, Some(true), Nil, Nil, Nil, Some("expected invalid, got valid"))
            val cand = CaseRun("lean", Outcome.Unverified, Some(false), List("STEP-001"), Nil, Nil, None)
            val report = Report(
                "cases",
                "dev",
                Nil,
                List(AdapterSummary("harbor", 0, 1, 0, 0, 0)),
                List("x: harbor=valid lean@harbor=invalid"),
                List(
                    CaseReport("bad", CaseStatus.Verified, Some(false), Map.empty, List(fail), Agreement.NotApplicable),
                    CaseReport("open", CaseStatus.Candidate, None, Map.empty, List(cand), Agreement.NotApplicable)
                )
            )
            val out = Main.render(report, verbose = false)
            assertTrue(
                out.contains("bad: expected invalid, got valid"),
                out.contains("open: n/a  lean=invalid [STEP-001]"),
                out.contains("x: harbor=valid lean@harbor=invalid"),
                !out.contains("All cases:")
            )
    )

end MainSpec
