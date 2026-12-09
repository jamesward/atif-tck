# Second pass: zio-evals' ATIF reader, checked against the RFC

- **RFC**: `rfcs/0001-trajectory-format.md` (ATIF-v1.8), snapshot in `spec/`
- **zio-evals**: commit [`49cf240`](https://github.com/jamesward/zio-evals/commit/49cf240), not yet released. It was tested as `0.5.1-atif-SNAPSHOT`, built with `core/publishLocal`. `com.jamesward.zio_evals.atif.Atif.decode`, through `adapters/zio-evals/adapter.scala`.
- **Suite**: 154 cases. 140 are generated, single-rule cases. 14 are third-party documents, adjudicated in `cases/candidates/adjudications.json`: Harbor's golden files, examples and atif2otel fixtures, and the RFC's own examples.
- **Command**: `ZIO_EVALS_VERSION=0.5.1-atif-SNAPSHOT`, then the runner (README "Quick start") with `--adapter lean=lean/.lake/build/bin/atif-lean --adapter zio-evals=adapters/zio-evals/run.sh --emulate zio-evals:lean --report reports/second-pass-zio-evals.json`. The round trip is `python3 tools/roundtrip.py "adapters/zio-evals/run.sh roundtrip" lean/.lake/build/bin/atif-lean`, with the same `ZIO_EVALS_VERSION`. The machine-readable result is [`second-pass-zio-evals.json`](second-pass-zio-evals.json).

| pass | fail | skipped (version/profile/interpretation) |
|---|---|---|
| **119** | **0** | 35 (18 / 4 / 13) |

There are no failures against verified expectations, and no disagreements with the Lean oracle run under zio-evals' own answers to the open questions. The run exits 0.

What zio-evals claims, and why cases were skipped:

- **Versions:** it reads only `ATIF-v1.8` (`AtifVersion`), so 18 cases whose documents declare v1.0, v1.5, v1.6 or v1.7 were skipped (see "What is left").
- **Profiles:** `core`, `multimodal`, `audio` and `subagents`, not `filesystem`. It reads media paths but doesn't check that the files exist, so 4 cases were skipped.
- **Interpretations:** its answers to the open questions are in `adapters/zio-evals/adapter.scala` and in the zio-evals column of `spec/ambiguities.md`. Every answer was checked by running all 154 inputs through the adapter, skipped cases included.

## How the reader enforces ATIF

`AtifSpec` tests each of these: *reads only JSON numbers where ATIF has numbers* and *requires the fields ATIF requires*. The project's full validation (`./sbta "Test / compile; testFull"`) passes, with 25 suites and 0 failures.

| rule | how | cases |
|---|---|---|
| Integer and Float fields hold JSON numbers | `AtifJson` defines `Schema[Int]`, `Schema[Long]` and `Schema[Double]` that read the JSON value and accept only a `Json.Num`. The models' derived schemas pick them up, and `Content.scala` imports them too, for `duration_sec`. | the 8 quoted-number cases, such as `"step_id": "2"` and `"cost_usd": "0.001"` |
| `schema_version` is Required (ATIF-ROOT-001) | `Trajectory.schemaVersion` has no default, so the decoder reports `.schema_version(missing)` | root/missing-schema-version |
| a tool call's `arguments` is Required (ATIF-TC-003) | `ToolCall.arguments` has no default, so the decoder reports `…arguments(missing)` | tool-call/missing-arguments |
| AMB-010: an integral number such as `1.0` for an Integer | accepted, as JSON Schema's "integer" does; `1.5` fails with `expected an integer, got 1.5` | valid/integral-float-step-id |

Error messages name the problem, for example `.steps[1].source.user.step_id(expected an integer, got the string "2")`.

**Source compatibility.** Code that builds a `Trajectory` must pass `schemaVersion` (`AtifVersion.Current`), and code that builds a `ToolCall` must pass `arguments` (`Json.Obj()`). With zio-schema, a default on a field *is* the decoder's value for a missing field, so a field ATIF requires can't safely have one. The zio-evals README lists this under breaking changes.

## Verification

- **The declared interpretations hold**, checked on every case.
- **The writer is lossless.** All 17 valid v1.8 documents without open questions round-trip through `Atif.decode`/`Atif.encode` with no lost, changed or added value, and every output passes the oracle. The 10 others in that set declare older versions, which zio-evals doesn't read.

## What is left (not failures)

1. **Only `ATIF-v1.8` is read.** zio-evals can't open the Harbor golden `hello-world-timeout` (v1.6), Harbor's examples and atif2otel fixtures (v1.7), or the RFC's own examples (v1.5 and v1.7). The RFC doesn't require older versions to be read. But reading v1.0 to v1.7 would let the inspector open most published trajectories. It needs a decision on AMB-007, whether the declared version limits which fields are allowed, and the v1.6 rules for refs (`session_id`) and the root `session_id`.
2. **Open questions answered leniently:** date-only timestamps are accepted (AMB-009). Duplicate `tool_call_id`s (AMB-003) and dangling embedded refs (AMB-005) aren't checked, and negative token counts, costs and `total_steps` are allowed (AMB-012). Each is a defensible reading until the RFC decides. The strictest choices would be to require a date-time and reject negatives.
3. **No `filesystem` profile:** media files aren't checked to exist. That's a validator's job, not a reader's.
