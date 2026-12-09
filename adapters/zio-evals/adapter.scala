//> using scala 3.10.1
//> using javaOpt --sun-misc-unsafe-memory-access=allow

// Conformance adapter for zio-evals' ATIF reader (com.jamesward.zio_evals.atif.Atif.decode).
// Speaks the adapter protocol (protocol/adapter-protocol.md) over stdin/stdout.
// Run with: adapters/zio-evals/run.sh (it adds the zio-evals dependency: the version in VERSION, or
// ZIO_EVALS_VERSION, for example a publishLocal build).

import com.jamesward.zio_evals.atif.Atif
import java.nio.file.{ Files, Path }
import scala.io.StdIn
import zio.json.*
import zio.json.ast.Json

final case class Request(id: Int, op: String, path: Option[String] = None, options: Map[String, Boolean] = Map.empty)
    derives JsonDecoder

final case class Violation(rule: Option[String], pointer: Option[String], message: String) derives JsonEncoder

final case class ValidateResult(valid: Boolean, violations: List[Violation], warnings: List[Violation])
    derives JsonEncoder

final case class Capabilities(
    name: String,
    version: String,
    description: String,
    spec_versions: List[String],
    roles: List[String],
    ops: List[String],
    profiles: List[String],
    reports_rule_ids: Boolean,
    interpretations: Map[String, String],
) derives JsonEncoder

val version = sys.props.getOrElse("zio_evals.version", "unknown")

// How zio-evals answers each open question (spec/ambiguities.md), read from its source at `version`
// and checked against every case (reports/first-pass-zio-evals.md).
val interpretations = Map(
  "AMB-001" -> "reject",             // @rejectExtraFields on every model
  "AMB-002" -> "reject",             // Step.System / Step.User have no agent fields
  "AMB-003" -> "none",               // tool_call_id uniqueness is not checked
  "AMB-004" -> "aliases",            // @caseNameAliases: the listed aliases, exact case
  "AMB-005" -> "ignore",             // embedded refs are not resolved
  "AMB-006" -> "n/a",
  "AMB-007" -> "declared",           // reads only ATIF-v1.8 (AtifVersion), so the question doesn't arise
  "AMB-008" -> "reject",             // steps: NonEmptyChunk
  "AMB-009" -> "java-time",          // OffsetDateTime | LocalDateTime | LocalDate parse
  // 0.5.0 rejects 1.0 for an integer (zio-schema's JSON decoder); its strict number schemas since accept it.
  "AMB-010" -> (if version == "0.5.0" then "reject" else "accept"),
  "AMB-011" -> "1.0",
  "AMB-012" -> "llm-call-count-duration", // only llm_call_count and duration_sec are checked
  "AMB-013" -> "null-is-absent",     // explicitNulls decoding = false
  "AMB-015" -> "contiguous",
  "AMB-016" -> "reject",             // zio-json fails on a duplicate key
  "AMB-017" -> "reject",
)

val capabilities = Capabilities(
  name = "zio-evals",
  version = version,
  description = s"com.jamesward::zio-evals:$version Atif.decode",
  spec_versions = List("1.8"),
  roles = List("validator"),
  ops = List("capabilities", "validate", "shutdown"),
  // Image and audio paths are read, but the files they name are not checked.
  profiles = List("core", "multimodal", "audio", "subagents"),
  reports_rule_ids = false,
  interpretations = interpretations,
)

def validate(path: String): ValidateResult =
  val p    = Path.of(path)
  val file = if Files.isDirectory(p) then p.resolve("trajectory.json") else p
  Atif.decode(Files.readString(file)) match
    case Right(_)  => ValidateResult(valid = true, Nil, Nil)
    case Left(err) => ValidateResult(valid = false, List(Violation(None, None, err)), Nil)

def ok[A: JsonEncoder](id: Int, result: A): String =
  Json.Obj("id" -> Json.Num(id), "ok" -> Json.Bool(true), "result" -> result.toJsonAST.fold(e => Json.Str(e), identity)).toJson

def failed(id: Option[Int], error: String): String =
  Json.Obj("id" -> id.fold(Json.Null)(Json.Num(_)), "ok" -> Json.Bool(false), "error" -> Json.Str(error)).toJson

// `roundtrip <path>`: what zio-evals writes back after reading the document (for tools/roundtrip.py).
def roundtrip(path: String): Unit =
  val p = Path.of(path)
  Atif.decode(Files.readString(if Files.isDirectory(p) then p.resolve("trajectory.json") else p)) match
    case Right(t)  => println(Atif.encode(t, indent = Some(2)))
    case Left(err) => System.err.println(err); sys.exit(1)

@main def adapter(args: String*): Unit = args match
  case Seq("roundtrip", path) => roundtrip(path)
  case _                      => serve()

def serve(): Unit =
  Iterator.continually(StdIn.readLine()).takeWhile(_ != null).map(_.trim).filter(_.nonEmpty).foreach { line =>
    val response = line.fromJson[Request] match
      case Left(err) => Some(failed(None, s"bad request: $err"))
      case Right(r) => r.op match
          case "capabilities" => Some(ok(r.id, capabilities))
          case "validate" => r.path match
              case Some(path) =>
                Some(scala.util.Try(validate(path)).fold(t => failed(Some(r.id), t.toString), ok(r.id, _)))
              case None => Some(failed(Some(r.id), "validate needs a path"))
          case "shutdown" => None
          case other      => Some(failed(Some(r.id), s"unsupported op '$other'"))
    response.foreach(s => println(s))
  }
