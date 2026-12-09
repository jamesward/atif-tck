package atif.conformance

import kyo.*

/** An adapter is any program that speaks the JSON-lines adapter protocol on stdin/stdout. */
final case class AdapterSpec(name: String, command: String) derives CanEqual

object Adapter:

    /** Sends a batch of requests to a fresh adapter process and collects responses by id.
      *
      * Requests are independent, so the whole batch is written to stdin up front (followed by
      * `shutdown`) and stdout is read to the end. The protocol stays one-request-one-response;
      * the runner just pipelines it.
      */
    def call(spec: AdapterSpec, requests: Chunk[Request])(using Frame): Map[Int, Envelope] < (Async & Abort[String]) =
        val shutdown = Request(-1, "shutdown", None)
        val input    = (requests :+ shutdown).map(r => Json.encode(r)).mkString("", "\n", "\n")
        Abort.run[CommandException](Command("sh", "-c", spec.command).stdin(input).inheritStderr.text).map {
            case Result.Success(out) =>
                val lines = Chunk.from(out.linesIterator.map(_.trim).filter(_.nonEmpty).toSeq)
                Kyo.foreach(lines) { line =>
                    Json.decode[Envelope](line) match
                        case Result.Success(env) => env
                        case other               => Abort.fail(s"${spec.name}: unparseable response line: ${line.take(200)} ($other)")
                }.map { envs =>
                    envs.toSeq.flatMap(e => e.id.map(_ -> e)).toMap
                }
            case Result.Failure(e) => Abort.fail(s"${spec.name}: could not run '${spec.command}': $e")
            case Result.Panic(t)   => Abort.fail(s"${spec.name}: could not run '${spec.command}': $t")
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
                case None                         => Abort.fail(s"${spec.name}: no response to capabilities")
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
