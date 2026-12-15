package atif.conformance

import zio.test.*
import Fixtures.*

object RunnerSpec extends ZIOSpecDefault:

    def spec = suite("Runner")(
        suite("skipReason")(
            test("runs a core case on a core adapter"):
                assertTrue(Runner.skipReason(loaded(kase()), caps()).isEmpty)
            ,
            test("skips a document version the adapter does not claim"):
                val skip = Runner.skipReason(loaded(kase(version = Some("1.6"))), caps())
                assertTrue(skip == Some(Outcome.SkipVersion -> "adapter does not claim ATIF-v1.6"))
            ,
            test("runs a document without a known version everywhere"):
                assertTrue(Runner.skipReason(loaded(kase(version = None)), caps()).isEmpty)
            ,
            test("skips a profile the adapter does not claim"):
                val skip = Runner.skipReason(loaded(kase(profiles = List("core", "multimodal"))), caps())
                assertTrue(skip.map(_._1).contains(Outcome.SkipProfile))
            ,
            test("skips an expectation that assumes another interpretation"):
                val c    = kase(assumes = Map("AMB-001" -> "strict"))
                val skip = Runner.skipReason(loaded(c), caps(interpretations = Map("AMB-001" -> "lenient")))
                assertTrue(skip.map(_._1).contains(Outcome.SkipInterpretation))
            ,
            test("skips when the adapter declares nothing for an assumed question"):
                val skip = Runner.skipReason(loaded(kase(assumes = Map("AMB-001" -> "strict"))), caps())
                assertTrue(skip.exists(_._2.contains("nothing for AMB-001")))
            ,
            test("accepts any listed alternative"):
                val c = kase(assumes = Map("AMB-001" -> "strict|lenient"))
                assertTrue(Runner.skipReason(loaded(c), caps(interpretations = Map("AMB-001" -> "lenient"))).isEmpty)
            ,
            test("runs candidates whatever their assumptions"):
                val c = kase(expect = None, assumes = Map("AMB-001" -> "strict"))
                assertTrue(Runner.skipReason(loaded(c), caps()).isEmpty)
        ),
        test("finds case ids used twice"):
            val cs = List(loaded(kase()), loaded(kase()), loaded(kase().copy(id = "other")))
            assertTrue(Runner.duplicateIds(cs) == List(kase().id))
        ,
        suite("judge")(
            test("a case without an expectation is unverified"):
                assertTrue(Runner.judge(kase(expect = None), caps(), result(true), Nil)._1 == Outcome.Unverified)
            ,
            test("a different verdict fails"):
                val (outcome, why) = Runner.judge(kase(), caps(), result(false), Nil)
                assertTrue(outcome == Outcome.Fail, why.exists(_.contains("expected valid, got invalid")))
            ,
            test("a rejection must report the expected rules when the adapter reports rule ids"):
                val c              = kase(expect = Some(Expect(valid = false, violations = List("ATIF-STEP-001"))))
                val (outcome, why) = Runner.judge(c, caps(), result(false, List("ATIF-ROOT-001")), List("ATIF-ROOT-001"))
                assertTrue(outcome == Outcome.Fail, why.exists(_.contains("ATIF-STEP-001")))
            ,
            test("a rejection with the expected rules passes"):
                val c = kase(expect = Some(Expect(valid = false, violations = List("ATIF-STEP-001"))))
                assertTrue(Runner.judge(c, caps(), result(false, List("ATIF-STEP-001")), List("ATIF-STEP-001"))._1 == Outcome.Pass)
            ,
            test("a v1 rule is not checked on an adapter that claims only v2"):
                val c = kase(version = None, expect = Some(Expect(valid = false, violations = List("ATIF-ROOT-001"))))
                val v2 = caps().copy(spec_versions = List("2.0"))
                assertTrue(Runner.judge(c, v2, result(false, List("v1-invalid-schema-version")), List("v1-invalid-schema-version"))._1 == Outcome.Pass)
            ,
            test("a v2 rule is checked on an adapter that claims v2"):
                val c = kase(expect = Some(Expect(valid = false, violations = List("non-contiguous-step-id"))))
                val v2 = caps().copy(spec_versions = List("2.0"))
                assertTrue(Runner.judge(c, v2, result(false, List("schema-violation")), List("schema-violation"))._1 == Outcome.Fail)
            ,
            test("rule ids are not checked for an adapter that does not report them"):
                val c = kase(expect = Some(Expect(valid = false, violations = List("ATIF-STEP-001"))))
                assertTrue(Runner.judge(c, caps(reportsRuleIds = false), result(false), Nil)._1 == Outcome.Pass)
        ),
        suite("emulationSpec runs the oracle leniently under the subject's interpretations, in a stable order")(
            test("as a process"):
                val spec = Runner.emulationSpec(
                    AdapterSpec("lean", Launch.Process("atif-lean")),
                    "harbor",
                    caps(interpretations = Map("AMB-002" -> "b", "AMB-001" -> "a"))
                )
                assertTrue(
                    spec == AdapterSpec("lean@harbor", Launch.Process("atif-lean --lenient --interp AMB-001=a --interp AMB-002=b"))
                )
            ,
            test("linked"):
                val spec = Runner.emulationSpec(AdapterSpec.oracle, "harbor", caps(interpretations = Map("AMB-001" -> "a")))
                assertTrue(spec == AdapterSpec("lean@harbor", Launch.Oracle(List("--lenient", "--interp", "AMB-001=a"))))
        ),
        suite("withOracle")(
            test("adds the linked oracle and emulates every other adapter against it"):
                val go  = AdapterSpec("go", Launch.Process("go.sh"))
                val cfg = Runner.withOracle(Config(adapters = List(go)))
                assertTrue(cfg.adapters == List(AdapterSpec.oracle, go), cfg.emulate == List("go" -> "lean"))
            ,
            test("runs only the oracle when no adapter is given"):
                val cfg = Runner.withOracle(Config())
                assertTrue(cfg.adapters == List(AdapterSpec.oracle), cfg.emulate.isEmpty)
            ,
            test("keeps an adapter named lean and explicit emulations"):
                val lean = AdapterSpec("lean", Launch.Process("atif-lean"))
                val go   = AdapterSpec("go", Launch.Process("go.sh"))
                val cfg  = Runner.withOracle(Config(adapters = List(lean, go), emulate = List("go" -> "lean")))
                assertTrue(cfg.adapters == List(lean, go), cfg.emulate == List("go" -> "lean"))
            ,
            test("changes nothing with --no-oracle"):
                val cfg = Config(adapters = List(AdapterSpec("go", Launch.Process("go.sh"))), oracle = false)
                assertTrue(Runner.withOracle(cfg) == cfg)
        ),
        suite("Agreement.of")(
            test("needs two verdicts"):
                assertTrue(Agreement.of(List(Some(true), None)) == Agreement.NotApplicable)
            ,
            test("agree"):
                assertTrue(Agreement.of(List(Some(false), Some(false))) == Agreement.Agree)
            ,
            test("disagree"):
                assertTrue(Agreement.of(List(Some(true), Some(false), None)) == Agreement.Disagree)
        )
    )

end RunnerSpec
