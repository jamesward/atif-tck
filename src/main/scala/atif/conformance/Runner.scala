package atif.conformance

import kyo.*

final case class Config(
    /** A cases directory; None runs the cases built into the binary (BuiltinCases). */
    cases: Option[String] = None,
    adapters: List[AdapterSpec] = Nil,
    /** (subject, oracle): also run `oracle` under `subject`'s declared interpretations. */
    emulate: List[(String, String)] = Nil,
    report: Option[String] = None,
    filter: Option[String] = None,
    verbose: Boolean = false,
    /** Run the linked Lean oracle as `lean`, and every other adapter against it under its own interpretations. */
    oracle: Boolean = true
) derives CanEqual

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
                }.map(_.flatten).map { cs =>
                    duplicateIds(cs) match
                        case Nil => cs
                        case ds  => Abort.fail(s"duplicate case ids: ${ds.mkString(", ")}")
                }
            }
        Abort.run[FileSystemException](Scope.run(Path.runReadOnly(program))).map {
            case Result.Success(cs) => cs
            case Result.Failure(e)  => Abort.fail(s"cannot read cases: $e")
            case Result.Panic(t)    => Abort.fail(s"cannot read cases: $t")
        }

    /** Case IDs that more than one manifest entry uses: a report keys runs by ID, so each must be unique. */
    def duplicateIds(cases: Seq[LoadedCase]): List[String] =
        cases.groupBy(_.c.id).collect { case (id, cs) if cs.size > 1 => id }.toList.sorted

    // ---- Applicability ----

    def skipReason(lc: LoadedCase, caps: Capabilities): Option[(Outcome, String)] =
        lc.c.version.filterNot(caps.spec_versions.contains) match
            case Some(v) => Some(Outcome.SkipVersion -> s"adapter does not claim ATIF-v$v")
            case None    => skipForProfileOrInterpretation(lc, caps)

    private def skipForProfileOrInterpretation(lc: LoadedCase, caps: Capabilities): Option[(Outcome, String)] =
        lc.c.profiles.find(p => !caps.profiles.contains(p)) match
            case Some(p) => Some(Outcome.SkipProfile -> s"adapter does not claim profile '$p'")
            case None =>
                if lc.c.expect.isEmpty then None // candidates run everywhere: we want every verdict
                else
                    lc.c.assumes.collectFirst {
                        case (k, v) if !caps.interpretations.get(k).exists(v.split('|').contains) =>
                            val declared = caps.interpretations.get(k) match
                                case Some(d) => s"$k=$d"
                                case None    => s"nothing for $k"
                            Outcome.SkipInterpretation -> s"case assumes $k=$v, adapter declares $declared"
                    }
        end match
    end skipForProfileOrInterpretation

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
                        CaseRun(spec.name, outcome, None, Nil, Nil, Nil, Some(why))
                    case None =>
                        byId.get(i + 1).toRight("no response").flatMap(Adapter.decodeValidate) match
                            case Left(err) =>
                                CaseRun(spec.name, Outcome.AdapterError, None, Nil, Nil, Nil, Some(err))
                            case Right(r) =>
                                val rules = r.violations.flatMap(_.rule).distinct
                                val (outcome, why) = judge(lc.c, caps, r, rules)
                                CaseRun(
                                    spec.name,
                                    outcome,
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

    /** Whether an adapter's rule IDs come from the registry an expected rule belongs to: v1 rules
      * (`spec/v1.8/rules.json`) are `ATIF-…`, v2 rules (`spec/v2.0/rules.json`) are kebab-case slugs. A
      * case with no known version runs on every adapter, but its rule is checked only on adapters
      * that claim a version of that registry's major.
      */
    def speaksRegistryOf(caps: Capabilities, rule: String): Boolean =
        val major = if rule.startsWith("ATIF-") then "1." else "2."
        caps.spec_versions.exists(_.startsWith(major))

    def judge(c: Case, caps: Capabilities, r: ValidateResult, rules: List[String]): (Outcome, Option[String]) =
        c.expect match
            case None => (Outcome.Unverified, None)
            case Some(e) if e.valid != r.valid =>
                (Outcome.Fail, Some(s"expected ${if e.valid then "valid" else "invalid"}, got ${if r.valid then "valid" else "invalid"}"))
            case Some(e) if !e.valid && caps.reports_rule_ids =>
                val missing = e.violations.filter(speaksRegistryOf(caps, _)).filterNot(rules.contains)
                if missing.isEmpty then (Outcome.Pass, None)
                else (Outcome.Fail, Some(s"rejected, but did not report ${missing.mkString(", ")} (reported ${rules.mkString(", ")})"))
            case Some(_) => (Outcome.Pass, None)

    def emulationSpec(oracle: AdapterSpec, subject: String, subjectCaps: Capabilities): AdapterSpec =
        val interp = subjectCaps.interpretations.toList.sorted.flatMap((k, v) => List("--interp", s"$k=$v"))
        val launch = oracle.launch match
            case Launch.Process(command) => Launch.Process((command :: "--lenient" :: interp).mkString(" "))
            case Launch.Oracle(args)     => Launch.Oracle(args ++ ("--lenient" :: interp))
        AdapterSpec(s"${oracle.name}@$subject", launch)

    /** With `oracle` on: the linked oracle runs first as `lean` (unless an adapter already has that name), and every
      * other adapter that isn't already emulated is also compared with it under its own interpretations.
      */
    def withOracle(cfg: Config): Config =
        if !cfg.oracle then cfg
        else
            val name     = AdapterSpec.oracle.name
            val adapters = if cfg.adapters.exists(_.name == name) then cfg.adapters else AdapterSpec.oracle :: cfg.adapters
            val emulated = cfg.emulate.map(_._1).toSet
            val subjects = adapters.map(_.name).filter(n => n != name && !emulated.contains(n))
            cfg.copy(adapters = adapters, emulate = cfg.emulate ++ subjects.map(_ -> name))

    def run(cfg: Config)(using Frame): Report < (Async & Abort[String]) =
        for
            dir <- cfg.cases match
                case Some(d) => d: String < Sync
                case None    => BuiltinCases.extract
            all <- loadCases(dir)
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
                val rs = byCase.get(lc.c.id).toList.flatten
                CaseReport(lc.c.id, lc.c.status, lc.c.expect.map(_.valid), lc.c.assumes, rs, Agreement.of(rs.map(_.valid)))
            }
            val summary = adapters.toList.map { (spec, _) =>
                val mine = reports.flatMap(_.runs.filter(_.adapter == spec.name))
                def n(o: Outcome) = mine.count(_.outcome == o)
                AdapterSummary(
                    spec.name,
                    n(Outcome.Pass),
                    n(Outcome.Fail),
                    n(Outcome.Unverified),
                    n(Outcome.SkipVersion) + n(Outcome.SkipProfile) + n(Outcome.SkipInterpretation),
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
                            val rules = o.toList.flatMap(_.rules).mkString(",")
                            // Open questions this case depends on that the oracle could not answer the subject's way.
                            def interp(name: String) = adapters.find(_._1.name == name).map(_._2.interpretations)
                            val subjCaps = interp(subject)
                            val emuCaps  = interp(emu)
                            val unmatched = r.assumes.keys.toList.sorted.filter(k => subjCaps.flatMap(_.get(k)) != emuCaps.flatMap(_.get(k)))
                            val tag = if unmatched.isEmpty then "" else s" (inconclusive: oracle cannot emulate ${unmatched.mkString(", ")})"
                            List(s"${r.id}: $subject=${verdict(sv)} $emu=${verdict(ov)}${if rules.nonEmpty then s" [$rules]" else ""}$tag")
                        case _ => Nil
                }
            }
            Report(cfg.cases.getOrElse(BuiltinCases.suite), BuildInfo.version, adapters.toList.map(_._2), summary, disagreements, reports)
        end for
    end run

    def verdict(v: Boolean): String = if v then "valid" else "invalid"

end Runner
