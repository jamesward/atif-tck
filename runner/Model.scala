package atif.conformance

import kyo.*

// ---- Adapter protocol (protocol/adapter-protocol.md) ----

final case class Request(id: Int, op: String, path: Option[String], options: Option[Map[String, Boolean]]) derives Schema

final case class Envelope(id: Option[Int], ok: Boolean, result: Option[Structure.Value], error: Option[String]) derives Schema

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
) derives Schema

final case class Violation(rule: Option[String], pointer: Option[String], message: String) derives Schema

final case class ValidateResult(valid: Boolean, violations: List[Violation], warnings: List[Violation]) derives Schema

// ---- Cases (cases/**/manifest.json) ----

final case class Expect(valid: Boolean, violations: Option[List[String]]) derives Schema

final case class Case(
    id: String,
    input: String,
    status: String, // "verified" | "candidate"
    rules: Option[List[String]],
    profiles: Option[List[String]],
    assumes: Option[Map[String, String]],
    options: Option[Map[String, Boolean]],
    expect: Option[Expect],
    provenance: Option[Map[String, String]],
    adjudication: Option[String],
    notes: Option[String]
) derives Schema

final case class Manifest(suite: Option[String], cases: List[Case]) derives Schema

/** A case with its input resolved to an absolute path. */
final case class LoadedCase(c: Case, manifest: String, inputPath: String)

// ---- Results ----

enum Outcome derives CanEqual:
    case Pass, Fail, Unverified, SkipProfile, SkipInterpretation, AdapterError

final case class CaseRun(
    adapter: String,
    outcome: String,
    valid: Option[Boolean],
    rules: List[String],
    warnings: List[String],
    messages: List[String],
    reason: Option[String]
) derives Schema

final case class CaseReport(
    id: String,
    status: String,
    expectValid: Option[Boolean],
    assumes: Map[String, String],
    runs: List[CaseRun],
    /** "agree" | "disagree" | "n/a": do the adapters that ran give the same verdict? */
    agreement: String
) derives Schema

final case class AdapterSummary(
    name: String,
    pass: Int,
    fail: Int,
    unverified: Int,
    skipped: Int,
    errors: Int
) derives Schema

final case class Report(
    suite: String,
    adapters: List[Capabilities],
    summary: List[AdapterSummary],
    disagreements: List[String],
    cases: List[CaseReport]
) derives Schema
