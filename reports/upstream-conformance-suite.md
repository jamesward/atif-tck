# Upstream's conformance suite, checked against the spec

- **Subject**: the `conformance/` directory of `harbor-framework/atif` at `66dfa36` (tag `python-v2.0.0`, the final v2.0 release), the suite upstream ships for ATIF v1.x and v2.0 implementations. It is fetched by `adapters/atif-python/fetch.sh` at the commit in `adapters/atif-python/PIN`.
- **Spec**: ATIF v2.0, final (`spec/v2.0/`: SPEC.md and the JSON Schemas at the same commit) and, for v1 documents, the ATIF RFC v1.8 (`spec/`).
- **Question**: is each document in upstream's suite valid or invalid according to the spec, and does that match what upstream says?
- **Method**: every document is imported as a *proposed* case with an adjudication note (`tools/v2/import_upstream.py`, `cases/v2/upstream/manifest.json`). The documents are then checked three ways:
  1. by the Lean oracle (`Atif.V1.Validate`, `Atif.V2.Check`);
  2. by the declarative specifications (`Atif.V1.Rules`, `Atif.V2.Rules`), which are compared with the oracle on each document and on mutations of the valid ones (`atif-check-cases`);
  3. for fairness: under every combination of answers to the open questions the case runs under, the document breaks exactly its expected rules. This is checked by `atif-check-cases`, and proved for every case by `Atif.Soundness.sound` (v1) and `Atif.Soundness.sound2` (v2).

## Summary

| suite | documents | imported | upstream's verdict holds | needs an `assumes` | left out |
|---|---|---|---|---|---|
| `v1/{valid,invalid}` | 53 | 53 | 53 | 8 | 0 |
| `v2/{events,trajectories}/{valid,invalid}` | 70 | 70 | 70 | 4 | 0 (1 repaired) |
| `v2/consolidation` (input and expected) | 46 | 45 | 45 | 1 | 1 |
| `v2/hydration` (input and expected) | 18 | 18 | 18, after an adjudication | 0 | 0 |
| `v2/migration` (v1 input, `refs/`, v2 expected) | 26 | 25 | 25 | 3 | 1 |
| `v2/reader` (input and expected) | 10 | 9 | 9 | 1 | 1 |
| total | 223 | 220 | 220 | 17 | 3 |

The spec's two example documents are imported too, and are valid, for 222 cases.

- **No document contradicts the spec on its verdict.** Where upstream states a verdict, the spec agrees with it. That covers the `valid/` and `invalid/` directories, `allow_invalid_input` and `allow_invalid_output`, and the reader suite's malformed inputs. Every other golden-pair document is valid.
- **Every invalid document's rule matches**, once upstream's coarse v1 slugs are mapped to the RFC's rules (below).
- **17 documents are valid or invalid only under one answer to an open question.** Upstream picks the answer without saying so. Each is imported with an `assumes`, so an implementation that answers differently is not failed by it.
- **Three hydration inputs need a reading the spec does not state.** A Delta child that omits `first_step_id` is valid only if its numbering may start where its parent's ends (below).
- **Three documents are left out**: two break more than one rule on purpose, and one needs a timestamp profile the oracle does not model.
- The oracle and the declarative specifications agree on all 222 documents, and on every mutation of the valid ones.

## Findings

### 1. Open questions upstream answers silently (17 documents)

Each of these documents is valid (or invalid) only under one answer to a question the spec leaves open (`spec/v1.8/ambiguities.md` for v1, `spec/v2.0/ambiguities.md` for v2). The fairness check found 15 of them: each was imported first without an `assumes` and reported as unfair under the other answer. The other two (`protojson-ints` and `tool-call-id-collision`) were found earlier, because the oracle's default answer gives them the opposite verdict.

| document | depends on | upstream's answer |
|---|---|---|
| `v1/invalid/audio-source-extra-field` | AMB-001 (unknown fields) | reject |
| `v1/invalid/image-source-extra-field` | AMB-001 | reject |
| `v1/invalid/tool-call-extra-field` | AMB-001 | reject |
| `v1/valid/audio-media-type-aliases-v1.8` | AMB-004 (audio MIME aliases) | accept the aliases |
| `v2/migration/v1.8-audio/input` | AMB-004 | accept the aliases |
| `v1/invalid/broken-v1.7-subagent-ref` | AMB-005 (dangling embedded ref) | reject |
| `v2/migration/v1.7-embedded-subagents/input` | AMB-006 (where an embedded ref resolves) | anywhere in the document; valid under `parent`, invalid under `root` |
| `v1/valid/subagent-ref-session-id-only-v1.6` | AMB-007 (declared version limits the rules) | yes |
| `v1/invalid/missing-session-id-v1.6` | AMB-007 | yes |
| `v1/invalid/audio-negative-duration` | AMB-012 (negative numbers) | reject a negative `duration_sec` |
| `v2/migration/tool-call-id-collision/input` | AMB-003 (`tool_call_id` uniqueness) | not checked |
| `v2/events/invalid/explicit-null-typed-field` | AMB-101 (explicit `null`) | reject |
| `v2/reader/protojson-ints/input` | AMB-103 (string-encoded integers) | reject (a strict validator) |
| `v2/events/valid/forward-compat-v2.1` | AMB-105 (newer minor version) | lenient |
| `v2/events/valid/duplicate-event-id-warning` | AMB-106 (duplicate `event_id`) | warn |
| `v2/consolidation/duplicate-event-id/input` | AMB-106 | warn |
| `v2/events/invalid/cross-step-action-ref` | AMB-107 (action-marker scope) | the marker's own step |

