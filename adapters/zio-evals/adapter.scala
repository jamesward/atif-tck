//> using scala 3.10.1
//> using javaOpt --sun-misc-unsafe-memory-access=allow

// Conformance adapter for zio-evals' ATIF readers: com.jamesward.zio_evals.atif.Atif.read (v2) and
// com.jamesward.zio_evals.atif.v1.V1.decode (v1). The same as zio-evals' own adapter in its test sources
// (core/src/test/scala/com/jamesward/zio_evals/atif/AtifTckAdapter.scala), run from its release.
// Speaks the adapter protocol (protocol/adapter-protocol.md) over stdin/stdout.
// Run with: adapters/zio-evals/run.sh (it adds the zio-evals dependency: the version in VERSION, or
// ZIO_EVALS_VERSION, for example a publishLocal build). `run.sh roundtrip <file>` prints the document as
// zio-evals writes it back (a v1 file as the v2 document it upgrades to).

import com.jamesward.zio_evals.atif.{ Atif, AtifViolation, EventsDocument, TrajectoriesDocument, TrajectoryId }
import com.jamesward.zio_evals.atif.v1.V1
import java.nio.charset.StandardCharsets
import java.nio.file.{ Files, Path }
import scala.io.StdIn
import scala.util.Try
import zio.json.*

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

final case class Ok[A](id: Int, ok: Boolean, result: A) derives JsonEncoder
final case class Failed(id: Option[Int], ok: Boolean, error: String) derives JsonEncoder

val version = sys.props.getOrElse("zio_evals.version", "unknown")

// How zio-evals answers each open question (spec/v1.8/ambiguities.md, spec/v2.0/ambiguities.md), read from
// its source at `version` and checked against every case (reports/third-pass-zio-evals.md).
val interpretations = Map(
  // v1 (V1.decode)
  "AMB-001" -> "reject",                  // @rejectExtraFields on every model
  "AMB-002" -> "reject",                  // system and user steps have no agent fields
  "AMB-003" -> "none",                    // tool_call_id uniqueness is not checked
  "AMB-004" -> "aliases",                 // @caseNameAliases: the listed aliases, exact case
  "AMB-005" -> "ignore",                  // embedded refs are not resolved
  "AMB-006" -> "n/a",
  "AMB-007" -> "latest",                  // every v1 version is read with v1.8's model
  "AMB-008" -> "reject",                  // steps: NonEmptyChunk
  "AMB-009" -> "java-time",               // OffsetDateTime | LocalDateTime | LocalDate parse
  "AMB-010" -> "accept",                  // integers may be written as 1.0
  "AMB-011" -> "1.0",
  "AMB-012" -> "llm-call-count-duration", // only llm_call_count and duration_sec are checked
  "AMB-013" -> "null-is-absent",          // explicitNulls decoding = false
  "AMB-015" -> "contiguous",
  "AMB-016" -> "reject",                  // zio-json fails on a duplicate key
  "AMB-017" -> "reject",
  // v2 (Atif.read)
  "AMB-101" -> "absent",                  // explicitNulls decoding = false: null is an omitted field
  "AMB-102" -> "accept",                  // AtifJson's integer schemas accept 1.0
  "AMB-103" -> "reject",                  // and only JSON numbers
  "AMB-104" -> "reject",                  // MediaKind.fits
  "AMB-105" -> "strict",                  // @rejectExtraFields and closed enums, whatever the minor version
  "AMB-106" -> "warn",                    // EventsRules.dedupe
  "AMB-107" -> "step",                    // Phase2: markers resolve in their own logical step
  "AMB-108" -> "reject",                  // Environments.check
  "AMB-109" -> "rdns-or-uri",             // Namespace
  "AMB-110" -> "reject",                  // TrajectoriesRules.stepRules
)

val capabilities = Capabilities(
  name = "zio-evals",
  version = version,
  description = s"com.jamesward::zio-evals:$version Atif.read (v2) and V1.decode (v1)",
  spec_versions = List("1.0", "1.1", "1.2", "1.3", "1.4", "1.5", "1.6", "1.7", "1.8", "2.0"),
  roles = List("validator"),
  ops = List("capabilities", "validate", "shutdown"),
  // Media paths are read, but the files they name are not checked.
  profiles = List("core", "multimodal", "audio", "subagents", "v2-events", "v2-trajectories"),
  reports_rule_ids = false,
  interpretations = interpretations,
)

def file(path: String): Path =
  val p = Path.of(path)
  if Files.isDirectory(p) then p.resolve("trajectory.json") else p

def validate(path: String): ValidateResult =
  val f = file(path)
  val text = Files.readString(f, StandardCharsets.UTF_8)
  if f.getFileName.toString.endsWith(".jsonl") then
    val checked = Atif.read(text)
    def entry(v: AtifViolation) = Violation(None, Option.when(v.pointer.nonEmpty)(v.pointer), v.message)
    ValidateResult(checked.result.isRight, checked.result.left.toOption.toList.flatMap(_.toList).map(entry),
      checked.warnings.map(entry))
  else
    V1.decode(text) match
      case Right(_)  => ValidateResult(valid = true, Nil, Nil)
      case Left(err) => ValidateResult(valid = false, List(Violation(None, None, err)), Nil)

// What zio-evals writes back after reading the document (for round-trip checks).
def roundtrip(path: String): Unit =
  Atif.readAny(Files.readString(file(path), StandardCharsets.UTF_8), TrajectoryId.from("upgraded").toOption).result match
    case Right(d: TrajectoriesDocument) => print(Atif.encode(d))
    case Right(d: EventsDocument)       => print(Atif.encode(d))
    case Left(violations)               => System.err.println(violations.toList.map(_.render).mkString("; ")); sys.exit(1)

@main def adapter(args: String*): Unit = args match
  case Seq("roundtrip", path) => roundtrip(path)
  case _                      => serve()

def serve(): Unit =
  Iterator.continually(StdIn.readLine()).takeWhile(_ != null).map(_.trim).filter(_.nonEmpty).foreach { line =>
    val response = line.fromJson[Request] match
      case Left(err) => Some(Failed(None, ok = false, s"bad request: $err").toJson)
      case Right(r) => r.op match
          case "capabilities" => Some(Ok(r.id, ok = true, capabilities).toJson)
          case "validate" => r.path match
              case Some(path) =>
                Some(Try(validate(path)).fold(t => Failed(Some(r.id), ok = false, t.toString).toJson,
                  v => Ok(r.id, ok = true, v).toJson))
              case None => Some(Failed(Some(r.id), ok = false, "validate needs a path").toJson)
          case "shutdown" => None
          case other      => Some(Failed(Some(r.id), ok = false, s"unsupported op '$other'").toJson)
    response.foreach { s =>
      println(s)
      System.out.flush()
    }
  }
