package atif.conformance

import kyo.*

final case class Config(
    cases: String = "cases",
    adapters: List[AdapterSpec] = Nil,
    /** (subject, oracle): also run `oracle` under `subject`'s declared interpretations. */
    emulate: List[(String, String)] = Nil,
    report: Option[String] = None,
    filter: Option[String] = None,
    verbose: Boolean = false
)

object Runner:

    def cwd: String = java.lang.System.getProperty("user.dir")

    def absolute(base: String, p: String): String =
        if p.startsWith("/") then p else s"$base/$p"

    def dirOf(p: String): String =
        val i = p.lastIndexOf('/')
        if i <= 0 then "." else p.substring(0, i)

    // ---- Loading cases ----

    def loadCases(casesDir: String)(using Frame): Chunk[LoadedCase] < (Async & Abort[String]) =
        val root = Path(absolute(cwd, casesDir))
        val program: Chunk[LoadedCase] < (PathRead & Scope & Sync & Abort[String]) =
            root.walk.filter(p => p.name.contains("manifest.json")).run.map { manifests =>
                Kyo.foreach(Chunk.from(manifests.toSeq.sortBy(_.toString))) { m =>
                    m.read.map { text =>
                        Json.decode[Manifest](text) match
                            case Result.Success(man) =>
                                val dir = dirOf(m.toString)
                                Chunk.from(man.cases.map(c => LoadedCase(c, m.toString, absolute(dir, c.input))))
                            case other => Abort.fail(s"cannot decode $m: $other")
                    }
                }.map(_.flatten)
            }
        Abort.run[FileSystemException](Scope.run(Path.runReadOnly(program))).map {
            case Result.Success(cs) => cs
            case Result.Failure(e)  => Abort.fail(s"cannot read cases: $e")
            case Result.Panic(t)    => Abort.fail(s"cannot read cases: $t")
        }

    // ---- Applicability ----

    def skipReason(lc: LoadedCase, caps: Capabilities): Option[(Outcome, String)] =
        val profiles = lc.c.profiles.getOrElse(List("core"))
        profiles.find(p => !caps.profiles.contains(p)) match
            case Some(p) => Some(Outcome.SkipProfile -> s"adapter does not claim profile '$p'")
            case None =>
                if lc.c.expect.isEmpty then None // candidates run everywhere: we want every verdict
                else
                    lc.c.assumes.getOrElse(Map.empty).collectFirst {
                        case (k, v) if !caps.interpretations.get(k).exists(v.split('|').contains) =>
                            Outcome.SkipInterpretation ->
                                s"case assumes $k=$v, adapter declares ${caps.interpretations.getOrElse(k, "nothing")}"
                    }
        end match
    end skipReason

    // ---- Running ----

    def runAdapter(spec: AdapterSpec, caps: Capabilities, cases: Chunk[LoadedCase])(using
        Frame
    ): Chunk[(String, CaseRun)] < (Async & Abort[String]) =
        val indexed  = cases.zipWithIndex
        val runnable = indexed.filter((lc, _) => skipReason(lc, caps).isEmpty)
        val requests = runnable.map((lc, i) => Request(i + 1, "validate", Some(lc.inputPath), lc.c.options))
        Adapter.call(spec, requests).map { byId =>
            indexed.map { (lc, i) =>
                val run = skipReason(lc, caps) match
                    case Some((outcome, why)) =>
                        CaseRun(spec.name, outcome.toString, None, Nil, Nil, Nil, Some(why))
                    case None =>
                        byId.get(i + 1).toRight("no response").flatMap(Adapter.decodeValidate) match
                            case Left(err) =>
                                CaseRun(spec.name, Outcome.AdapterError.toString, None, Nil, Nil, Nil, Some(err))
                            case Right(r) =>
                                val rules = r.violations.flatMap(_.rule).distinct
                                val (outcome, why) = judge(lc.c, caps, r, rules)
                                CaseRun(
                                    spec.name,
                                    outcome.toString,
                                    Some(r.valid),
                                    rules,
                                    r.warnings.flatMap(_.rule).distinct,
                                    r.violations.map(v => v.pointer.fold(v.message)(p => s"$p: ${v.message}")),
                                    why
                                )
                lc.c.id -> run
            }
        }
    end runAdapter

    def judge(c: Case, caps: Capabilities, r: ValidateResult, rules: List[String]): (Outcome, Option[String]) =
        c.expect match
            case None => (Outcome.Unverified, None)
            case Some(e) if e.valid != r.valid =>
                (Outcome.Fail, Some(s"expected ${if e.valid then "valid" else "invalid"}, got ${if r.valid then "valid" else "invalid"}"))
            case Some(e) if !e.valid && caps.reports_rule_ids =>
                val missing = e.violations.getOrElse(Nil).filterNot(rules.contains)
                if missing.isEmpty then (Outcome.Pass, None)
                else (Outcome.Fail, Some(s"rejected, but did not report ${missing.mkString(", ")} (reported ${rules.mkString(", ")})"))
            case Some(_) => (Outcome.Pass, None)

    def emulationSpec(oracle: AdapterSpec, subject: String, subjectCaps: Capabilities): AdapterSpec =
        val interp = subjectCaps.interpretations.toList.sorted.map((k, v) => s"--interp $k=$v").mkString(" ")
        AdapterSpec(s"${oracle.name}@$subject", s"${oracle.command} --lenient $interp")

    def run(cfg: Config)(using Frame): Report < (Async & Abort[String]) =
        for
            all <- loadCases(cfg.cases)
            cases = cfg.filter.fold(all)(f => all.filter(_.c.id.contains(f)))
            base <- Kyo.foreach(Chunk.from(cfg.adapters))(a => Adapter.capabilities(a).map(a -> _))
            emulated <- Kyo.foreach(Chunk.from(cfg.emulate)) { (subject, oracle) =>
                val subj = base.find(_._1.name == subject).map(_._2)
                val orc  = base.find(_._1.name == oracle).map(_._1)
                (subj, orc) match
                    case (Some(sc), Some(o)) =>
                        val spec = emulationSpec(o, subject, sc)
                        Adapter.capabilities(spec).map(spec -> _)
                    case _ => Abort.fail(s"--emulate $subject:$oracle: both adapters must be given with --adapter")
            }
            adapters = base ++ emulated
            runs <- Kyo.foreach(adapters)((spec, caps) => runAdapter(spec, caps, cases))
        yield
            val byCase = runs.flatten.groupBy(_._1).view.mapValues(_.map(_._2).toList).toMap
            val reports = cases.toList.map { lc =>
                val rs     = byCase.getOrElse(lc.c.id, Nil)
                val vs     = rs.flatMap(_.valid).distinct
                val agreed = if rs.count(_.valid.isDefined) < 2 then "n/a" else if vs.size == 1 then "agree" else "disagree"
                CaseReport(lc.c.id, lc.c.status, lc.c.expect.map(_.valid), lc.c.assumes.getOrElse(Map.empty), rs, agreed)
            }
            val summary = adapters.toList.map { (spec, _) =>
                val mine = reports.flatMap(_.runs.filter(_.adapter == spec.name))
                def n(o: Outcome) = mine.count(_.outcome == o.toString)
                AdapterSummary(
                    spec.name,
                    n(Outcome.Pass),
                    n(Outcome.Fail),
                    n(Outcome.Unverified),
                    n(Outcome.SkipProfile) + n(Outcome.SkipInterpretation),
                    n(Outcome.AdapterError)
                )
            }
            // A subject that disagrees with the oracle run under the subject's own interpretation is the
            // signal that matters: whatever interpretation differences exist have been factored out.
            val disagreements = cfg.emulate.flatMap { (subject, oracle) =>
                val emu = s"$oracle@$subject"
                reports.flatMap { r =>
                    val s = r.runs.find(_.adapter == subject).flatMap(_.valid)
                    val o = r.runs.find(_.adapter == emu)
                    (s, o.flatMap(_.valid)) match
                        case (Some(sv), Some(ov)) if sv != ov =>
                            val rules = o.map(_.rules.mkString(",")).getOrElse("")
                            // Open questions this case depends on that the oracle could not answer the subject's way.
                            val subjCaps = adapters.find(_._1.name == subject).map(_._2.interpretations).getOrElse(Map.empty)
                            val emuCaps  = adapters.find(_._1.name == emu).map(_._2.interpretations).getOrElse(Map.empty)
                            val unmatched = r.assumes.keys.toList.sorted.filter(k => subjCaps.get(k) != emuCaps.get(k))
                            val tag = if unmatched.isEmpty then "" else s" (inconclusive: oracle cannot emulate ${unmatched.mkString(", ")})"
                            List(s"${r.id}: $subject=${verdict(sv)} $emu=${verdict(ov)}${if rules.nonEmpty then s" [$rules]" else ""}$tag")
                        case _ => Nil
                }
            }
            Report(cfg.cases, adapters.toList.map(_._2), summary, disagreements, reports)
        end for
    end run

    def verdict(v: Boolean): String = if v then "valid" else "invalid"

end Runner
