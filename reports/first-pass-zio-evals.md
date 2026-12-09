# First pass: zio-evals' ATIF reader, checked against the RFC

- **RFC**: `rfcs/0001-trajectory-format.md` (ATIF-v1.8), snapshot in `spec/`
- **zio-evals**: `com.jamesward::zio-evals:0.5.0` (tag `v0.5.0`, `86f6e21`), `com.jamesward.zio_evals.atif.Atif.decode`, through `adapters/zio-evals/adapter.scala`
- **Suite**: the same 154 cases as the [Harbor first pass](first-pass-harbor.md)
- **Command**: see README "Quick start", with `--adapter zio-evals=adapters/zio-evals/run.sh --emulate zio-evals:lean`. The full machine-readable result is `reports/report.json`.

| adapter | pass | fail | skipped (version/profile/interpretation) |
|---|---|---|---|
| lean (oracle, default interpretations) | 146 | 0 | 8 |
| zio-evals | 108 | **10** | 36 (18 / 4 / 14) |
| lean@zio-evals (oracle under zio-evals' interpretations) | 142 | 0 | 12 |
| harbor, for comparison | 120 | 14 | 20 |

All 10 failures also appear in the *subject vs. oracle-under-subject's-interpretations* comparison, so they are bugs, not readings. Each was reproduced by calling `Atif.decode` directly, outside the adapter.

What zio-evals claims, and why cases were skipped:

- **Versions:** it reads only `ATIF-v1.8` (`AtifVersion`), so 18 cases whose documents declare v1.0, v1.5, v1.6 or v1.7 were skipped (see E1). The runner learned to skip these for this pass: a case now records the version its document declares, and an adapter's `spec_versions` decides whether it runs.
- **Profiles:** `core`, `multimodal`, `audio` and `subagents`, not `filesystem`. It reads media paths but doesn't check that the files exist, so 4 cases were skipped.
- **Interpretations:** its answers to the open questions are in `adapters/zio-evals/adapter.scala` and in the new zio-evals column of `spec/ambiguities.md`. Every answer was checked by running all 154 inputs through the adapter, skipped cases included. That check corrected two answers that a reading of the source got wrong: AMB-010 (`1.0` for an integer is rejected) and AMB-016 (duplicate keys are rejected).

## A. zio-evals bugs

### A1. Numbers written as JSON strings are accepted (8 cases)

| case | document has | RFC type | zio-evals |
|---|---|---|---|
| step/step-id-string | `"step_id": "2"` | Integer | valid, read as `2` |
| step/llm-call-count-string | `"llm_call_count": "1"` | Integer | valid |
| metrics/prompt-tokens-string | `"prompt_tokens": "100"` | Integer | valid |
| metrics/cost-string | `"cost_usd": "0.001"` | Float | valid |
| metrics/logprobs-strings | `["-0.1", …]` | Array of numbers | valid |
| audio/duration-string | `"duration_sec": "3.2"` | Float | valid |
| final-metrics/total-prompt-tokens-string | `"220"` | Integer | valid |
| final-metrics/total-cost-string | `"0.001"` | Float | valid |

**Cause.** zio-json's number decoders accept a number inside a string on purpose (`"\"1\"".fromJson[Int] == Right(1)`), and the codecs that zio-schema derives for `Int`, `Long` and `Double` fields use them. Even `" 10"`, with a leading space, is read as `10`.

**Impact.** This is the same bug as Harbor's A1, but narrower: zio-evals rejects `"step_id": true`, `"is_copied_context": "yes"` or `1`, and `"reasoning_effort": true`, all of which Harbor accepts. A file that only zio-evals and Harbor have read can still be rejected by stricter consumers. zio-evals' own writer always writes real numbers, so a round trip through zio-evals hides the producer's bug.

**Suggested fix.** In `AtifJson`, give the ATIF numeric fields schemas that decode from the JSON AST and accept only `Json.Num`, the way `untagged` already dispatches on the JSON kind. Either use opaque types (`TokenCount`, `UsdCost`), or `given Schema[Int]`/`Schema[Long]`/`Schema[Double]` imported where the models derive theirs. `AudioSource` in `Content.scala` doesn't import `AtifJson.given` today, so both files need it. A test per field with a quoted value would keep them strict.

### A2. A missing `schema_version` is accepted (root/missing-schema-version)

`schema_version` is Required (ATIF-ROOT-001), but `Trajectory.schemaVersion` defaults to `AtifVersion.Current`, and zio-schema fills a missing field from its default. A document without `schema_version` decodes as v1.8, and `Atif.encode` then writes it out *claiming* v1.8. Harbor has the same bug (its A2).

**Suggested fix:** make the field required on decode. For example, drop the default from the case class and keep the convenience in a smart constructor (`Trajectory.of(agent, steps, …)`) that fills in `AtifVersion.Current`.

### A3. A tool call without `arguments` is accepted (tool-call/missing-arguments)

`arguments` is Required, "can be empty (`{}`)" (ATIF-TC-003), but `ToolCall.arguments` defaults to `Json.Obj()`, so a tool call without it decodes. Harbor rejects this case. The writer always writes `"arguments": {}`, so only the reader is affected.

**Suggested fix:** the same as A2. No default for decoding, and a constructor for the convenience.

The three bugs share a pattern: a Scala default on a model field also becomes a default in its decoder. Any other defaulted field that ATIF marks Required would have the same problem. The other defaults (`Nil` for optional arrays, `None`) are fine, because those fields are optional.

## B. Interpretation differences (not bugs, but worth a decision)

- **AMB-010: `1.0` for an integer is rejected**, and the error is misleading: `.steps[0].source.user(expected ',' or '}' got '.')`. The schema-derived decoder stops reading the number at the `.`. Plain zio-json behaves differently: `"1.0".fromJson[Int] == Right(1)`. Rejecting is a defensible reading, but if the A1 fix moves numbers to `Json.Num`, decide AMB-010 on purpose then, and report it as "expected an integer".
- **AMB-009: date-only timestamps are accepted.** `Timestamp.parse` tries `OffsetDateTime`, then `LocalDateTime`, then `LocalDate`, so `"2025-10-11"` is a valid step timestamp. Harbor's `fromisoformat` accepts it too, but the oracle doesn't: the RFC says "ISO 8601 timestamp", which suggests a date-time. A space separator is rejected, as in the oracle.
- **AMB-012:** zio-evals rejects negative `llm_call_count` and `duration_sec`, but accepts negative token counts, costs and `total_steps`. Harbor's subset adds `total_steps`.
- **AMB-003, AMB-005:** duplicate `tool_call_id`s and dangling embedded refs aren't checked. The same holds for Harbor.

The oracle can't yet run zio-evals' answers to AMB-009 (`java-time`) or AMB-012, or its rejection of duplicate keys (AMB-016). No failing case depends on them, so the comparison isn't weakened.

## C. Compared with Harbor

- **Same bugs (9 cases):** the eight quoted-number cases (A1) and the missing `schema_version` (A2).
- **Harbor fails, zio-evals passes (4 cases):** `step/step-id-bool`, `step/is-copied-context-string`, `step/is-copied-context-int` and `step/reasoning-effort-bool`. zio-evals' types reject what Harbor's lax Pydantic coerces. Harbor's fifth remaining failure, media of embedded subagents, needs the `filesystem` profile, which zio-evals doesn't claim.
- **zio-evals fails, Harbor passes (1 case):** the missing `arguments` (A3).
- **Stricter, on open questions:** zio-evals rejects `NaN` (AMB-017) and duplicate keys (AMB-016). Harbor accepts both: `json.load` parses `NaN`, and keeps the last value of a duplicate key without notice.
- **Through types rather than checks:** unknown fields (`@rejectExtraFields`), agent fields on user and system steps (separate `Step` cases) and empty `steps` (`NonEmptyChunk`) are all rejected, as in Harbor.

## D. Harbor golden files and RFC examples

zio-evals reads all 7 Harbor golden files that declare v1.8, including the three with whole-run `final_metrics` (AMB-018), which it doesn't check. The other 7 candidates declare older versions; see E1.

## E. Scope findings

1. **Only v1.8 can be read.** zio-evals can't open Harbor's `hello-world-timeout` golden file (v1.6), Harbor's two task examples and both atif2otel fixtures (v1.7), or the RFC's own §IV and §VII examples (v1.5 and v1.7). The RFC doesn't say readers must accept older versions, so this isn't a conformance failure. But it limits the trajectory inspector: today most published ATIF files from Harbor-based agents are v1.6 or v1.7. Every version up to v1.8 only adds optional fields, so the v1.8 model could probably read them, with a version-gating decision (AMB-007) for fields that didn't exist yet.
2. **No `filesystem` check.** The RFC's media rules ("the file at `path` must exist") are a validator's concern, and zio-evals is a reader. It doesn't claim the profile, so this is expected.

## F. How far to trust these results

- All 10 failures were reproduced by calling `Atif.decode` directly: `scala-cli run adapters/zio-evals/repro.scala` decodes a minimal v1.8 document with each change, and prints whether it was accepted.
- The declared interpretations were checked against the behavior on every case, not only taken from the source.
- The suite only checks `Atif.decode`. `Atif.encode` was spot-checked (it writes `schema_version` and `arguments: {}`, and round-trips), but the producer-side rules have no cases yet.
- The caveats of the Harbor report's section D apply here too: the oracle and the generated cases come from one reading of the RFC.
