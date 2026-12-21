# First pass: Go's `golang.org/x/exp/eval/trajectory/atif`, checked against the RFC

- **RFC**: `rfcs/0001-trajectory-format.md` (ATIF-v1.8), snapshot in `spec/`
- **Go**: `golang.org/x/exp/eval/trajectory/atif` at `golang.org/x/exp@7640f1e0f9bf` (2026-12-06), through `adapters/go/main.go`
- **Suite**: 154 cases. 140 are generated, single-rule cases. 14 are third-party documents, adjudicated in `cases/v1/candidates/adjudications.json`: Harbor's golden files, examples and atif2otel fixtures, and the RFC's own examples.
- **Command**: the runner (README "Quick start") with `--adapter lean=lean/.lake/build/bin/atif-lean --adapter go=adapters/go/run.sh --emulate go:lean --report reports/first-pass-go.json`. The round trip in section B is `python3 tools/roundtrip.py "adapters/go/run.sh roundtrip" lean/.lake/build/bin/atif-lean`. The machine-readable result is [`first-pass-go.json`](first-pass-go.json).

## What this package is

`atif` is a **data binding**: Go structs with `json` tags, plus one `UnmarshalJSON` for the "string or array of parts" union. It has no validation function, and its only test is a round trip of the Harbor golden files. The adapter therefore treats `json.Unmarshal` into `atif.Trajectory` succeeding as "valid". That is how a Go program using the package would find out that a file is unusable, and it isn't a validator's job.

So the results measure something different from a validator's. The useful questions are:
- Does the package reject what it cannot represent?
- Does it accept every valid document?
- Is what it *writes* valid ATIF?

| pass | fail | skipped (version/profile/interpretation) |
|---|---|---|
| 74 | **42** | 38 (0 / 16 / 22) |

Each of the 42 failures is also a disagreement with the Lean oracle run under the package's own answers to the open questions, with none inconclusive. Every one is a document the package accepts that the RFC makes invalid. No valid document is rejected, except where an open question decides (AMB-010, below).

What the package claims:

- **Versions:** all of them. It never reads `schema_version`, so it reads every version alike.
- **Profiles:** `core`, `multimodal` and `subagents`. `ContentPart` documents only `"text"` and `"image"`, and an audio part's `duration_sec` has no field (see B2), so `audio` isn't claimed. Neither is `filesystem`.
- **Interpretations:** its answers are in `adapters/go/main.go` and in the Go column of `spec/v1.8/ambiguities.md`. Every answer was checked by running all 154 inputs through the adapter, skipped cases included.

## A. Reader: what it accepts

### A1. It rejects every wrong JSON type (42 cases pass)

`encoding/json` is strict about types: `"step_id": "2"`, `true` or `2.5`, `"is_copied_context": "yes"` or `1`, `"cost_usd": "0.001"`, `"logprobs": ["-0.1"]` and every other type mismatch in the suite are rejected. The exceptions are fields typed `any` (A3).

### A2. Required fields are not enforced (20 cases)

A missing field decodes as Go's zero value, and nothing checks for it:

| case | missing | decodes as |
|---|---|---|
| v1/root/missing-schema-version | `schema_version` | `""` |
| v1/root/missing-agent | `agent` | `Agent{Name: "", Version: ""}` |
| v1/root/missing-steps | `steps` | `nil` |
| v1/agent/missing-name, v1/agent/missing-version | `name`, `version` | `""` |
| v1/step/missing-step-id | `step_id` | `0` |
| v1/step/missing-source | `source` | `""` |
| v1/step/missing-message, v1/step/message-null | `message` (or `null`) | empty `MessageContent` (`UnmarshalJSON` returns nil on `null`) |
| v1/tool-call/missing-id, v1/tool-call/missing-function-name | `tool_call_id`, `function_name` | `""` |
| v1/tool-call/missing-arguments | `arguments` | `nil` map |
| v1/observation/missing-results | `results` | `nil` |
| v1/content/missing-type | a part's `type` | `""` |
| v1/content/text-part-missing-text, v1/content/observation-content-bad-part | a text part's `text` | `""` |
| v1/content/image-part-missing-source, v1/content/image-missing-path | an image's `source` or `path` | `nil`, `""` |
| v1/subagent/missing-trajectory-id | an embedded subagent's `trajectory_id` | `""` |
| v1/ref/neither-id-nor-path | both of a ref's resolvers | `""`, `""` |

A program can't tell these from present-but-empty values afterwards, because most fields are plain `string`/`int`, not pointers. So it can't check them itself either. `LLMCallCount *int`, `IsCopiedContext *bool`, `FinalMetrics *FinalMetrics`, `Metrics *Metrics` and `Observation *Observation` are the exceptions.

### A3. Enumerations and value constraints are not checked (9 cases)

- `schema_version` accepts any string (`v1/root/unknown-schema-version`: `"ATIF-v2.0"`).
- `source` accepts any string (`v1/step/source-assistant`).
- A part's `type` accepts any string (`v1/content/unknown-type-video`), and `media_type` accepts any string too (`v1/content/image-bmp`).
- `timestamp` is a plain string: `v1/step/timestamp-not-a-date`, `-month-13` and `-feb-30` pass.
- `reasoning_effort` is typed `any`, so `true` passes (`v1/step/reasoning-effort-bool`).
- `tool_definitions` is `[]any`, so a string entry passes (`v1/agent/tool-definition-string`).

