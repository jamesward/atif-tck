package atif.conformance

import kyo.*

/** How an adapter runs: a program that speaks the JSON-lines adapter protocol on stdin/stdout, or the Lean oracle
  * linked into the runner, with `atif-lean`'s command-line arguments.
  */
enum Launch derives CanEqual:
    case Process(command: String)
    case Oracle(args: List[String])

final case class AdapterSpec(name: String, launch: Launch) derives CanEqual

object AdapterSpec:
    /** The oracle linked into the runner, under its default interpretations. */
    val oracle: AdapterSpec = AdapterSpec("lean", Launch.Oracle(Nil))

object Adapter:

    /** Sends a batch of requests to a fresh adapter and collects responses by id.
      *
      * Requests are independent, so a process gets the whole batch on stdin up front (followed by `shutdown`) and stdout
      * is read to the end. The protocol stays one-request-one-response; the runner just pipelines it.
      */
    def call(spec: AdapterSpec, requests: Chunk[Request])(using Frame): Map[Int, Envelope] < (Async & Abort[String]) =
        val shutdown = Request(-1, "shutdown", None)
        val lines    = (requests :+ shutdown).map(r => Json.encode(r))
        spec.launch match
            case Launch.Process(command) =>
                Abort.run[CommandException](Command("sh", "-c", command).stdin(lines.mkString("", "\n", "\n")).inheritStderr.text).map {
                    case Result.Success(out) => decode(spec, Chunk.from(out.linesIterator.toSeq))
                    case Result.Failure(e)   => Abort.fail(s"${spec.name}: could not run '$command': $e")
                    case Result.Panic(t)     => Abort.fail(s"${spec.name}: could not run '$command': $t")
                }
            case Launch.Oracle(args) =>
                // One request at a time on one thread, as the process loop would answer them.
                Sync.defer(lines.map(line => Oracle.call(args, line))).map { out =>
                    if out.exists(_.isEmpty) then Abort.fail(s"${spec.name}: the linked oracle failed")
                    else decode(spec, out.flatten)
                }
        end match
    end call

    private def decode(spec: AdapterSpec, out: Chunk[String])(using Frame): Map[Int, Envelope] < Abort[String] =
        Kyo.foreach(out.map(_.trim).filter(_.nonEmpty)) { line =>
            Json.decode[Envelope](line) match
                case Result.Success(env) => env
                case other               => Abort.fail(s"${spec.name}: unparseable response line: ${line.take(200)} ($other)")
        }.map { envs =>
            envs.toSeq.flatMap(e => e.id.map(_ -> e)).toMap
        }

    def capabilities(spec: AdapterSpec)(using Frame): Capabilities < (Async & Abort[String]) =
        call(spec, Chunk(Request(0, "capabilities", None))).map { byId =>
            byId.get(0) match
                case Some(Envelope(_, true, Some(v), _)) =>
                    Structure.decode[Capabilities](v) match
                        case Result.Success(c) => c
                        case other             => Abort.fail(s"${spec.name}: bad capabilities: $other")
                case Some(Envelope(_, _, _, Some(err))) => Abort.fail(s"${spec.name}: capabilities failed: $err")
                case Some(_)                            => Abort.fail(s"${spec.name}: capabilities failed without an error message")
                case None                               => Abort.fail(s"${spec.name}: no response to capabilities")
        }

    def decodeValidate(env: Envelope)(using Frame): Either[String, ValidateResult] =
        env match
            case Envelope(_, true, Some(v), _) =>
                Structure.decode[ValidateResult](v) match
                    case Result.Success(r) => Right(r)
                    case other             => Left(s"bad validate result: $other")
            case Envelope(_, _, _, Some(err)) => Left(err)
            case _                            => Left("adapter failed without an error message")

end Adapter
