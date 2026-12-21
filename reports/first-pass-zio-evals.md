# First pass: zio-evals' ATIF reader, checked against the RFC

- **RFC**: `rfcs/0001-trajectory-format.md` (ATIF-v1.8), snapshot in `spec/`
- **zio-evals**: `com.jamesward::zio-evals:0.5.0` (tag `v0.5.0`, `86f6e21`), `com.jamesward.zio_evals.atif.Atif.decode`, through `adapters/zio-evals/adapter.scala`
- **Suite**: 154 cases. 140 are generated, single-rule cases. 14 are third-party documents, adjudicated in `cases/v1/candidates/adjudications.json`: Harbor's golden files, examples and atif2otel fixtures, and the RFC's own examples.
- **Command**: `ZIO_EVALS_VERSION=0.5.0`, then the runner (README "Quick start") with `--adapter lean=lean/.lake/build/bin/atif-lean --adapter zio-evals=adapters/zio-evals/run.sh --emulate zio-evals:lean --report reports/first-pass-zio-evals.json`. The machine-readable result is [`first-pass-zio-evals.json`](first-pass-zio-evals.json).

| pass | fail | skipped (version/profile/interpretation) |
|---|---|---|
| 108 | **10** | 36 (18 / 4 / 14) |

Each of the 10 failures is also a disagreement with the Lean oracle run under zio-evals' own answers to the open questions. That comparison factors interpretation differences out, so these are bugs, not readings. Each was reproduced by calling `Atif.decode` directly, outside the adapter.

What zio-evals claims, and why cases were skipped:

- **Versions:** it reads only `ATIF-v1.8` (`AtifVersion`), so 18 cases whose documents declare v1.0, v1.5, v1.6 or v1.7 were skipped (see D1).
- **Profiles:** `core`, `multimodal`, `audio` and `subagents`, not `filesystem`. It reads media paths but doesn't check that the files exist, so 4 cases were skipped.
- **Interpretations:** its answers to the open questions are in `adapters/zio-evals/adapter.scala` and in the zio-evals column of `spec/v1.8/ambiguities.md`. Every answer was checked by running all 154 inputs through the adapter, skipped cases included. That check corrected two answers that a reading of the source got wrong: AMB-010 (`1.0` for an integer is rejected) and AMB-016 (duplicate keys are rejected).

## A. zio-evals bugs

### A1. Numbers written as JSON strings are accepted (8 cases)

| case | document has | RFC type | zio-evals |
|---|---|---|---|
| v1/step/step-id-string | `"step_id": "2"` | Integer | valid, read as `2` |
| v1/step/llm-call-count-string | `"llm_call_count": "1"` | Integer | valid |
| v1/metrics/prompt-tokens-string | `"prompt_tokens": "100"` | Integer | valid |
| v1/metrics/cost-string | `"cost_usd": "0.001"` | Float | valid |
| v1/metrics/logprobs-strings | `["-0.1", …]` | Array of numbers | valid |
| v1/audio/duration-string | `"duration_sec": "3.2"` | Float | valid |
| v1/final-metrics/total-prompt-tokens-string | `"220"` | Integer | valid |
| v1/final-metrics/total-cost-string | `"0.001"` | Float | valid |

**Cause.** zio-json's number decoders accept a number inside a string on purpose (`"\"1\"".fromJson[Int] == Right(1)`), and the codecs that zio-schema derives for `Int`, `Long` and `Double` fields use them. Even `" 10"`, with a leading space, is read as `10`.

**Impact.** A producer that writes these values passes zio-evals, and stricter consumers, such as any JSON-Schema-based tool, then reject the file. zio-evals' own writer always writes real numbers, so a round trip through zio-evals hides the producer's bug. Only numbers are affected: other wrong types are rejected, including `"step_id": true`, `"is_copied_context": "yes"` or `1`, and `"reasoning_effort": true`.

**Suggested fix.** In `AtifJson`, give the ATIF numeric fields schemas that decode from the JSON AST and accept only `Json.Num`, the way `untagged` already dispatches on the JSON kind. Either use opaque types (`TokenCount`, `UsdCost`), or `given Schema[Int]`/`Schema[Long]`/`Schema[Double]` imported where the models derive theirs. `AudioSource` in `Content.scala` doesn't import `AtifJson.given` today, so both files need it. A test per field with a quoted value would keep them strict.

### A2. A missing `schema_version` is accepted (v1/root/missing-schema-version)

