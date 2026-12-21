# Second pass: the ATIF v2 reference Python SDK (`atif` 2.0.0), checked against the final v2.0 spec

- **Spec**: ATIF v2.0, final (released 2026-12-18): `spec/v2.0/SPEC.md` and the JSON Schemas of `harbor-framework/atif` at `66dfa36` (tag `python-v2.0.0`). A snapshot is in `spec/v2.0/`. The published schemas at `https://atif.harborframework.com/schema/v2.0/` are byte-identical to it.
- **SDK**: `atif.validation.validate` from `sdks/python/src/atif` at the same commit. It is vendored by `adapters/atif-python/fetch.sh` and called through `adapters/atif-python/adapter.py`. It needs Python 3.12 or later and, since 2.0.0, pydantic (the `atif[pydantic]` extra): `adapters/atif-python/run.sh` runs it with `uv` and `pydantic==2.14.2`.
- **Suite**: 335 v2 cases.
  - 180 are generated cases that each break one rule (`tools/v2/gen_cases.py`).
  - 155 come from upstream (`tools/v2/import_upstream.py`), imported as *proposed* cases, each with an adjudication note:
    - the 70 v2 validation fixtures of the repository's own `conformance/` suite;
    - the spec's two example documents;
    - 83 v2 documents of the golden-pair suites: the inputs and expected outputs of `consolidation/`, `hydration/` and `reader/`, and the expected outputs of `migration/` (see [`upstream-conformance-suite.md`](upstream-conformance-suite.md)).
  - The suite's v1 cases are skipped, because the SDK's v1 reader is not claimed (below). Six v1 cases declare no known version, so they run on every adapter; the SDK rejects all six.
- **Command**: `target/…/atif-tck --cases cases --adapter atif-python=adapters/atif-python/run.sh --report reports/second-pass-atif-python.json`. The runner also runs the Lean oracle under the SDK's own answers to the open questions (`lean@atif-python`). The machine-readable result is [`second-pass-atif-python.json`](second-pass-atif-python.json).

## Field modifications

The final v2.0 replaced RC1's `truncated_fields` with `modified_fields`: each value is a `FieldModification` (`truncation`, `redactions`, `extensions`) with at least one key, `redactions` has at least one `RedactionInfo`, and `RedactionInfo.count` is at least 1. Nine cases cover it: upstream's three fixtures (`events/valid/field-modifications-and-redaction`, `events/invalid/empty-field-modification`, `events/invalid/invalid-redaction-info`) and six generated ones (`trajectories/valid/field-modifications`, and `empty-field-modification`, `empty-redactions`, `redaction-count-zero`, `redaction-strategy-empty` and `truncated-fields-renamed` under `trajectories/schema/`). The SDK passes all nine, with the expected rule.

## Summary

| v2 cases | pass | fail | skipped (interpretation) |
|---|---|---|---|
| 335 | 320 | **6** | 9 |

- **Every pass reported the expected rule ID.** The SDK reports upstream's rule slugs, and `spec/v2.0/rules.json` uses the same slugs, so the runner checked the reason for every rejection, not only the verdict.
- **Every warning matched the oracle's.** That covers `duplicate-event-id` and `chronology-inversion`, on every case the SDK passed.
- **No valid document was rejected.**
- **All six failures are documents the SDK accepts and the spec makes invalid.** Each one is also a disagreement with the oracle run under the SDK's own interpretations, so none of them depends on an open question.
- **All 155 upstream documents pass.**

What the adapter claims:

- **Versions:** `2.0`. The SDK also reads v1 documents (`format="v1_trajectory"`, with its own `v1-*` rule slugs). That reader is not claimed here, because its rule IDs are not this suite's `ATIF-*` IDs. The runner checks a rule ID only on adapters that claim a version from that rule's registry. So the five versionless v1 cases still check the SDK's verdict, but not its rule IDs.
- **Profiles:** `core`, `v2-events` and `v2-trajectories`.
- **Interpretations:** the answers are in `adapters/atif-python/adapter.py`. Each one was read from the SDK's source and then confirmed again for 2.0.0 by running the SDK on the nine cases that assume the other answer. On every one of those, the SDK gave the opposite of that case's expected verdict, as its declared answer predicts:

