# Developing atif-tck

Building the runner and the oracle from source, regenerating the cases, and running the adapters in this repository. To use a released binary, see the README.

## Build and run

```bash
# 1. Lean oracle (elan: https://github.com/leanprover/elan)
(cd lean && lake build && lake build Atif:static)   # atif-lean, and the library the runner links;
                                                    # also checks every proof in Atif/V1/Spec.lean

# 2. Adapters
adapters/harbor/fetch.sh                      # vendors Harbor's validator at the pinned commit (needs uv)
adapters/atif-python/fetch.sh                 # vendors the ATIF v2 Python SDK and upstream's v2 fixtures
                                              # adapters/zio-evals needs scala-cli and a JDK 23+; adapters/go needs Go

# 3. Cases
python3 tools/v1/gen_cases.py
python3 tools/v1/import_candidates.py
python3 tools/v2/gen_schema.py                # v2 schema tables for the oracle, from spec/v2.0/schema
python3 tools/v2/gen_cases.py
python3 tools/v2/import_upstream.py           # after adapters/atif-python/fetch.sh

# 4. Runner (sbt 2 via the bundled ./sbta launcher; JDK 25, clang, and elan on the PATH)
./sbta nativeLink

# 5. Run one implementation (harbor, zio-evals, go or atif-python)
target/out/native0.5/scala-3.10.1/atif-tck/atif-tck --cases cases \
  --adapter harbor=adapters/harbor/run.sh \
  --report reports/first-pass-harbor.json
```

The runner always runs the Lean oracle linked into it as `lean`, and every other adapter also against the oracle under that adapter's own interpretations (`lean@harbor`); `--no-oracle` turns that off. With no `--adapter`, it checks the oracle alone. Each report covers one implementation, so run each on its own.

The exit status is non-zero if any adapter fails a case with an expected verdict, or if a subject disagrees with the oracle run under the subject's interpretations.

After changing the cases, the specification or the oracle, prove the suite sound again and compare the oracle with the specification:

```bash
python3 tools/gen_soundness.py                      # the cases as Lean data, for the theorem
(cd lean && lake build Soundness)                   # no correct implementation fails a case (~2 minutes)
(cd lean && lake build atif-check-cases && .lake/build/bin/atif-check-cases ../cases)
                                                    # why a case is unfair, and where the oracle and
                                                    # the specification disagree (also on mutated documents)
```

The build embeds `cases/` in the binary as its built-in cases, so a binary built after regenerating the cases runs the new ones without `--cases`; pass `--cases cases` to run the working copy without relinking.

Contributor and agent conventions (tests, the full validation, CI and releases) are in [AGENTS.md](AGENTS.md).