Recommendation: state these answers in the spec, or in the suite's README as upstream already does for duplicate keys and v1 timestamps. An implementer whose validator ignores unknown fields, or treats a repeated `tool_call_id` as an error, today cannot tell whether failing these fixtures is their bug or the suite's choice.

### 2. A Delta child without `first_step_id` (3 hydration inputs)

`hydration/delta-chain-and-child-order`, `preserve-existing` and `recompute-overwrite` each have a Delta child (`parent_steps_excluded: true`) with no `first_step_id`. Its steps continue the parent's numbering: steps 3 and 4 after a parent with steps 1 and 2. The hydrated outputs add `first_step_id: 3`.

SPEC.md, Record Ordering 6, says steps run contiguously "starting at `first_step_id`". The field table calls `first_step_id` *derived*, "`1` by default; `K` or `K+1` in Delta Mode". Read literally, an absent `first_step_id` means 1, and these inputs break `non-contiguous-step-id`. That is what the oracle first reported. But a Delta child exists to omit the parent's prefix, so a default of 1 contradicts Delta Mode whenever the prefix is non-empty. Derived fields are also what hydration fills in, so a pre-hydration document is expected to lack them.

Adjudication: when `first_step_id` is absent, a Delta child's numbering starts at its first step, and every other trajectory's at 1. The parent chain must still supply the omitted prefix. For a step-free child, that prefix is `1 .. first_step_id - 1`, or else `1 .. parent_step_id`, as in SPEC.md's Step ID invariance rule. Upstream's own validator (`sdks/python`) reads it the same way. The TCK's oracle and v2 specification were changed to match (`Atif.V2.Check`, `Atif.V2.Rules.stepNumbering`), and the three inputs are valid cases.

Recommendation: SPEC.md should say what an absent `first_step_id` means, in Record Ordering 6 rather than only in the field table.

### 3. Documents that break more than one rule (3)

An implementation may stop at its first violation. So a case that breaks two rules can fail a correct implementation that reports the other one. The TCK requires each invalid case to break exactly its expected rule.

- `v2/trajectories/invalid/content-part-type-mismatch` lists `invalid-content-part`. Its image source also has neither `digest` nor `uri`, which also breaks `schema-violation`. The TCK's copy adds a `uri` (`REPAIRS` in the import tool).
- `v2/consolidation/invalid-event-payload/input` breaks `invalid-envelope-id` and `schema-violation` on purpose: it tests a consolidator's recovery from several bad events. It is left out.
- `v2/reader/unknown-record-and-meta-field/input` breaks `invalid-record-type` and `unknown-field` on purpose. It is left out.

Upstream's runners check that the listed rules are a subset of what the validator reports. That catches a validator that misses the listed rule, but it never tells a fixture's author that the document breaks something else too.

### 4. v1 rule slugs are coarser than the RFC's rules

Upstream labels its 31 invalid v1 fixtures with ten `v1-*` slugs. For example, `v1-invalid-content-part` covers a misplaced `text` (ATIF-CP-002), a misplaced `source` (CP-003), a media type that doesn't fit the part type (CP-004), a bad image or audio media type (IMG-001, AUD-001) and a negative `duration_sec` (NUM-001). Every fixture breaks exactly one RFC rule, so the mapping is unambiguous (`V1_RULES` in `tools/v2/import_upstream.py`). But an implementation reporting upstream's slugs can't show *which* constraint it enforced. Recommendation: give each fixture the specific constraint in its `description` or in a finer slug.

### 5. Left out: archival v1 timestamps (1 document)

`v2/migration/naive-timestamp-and-metric-alias/input` uses timestamps like `2026-10-30` and `2026-10-30T12:06:00+0000`. Upstream's README says that archival v1 `Step.timestamp` accepts date-only values, a space separator and colon-less offsets. That is an answer to AMB-009 ("ISO 8601 timestamp", no profile given). The oracle models only the extended profile, under which the document breaks ATIF-STEP-004. So the case could not be checked as fair, and it is left out until AMB-009's archival answer is modelled.

## What this does not cover

- **The transformations.** The consolidation, hydration, migration and reader suites are golden pairs: they test that a consolidator, hydrator, migrator or lenient reader turns the input into the expected output. This review checks only that each document on its own has the verdict the spec gives it. It does not check that each `expected` document is the right result for its `input`; for example, it does not compare consolidated steps with the spec's Phase 1 and Phase 2 partition.
- **Diagnostics.** The `consolidation-*`, `migration-*` and `reader-*` rule slugs name diagnostics of those transformations, not validation rules, so they are not checked.
- **Questions the oracle does not vary.** A document whose verdict depends on AMB-009, AMB-013 to AMB-018 or AMB-109 without saying so would go unnoticed. That is how the timestamp document above was found: by reading upstream's README, not by the fairness check.