| question | SDK's answer | evidence |
|---|---|---|
| AMB-101 explicit `null` on a typed field | reject | `schema-violation` on `null-optional-field-absent` |
| AMB-102 `1.0` as an integer | accept | `_as_exact_int` accepts integral floats below 2^53; `integral-float-rejected` is valid |
| AMB-103 decimal-string integers | reject | `schema-violation` on `decimal-string-integer` |
| AMB-104 media type prefix must fit the part | reject | `invalid-content-part` on `media-prefix-ignored` |
| AMB-105 newer minor version | lenient | `newer-minor-strict` is valid |
| AMB-106 duplicate `event_id` | warn | `duplicate-event-id` is a WARNING |
| AMB-107 action-reference scope | step | `unresolved-action-ref` on `action-ref-elsewhere-in-trajectory` |
| AMB-108 duplicate environment names | reject | `invalid-environment-name` on `duplicate-env-names-accepted` |
| AMB-109 extension namespace syntax | reverse-DNS or URI | its namespace pattern |
| AMB-110 a step for an undeclared trajectory | reject | `step-before-trajectory` on `orphan-step-accepted` |

## Failures

### 1. `meta.manifest` is not checked against the body (5 cases)

SPEC.md, Document Header and Manifest:

> Every populated manifest field MUST agree with the corresponding body record.
>
> [Producers] MUST NOT inline large catalogs (`system_instructions`, `tools`, `skills`, `mcp_servers`, `subagents`).

The SDK checks the manifest's shape: its entries are validated as `SessionRecord`s and `TrajectoryRecord`s with every inner field optional. It does not compare an entry with the body, and it does not look for catalogs:

| case | the manifest says | the body says | expected rule |
|---|---|---|---|
| `manifest/status-disagrees` | trajectory `status: "running"` | `completed` | `manifest-mismatch` |
| `manifest/agent-model-disagrees` | a different `agent.model.name` | the real model | `manifest-mismatch` |
| `manifest/session-title-disagrees` | session `title: "Other"` | the real title | `manifest-mismatch` |
| `manifest/no-body-trajectory` | an entry for a trajectory | no such trajectory | `manifest-mismatch` |
| `manifest/inline-tools` | `agent.tools` inlined | (the same tools) | `manifest-inline-catalog` |

Upstream's conformance README applies exactly these invariants, but only when it compares a *consolidator's* output with the expected document (README, "Invariant-based `meta.manifest` comparison"). The validator never applies them, so a hand-written or third-party document whose manifest contradicts its body passes validation. Readers that trust the manifest as a preview, which is what it is for, then show the wrong status, model or title.

`manifest-mismatch` and `manifest-inline-catalog` are rules this suite adds, marked `"slug": "atif-tck"` in `spec/v2.0/rules.json`. The upstream registry has no slug for them, so an SDK fix would need to add slugs too.

### 2. A manifest in an events document is accepted (1 case)

`events/schema/manifest-in-events` puts `manifest: {}` on the line-1 `meta` of an events document. SPEC.md declares the field as `manifest?: DocumentManifest; // Optional ("trajectories" only)`. The JSON Schema does not encode that restriction: `DocumentMeta` allows `manifest` in both document types. The SDK follows the schema.

This is the weakest of the six findings, because the restriction is stated only in a comment in the normative TypeScript. Either the SDK should reject the field, or the schema should forbid it and the spec should say so in prose. Until then, any validator that follows the schema alone will differ from one that follows the TypeScript.

## Upstream fixtures

All 155 upstream v2 documents agree with the spec, as adjudicated in `cases/v2/upstream/manifest.json`; [`upstream-conformance-suite.md`](upstream-conformance-suite.md) reviews the whole upstream suite. Among the validation fixtures, the suite's fairness check (`atif-check-cases`) found five that needed changes before they could be used as cases. Neither change is a failure of the SDK:

- **Four fixtures depend on an open question without saying so.** Each verdict holds only under the answer the SDK happens to give, so each is imported with an `assumes`:

  | fixture | depends on |
  |---|---|
  | `events/valid/duplicate-event-id-warning` | AMB-106 = warn |
  | `events/valid/forward-compat-v2.1` | AMB-105 = lenient |
  | `events/invalid/cross-step-action-ref` | AMB-107 = step |
  | `events/invalid/explicit-null-typed-field` | AMB-101 = reject |

- **One fixture breaks two rules.** `trajectories/invalid/content-part-type-mismatch` lists `invalid-content-part`, but its image source also has neither `digest` nor `uri`, which the schema requires (`schema-violation`). A validator that stops at its first error could report only the second rule. The TCK's copy adds a `uri`, so the document breaks only the listed rule (see `REPAIRS` in `tools/v2/import_upstream.py`).

## What this run does not cover

- **Consolidation, hydration, migration and reader transformations.** The documents of these suites are validated (above), but the transformations themselves are not checked: the adapter protocol has no operation for them yet.
- **The SDK's v1 reader.** It is not claimed, as explained above.
- **Proof of the SDK.** What is proved is the suite: no correct v2 implementation fails any v2 case under any combination of v2 answers the case runs under (`Atif.Soundness.sound2`, see `PROOF.md`). The SDK itself is tested, not proved.
