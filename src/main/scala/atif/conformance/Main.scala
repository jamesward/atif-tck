package atif.conformance

import kyo.*

/** atif-tck: runs the ATIF compliance cases against one or more adapters, and the Lean oracle linked into it.
  *
  * {{{
  * atif-tck --cases cases --adapter harbor='adapters/harbor/run.sh' --report reports/first-pass-harbor.json
  * }}}
  */
object Main extends KyoApp:

    val usage =
        """usage: atif-tck [--cases DIR] [--adapter NAME=COMMAND]... [--emulate SUBJECT:ORACLE]...
          |                [--no-oracle] [--report FILE] [--filter TEXT] [--verbose]
          |       atif-tck --version
          |
          |  --cases DIR              run the cases in DIR; by default, the cases built into atif-tck, which
          |                           it extracts to a cache directory and names in its output
          |  --adapter NAME=COMMAND   an adapter program (run with sh -c) speaking the adapter protocol
          |  --emulate SUBJECT:ORACLE also run ORACLE under SUBJECT's declared interpretations, and list
          |                           every case where SUBJECT and ORACLE@SUBJECT disagree
          |  --no-oracle              don't run the built-in Lean oracle ('lean'); by default it runs, and
          |                           every other adapter is also emulated against it (--emulate NAME:lean)
          |  --report FILE            write the full JSON report
          |  --filter TEXT            only run cases whose id contains TEXT
          |  --verbose                print every case, not only failures and disagreements""".stripMargin

    def parse(args: List[String], cfg: Config): Either[String, Config] = args match
        case Nil =>
            if cfg.adapters.isEmpty && !cfg.oracle then Left("--no-oracle needs at least one --adapter") else Right(cfg)
        case "--cases" :: d :: rest => parse(rest, cfg.copy(cases = Some(d)))
        case "--adapter" :: spec :: rest =>
            spec.split("=", 2) match
                case Array(n, c) if n.nonEmpty && c.nonEmpty =>
                    parse(rest, cfg.copy(adapters = cfg.adapters :+ AdapterSpec(n, Launch.Process(c))))
                case _                                       => Left(s"--adapter expects NAME=COMMAND, got $spec")
        case "--emulate" :: spec :: rest =>
            spec.split(":", 2) match
                case Array(s, o) => parse(rest, cfg.copy(emulate = cfg.emulate :+ (s -> o)))
                case _           => Left(s"--emulate expects SUBJECT:ORACLE, got $spec")
        case "--report" :: f :: rest => parse(rest, cfg.copy(report = Some(f)))
        case "--filter" :: f :: rest => parse(rest, cfg.copy(filter = Some(f)))
        case "--verbose" :: rest     => parse(rest, cfg.copy(verbose = true))
        case "--no-oracle" :: rest   => parse(rest, cfg.copy(oracle = false))
        case ("-h" | "--help") :: _  => Left(usage)
        case other :: _              => Left(s"unknown argument '$other'\n\n$usage")

    def pad(s: String, n: Int): String = s + " " * math.max(0, n - s.length)

    def render(r: Report, verbose: Boolean): String =
        def opt(o: Option[String]): String = o match
            case Some(s) => s" $s"
            case None    => ""
        def rules(rs: List[String]): String = if rs.isEmpty then "" else rs.mkString(" [", ",", "]")
        def section(title: String, lines: List[String]): List[String] =
            if lines.isEmpty then Nil else "" :: title :: lines

        val header = List(
            s"ATIF conformance — ${r.cases.size} cases (${r.suite})",
            "",
            s"${pad("adapter", 28)}${pad("pass", 7)}${pad("fail", 7)}${pad("unverified", 12)}${pad("skipped", 9)}errors"
        )
        val summary = r.summary.map { s =>
            s"${pad(s.name, 28)}${pad(s.pass.toString, 7)}${pad(s.fail.toString, 7)}${pad(s.unverified.toString, 12)}${pad(s.skipped.toString, 9)}${s.errors}"
        }
        val failures = for
            c   <- r.cases
            run <- c.runs if run.outcome == Outcome.Fail || run.outcome == Outcome.AdapterError
        yield s"  ${pad(run.adapter, 22)} ${c.id}:${opt(run.reason)}"
        val candidates = r.cases.filter(_.status == CaseStatus.Candidate).map { c =>
            val verdicts = c.runs.flatMap(x => x.valid.map(v => s"${x.adapter}=${Runner.verdict(v)}${rules(x.rules)}"))
            val warnings = c.runs.find(_.warnings.nonEmpty).map(x => s"warnings(${x.adapter}): ${x.warnings.mkString(",")}")
            s"  ${c.id}: ${c.agreement.label}  ${verdicts.mkString("  ")}${opt(warnings)}"
        }
        val all =
            if !verbose then Nil
            else
                r.cases.flatMap { c =>
                    s"  ${c.id}" :: c.runs.map { x =>
                        val v = x.valid.map(Runner.verdict) match
                            case Some(s) => s
                            case None    => "-"
                        s"    ${pad(x.adapter, 22)} ${pad(x.outcome.toString, 18)} $v ${x.rules.mkString(",")}${opt(x.reason)}"
                    }
                }
        (header ++ summary
            ++ section("Failures against verified expectations:", failures)
            ++ section("Candidates (no adjudicated expectation yet):", candidates)
            ++ section("Subject vs. oracle under the subject's own interpretations (likely bugs):", r.disagreements.map(d => s"  $d"))
            ++ section("All cases:", all)).mkString("", "\n", "\n")
    end render

    def version: String = s"atif-tck ${BuildInfo.version}"

    run {
        if args.toList == List("--version") then Console.printLine(version)
        else parse(args.toList, Config()) match
            case Left(msg) => Console.printLineErr(msg).andThen(Sync.defer(java.lang.System.exit(2)))
            case Right(cfg) =>
                Abort.run[String](Runner.run(Runner.withOracle(cfg))).map {
                    case Result.Success(report) =>
                        val write = cfg.report match
                            case Some(f) =>
                                Abort.run[FileSystemException](Path.run(Path(Runner.absolute(Runner.cwd, f)).write(Json.encode(report)))).unit
                            case None => Kyo.unit
                        val where = (cfg.cases, BuiltinCases.defaultDir) match
                            case (None, Some(dir)) => Console.printLine(s"built-in cases: $dir")
                            case _                 => Kyo.unit
                        write.andThen(Console.printLine(render(report, cfg.verbose))).andThen(where).andThen {
                            val bad = report.summary.exists(s => s.fail > 0 || s.errors > 0) || report.disagreements.nonEmpty
                            Sync.defer(java.lang.System.exit(if bad then 1 else 0))
                        }
                    case other =>
                        Console.printLineErr(s"error: $other").andThen(Sync.defer(java.lang.System.exit(2)))
                }
    }

end Main
