# ATIF TCK

A conformance suite (technology compatibility kit) for the [Agent Trajectory Interchange Format](spec/v1.8/rfc-0001-trajectory-format.snapshot.md) (ATIF, RFC 0001 in `harbor-framework/harbor`). It targets ATIF-v1.8 and [ATIF v2.0](spec/v2.0/SPEC.snapshot.md) (final, released 2026-12-18 in `harbor-framework/atif`), and every case states which version it applies to. v2 is a separate format, newline-delimited JSON in two document types (events and trajectories), so it has its own rules, open questions and cases beside v1's.

It has four parts:

| Part | Path | What it is |
|---|---|---|
| Rules and open questions | `spec/v1.8/rules.json`, `spec/v1.8/ambiguities.md`; `spec/v2.0/` | Every normative statement in the RFC gets a stable ID (`ATIF-STEP-003`, …). Points the RFC leaves undecided are numbered open questions (`AMB-001`, …), and the suite never quietly picks an answer for them. v2 rules use the kebab-case slugs of upstream's own conformance suite (`non-contiguous-step-id`, …), and v2 open questions are `AMB-101` onward. |
| Cases | `cases/**/manifest.json` | Plain data in any language: an input document, its expected verdict, the rules it exercises, and the answers to open questions that verdict assumes. |
| Lean oracle | `lean/` | A Lean 4 model of the RFC. Cross-field rules are written as `Prop`s, and the checker decides those same `Prop`s. RFC claims are proved as theorems, for example "every resolvable pre-v1.7 ref stays valid in v1.7" and "a `session_id`-only ref breaks". It can run under any combination of answers to the open questions. `lean/Atif/V2/` is the v2 checker, its schema tables generated from the normative JSON Schemas and `atif.proto`. |
| Runner | `src/main/scala/` | Scala 3 + [Kyo](https://getkyo.io) compiled with Scala Native, with the Lean oracle linked in. It drives any number of adapters, compares their verdicts with the expectations, with the oracle and with each other, and writes a JSON report. |

An implementation joins the suite by writing an **adapter**: a small program that speaks a JSON-lines protocol on stdin/stdout (`protocol/adapter-protocol.md`). Nothing has to be linked into the runner.

## How expected verdicts are established

Neither Harbor (the reference implementation) nor its golden files are treated as truth. Every expectation is checked against the RFC text:

1. **Generated cases** (`cases/v1/generated`, from `tools/v1/gen_cases.py`). Each one is a known-good document with exactly one rule broken. It cites the rule ID and lists the open questions its verdict depends on.
2. **Candidates** (`cases/v1/candidates`, from `tools/v1/import_candidates.py`). These are third-party documents: Harbor's golden files, its examples, its atif2otel fixtures, and the RFC's own examples. They come in without an expected verdict. Each is adjudicated against the RFC in `cases/v1/candidates/adjudications.json`. Status `proposed` means it is waiting for maintainer review.
3. **v2 cases** (`cases/v2`). `tools/v2/gen_cases.py` generates single-rule cases from two known-good documents, one of each type. `tools/v2/import_upstream.py` imports every document of upstream's own `conformance/` suite (its v1 and v2 validation fixtures, and the inputs and outputs of its consolidation, hydration, migration and reader pairs) and the spec's two examples as *proposed* cases, each with an adjudication note; upstream's expectations are not trusted until checked ([report](reports/upstream-conformance-suite.md)).
4. **Triangulation.** The runner runs the implementation under test, the Lean oracle, and the Lean oracle *under the implementation's own declared interpretations* (`--emulate`). Where the implementation disagrees with that last run, interpretation differences have been factored out, so what is left is a bug in the implementation, the oracle, or the case. Each one is adjudicated.

**The suite is proved sound: no correct implementation can fail it.** `lean/Atif/V1/Rules.lean` states every validator rule as one condition on one place in a document, written to be checked line by line against the RFC. `lean/Soundness/V1/Theorem.lean` proves, against that specification, that no implementation giving its verdicts can fail any case, under any answers to the open questions the runner doesn't skip the case for (31,104 combinations): every case's document breaks exactly its one expected rule, or none for a valid case. An implementation may stop at its first violation. What the proof trusts: that the specification reads the RFC correctly, the JSON parser, that the runner's scoring and skipping match their Lean statements, and the Lean compiler, which decides the per-case part by evaluation (`native_decide`). The oracle's checker is compared with the specification on every case and on every one-field mutation of every case. [PROOF.md](PROOF.md) has the details: what is proved, what it trusts, its limits, and how implementations could be proved correct.

**The v2 suite is proved sound the same way**, against `lean/Atif/V2/Rules.lean` (`lean/Soundness/V2/Theorem.lean`), under each of the 512 combinations of v2 answers the oracle models. The v2 checker is compared with that specification on every v2 case and on field and line mutations of the valid ones.

The oracle and the generated cases come from the same reading of the RFC, so agreement between them is not proof. The independent checks are the RFC citations on every case and the adjudications. Wherever the RFC itself is unclear, the case is attached to an open question instead of being given a verdict.

## Download

[Releases](https://github.com/jamesward/atif-tck/releases) have a single binary for Linux x64 (glibc) and macOS (Apple silicon), with the Lean oracle linked in, and the cases built in:

```bash
chmod +x atif-tck-linux-x64                   # or atif-tck-macos-arm64
./atif-tck-linux-x64 --adapter mine='./my-adapter'
```

The binary extracts its cases to a cache directory named by their SHA-256 (`$XDG_CACHE_HOME`, else `~/.cache`, or `~/Library/Caches` on macOS, under `atif-tck/`), checks them against the built-in copy on every run, and prints where they are; reports name the suite as `built-in sha256:…`. Each binary carries the cases of its release, so upgrading the binary upgrades the cases. To run other cases, pass `--cases DIR`; the release also has them as `atif-tck-cases-<version>.zip`.

The binary statically includes third-party software (Lean runtime, GMP, libuv, libc++ on Linux, Scala Native, Kyo and others); their licenses are in `THIRD-PARTY-NOTICES`, also attached to each release.

macOS quarantines a binary downloaded with a browser; clear it with `xattr -d com.apple.quarantine atif-tck-macos-arm64` (downloads with `curl` or `gh` are not quarantined).

Check a download against the release's `SHA256SUMS`, or with `gh attestation verify <file> --repo jamesward/atif-tck`.

To build from source, work on the suite, or run the adapters in this repository, see [DEV.md](DEV.md).

## Agent instructions

These instructions are for a coding agent asked to check an ATIF implementation (a validator, a reader or a data binding) against this suite. Follow them in order.

### 1. Download the runner

Download the binary for the machine you are on from the latest release, into a directory that is not part of the user's repository unless they asked for that:

```bash
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) asset=atif-tck-linux-x64 ;;
  Darwin-arm64) asset=atif-tck-macos-arm64 ;;
  *) echo "no atif-tck binary for this platform: build it from source (DEV.md)"; exit 1 ;;
esac
curl -fsSL -o atif-tck "https://github.com/jamesward/atif-tck/releases/latest/download/$asset"
chmod +x atif-tck
./atif-tck --version          # atif-tck X.Y.Z; use X.Y.Z as $TCK below
./atif-tck                    # runs the built-in Lean oracle alone: it must pass every case
```

The binary contains the cases and the Lean oracle; it needs nothing else. It needs no network access once downloaded.

### 2. Write an adapter

An adapter is a small program, written in the implementation's own language, that wraps it and answers the runner's requests as JSON lines on stdin/stdout. Read these, at the tag of the release you downloaded (`https://raw.githubusercontent.com/jamesward/atif-tck/v$TCK/<path>`):

- `protocol/adapter-protocol.md`: the protocol. Implement `capabilities`, `validate` and `shutdown`; add `sft_filter` only if the implementation filters steps for SFT.
- `spec/v1.8/ambiguities.md`: the open questions (`AMB-xxx`). Find out how the implementation answers each one, from its code and tests rather than its documentation, and declare the answers in `interpretations`. Use `"n/a"` when a question does not apply. Do not change the implementation to match the oracle's answers: a differing answer is skipped, not failed.
- `spec/v1.8/rules.json` (v1) and `spec/v2.0/rules.json` (v2): the rule IDs. Set `reports_rule_ids` to `true` only if every violation the adapter reports carries one of these IDs; mapping the implementation's errors to them is optional.
- `adapters/harbor/adapter.py`, `adapters/zio-evals/adapter.scala`, `adapters/go/main.go`, `adapters/atif-python/adapter.py`: complete adapters for a Python validator, a Scala decoder, a Go data binding and the v2 Python SDK.

Claim only the `spec_versions` and `profiles` the implementation supports. Report a document the implementation rejects as `{"valid": false, ...}`, never as an error response: `ok: false` is for the adapter failing. Make the adapter runnable as one shell command, such as `./run-adapter.sh`, and keep it beside the implementation (for example in its test sources), not in this repository.

### 3. Run once

```bash
./atif-tck --adapter NAME='COMMAND' --report atif-report.json
```

`NAME` is a short name for the implementation; `COMMAND` is run with `sh -c` from the current directory. The runner also runs the oracle (`lean`), and the oracle under the adapter's declared interpretations (`lean@NAME`), so a difference that comes from an interpretation is not counted against the implementation.

### 4. Loop until it passes

When the user asks you to bring the implementation into compliance:

1. Run once (step 3) and take the cases listed under *Failures* and *Subject vs. oracle*.
2. For each, read the case (below), decide from the RFC whether the implementation or the adapter is wrong, and fix it. Rerun just that case with `--filter CASE_ID` (it matches part of an id, so `--filter valid/` runs a group).
3. Repeat until a full run exits with status 0. Then run the implementation's own tests.

If you conclude that a case's expected verdict is wrong, do not change the implementation to match it: report the case id and your reading of the RFC to the user, so it can be raised at https://github.com/jamesward/atif-tck/issues.

### 5. Read the results

The exit status is 0 when nothing failed, 1 when an adapter failed a case or disagreed with the oracle under its own interpretations, and 2 for a usage error or when the runner could not run (for example, an adapter that does not start).

The output begins with one row per adapter: `pass` and `fail` count cases with an adjudicated expected verdict; `unverified` counts candidates, which have no expected verdict yet; `skipped` counts cases for versions, profiles or interpretations the adapter does not claim; `errors` counts error responses and crashes. Then come up to three lists:

- **Failures against verified expectations**: the adapter gave the wrong verdict, or rejected a document without the expected rule ID. These are the ones to fix.
- **Candidates**: third-party documents (Harbor's golden files and examples, the RFC's examples) with each adapter's verdict. Information, not failures.
- **Subject vs. oracle under the subject's own interpretations**: the adapter and the oracle, given the same answers to the open questions, disagree. Each is a bug in the implementation, the oracle or a case; check it against the RFC. A line marked *inconclusive* depends on an open question the oracle cannot answer the adapter's way.

The last line names the directory the built-in cases were extracted to. Every case is an entry, by `id`, in `v1/generated/manifest.json`, `v1/candidates/manifest.json`, `v2/generated/manifest.json` or `v2/upstream/manifest.json` there: `input` is the document (relative to the manifest), `expect` the expected verdict and rule IDs, `rules` the rules it exercises, `assumes` the answers to open questions the verdict depends on, and `notes` or `adjudication` the reasoning. Rule IDs are defined, with their RFC text, in `spec/v1.8/rules.json` (v1) and `spec/v2.0/rules.json` (v2).

The JSON report (`--report`) has the same information for every case: `summary`, `disagreements`, and `cases[].runs[]` with each adapter's `outcome` (`Pass`, `Fail`, `Unverified`, `SkipVersion`, `SkipProfile`, `SkipInterpretation`, `AdapterError`), `valid`, `rules`, `messages` and `reason`. `suite` names the cases it ran, as `built-in sha256:…` for the built-in ones, and `tck_version` the atif-tck release that ran them; the oracle reports the same version in `adapters`.

## Results

Each implementation was run against the ATIF spec versions it claims, with the cases of the TCK version shown. Pass, fail and skipped add up to that TCK's case count. "Unreleased" is the suite on `main` after v0.1.0, which adds ATIF v2.0.

| implementation | ATIF spec | TCK (cases) | pass | fail | skipped | report |
|---|---|---|---|---|---|---|
| Harbor's reference validator (`7092ff0`) | v1.8 | v0.1.0 (154) | 120 | 14 | 20 | [`reports/first-pass-harbor.md`](reports/first-pass-harbor.md) |
| zio-evals 0.5.0 (`Atif.decode`) | v1.8 | v0.1.0 (154) | 108 | 10 | 36 | [`reports/first-pass-zio-evals.md`](reports/first-pass-zio-evals.md) |
| zio-evals 0.6.0 (`Atif.decode`) | v1.8 | v0.1.0 (154) | 119 | 0 | 35 | [`reports/second-pass-zio-evals.md`](reports/second-pass-zio-evals.md) |
| zio-evals 0.7.0 (`Atif.read`, `V1.decode`) | v1.8, v2.0 | unreleased (556) | 516 | 0 | 40 | [`reports/third-pass-zio-evals.md`](reports/third-pass-zio-evals.md) |
| Go `golang.org/x/exp/eval/trajectory/atif` (`7640f1e`), a data binding | v1.8 | v0.1.0 (154) | 74 | 42 | 38 | [`reports/first-pass-go.md`](reports/first-pass-go.md) |
| ATIF v2 Python SDK `atif` 2.0.0 (`66dfa36`) | v2.0 | unreleased (556) | 326 | 6 | 224 | [`reports/second-pass-atif-python.md`](reports/second-pass-atif-python.md) |

Upstream's own conformance suite (`harbor-framework/atif` `conformance/`, at `66dfa36`, the v2.0 release) is reviewed document by document in [`reports/upstream-conformance-suite.md`](reports/upstream-conformance-suite.md): every verdict it states holds under the spec, and 17 documents depend on an open question without saying so.

For data bindings, `tools/roundtrip.py` also checks the writer: it reads each valid document, writes it back, validates the output with the oracle and lists what changed.

## License

Apache License 2.0; see [LICENSE](LICENSE). Third-party components linked into the binary are listed, with their licenses, in [THIRD-PARTY-NOTICES](THIRD-PARTY-NOTICES).
