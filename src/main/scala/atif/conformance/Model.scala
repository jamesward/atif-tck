package atif.conformance

import kyo.*

// ---- Adapter protocol (protocol/adapter-protocol.md) ----

final case class Request(id: Int, op: String, path: Option[String], options: Map[String, Boolean] = Map.empty) derives Schema, CanEqual

final case class Envelope(id: Option[Int], ok: Boolean, result: Option[Structure.Value], error: Option[String]) derives Schema, CanEqual

final case class Capabilities(
    name: String,
    version: String,
    description: Option[String],
    spec_versions: List[String],
    roles: List[String],
    ops: List[String],
    profiles: List[String],
    reports_rule_ids: Boolean,
    interpretations: Map[String, String]
) derives Schema, CanEqual

final case class Violation(rule: Option[String], pointer: Option[String], message: String) derives Schema, CanEqual

final case class ValidateResult(valid: Boolean, violations: List[Violation], warnings: List[Violation]) derives Schema, CanEqual

// ---- Cases (cases/**/manifest.json) ----

/** How much a case's expectation can be trusted. */
enum CaseStatus derives CanEqual:
    /** Expectation derived from the RFC and checked by a maintainer. */
    case Verified
    /** No expectation yet: every adapter's verdict is collected. */
    case Candidate
    /** Expectation proposed by an adjudication, awaiting maintainer review. */
    case Proposed

object CaseStatus:
    given Schema[CaseStatus] = Wire.stringEnum(IArray.from(values))(_.toString.toLowerCase)

final case class Expect(valid: Boolean, violations: List[String] = Nil) derives Schema, CanEqual

final case class Case(
    id: String,
    input: String,
    status: CaseStatus,
    /** The ATIF version the input declares ("1.6"), when it is one the RFC defines. */
    version: Option[String],
    rules: List[String] = Nil,
    profiles: List[String] = List("core"),
    /** Open questions (AMB-xxx) this expectation depends on; a value may list alternatives as `a|b`. */
    assumes: Map[String, String] = Map.empty,
    options: Map[String, Boolean] = Map.empty,
    expect: Option[Expect],
    provenance: Map[String, String] = Map.empty,
    adjudication: Option[String],
    notes: Option[String]
) derives Schema, CanEqual

final case class Manifest(suite: Option[String], cases: List[Case]) derives Schema, CanEqual

/** A case with its input resolved to an absolute path. */
final case class LoadedCase(c: Case, manifest: String, inputPath: String) derives CanEqual

// ---- Results ----

enum Outcome derives CanEqual:
    case Pass, Fail, Unverified, SkipVersion, SkipProfile, SkipInterpretation, AdapterError

object Outcome:
    given Schema[Outcome] = Wire.stringEnum(IArray.from(values))(_.toString)

/** Do the adapters that ran give the same verdict? */
enum Agreement(val label: String) derives CanEqual:
    case Agree         extends Agreement("agree")
    case Disagree      extends Agreement("disagree")
    case NotApplicable extends Agreement("n/a")

object Agreement:
    given Schema[Agreement] = Wire.stringEnum(IArray.from(values))(_.label)

    def of(verdicts: List[Option[Boolean]]): Agreement =
        verdicts.flatten match
            case vs if vs.size < 2           => NotApplicable
            case vs if vs.distinct.size == 1 => Agree
            case _                           => Disagree

final case class CaseRun(
    adapter: String,
    outcome: Outcome,
    valid: Option[Boolean],
    rules: List[String],
    warnings: List[String],
    messages: List[String],
    reason: Option[String]
) derives Schema, CanEqual

final case class CaseReport(
    id: String,
    status: CaseStatus,
    expectValid: Option[Boolean],
    assumes: Map[String, String],
    runs: List[CaseRun],
    agreement: Agreement
) derives Schema, CanEqual

final case class AdapterSummary(
    name: String,
    pass: Int,
    fail: Int,
    unverified: Int,
    skipped: Int,
    errors: Int
) derives Schema, CanEqual

final case class Report(
    suite: String,
    /** The atif-tck version that produced the report ("dev" for a build that is not a release). */
    tck_version: String,
    adapters: List[Capabilities],
    summary: List[AdapterSummary],
    disagreements: List[String],
    cases: List[CaseReport]
) derives Schema, CanEqual
