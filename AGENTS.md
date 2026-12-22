# atif-tck

A conformance suite (TCK) for the Agent Trajectory Interchange Format (ATIF, RFC 0001 in
`harbor-framework/harbor`): a rules registry, data-only test cases, a Lean 4 oracle, adapters
for implementations under test (Harbor first), and a Scala Native + Kyo runner that drives
them. See `README.md` for how expected verdicts are established.

## Skills

Follow the `zen-of-projects` Skill.

- For Scala 3 and ZIO code (writing or reviewing it), follow `zen-of-scala`.
- For design, domain modeling, effects and testing strategy, follow `zen-of-james`.

Get them with `./sbta extractSkillsJars` (into `.kiro/skills/`, which is gitignored), and read
the relevant ones before working.

## MCP

The MCP server `sbta` runs `./sbta --mcp`, which starts sbt itself. Kiro reaches it through
`.kiro/settings/mcp.json`, Claude Code through `.mcp.json` (enabled in `.claude/settings.json`).
Its tools may be deferred: load them with ToolSearch. Logs are in `project/target/sbta/`.

## Build, Test & Dev Workflow

- Use the MCP server `sbta` (this build's `./sbta --mcp`) for all sbt work: build, test and run
  with `compile`, `test` (`tests` for specific classes, `full` for all), `run` (`run-background`
  for a server: `jobs` and `stop-job` follow it), `clean` and
  `publish-local`; inspect the build with `projects`, `test-names`, `main-classes`, `dependencies` and
  `show`. Use `sbt-task` for any other command (e.g. `reload`) and `list-tasks` to find tasks. Don't run
  `sbt` or `./sbta` in a shell while the MCP tools are available; if the server is unavailable, say so and
  fall back to `./sbta <command>`.
- After editing Scala 3 sources, check them with `check` (pass the edited files: a fast type check
  without compiling; `"scope":"module"` after changing an API), then run `compile` and `test` before
  declaring the work done.
- For Scala symbols use `glob-search` (find or list, `kinds` to narrow), `inspect` (members and
  signatures), `symbol-location` (source location), `get-symbol-source` (a definition's source) and
  `get-usages` (references, before a rename or signature change) rather than text search or
  guessing APIs. JavaDoc/ScalaDoc
  lookups are the proxied javadocs.dev tools of the same server.

Full validation (what CI runs, in `.github/workflows/ci.yaml`, on Linux x64 and macOS arm64):

```bash
(cd lean && lake build && lake build Atif:static)   # Lean oracle and its library; also checks every proof
(cd lean && lake build Soundness)                   # the suite-soundness theorems (v1, v2), ~2 minutes; Linux in CI
(cd lean && lake build atif-check-cases && .lake/build/bin/atif-check-cases ../cases)   # Linux in CI
./sbta extractSkillsJars
./sbta "Test / compile; testFull"
./sbta nativeLink                            # ~5 minutes: releaseSize
cp target/out/native0.5/scala-3.10.1/atif-tck/atif-tck /tmp/atif-tck && strip /tmp/atif-tck
.github/scripts/check-binary.sh /tmp/atif-tck dev   # --version, the oracle (linked and as atif-lean)
                                                    # passes every verified case, only system libraries
python3 tools/v2/gen_schema.py --check       # lean/Atif/V2/Schema.lean matches spec/v2.0/schema
python3 -m compileall -q tools adapters      # Python 3.11
```

- The Lean oracle must pass every verified case: that run exits non-zero on any failure.
- The runs of implementations under test (Harbor: `adapters/harbor/fetch.sh`, then
  `--adapter harbor=adapters/harbor/run.sh`; zio-evals:
  `--adapter zio-evals=adapters/zio-evals/run.sh`; Go:
  `--adapter go=adapters/go/run.sh`; the ATIF v2 Python SDK: `adapters/atif-python/fetch.sh`, then
  `--adapter atif-python=adapters/atif-python/run.sh`, needing `uv` (Python 3.12+ and pydantic); plus `python3 tools/roundtrip.py
  "adapters/go/run.sh roundtrip" lean/.lake/build/bin/atif-lean`; see `DEV.md`) are
  not part of validation: most of them fail cases, so they exit non-zero by design (zio-evals 0.7.0
  passes). Harbor needs
  `uv` and network access to fetch the commit in `adapters/harbor/PIN`; zio-evals needs
  `scala-cli` and a JDK 23+ (`SCALA_CLI_OPTS='--java-home <jdk>'`), and fetches the version in
  `adapters/zio-evals/VERSION` (or `ZIO_EVALS_VERSION`, for example a `publishLocal` build) from
  Maven Central (`repro.scala` pins 0.5.0, the version of the first pass's findings). After a run, update
  the implementation's report (`reports/<pass>-<implementation>.md` and the `.json` from that run alone,
  with only `lean` and the implementation as adapters; a report covers only its implementation and
  doesn't compare it with others), and check that each
  adapter's declared interpretations still match its behavior on every case.
- Every case must be fair to every correct implementation: `atif-check-cases` runs the oracle on
  each case under every interpretation the case does not skip (31,104 in all) and fails when the
  verdict or the expected rule changes with an answer the case does not `assume`, or when an
  invalid case breaks any rule besides its one expected rule (adapters may stop at the first
  violation). Fix a finding in the case (add the `assumes`, or change the document so it breaks one
  rule), never in the oracle to suit the case. It cannot vary the questions it lists as not varied.
- The suite is proved sound (`PROOF.md` explains it) against `lean/Atif/V1/Rules.lean`, the rules as a specification: each
  validator rule is one condition on one place in a document, and each fault belongs to one rule
  (the precedence is in that file's header and in `spec/v1.8/rules.json`). `lean/Soundness/V1/Theorem.lean`
  proves that no implementation agreeing with it fails a case: every case breaks exactly its one
  expected rule under every interpretation it runs under. Its case data,
  `lean/Soundness/V1/Cases.lean`, is generated: rerun `python3 tools/gen_soundness.py` after any change
  to the cases. A failing proof says little (often a heartbeat timeout): run `atif-check-cases`
  for which case and why. Change `Rules.lean` only to follow the RFC, never to make a case pass,
  and keep `spec/v1.8/rules.json` saying the same.
- `atif-check-cases` also compares the oracle's checker (`Atif/V1/Validate.lean`) with the
  specification, on every case and on every one-field mutation of every case document; they must
  agree. Fix the checker, or the specification if it misreads the RFC.
- ATIF v2 (`spec/v2.0/`, the final v2.0 of `harbor-framework/atif` at the commit in `spec/v2.0/rules.json`)
  lives beside v1 and changes nothing in it. The oracle sends `*.jsonl` documents to
  `lean/Atif/V2/Check.lean`; its schema tables, `lean/Atif/V2/Schema.lean`, are generated from the
  normative JSON Schemas and `atif.proto` by `python3 tools/v2/gen_schema.py` (never edit them by
  hand). v2 rule IDs are upstream's slugs; rules the TCK adds are marked `"slug": "atif-tck"` in
  `spec/v2.0/rules.json`. v2 open questions are `AMB-1xx` in `spec/v2.0/ambiguities.md`, held in
  `Interp2`. The v2 specification is `lean/Atif/V2/Rules.lean` (it must not import the checker);
  `lean/Soundness/V2/Theorem.lean` proves the v2 cases sound against it over the 512 combinations of
  v2 answers, from `lean/Soundness/V2/Cases.lean` (also written by `tools/gen_soundness.py`), and
  `atif-check-cases` compares `Atif.V2.Check` with it on the cases and on field and line mutations.
  `cases/v2/upstream` holds all of upstream's `conformance/` suite (v1 fixtures included) and its
  adjudications (`reports/upstream-conformance-suite.md`). After changing `tools/v2/gen_cases.py`,
  rerun it; after updating `adapters/atif-python/PIN`, run `adapters/atif-python/fetch.sh` and
  `python3 tools/v2/import_upstream.py`; then `python3 tools/gen_soundness.py`, and commit the cases.
- After changing anything under `lean/Atif`, rebuild the runner's copy with `lake build Atif:static`
  (in `lean/`) before `./sbta nativeLink`.
- After changing `tools/v1/gen_cases.py` or `tools/v1/import_candidates.py`, regenerate the cases
  (`python3 tools/v1/gen_cases.py; python3 tools/v1/import_candidates.py; python3 tools/gen_soundness.py`)
  and commit the result.
- CI and releases are written in Pkl: edit `.github/workflows/ci.pkl` or `release.pkl`, then
  regenerate with `pkl eval -f yaml -o ci.yaml ci.pkl` (and `release.yaml`) in
  `.github/workflows/`. They are plain Pkl modules rather than pklgha amendments, because pklgha
  has no matrix, `workflow_call`, job outputs or reusable-workflow jobs yet.
- CI builds, tests and packages the binary for each platform (stripped; UPX-packed on Linux), checks
  it as shipped with `.github/scripts/check-binary.sh`, and uploads it as `release-<asset>`. Any
  failed job cancels the run.
- Releases: run the `release` workflow by hand with a version (`0.1.0`). It calls `ci.yaml` with
  that version (`ATIF_TCK_VERSION`, which `--version` reports), then publishes exactly those
  binaries, `atif-tck-cases-<version>.zip`, `LICENSE`, `THIRD-PARTY-NOTICES`, `SHA256SUMS` and build attestations as GitHub release
  `v<version>`, which creates the tag. To add a platform, add it to the matrix in `ci.pkl` and to
  `assets` in `release.pkl`.
- The binary embeds `cases/` (build.sbt `casesResources`: copied to the resources under
  `atif-cases/` with an `INDEX`, hashed into `BuildInfo.casesSha256`; only `/atif-cases/**` is
  embedded). Without `--cases` the runner extracts them to `<cache>/atif-tck/cases-<sha>`
  (`BuiltinCases.scala`), rewriting any file that differs from the embedded copy, and reports the
  suite as `built-in sha256:<sha>`. `BuiltinCasesSpec` covers it; `check-binary.sh` runs it.
- The project is Apache-2.0 (`LICENSE`). `THIRD-PARTY-NOTICES` lists every component statically
  linked into the binary (Lean runtime and its bundled libs, GMP under LGPL-3.0, libuv, Scala
  Native, Kyo and the other Scala libraries) with versions and license texts; update it whenever a
  dependency, the Lean toolchain or the link line in `build.sbt` changes. Releases ship both files.
- No tests are gated, paid, or need Docker.

## Maintenance routine

`.factory/MAINTENANCE.md`, run by a scheduled routine.

## Exceptions

- **Kyo 1.0.0-RC7 (prerelease):** Kyo has no stable 1.x release yet. Take the newest RC when
  the tests pass. Kyo's macros need class file version 69, so the build needs JDK 25.
- **Scala Native:** the runner is a native binary (`sbt-scala-native`), so the build also needs
  clang 15 or newer (Scala Native 0.5.14; CI installs clang-15 on ubuntu-22.04). `.jvmopts` raises sbt's heap (`-Xmx6g`) because linking runs out of memory with the
  default.
- **ZIO Test with Kyo:** the runner uses Kyo rather than ZIO, but its unit tests use ZIO Test
  (`assertTrue`), as `zen-of-scala` prescribes. They only test pure functions (and `OracleSpec`
  the linked oracle's C entry point), so no effect system is mixed in the code under test.
- **The Lean oracle is linked into the runner:** `lake build Atif:static` makes the library,
  `build.sbt` finds the pinned toolchain with `lean --print-prefix` and links the library and the
  Lean runtime (`Init`, `Std`, `leanrt`), and `resources/scala-native/atif_oracle.c` wraps Lean's
  inline C API for `Oracle.scala`. No oracle module may import from the `Lean` package (use
  `Atif.Json`, not `Lean.Data.Json`): Lean then makes the module call the full `lean_initialize`,
  and the whole compiler (about 80 MB) gets linked. Linux x64 and macOS arm64 are built
  and checked in CI (`check-binary.sh`); Windows isn't supported.
- **`precompileModules` on the `Atif` Lean library:** the soundness theorem decides every case by
  evaluation (`native_decide`); interpreted, that takes hours, so lake compiles the library to a
  shared library that Lean loads while elaborating `Soundness`. The `Soundness` library is not part
  of `Atif:static`, so none of it is linked into the runner.
- **Non-sbt parts:** the Lean oracle (`lean/`, toolchain pinned in `lean/lean-toolchain`, built
  with `lake`), the Harbor adapter (Python, run with `uv`, pinned to the commit in
  `adapters/harbor/PIN`), the zio-evals adapter (scala-cli scripts, pinned to the release in
  `adapters/zio-evals/VERSION`: bump it only together with a new report), the Go adapter
  (`adapters/go`, golang.org/x/exp pinned in its `go.mod`, likewise), and the case tools (`tools/`, Python 3.11) are outside the sbt build.
  Their versions are kept current by hand, not by the sbt dependency bump.
