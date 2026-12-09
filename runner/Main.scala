package atif.conformance

import kyo.*

/** atif-conformance: runs the ATIF compliance cases against one or more adapters.
  *
  * {{{
  * atif-conformance --cases cases \
  *   --adapter lean='lean/.lake/build/bin/atif-lean' \
  *   --adapter harbor='adapters/harbor/run.sh' \
  *   --emulate harbor:lean \
  *   --report reports/report.json
  * }}}
  */
object Main extends KyoApp:

    val usage =
        """usage: atif-conformance [--cases DIR] --adapter NAME=COMMAND... [--emulate SUBJECT:ORACLE]...
          |                        [--report FILE] [--filter TEXT] [--verbose]
          |
          |  --adapter NAME=COMMAND   an adapter program (run with sh -c) speaking the adapter protocol
          |  --emulate SUBJECT:ORACLE also run ORACLE under SUBJECT's declared interpretations, and list
          |                           every case where SUBJECT and ORACLE@SUBJECT disagree
          |  --report FILE            write the full JSON report
          |  --filter TEXT            only run cases whose id contains TEXT
          |  --verbose                print every case, not only failures and disagreements""".stripMargin

    def parse(args: List[String], cfg: Config): Either[String, Config] = args match
        case Nil => if cfg.adapters.isEmpty then Left("at least one --adapter is required") else Right(cfg)
        case "--cases" :: d :: rest => parse(rest, cfg.copy(cases = d))
        case "--adapter" :: spec :: rest =>
            spec.split("=", 2) match
                case Array(n, c) if n.nonEmpty && c.nonEmpty => parse(rest, cfg.copy(adapters = cfg.adapters :+ AdapterSpec(n, c)))
                case _                                       => Left(s"--adapter expects NAME=COMMAND, got $spec")
        case "--emulate" :: spec :: rest =>
            spec.split(":", 2) match
                case Array(s, o) => parse(rest, cfg.copy(emulate = cfg.emulate :+ (s -> o)))
                case _           => Left(s"--emulate expects SUBJECT:ORACLE, got $spec")
        case "--report" :: f :: rest => parse(rest, cfg.copy(report = Some(f)))
        case "--filter" :: f :: rest => parse(rest, cfg.copy(filter = Some(f)))
        case "--verbose" :: rest     => parse(rest, cfg.copy(verbose = true))
        case ("-h" | "--help") :: _  => Left(usage)
        case other :: _              => Left(s"unknown argument '$other'\n\n$usage")

    def pad(s: String, n: Int): String = s + " " * math.max(0, n - s.length)

    def render(r: Report, verbose: Boolean): String =
        val sb = new StringBuilder
        sb ++= s"ATIF conformance — ${r.cases.size} cases\n\n"
        sb ++= s"${pad("adapter", 28)}${pad("pass", 7)}${pad("fail", 7)}${pad("unverified", 12)}${pad("skipped", 9)}errors\n"
        r.summary.foreach { s =>
            sb ++= s"${pad(s.name, 28)}${pad(s.pass.toString, 7)}${pad(s.fail.toString, 7)}${pad(s.unverified.toString, 12)}${pad(s.skipped.toString, 9)}${s.errors}\n"
        }
        val failures = r.cases.flatMap(c => c.runs.filter(x => x.outcome == "Fail" || x.outcome == "AdapterError").map(c -> _))
        if failures.nonEmpty then
            sb ++= "\nFailures against verified expectations:\n"
            failures.foreach { (c, run) => sb ++= s"  ${pad(run.adapter, 22)} ${c.id}: ${run.reason.getOrElse("")}\n" }
        val candidates = r.cases.filter(_.status == "candidate")
        if candidates.nonEmpty then
            sb ++= "\nCandidates (no adjudicated expectation yet):\n"
            candidates.foreach { c =>
                val vs = c.runs.filter(_.valid.isDefined).map(x => s"${x.adapter}=${Runner.verdict(x.valid.get)}${if x.rules.nonEmpty then s" [${x.rules.mkString(",")}]" else ""}")
                val ws = c.runs.find(_.warnings.nonEmpty).map(x => s"  warnings(${x.adapter}): ${x.warnings.mkString(",")}").getOrElse("")
                sb ++= s"  ${c.id}: ${c.agreement}  ${vs.mkString("  ")}$ws\n"
            }
        if r.disagreements.nonEmpty then
            sb ++= "\nSubject vs. oracle under the subject's own interpretations (likely bugs):\n"
            r.disagreements.foreach(d => sb ++= s"  $d\n")
        if verbose then
            sb ++= "\nAll cases:\n"
            r.cases.foreach { c =>
                sb ++= s"  ${c.id}\n"
                c.runs.foreach(x => sb ++= s"    ${pad(x.adapter, 22)} ${pad(x.outcome, 18)} ${x.valid.fold("-")(Runner.verdict)} ${x.rules.mkString(",")} ${x.reason.getOrElse("")}\n")
            }
        sb.toString
    end render

    run {
        parse(args.toList, Config()) match
            case Left(msg) => Console.printLineErr(msg).andThen(Sync.defer(java.lang.System.exit(2)))
            case Right(cfg) =>
                Abort.run[String](Runner.run(cfg)).map {
                    case Result.Success(report) =>
                        val write = cfg.report match
                            case Some(f) =>
                                Abort.run[FileSystemException](Path.run(Path(Runner.absolute(Runner.cwd, f)).write(Json.encode(report)))).unit
                            case None => Kyo.unit
                        write.andThen(Console.printLine(render(report, cfg.verbose))).andThen {
                            val bad = report.summary.exists(s => s.fail > 0 || s.errors > 0) || report.disagreements.nonEmpty
                            Sync.defer(java.lang.System.exit(if bad then 1 else 0))
                        }
                    case other =>
                        Console.printLineErr(s"error: $other").andThen(Sync.defer(java.lang.System.exit(2)))
                }
    }

end Main
