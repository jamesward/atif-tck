# ATIF TCK

A conformance suite (technology compatibility kit) for the [Agent Trajectory Interchange Format](spec/rfc-0001-trajectory-format.snapshot.md) (ATIF, RFC 0001 in `harbor-framework/harbor`). It targets ATIF-v1.8, and every case states which versions it applies to.

It has four parts:

| Part | Path | What it is |
|---|---|---|
| Rules and open questions | `spec/rules.json`, `spec/ambiguities.md` | Every normative statement in the RFC gets a stable ID (`ATIF-STEP-003`, …). Points the RFC leaves undecided are numbered open questions (`AMB-001`, …), and the suite never quietly picks an answer for them. |
| Cases | `cases/**/manifest.json` | Plain data in any language: an input document, its expected verdict, the rules it exercises, and the answers to open questions that verdict assumes. |
| Lean oracle | `lean/` | A Lean 4 model of the RFC. Cross-field rules are written as `Prop`s, and the checker decides those same `Prop`s. RFC claims are proved as theorems, for example "every resolvable pre-v1.7 ref stays valid in v1.7" and "a `session_id`-only ref breaks". It can run under any combination of answers to the open questions. |
| Runner | `src/main/scala/` | Scala 3 + [Kyo](https://getkyo.io) compiled with Scala Native, with the Lean oracle linked in. It drives any number of adapters, compares their verdicts with the expectations, with the oracle and with each other, and writes a JSON report. |

An implementation joins the suite by writing an **adapter**: a small program that speaks a JSON-lines protocol on stdin/stdout (`protocol/adapter-protocol.md`). Nothing has to be linked into the runner.

## How expected verdicts are established

Neither Harbor (the reference implementation) nor its golden files are treated as truth. Every expectation is checked against the RFC text:

1. **Generated cases** (`cases/generated`, from `tools/gen_cases.py`). Each one is a known-good document with exactly one rule broken. It cites the rule ID and lists the open questions its verdict depends on.
2. **Candidates** (`cases/candidates`, from `tools/import_candidates.py`). These are third-party documents: Harbor's golden files, its examples, its atif2otel fixtures, and the RFC's own examples. They come in without an expected verdict. Each is adjudicated against the RFC in `cases/candidates/adjudications.json`. Status `proposed` means it is waiting for maintainer review.
3. **Triangulation.** The runner runs the implementation under test, the Lean oracle, and the Lean oracle *under the implementation's own declared interpretations* (`--emulate`). Where the implementation disagrees with that last run, interpretation differences have been factored out, so what is left is a bug in the implementation, the oracle, or the case. Each one is adjudicated.

The oracle and the generated cases come from the same reading of the RFC, so agreement between them is not proof. The independent checks are the RFC citations on every case and the adjudications. Wherever the RFC itself is unclear, the case is attached to an open question instead of being given a verdict.

## Download

[Releases](https://github.com/jamesward/atif-tck/releases) have a single binary for Linux x64 (glibc) and macOS (Apple silicon), with the Lean oracle linked in, and the cases as `atif-tck-cases-<version>.zip`:

```bash
unzip atif-tck-cases-*.zip                    # the cases/ directory
chmod +x atif-tck-linux-x64                   # or atif-tck-macos-arm64
./atif-tck-linux-x64 --cases cases --adapter mine='./my-adapter'
```

The binary statically includes third-party software (Lean runtime, GMP, libuv, libc++ on Linux, Scala Native, Kyo and others); their licenses are in `THIRD-PARTY-NOTICES`, also attached to each release.

Check a download against the release's `SHA256SUMS`, or with `gh attestation verify <file> --repo jamesward/atif-tck`.

## Quick start (from source)

```bash
# 1. Lean oracle (elan: https://github.com/leanprover/elan)
(cd lean && lake build && lake build Atif:static)   # atif-lean, and the library the runner links;
                                                    # also checks every proof in Atif/Spec.lean

# 2. Adapters
adapters/harbor/fetch.sh                      # vendors Harbor's validator at the pinned commit (needs uv)
                                              # adapters/zio-evals needs scala-cli and a JDK 17+; adapters/go needs Go

# 3. Cases
python3 tools/gen_cases.py
python3 tools/import_candidates.py

# 4. Runner (sbt 2 via the bundled ./sbta launcher; JDK 25, clang, and elan on the PATH)
./sbta nativeLink

# 5. Run one implementation (harbor, zio-evals or go)
target/out/native0.5/scala-3.10.1/atif-tck/atif-tck --cases cases \
  --adapter harbor=adapters/harbor/run.sh \
  --report reports/first-pass-harbor.json
```

The runner always runs the Lean oracle linked into it as `lean`, and every other adapter also against the oracle under that adapter's own interpretations (`lean@harbor`); `--no-oracle` turns that off. With no `--adapter`, it checks the oracle alone. Each report covers one implementation, so run each on its own.

The exit status is non-zero if any adapter fails a case with an expected verdict, or if a subject disagrees with the oracle run under the subject's interpretations.

## Results

| implementation | pass | fail | skipped | report |
|---|---|---|---|---|
| Harbor's reference validator (`7092ff0`) | 120 | 14 | 20 | [`reports/first-pass-harbor.md`](reports/first-pass-harbor.md) |
| zio-evals 0.5.0 (`Atif.decode`) | 108 | 10 | 36 | [`reports/first-pass-zio-evals.md`](reports/first-pass-zio-evals.md) |
| zio-evals 0.6.0 (`Atif.decode`) | 119 | 0 | 35 | [`reports/second-pass-zio-evals.md`](reports/second-pass-zio-evals.md) |
| Go `golang.org/x/exp/eval/trajectory/atif` (`7640f1e`), a data binding | 74 | 42 | 38 | [`reports/first-pass-go.md`](reports/first-pass-go.md) |

For data bindings, `tools/roundtrip.py` also checks the writer: it reads each valid document, writes it back, validates the output with the oracle and lists what changed.

## Layout

```
spec/        rules.json, ambiguities.md, RFC snapshot (pinned)
protocol/    adapter protocol
cases/       generated/ (verified), candidates/ (third-party, adjudicated)
lean/        Atif/Model.lean, Spec.lean (rules + theorems), Validate.lean, Json.lean, Adapter.lean (protocol,
             linked into the runner), Main.lean (atif-lean)
src/         Scala Native + Kyo runner (sbt 2: build.sbt, ./sbta) and its tests
adapters/    harbor/ (Python adapter, pinned vendoring script), zio-evals/ (scala-cli adapter, pinned version), go/ (Go adapter, pinned in go.mod)
tools/       case generators and the round-trip check (Python 3.11+)
reports/     findings and run reports
```

## License

Apache License 2.0; see [LICENSE](LICENSE). Third-party components linked into the binary are listed, with their licenses, in [THIRD-PARTY-NOTICES](THIRD-PARTY-NOTICES).
