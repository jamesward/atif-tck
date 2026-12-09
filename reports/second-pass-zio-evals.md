# Second pass: zio-evals after the compliance fixes

- **RFC**: `rfcs/0001-trajectory-format.md` (ATIF-v1.8), snapshot in `spec/`
- **zio-evals**: branch [`claude/atif-compliance`](https://github.com/jamesward/zio-evals/tree/claude/atif-compliance) at `49cf240`, on top of 0.5.0. It is not released yet. It was tested as `0.5.1-atif-SNAPSHOT`, built with `core/publishLocal`.
- **Suite**: the same 154 cases as the [first pass](first-pass-zio-evals.md)
- **Command**: `ZIO_EVALS_VERSION=0.5.1-atif-SNAPSHOT`, then the README "Quick start" command with `--adapter zio-evals=adapters/zio-evals/run.sh --emulate zio-evals:lean`. The round trip is `ZIO_EVALS_VERSION=… python3 tools/roundtrip.py "adapters/zio-evals/run.sh roundtrip" lean/.lake/build/bin/atif-lean`.

| adapter | pass | fail | skipped (version/profile/interpretation) |
|---|---|---|---|
| zio-evals 0.5.0 (first pass) | 108 | 10 | 36 (18 / 4 / 14) |
| **zio-evals, compliance branch** | **119** | **0** | 35 (18 / 4 / 13) |
| lean@zio-evals (oracle under the branch's interpretations) | 143 | 0 | 11 |

There are no failures against verified expectations, and no disagreements with the oracle run under zio-evals' own interpretations. The run exits 0.

## What changed in zio-evals

The commit is on the branch above. Its message explains each change, and `AtifSpec` gained two tests, *reads only JSON numbers where ATIF has numbers* and *requires the fields ATIF requires*. The project's full validation (`./sbta "Test / compile; testFull"`) passes: 25 suites, 0 failures.

| first-pass finding | fix | cases now passing |
|---|---|---|
| A1: numbers written as strings were read | `AtifJson` defines `Schema[Int]`, `Schema[Long]` and `Schema[Double]` that read the JSON value and accept only a `Json.Num`. The models' derived schemas pick them up, and `Content.scala` now imports them too, for `duration_sec`. | the 8 quoted-number cases |
| A2: missing `schema_version` accepted | `Trajectory.schemaVersion` has no default, so the decoder reports `.schema_version(missing)` | root/missing-schema-version |
| A3: missing tool-call `arguments` accepted | `ToolCall.arguments` has no default, so the decoder reports `…arguments(missing)` | tool-call/missing-arguments |
| B: `1.0` for an integer rejected, with a misleading error | the new integer schemas accept an integral number, as JSON Schema's "integer" does; `1.5` fails with `expected an integer, got 1.5` | valid/integral-float-step-id (now runs, since AMB-010 is `accept`) |

Error messages now name the problem. For example `.steps[1].source.user.step_id(expected an integer, got the string "2")`, where 0.5.0 said `expected ',' or '}' got '.'` for `1.0`.

**Source compatibility.** Code that built a `Trajectory` without `schemaVersion`, or a `ToolCall` without `arguments`, must now pass them: `AtifVersion.Current` and `Json.Obj()`. In zio-evals itself that was one main-code call site (`TranscriptTrajectory`) and three in tests. I chose that over keeping the defaults and checking presence separately: with zio-schema, a default on a field *is* the decoder's value for a missing field, so a required field can't safely have one. If 0.5.0 already has users who rely on the defaults, the release notes should say so, and the next version should be 0.6.0.

## Verification

- **Exactly the expected verdicts changed.** All 154 inputs were run through both versions. The 11 verdicts that changed are the 10 first-pass failures plus the AMB-010 case; no other verdict moved.
- **The declared interpretations still hold**, checked on every case: AMB-010 is now `accept`, and every other answer is unchanged. The adapter picks AMB-010 by version: `reject` for 0.5.0, `accept` after it.
- **The writer stays lossless.** In both versions, all 17 valid v1.8 documents without open questions round-trip through `Atif.decode`/`Atif.encode` with no lost, changed or added value, and every output passes the oracle. The 10 others in that set declare older versions, which zio-evals doesn't read.

## What is left (not failures)

1. **Only `ATIF-v1.8` is read** (first pass, E1). 18 cases are skipped for it, and zio-evals can't open the Harbor golden `hello-world-timeout` (v1.6), Harbor's examples and atif2otel fixtures (v1.7), or the RFC's own examples. The RFC doesn't require older versions to be read. But reading v1.0 to v1.7 would let the inspector open most published trajectories. It needs a decision on AMB-007, whether the declared version limits which fields are allowed, and the v1.6 rules for refs (`session_id`) and the root `session_id`.
2. **Open questions answered leniently:** date-only timestamps are accepted (AMB-009). Duplicate `tool_call_id`s (AMB-003) and dangling embedded refs (AMB-005) aren't checked, and negative token counts, costs and `total_steps` are allowed (AMB-012). Each is a defensible reading until the RFC decides. The strictest choices would be to require a date-time and reject negatives.
3. **No `filesystem` profile:** media files aren't checked to exist. That's a validator's job, not a reader's.
