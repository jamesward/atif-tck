# Open questions in the ATIF RFC (v1.8)

These are points where the RFC text does not decide whether a document is valid. The suite never quietly picks an answer:
- a case whose expected result depends on one of these lists the question in `assumes`, with the answer it takes, for example `AMB-001=reject`;
- each adapter states its own answers in `capabilities`;
- the runner reports such cases as *depends on interpretation* rather than pass/fail when the adapter's answer differs.

`Harbor` gives the behavior of the reference validator at the pinned commit (see `adapters/harbor/PIN`); `Lean default` gives the oracle's default.

| ID | Question | Text in the RFC | Harbor | Lean default |
|---|---|---|---|---|
| AMB-001 | Are fields the RFC does not define (unknown keys) invalid, or ignored? | Silent. Every object has an `extra` field "for custom metadata not covered by the core schema", which suggests a closed schema. | reject (`extra="forbid"`) | reject |
| AMB-002 | Is an agent-only field (`model_name`, `reasoning_effort`, `reasoning_content`, `tool_calls`, `metrics`) on a `system`/`user` step invalid, or just meaningless? | "Only applicable when source is \"agent\"" | reject | reject |
| AMB-003 | How widely must `tool_call_id` be unique: within a step, within a trajectory, or not checked at all? | "Unique identifier for this specific tool call" | not checked | step |
| AMB-004 | Should a *validator* accept the audio MIME aliases (`audio/mp3`, …) that *consumers* "SHOULD accept and normalize"? What about other casings or surrounding whitespace? | Alias table is SHOULD-level and aimed at consumers | accepts aliases, and also changes case and trims whitespace (`" AUDIO/WAV "` passes) | accept the listed aliases only, exact case |
| AMB-005 | Is an embedded-form ref (`trajectory_id` with no `trajectory_path`) that matches no entry in `subagent_trajectories` invalid? | "MUST set at least one ... so it is resolvable"; resolution is described, but a dangling ref is not stated to be invalid | not checked | reject |
| AMB-006 | Embedded refs resolve against the **root's** `subagent_trajectories` (line 92) or the **parent's** (lines 99, 360, 367)? They differ for nested subagents. | contradictory | n/a (AMB-005 unchecked) | parent (the trajectory that contains the ref's step) |
| AMB-007 | Does the declared `schema_version` limit which fields and rules apply? (e.g. a `ATIF-v1.6` file without `session_id`; a `ATIF-v1.5` file that contains audio) | Version history describes when each field was added; no statement on how to validate older versions | No. Validates every version against v1.8 rules | Yes. Validates against the declared version |
| AMB-008 | Is an empty `steps` array valid? | Silent | reject (`min_length=1`) | accept |
| AMB-009 | Which ISO 8601 profile does `timestamp` use? Date-only, space separator, basic format (`20251011T103000`), no zone? | "ISO 8601 timestamp" | Python `datetime.fromisoformat` (accepts space separator, date only, basic format, …) | extended-format date-time, `T` separator, optional fraction, optional zone |
| AMB-010 | Does an integral JSON number written with a fraction (`1.0`) count as "Integer"? | Silent; JSON Schema says yes | yes, by Pydantic lax coercion (which also accepts `"1"`, see FINDINGS) | yes (integral value), strings never |
| AMB-011 | In which version was `is_copied_context` introduced? | Missing from the RFC version history | "Added in ATIF-v1.5" (model docstring) | treated as available in all versions |
| AMB-012 | May token counts, costs, `duration_sec`, `total_steps` be negative? | Silent | rejects negative `total_steps`, `duration_sec`, `llm_call_count`; allows other negatives | allow (only `llm_call_count` is constrained, by "non-negative" semantics) |
| AMB-013 | Is `null` on an optional field the same as leaving it out? | Not stated, but the Section VII example uses `"trajectory_path": null` | yes | yes |
| AMB-014 | When a ref sets both `trajectory_id` and `trajectory_path`, must they point at the same trajectory? | "consumers MAY choose either" | not checked | not checkable (external) |
| AMB-015 | Does "ordinal index (starting from 1)" mean the step_ids must be exactly 1, 2, …, n? | "Ordinal index of the turn (starting from 1)" | yes | yes |
| AMB-016 | Are objects with duplicate keys invalid? | Silent; RFC 8259 says names SHOULD be unique | last value wins, without notice (`json.loads`) | not yet checked (TODO) |
| AMB-017 | Are `NaN` / `Infinity` literals acceptable? They are not JSON. | JSON-based format | accepted (`json.loads`) | rejected (not JSON) |
| AMB-018 | Do `final_metrics` totals cover only this document's steps, or the whole run, including delegated subagents and earlier continuation segments? | "Sum of all prompt tokens across all steps in the trajectory" | the whole run: in the golden files, totals = own steps + summarization subagents (7802 = 6502 + 700 + 100 + 500), and a continuation segment repeats the run's cumulative totals | warn (ATIF-FM-W01) when totals differ from this document's step sums; never fails |