### A4. Cross-field rules are not checked (13 cases)

- **Step IDs:** must be sequential from 1; `step-ids-start-at-0`, `-gap` and `-duplicate` all pass.
- **`llm_call_count`:** may be negative, and a value of `0` may come with `metrics` or `reasoning_content` (ATIF-STEP-009, which decides SFT filtering).
- **`source_call_id`:** may name no tool call, or one from another step (`v1/observation/source-call-id-unknown`, `-other-step`).
- **Content parts:** a part may carry the other kind's field: `v1/content/image-part-with-text`, `v1/content/text-part-with-source`.
- **Refs:** a v1.8 ref with only `session_id` passes, which is the v1.7 breaking change (`v1/ref/session-id-only-v1.8`).
- **Embedded subagents:** duplicate `trajectory_id`s pass, and so do a subagent's own invalid step IDs (`v1/subagent/duplicate-trajectory-id`, `v1/subagent/embedded-invalid-step-ids`).

### A5. Keys match case-insensitively

`encoding/json` matches `"Schema_Version"`, `"STEPS"` and `"Step_ID"` to their fields. A document whose keys are all misspelled this way decodes as if they were right, and is written back with the right names. The suite has no case for this (AMB-001 covers unknown keys, and an unknown key is ignored here too). It is a reader-only leniency, but a JSON-Schema-based tool would reject such a file as missing every required field.

### Interpretation differences (not failures)

- **AMB-010:** `"step_id": 1.0` is rejected (`cannot unmarshal number 1.0 into … int`).
- **AMB-016:** for duplicate keys the last value wins, without notice.
- **AMB-017:** `NaN` is rejected.
- **AMB-001, -002, -003, -005, -008:** all accepted, because nothing is checked.

## B. Writer: what it marshals

Every one of the 27 valid documents without open questions round-trips to output the oracle accepts (`tools/roundtrip.py`), including all 12 Harbor documents. The losses are below. `cd adapters/go && go run ./repro` reproduces each one.

### B1. `omitempty` turns valid values into invalid output (3 ways)

| input (valid) | written | why it's invalid |
|---|---|---|
| a text part with `"text": ""` | `{"type":"text"}` | `text` is required on a text part (ATIF-CP-002) |
| a v1.6 document with `"session_id": ""` | no `session_id` | required up to v1.6 (ATIF-ROOT-002) |
| an embedded subagent with `"trajectory_id": ""` | no `trajectory_id` | required on embedded subagents (ATIF-SUB-002) |

A Go program that builds a `ToolCall` without setting `Arguments` writes `"arguments": null`, which is invalid (ATIF-TC-003). The field has no `omitempty` (correctly, since it's required), but a nil map marshals as `null`, not `{}`.

### B2. Data lost or changed on a round trip

- **Zero values disappear:** `"cached_tokens": 0`, `"total_cached_tokens": 0`, `"cost_usd": 0` and `"prompt_tokens": 0` are dropped, because `omitempty` on a plain `int`/`float64` can't tell zero from absent. "No cached tokens" becomes "unknown". This happens in 9 of the 12 Harbor documents: every golden file and one atif2otel fixture. ATIF's totals are optional, so the output stays valid, but the meaning changes.
- **Absent becomes empty:** an observation result without `content` is written with `"content": ""`. `message: []` is written as `""`.
- **Audio loses its duration:** an audio part's `duration_sec` has no field, so it is dropped (`v1/valid/multimodal-v1.8`). An audio part's `source` reuses `ImageSource`.

**Suggested fixes.** Use pointer types (`*int`, `*float64`, `*string`), or `omitzero` (Go 1.24) with types whose zero value means absent, for optional numbers and for fields that may legitimately be empty. Give `ContentPart.Text` no `omitempty`, or make it a `*string`. Default a nil `Arguments` to `{}` in a `MarshalJSON`. Add `DurationSec *float64` to the source type and document `"audio"` as a part type.

## C. Recommendations for the package

The package is honest about being "Go types and JSON unmarshaling logic", but its doc comment says it "implements" ATIF, and nothing tells a user that decoding succeeded on an invalid file. In order of value:

1. **The writer fixes in B,** so files written with the package are always valid ATIF.
2. **A `Validate() error`** (or `[]error`) on `Trajectory` for the required fields, enumerations and cross-field rules in A2 to A4. This suite's cases are plain JSON files with expected verdicts, so they could become its test data directly.
3. **Tell present-but-empty from absent** (pointers or `omitzero`) for `step_id`, `source`, `schema_version`, `agent.name` and `agent.version`, so that the check in item 2 is possible.

## D. How far to trust these results

- Every reader result comes straight from `json.Unmarshal`, so there is no adapter logic to doubt. Every writer finding is reproduced by `adapters/go/repro`.
- The declared interpretations were checked against the behavior on every case.
- The Lean oracle and the generated cases come from one reading of the RFC, so agreement between them is not independent evidence. The safeguards: every case cites a rule ID with its RFC text, and wherever the text does not decide, the case is attached to an open question instead of getting a single verdict.
