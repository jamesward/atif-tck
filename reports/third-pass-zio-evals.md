# Third pass: zio-evals 0.7.0's ATIF v2 reader, and its v1 reader and upgrade

- **Spec**: ATIF v2.0, final (`spec/v2.0/`, `harbor-framework/atif` at `66dfa36`), and ATIF-v1.8 (`spec/v1.8/rfc-0001-trajectory-format.snapshot.md`).
- **zio-evals**: `com.jamesward::zio-evals:0.7.0` (tag [`v0.7.0`](https://github.com/jamesward/zio-evals/tree/v0.7.0), `d7d9b7f`). It reads v2 with `com.jamesward.zio_evals.atif.Atif.read` and v1 with `atif.v1.V1.decode`, and `atif.V1Upgrade` upgrades v1 to v2. Its README's "Breaking changes in 0.7.0" lists what changed for its users.
- **Adapter**: `adapters/zio-evals/adapter.scala`, pinned to the release in `adapters/zio-evals/VERSION` (0.7.0). It is the same as zio-evals' own adapter in its test sources (`core/src/test/scala/com/jamesward/zio_evals/atif/AtifTckAdapter.scala`, run by `core/src/test/atif-tck/run.sh`), which gave the same results on the build that became 0.7.0. It needs a JDK 23 or later: pass one to scala-cli with `SCALA_CLI_OPTS='--java-home <jdk>'`.
- **Suite**: the 556 cases of `cases/` (`cases/v1` and `cases/v2`), 335 of them v2.
- **Command**: `target/…/atif-tck --cases cases --adapter zio-evals=adapters/zio-evals/run.sh --report reports/third-pass-zio-evals.json`. The runner also runs the Lean oracle under zio-evals' own answers to the open questions (`lean@zio-evals`). The machine-readable result is [`third-pass-zio-evals.json`](third-pass-zio-evals.json).

| cases | pass | fail | skipped (interpretation / profile) |
|---|---|---|---|
| v2 (335) | **324** | **0** | 11 (11 / 0) |
| v1 and versionless (221) | **192** | **0** | 29 (25 / 4) |
| all (556) | **516** | **0** | 40 (36 / 4) |

There are no failures against verified expectations, and no disagreements with the oracle under zio-evals' own interpretations. The run exits 0.

## What changed since the second pass

zio-evals 0.6.0 read only ATIF-v1.8. 0.7.0 reads and writes ATIF v2, and reads every v1 version only to upgrade it to v2:

- **v2** (`Atif.read`): both document types, `.atif.jsonl` (trajectories) and `.atif-e.jsonl` (events). It checks each record against the normative schemas, and the rules that span records. For a trajectories document those are ordering, identity, contiguous step ids, Delta Mode prefixes, lineage cycles, `step_count` and the manifest. For an events document they are envelope ids, `seq`, branch targets, and the action ids and markers of each logical step, from Phase 1 and Phase 2 of stream consolidation.
- **v1** (`V1.decode`): the 0.6.0 reader, now accepting `ATIF-v1.0` through `ATIF-v1.8`, each read with the v1.8 model (AMB-007 `latest`). The 18 cases the second pass skipped for their version now run and pass. A tool definition's `function.strict` (OpenAI's) is now read, where 0.6.0 rejected it as an extra field. That fixes `v2/upstream/migration/v1.6-multimodal-tools-rl/input`.

The adapter reports no rule ids (`reports_rule_ids: false`), so the runner checked verdicts, not reasons.

## What zio-evals claims

- **Versions:** `1.0` to `1.8`, and `2.0`.
- **Profiles:** `core`, `multimodal`, `audio`, `subagents`, `v2-events` and `v2-trajectories`. It doesn't claim `filesystem`, because it reads media paths but doesn't check that the files exist, so 4 v1 cases are skipped.
- **Interpretations:** declared in `adapters/zio-evals/adapter.scala` (the same as zio-evals' `AtifTckAdapter.interpretations`).

| question | zio-evals | how | skipped cases |
|---|---|---|---|
| AMB-101 explicit `null` on a typed field | absent | its JSON codec reads `null` as an omitted field (`explicitNulls` decoding off), as for v1's AMB-013 | 2 |
| AMB-102 `1.0` as an integer | accept | `AtifJson`'s integer schemas take any integral JSON number | 1 |
| AMB-103 decimal-string integers | reject | the same schemas take only JSON numbers | 1 |
| AMB-104 media type fits the part type | reject | `MediaKind.fits` | 1 |
| AMB-105 names unknown to v2.0 in a newer minor | strict | every model rejects extra fields, and closed vocabularies are enums, in any minor version | 2 |
| AMB-106 repeated `event_id` | warn | deduplicated with a warning | 1 |
| AMB-107 action-marker scope in events documents | step | resolved in the logical step Phase 2 folds the event into | 1 |
| AMB-108 repeated environment names | reject | `Environments.check` | 1 |
| AMB-109 extension namespace | rdns-or-uri | `Namespace` (the TCK's modelled reading) | 0 |
| AMB-110 a step whose trajectory has no record | reject | `step-before-trajectory` | 1 |

The v1 answers are 0.6.0's (`spec/v1.8/ambiguities.md`), except AMB-007, which is now `latest` (8 cases assume `declared`). The other 17 skipped v1 cases assume answers 0.6.0 didn't share either. Each is listed in the second pass.

## Verification

- **Warnings match the oracle's.** The runner records warnings by rule id, which this adapter doesn't report, so they were compared directly. zio-evals and the oracle, run with zio-evals' answers to AMB-101 and AMB-105, were given each of the 335 v2 documents. They report the same warnings, at the same pointers, on every one: `chronology-inversion` and `duplicate-event-id`.
- **The writer keeps every value.** Each of the 119 valid v2 documents with no open question was read and written back with `Atif.encode`, through the adapter's `roundtrip` mode (`adapters/zio-evals/run.sh roundtrip <file>`). `tools/roundtrip.py` reads only v1 documents, so the v2 outputs were compared record by record. Every output passes the oracle, and none loses or changes a value.
  - 74 come back identical, record for record. Records were matched by type and id, because a trajectories document is written sessions first, then each trajectory followed by its steps.
  - The other 45 are events documents. Each gains only the derived `type` discriminators that the reader inferred: `ContentPart.type`, and `CanonicalAction.type` on a partial canonical action. An events document may carry them, and consolidation would fill them in.
- **Every valid v1 document upgrades to a valid v2 one.** All 58 valid v1 documents with no open question were upgraded and checked with the oracle. Every upgrade passes.
  - 9 upgrades warn `chronology-inversion` (a step's `start_time` before the previous one's). In each, a step's v1 timestamp has a `+02:00` offset that, normalized to UTC as the migration asks, falls before the step it follows. The inversion was already in the v1 document, and the RFC has no rule for it.
  - The check found one bug, fixed before the release. `valid/negative-cost` is valid v1, but v2's `cost_usd` has a minimum of 0, and the upgrade failed on it. A v1 metric that v2 can't hold is now kept under `extensions["com.harborframework.v1"].unpromoted_metrics`, by its v1 name. That covers a negative cost or count, and a cache count above the input count.
- **The upgrade against upstream's golden pairs.** zio-evals' upgrade was compared with the `expected.atif.jsonl` of upstream's `conformance/v2/migration/` on the spec's fields: lineage, agent, environments, final metrics, steps, content and actions. Extensions, the manifest and session records were left out, because the README there leaves converter-private keys to vary. 7 of the 11 pairs agree. The other four:
  - `forward-continuation-chain` and `continuation-cycle` need the files a `continued_trajectory_ref` links to. zio-evals upgrades one file on its own and records the reference.
  - `naive-timestamp-and-metric-alias` has a timestamp with a colon-less offset (`+0000`), which zio-evals' v1 reader rejects (AMB-009 `java-time`).
  - `v1.7-embedded-subagents` expects a `final_metrics`, derived by the SDK's hydration, on a trajectory whose v1 document has none. zio-evals doesn't derive one.
- **zio-evals' own tests** pass with its full validation (`./sbta "Test / compile; testFull"`): 26 suites, 0 failures. They include the spec's paired example, read and written back as both document types.

## What is left (not failures)

1. **Newer minor versions are read strictly (AMB-105).** A v2.1 document with a field, record type or enum value that v2.0 doesn't define is rejected. Reader Requirement 4 says readers SHOULD be lenient there, and MUST ignore unknown `DocumentMeta` fields and skip unknown record types. zio-evals derives its decoders from typed models that reject extra fields, so a lenient reader needs a second set of schemas.
2. **Events documents aren't consolidated.** They are read into a typed `EventsDocument` and checked, but not turned into a trajectories document, so the consolidation and hydration golden pairs aren't attempted.
3. **The upgrade works on one file at a time:** continuation chains and external subagent refs are recorded, not followed.
4. **No `filesystem` profile:** media files aren't checked to exist.
