# First pass: Harbor's validator and golden files, checked against the RFC

- **RFC**: `rfcs/0001-trajectory-format.md` (ATIF-v1.8), snapshot in `spec/`
- **Harbor**: `harbor-framework/harbor@7092ff0baa2fc6a7f094b83306de7ab616d03f02`, vendored validator, pydantic 2.14.2
- **Suite**: 154 cases. 140 are generated, single-rule cases; 14 are candidates: Harbor's golden files, examples and atif2otel fixtures, plus the RFC's own examples.
- **Command**: the runner (README "Quick start") with `--adapter lean=lean/.lake/build/bin/atif-lean --adapter harbor=adapters/harbor/run.sh --emulate harbor:lean --report reports/first-pass-harbor.json`. The machine-readable result is [`first-pass-harbor.json`](first-pass-harbor.json).

| pass | fail | skipped (profile/interpretation) |
|---|---|---|
| 120 | **14** | 20 |

Each of the 14 failures is also a disagreement with the Lean oracle run under Harbor's own answers to the open questions. That comparison factors interpretation differences out, so these are bugs, not readings. Each was reproduced with Harbor's own `TrajectoryValidator`, outside the adapter.

## A. Harbor validator bugs

### A1. Type coercion: the validator accepts values whose JSON type contradicts the RFC (12 cases)

Harbor's Pydantic models run in lax mode, so Pydantic converts values instead of rejecting them:

| case | document has | RFC type | Harbor |
|---|---|---|---|
| v1/step/step-id-string | `"step_id": "2"` | Integer | valid, re-serialized as `2` |
| v1/step/step-id-bool | `"step_id": true` | Integer | valid |
| v1/step/is-copied-context-string | `"is_copied_context": "yes"` | Boolean | valid, re-serialized as `true` |
| v1/step/is-copied-context-int | `"is_copied_context": 1` | Boolean | valid |
| v1/step/llm-call-count-string | `"llm_call_count": "1"` | Integer | valid |
| v1/step/reasoning-effort-bool | `"reasoning_effort": true` | String \| Float | valid |
| v1/metrics/prompt-tokens-string | `"prompt_tokens": "100"` | Integer | valid |
| v1/metrics/cost-string | `"cost_usd": "0.001"` | Float | valid |
| v1/metrics/logprobs-strings | `["-0.1", …]` | Array of numbers | valid |
| v1/audio/duration-string | `"duration_sec": "3.2"` | Float | valid |
| v1/final-metrics/total-prompt-tokens-string | `"220"` | Integer | valid |
| v1/final-metrics/total-cost-string | `"0.001"` | Float | valid |

**Impact.** A producer that writes these values passes the reference validator, and stricter consumers, such as any JSON-Schema-based tool, then reject the file. Harbor's own `to_json_dict()` silently "repairs" the values, so a round-trip through Harbor hides the producer's bug. `is_copied_context: "yes"` is the most serious case: it decides whether SFT pipelines drop a step (a MUST in the RFC).

**Suggested fix.** Add `"strict": True` to each model's `model_config`, or validate with `Trajectory.model_validate_json(text, strict=True)`. Strict mode also rejects `1.0` for an Integer field, which settles AMB-010 one way. The RFC should say which.

### A2. A missing `schema_version` is accepted (v1/root/missing-schema-version)

`schema_version` is Required in the RFC, but `Trajectory.schema_version` has `default="ATIF-v1.8"`, so a document without it validates. It is then re-serialized *claiming* v1.8. **Fix:** `default=...`.

### A3. Media files of embedded subagents are never checked (v1/filesystem/image-missing-in-embedded-subagent)

`TrajectoryValidator._validate_image_paths` walks only the root's `steps`. Images and audio referenced from `subagent_trajectories[*]` are not checked, although the RFC says each embedded subagent follows "the same schema and validation rules as the parent". **Fix:** recurse into `subagent_trajectories`.

## B. Harbor golden files

All 12 Harbor documents are **valid** ATIF under both the oracle and Harbor (see `cases/v1/candidates/adjudications.json`). Three of them carry the same consistency warning:

| file | `final_metrics` prompt/completion | this file's step sums | difference |
|---|---|---|---|
| hello-world-context-summarization.trajectory | 7802 / 1030 | 6502 / 690 | = the three summarization subagent files (700+100+500 / 120+20+200) |
| …-linear-history.trajectory.cont-1 | 7802 / 1030 | 4250 / 530 | totals for the whole run, repeated in a continuation segment |
| hello-world-timeout.trajectory | 982 / 145 | 882 / 115 | one 100/30 LLM call with no step (the timed-out turn) |

The RFC defines `total_prompt_tokens` as the "sum of all prompt tokens across all steps in the trajectory". Harbor's totals are clearly *the run's LLM usage*, including delegated subagents and earlier segments. Both readings are defensible, but they give different numbers for the same run, so a consumer cannot interpret the field without knowing which one the producer used. This is recorded as **AMB-018**. The RFC should pick one (or add a separate field for run totals).

`hello-world-context-summarization-linear-history.trajectory.cont-1` marks its four carried-over steps with `is_copied_context: true`, as the RFC requires.

## C. RFC findings

1. **The §IV example breaks two SHOULDs.** In step 3 there are 37 `completion_token_ids`, but `completion_tokens` is 44 and there are 44 `logprobs` (ATIF-MET-W01, -W02).
2. **The §VII example contains a ref that resolves to nothing.** `{"trajectory_id": "compact-001", "trajectory_path": null}` is an embedded-form ref, and nothing embeds `compact-001`. Either the example is incomplete, or dangling embedded refs are allowed (AMB-005). Harbor does not check ref resolution at all.
3. **Root or parent?** Embedded refs resolve against "the root's `subagent_trajectories`" (line 92) or "the parent's" (lines 99, 360, 367). These differ for nested subagents (AMB-006). Cases for both readings exist (`ref/nested-ref-to-root-sibling-*`).
4. **`is_copied_context` is missing from the version history.** Harbor's docstring says v1.5 (AMB-011).
5. **Does the declared version matter?** Harbor validates every document against v1.8, whatever its `schema_version`. So an `ATIF-v1.6` file without `session_id` (Required in v1.6) passes, and so does an `ATIF-v1.5` file with audio. The RFC does not say whether the declared version limits which fields and rules apply (AMB-007).
6. **Other undecided points** (spec/v1.8/ambiguities.md): unknown fields (AMB-001), agent-only fields on other steps (AMB-002), how widely `tool_call_id` must be unique (AMB-003; Harbor accepts two identical ids in one step), audio MIME aliases, casing and whitespace at validation time (AMB-004; Harbor accepts `" AUDIO/WAV "`), empty `steps` (AMB-008), the ISO 8601 profile (AMB-009; Harbor uses Python's `fromisoformat`, which accepts `2025-10-11` and a space separator), `NaN` literals (AMB-017; Harbor accepts them via `json.load`).

## D. How far to trust these results

- The Lean oracle and the generated cases come from one reading of the RFC, so agreement between them is not independent evidence. The safeguards: every case cites a rule ID with its RFC text, and wherever the text does not decide, the case is attached to an open question instead of getting a single verdict.
- All Harbor failures above were reproduced by calling Harbor directly.
- The adjudications of the golden files are a first pass (status `proposed`) and need maintainer review.
- Not yet covered: duplicate JSON keys (AMB-016), consumer semantics beyond `sft_filter` (context reconstruction, ATIF-CTX-001), producer rules, and proofs that the Lean checker is complete with respect to `Atif.V1.Spec` (today each check decides a `Prop` element by element; the overall theorem `validate = [] ↔ Valid` is not proved).