`schema_version` is Required (ATIF-ROOT-001), but `Trajectory.schemaVersion` defaults to `AtifVersion.Current`, and zio-schema fills a missing field from its default. A document without `schema_version` decodes as v1.8, and `Atif.encode` then writes it out *claiming* v1.8.

**Suggested fix:** make the field required on decode. For example, drop the default from the case class and keep the convenience in a smart constructor (`Trajectory.of(agent, steps, …)`) that fills in `AtifVersion.Current`.

### A3. A tool call without `arguments` is accepted (v1/tool-call/missing-arguments)

`arguments` is Required, "can be empty (`{}`)" (ATIF-TC-003), but `ToolCall.arguments` defaults to `Json.Obj()`, so a tool call without it decodes. The writer always writes `"arguments": {}`, so only the reader is affected.

**Suggested fix:** the same as A2. No default for decoding, and a constructor for the convenience.

The three bugs share a pattern: a Scala default on a model field also becomes a default in its decoder. Any other defaulted field that ATIF marks Required would have the same problem. The other defaults (`Nil` for optional arrays, `None`) are fine, because those fields are optional.

## B. Interpretations (not bugs, but worth a decision)

- **AMB-010: `1.0` for an integer is rejected**, and the error is misleading: `.steps[0].source.user(expected ',' or '}' got '.')`. The schema-derived decoder stops reading the number at the `.`. Plain zio-json behaves differently: `"1.0".fromJson[Int] == Right(1)`. Rejecting is a defensible reading, but if the A1 fix moves numbers to `Json.Num`, decide AMB-010 on purpose then, and report it as "expected an integer".
- **AMB-009: date-only timestamps are accepted.** `Timestamp.parse` tries `OffsetDateTime`, then `LocalDateTime`, then `LocalDate`, so `"2025-10-11"` is a valid step timestamp. The oracle rejects it by default: the RFC says "ISO 8601 timestamp", which suggests a date-time. A space separator is rejected.
- **AMB-012:** negative `llm_call_count` and `duration_sec` are rejected, but negative token counts, costs and `total_steps` are accepted.
- **AMB-003, AMB-005:** duplicate `tool_call_id`s and dangling embedded refs aren't checked.
- **AMB-016, AMB-017:** duplicate keys and `NaN` are rejected.
- **AMB-001, AMB-002, AMB-008:** rejected through types rather than checks: unknown fields (`@rejectExtraFields`), agent-only fields on user and system steps (separate `Step` cases) and empty `steps` (`NonEmptyChunk`).

The oracle can't yet run zio-evals' answers to AMB-009 (`java-time`) or AMB-012, or its rejection of duplicate keys (AMB-016). No failing case depends on them, so the comparison isn't weakened.

## C. Third-party documents

zio-evals reads all 7 Harbor golden files that declare v1.8, including the three with whole-run `final_metrics` (AMB-018), which it doesn't check. The other 7 third-party documents declare older versions; see D1.

## D. Scope findings

1. **Only v1.8 can be read.** zio-evals can't open Harbor's `hello-world-timeout` golden file (v1.6), Harbor's two task examples and both atif2otel fixtures (v1.7), or the RFC's own §IV and §VII examples (v1.5 and v1.7). The RFC doesn't say readers must accept older versions, so this isn't a conformance failure. But it limits the trajectory inspector: today most published ATIF files from Harbor-based agents are v1.6 or v1.7. Every version up to v1.8 only adds optional fields, so the v1.8 model could probably read them, with a version-gating decision (AMB-007) for fields that didn't exist yet.
2. **No `filesystem` check.** The RFC's media rules ("the file at `path` must exist") are a validator's concern, and zio-evals is a reader. It doesn't claim the profile, so this is expected.

## E. How far to trust these results

- All 10 failures were reproduced by calling `Atif.decode` directly: `scala-cli run adapters/zio-evals/repro.scala` decodes a minimal v1.8 document with each change, and prints whether it was accepted.
- The declared interpretations were checked against the behavior on every case, not only taken from the source.
- The suite only checks `Atif.decode`. `Atif.encode` was spot-checked (it writes `schema_version` and `arguments: {}`, and round-trips), but the producer-side rules have no cases yet.
- The Lean oracle and the generated cases come from one reading of the RFC, so agreement between them is not independent evidence. The safeguards: every case cites a rule ID with its RFC text, and wherever the text does not decide, the case is attached to an open question instead of getting a single verdict.
