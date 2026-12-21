# Proving the TCK and implementations correct

What this repository proves about ATIF, about its own test suite and about implementations. It also covers how each proof is built, what each proof trusts, what isn't proved yet, and how the rest could be.

## Goals

There are two goals:

1. **The suite is correct: no correct implementation fails it.** A conformance suite that can fail a correct implementation does damage. It pushes implementers to copy the suite's mistakes, or makes them distrust it. This is the claim the suite must be able to stand behind, and it is the one proved here.
2. **Implementations are correct on every document, not only on the cases.** A suite checks a finite sample. A proof against a specification covers every document. This is the longer-term goal (see [Toward proving implementations](#toward-proving-implementations)).

Both goals depend on a third thing being right: the specification must say what the RFC says. No proof can establish that. It is a human reading, so the specification is written to be reviewed against the RFC line by line.

## What is proved today

| Claim | Where | How |
|---|---|---|
| Properties of the RFC itself, such as v1.7 ref back-compatibility and SFT filtering | `lean/Atif/V1/Spec.lean` | Ordinary Lean proofs, checked by Lean's kernel |
| No correct implementation fails any case | `lean/Soundness/` | A proof by hand, plus evaluation of every case under every interpretation (`native_decide`) |
| The oracle's checker agrees with the specification | `lean/CheckCases.lean` (`atif-check-cases`) | Tested, not proved: on every case and every one-field mutation of every case |
| ATIF v2: no correct implementation fails any v2 case | `lean/Soundness/` (`sound2`) | The same proof, over the v2 specification and 512 combinations of v2 answers (see [ATIF v2](#atif-v2)) |
| ATIF v2: the checker agrees with the v2 specification | `lean/CheckCases.lean` (`atif-check-cases`) | Tested, not proved: on every v2 case and on field and line mutations of the valid ones |

CI (`.github/workflows/ci.pkl`, Linux job) runs all of them on every push. Sections 1–3 are about ATIF v1.x; v2 has its own section, and the rest of this document applies to both.

### 1. Theorems about the RFC (`lean/Atif/V1/Spec.lean`)

These are over a semantic model of trajectories (`lean/Atif/V1/Model.lean`). The checker evaluates the same `Prop`s for the cross-field rules they state.

| Theorem | Statement |
|---|---|
| `ref_backcompat` | Every pre-v1.7 subagent ref that could be resolved is still valid under v1.7 |
| `ref_breaking` | A pre-v1.7 ref holding only a `session_id` is invalid under v1.7 (proved by giving one) |
| `session_id_not_resolution_key` | `session_id` alone never resolves a ref under v1.7 |
| `sftFilter_sublist`, `sftFilter_idem` | SFT filtering keeps steps in their original order, and running it twice changes nothing |
| `sftFilter_no_copied`, `sftFilter_no_dispatch` | SFT filtering never keeps copied-context or dispatch (`llm_call_count = 0`) steps |
| `stepIdsSeq_head` | Sequential step ids start at 1 |

### 2. Suite soundness (`lean/Soundness/`)

**The specification** is `lean/Atif/V1/Rules.lean`. It states every validator rule in `spec/v1.8/rules.json` that decides validity as one condition on one place in a document. That is 49 of the 61 rules: the other 12 are 5 validator warnings, 4 consumer rules and 3 producer rules.

- `nodes` lists the places the rules talk about: trajectories, the agent, steps, tool calls, observations and results, message and content values, content parts, media sources, subagent refs, step metrics and final metrics. Each comes with the context its rules need: the declared version of its trajectory, its position, its step's tool calls, and the trajectories a ref may name.
- `conditions` has one line per rule for each kind of place.
- `violations interp env doc` is the set of rules a document breaks. A document is `Valid` when it breaks none.
- Interpretations (the answers to the open questions in `spec/v1.8/ambiguities.md`) are parameters, so every rule is stated under every answer at once.
- `Env` carries what the filesystem profile needs: whether to check media files, and which files exist.

**Each fault belongs to one rule.** Where two rule texts could both claim the same fault, the specification decides, and `spec/v1.8/rules.json` says the same:

- A field that is present with the wrong type breaks the type rule (`ATIF-ROOT-005`, `ATIF-REF-003`, …), not the rule that requires it (`ATIF-ROOT-002`, `ATIF-SUB-002`, `ATIF-REF-001`, `ATIF-REF-002`). Those rules apply only when the field is absent.
- A mistyped `trajectory_path` still counts as set, so the ref is not in embedded form (`ATIF-REF-004` doesn't apply).
- A field or a content array used before its version breaks `ATIF-SCHEMA-002`, not the type rule.
- A negative `llm_call_count` breaks `ATIF-STEP-008`, not `ATIF-NUM-001`.
- An image `media_type` on an audio source, or the reverse, breaks `ATIF-CP-004`, not `ATIF-AUD-001` / `ATIF-IMG-001`.
- "Must be absent" (`ATIF-STEP-009`) means not present at all, whatever the type.

This partition is what lets an implementation stop at its first violation (see below).

**The statement.** These definitions are in `lean/Soundness/V1/Basic.lean`:

- A **case** is the document's text, the files beside it, the open-question answers its expectation `assumes`, and its expected rule: `none` for a valid case, `some r` for an invalid one. `tools/gen_soundness.py` writes every case into `lean/Soundness/V1/Cases.lean`. CI checks that file is current.
- A case is **fair** when, under every interpretation the runner does not skip it for, its document breaks exactly its expected rules: none, or its one expected rule.
- An answer is **correct** for a document when:
  - it gives the specification's verdict;
  - it reports only rules the document breaks;
  - if the implementation reports rule IDs, it reports at least one rule when it rejects.

  A correct implementation may stop at its first violation, and may report rules or not.
- **`passes`** is the runner's judgement (`Runner.judge`): the verdict must match, and an adapter that reports rule IDs must report the expected rule.

The theorem, in `lean/Soundness/V1/Theorem.lean`:

```lean
theorem sound : ∀ c ∈ cases, ∀ i ∈ Interp.all, Interp.compatible c.assumes i = true →
    ∀ (rr : Bool) (a : Answer), Correct (c.violations i) rr a → passes c rr a = true
```

**The proof** has two parts:

- **`fair_passes`, by hand:** every correct answer passes a fair case. It uses only Lean's standard axioms (`propext`, `Classical.choice`, `Quot.sound`).
- **`all_fair`, by evaluation:** every case is fair. `native_decide` evaluates `Fair` for all 221 v1 cases under all 31,104 interpretations, minus those each case is skipped under. With the v2 theorem, it takes about 2 minutes, because Lake compiles the `Atif` library to native code (`precompileModules`); interpreted, it would take hours.

`#print axioms Atif.Soundness.sound` lists the standard axioms plus the one `native_decide` adds for `all_fair`. Changing a single case's expected rule makes the build fail. The error is unhelpful (a heartbeat timeout), so run `atif-check-cases` to see which case fails and why.

**Why "exactly the expected rule" and not "at least".** If an invalid case also broke a second rule, an implementation that stops at its first violation could report only that rule. It would then fail a case it handled correctly. So every invalid case expects one rule and breaks only that one, and the protocol (`protocol/adapter-protocol.md`) lets adapters stop at the first violation.

### 3. The checker against the specification (`atif-check-cases`)

The oracle's checker (`lean/Atif/V1/Validate.lean`) is a separate implementation that walks the document and reports pointers and messages. It is the `lean` adapter the runner links, and it is what the triangulation runs (an implementation compared with the oracle under that implementation's own interpretations).

`atif-check-cases` checks three things:

1. **Fairness, using the checker:** per case, which open-question answer makes it unfair. This is the readable explanation when the proof fails.
2. **Checker against specification on the cases:** the same rule sets under every interpretation.
3. **Checker against specification on mutated documents:** every case document with one field at a time deleted, set to `null`, `7`, `-1`, `1.5`, `"x"`, `[]`, `{}` or `true`. It runs under the default interpretation and every change of one answer from it.

With v2 it takes about 11 minutes on 4 cores. Any disagreement fails CI. Fix the checker, or the specification if it misreads the RFC.

### ATIF v2

ATIF v2.0 (`spec/v2.0/`) is a different format: NDJSON records in two document types, with cross-record rules (ordering, lineage, Delta Mode coverage, event consolidation). It has the same three parts as v1: a specification, a soundness theorem over it, and a comparison of the checker with the specification.

**The specification** is `lean/Atif/V2/Rules.lean`. It does not import the checker (`lean/Atif/V2/Check.lean`), and shares with it only the generated schema tables (`Atif.V2.Schema`, from the normative JSON Schemas and `atif.proto` by `tools/v2/gen_schema.py`) and the RFC 3339 parser.

- **Per-field rules:** `places` lists every value and object in a record with the schema definition it must match, and `placeRules` gives the rules broken at one place: type and bounds, a missing required field, unknown fields, unions, enum values, the content-part and canonical-action rules, and SHA-256 URNs. One place breaks one rule; for example, a wrong-typed field is not also charged as missing.
- **Framing and records:** `contentLines` (blank lines, a pretty-printed document), the line-1 `meta` header (`header`), the record types each document type allows, and the envelope IDs.
- **Trajectories documents:** each cross-record rule is one function over the list of records, such as `duplicateIds`, `sessionOrder`, `stepPlacement`, `stepNumbering` (Record Ordering 6 and Delta Mode coverage), `lineage` and `manifestRules`.
- **Events documents:** the rules that need consolidation are stated over Phase 1 (`linearize`: each event's predecessor, branches, displaced tips) and Phase 2 (`phase2Step`: the turn state machine, with R3 compaction coalescing and R9 late metrics). They are written from SPEC.md's prose as a fold over the events. That is close to the algorithm, but it is a second, independent reading of it.
- `violations i text` is the sorted set of rules a document breaks under the v2 answers `i`.

**The theorem**, in `lean/Soundness/V2/Theorem.lean`. It has the same shape as v1's, over `Interp2.all` (the 512 combinations of AMB-101 to AMB-110 the oracle varies):

```lean
theorem sound2 : ∀ c ∈ cases2, ∀ i ∈ Interp2.all, Interp2.compatible c.assumes i = true →
    ∀ (rr : Bool) (a : Answer), Correct (c.violations i) rr a → passesRule c.rule rr a = true
```

- `fair_passes2` is `correct_passes`, the judgement lemma that v1's `fair_passes` also uses (`lean/Soundness/V1/Basic.lean`).
- `all_fair2` decides `Fair2` for all 335 v2 cases by `native_decide`. The cases are 180 generated and 155 imported from upstream's conformance suite.
- `tools/gen_soundness.py` writes `lean/Soundness/V2/Cases.lean` beside `Cases.lean`. A case is v2 when its document is `.jsonl`.
- `#print axioms Atif.Soundness.sound2` gives the standard three axioms plus `native_decide`'s. Changing one case's expected rule makes the build fail; that was checked by planting one.

**The comparison.** `atif-check-cases` compares `Atif.V2.Check` with `Atif.V2.Rules`:

- on every v2 case, under every compatible combination of answers;
- on mutations of every valid v2 case, under the default answers and every one-answer change from them. Mutations change one field at a time, as for v1. They also change whole lines: a line deleted, repeated, moved to line 2 or to the end, or swapped with the next line.

It also runs the fairness check per case, which names the answer that makes a case unfair when the proof fails.

**What it found:**

- **Two checker bugs.**
  1. When a Delta child's parent comes later in the file, the checker also reported `non-contiguous-step-id` besides `missing-delta-parent`.
  2. The checker did not coalesce a system compaction boundary with the summary-only compaction event that follows it (Phase 2, R3).

  Both were found by comparing on hand-made documents, and both are fixed.
- **Upstream documents that depend on an open question without saying so (17), and three that break two rules.** These were found while importing upstream's whole suite, almost all of them by the fairness check. See [`reports/upstream-conformance-suite.md`](reports/upstream-conformance-suite.md).
- **A spec gap: a Delta child without `first_step_id`.** Read literally, the child's steps then start at 1, which three of upstream's hydration inputs break. The TCK adjudicates that such a child starts at its first step, and both the checker and the specification follow that.

The v2 open questions that are not varied are AMB-109 (one modelled answer) and AMB-111 to AMB-115 (not modelled). They are listed in `spec/v2.0/ambiguities.md`.

## What the proofs trust

The soundness theorem is only as good as these things, which it does not prove:

1. **The specification reads the RFC correctly** (`lean/Atif/V1/Rules.lean`, `spec/v1.8/rules.json`; for v2, `lean/Atif/V2/Rules.lean` against SPEC.md and `spec/v2.0/rules.json`). This is the main thing to review. Each rule is one line, and the precedence is listed above.
2. **The JSON parser** (`lean/Atif/Json.lean`, a port of Lean's own `Lean.Data.Json` parser) reads documents as implementations do. It includes number handling (AMB-010) and duplicate keys (AMB-016, not modelled).
3. **The Lean model of the runner:** `passes` matches `Runner.judge` and `Interp.compatible` matches `Runner.skipReason` in Scala (`src/main/scala/atif/conformance/Runner.scala`). Both are a few lines; they are matched by reading, not by proof.
4. **The Lean compiler and runtime**, which `native_decide` uses to evaluate `all_fair` and `all_fair2`. The kernel does not re-check that evaluation.
5. **Version and profile skips** are not modelled. They skip a case for every implementation that doesn't claim the version or profile, so they cannot make a case unfair to one that does.

## Limits and open problems

- **Open questions that aren't varied.** The theorem quantifies over interpretations the oracle models. These questions have one modelled answer or none: AMB-009, AMB-013, AMB-015 and AMB-017 have one; AMB-014, AMB-016 and AMB-018 are not modelled. A case whose verdict depends on one of them without listing it in `assumes` would be unfair to an implementation answering differently, and nothing would notice. Closing this means modelling the other answers in `Atif.V1.Interp` and `Rules.lean`. AMB-016 (duplicate JSON keys) is a good first one: real implementations already split on it.
- **The checker is not proved to match the specification.** The two are compared on every case and its one-field mutations, which is strong evidence but not a proof. Until it is proved, emulation runs (`lean@<impl>`) inherit any undetected checker bug.
- **The specification uses `partial` functions** (`trajectoryNodes`, for nested subagents), which Lean's kernel cannot unfold. That is fine for evaluation, but proving the checker equal to the specification would need structural recursion (for example, on document depth) or well-founded recursion on the JSON size.
- **Warnings are out of scope.** SHOULD-level and lint rules (`ATIF-*-W*`) don't affect validity, and they aren't in the specification.
- **The consumer and producer rules** (`ATIF-SFT-*`, `ATIF-CTX-001`, `ATIF-REFRES-001`, `ATIF-PROD-*`) are not in `Rules.lean`. SFT filtering has theorems in `Spec.lean`, and the `sft_filter` op is tested by cases, but there is no soundness statement for consumer cases.
- **`native_decide` trust** could be removed by having the kernel check the evaluation (`decide`), but that is far too slow at this size today. Proving per-rule independence from most open questions would shrink the space a lot.

## What the work has found

Every step found real problems:

- **The exhaustive fairness check** (before the specification existed) found four invalid cases that broke a second rule as a side effect: `v1/step/tool-calls-object`, `v1/tool-call/missing-id`, `v1/tool-call/id-number` (ATIF-OBS-003) and `v1/ref/trajectory-path-number` (ATIF-REF-001). An implementation that stops at its first error could have reported the other rule and failed. They were fixed in `tools/v1/gen_cases.py`. Planted faults (a removed `assumes`, a wrong rule) were caught, except on questions the oracle can't vary, which is how that limit was found.
- **The mutation comparison** found seven places where the checker disagreed with the specification:
  - In six, a wrong-typed field was also charged to a presence rule: `ATIF-ROOT-002`, `ATIF-SUB-002`, `ATIF-REF-001`, `ATIF-REF-002`, and `ATIF-REF-004` in two cases.
  - In one, the checker missed a present but wrong-typed `reasoning_content` (`ATIF-STEP-009`).

  No case hit them yet, but each is the kind of double charge that fails an implementation which stops at its first error. The checker now follows the specification.
- **No case was unfair** under any modelled interpretation, including the 14 with proposed (not yet maintainer-reviewed) adjudications.
- **For v2, the fairness check found five unfair upstream fixtures.** Four depend on an open question without saying so (AMB-101, AMB-105, AMB-106, AMB-107), and one breaks a second rule. They are imported with `assumes`, and the one is repaired (`tools/v2/import_upstream.py`). None of the generated v2 cases was unfair.

## Toward proving implementations

The suite samples. A proof against `Rules.lean` covers every document. The options, from most to least direct:

1. **Prove the checker correct**, so the oracle is a verified validator:
   ```lean
   theorem checker_correct : ∀ interp env doc,
     rulesOf (Validate.check interp env doc) = Rules.violations interp env doc
   ```
   This means removing the `partial` functions (see above), then proving a lemma for each kind of place: the walker reaches exactly the places `nodes` lists, and reports at each one exactly what `conditions` says. Rule by rule, it is mechanical. Most rules are type and presence checks.
2. **Link the verified validator.** atif-tck already links the Lean validator into a Scala Native binary through a C interface (`src/main/resources/scala-native/atif_oracle.c`). The same library could be shipped for other languages, so an implementation in Scala, Go or Python could call it. It would then be correct by construction, without proving its own code.
3. **Write the implementation in Lean** and prove it against `Rules.lean` directly, then compile it, as the oracle is today.
4. **For native implementations that can't be proved** (data bindings such as Go struct types, or validators in languages without a verification story), the specification can still go beyond the cases. Random documents could be generated from the structure `nodes` describes, and the implementation compared with `Rules.violations` on them. Plausible, Lean's property-testing library, would generate them, or the runner could. That is unbounded testing, not proof.

The theorem already states, in `Correct`, what an implementation must do to pass. Any implementation proved to give `Correct` answers for every document, under the interpretations it declares, passes the suite by `sound`, and is right on documents the suite never tries.

## Working with the proofs

```bash
python3 tools/gen_soundness.py                       # the cases as Lean data (after any change to cases/)
(cd lean && lake build Soundness)                    # the theorems, v1 and v2 (~2 minutes)
(cd lean && lake build atif-check-cases && .lake/build/bin/atif-check-cases ../cases)
                                                     # explanations, and checker vs specification (~11 minutes)
(cd lean && lake build)                              # also checks every theorem in Atif/V1/Spec.lean
```

These rules for changing things are also in `AGENTS.md`:

- **Fix an unfair case in the case:** add the `assumes`, or change the document so it breaks one rule. Never fix it in the specification or the oracle.
- **Change `Rules.lean` only to follow the RFC**, and keep `spec/v1.8/rules.json` saying the same.
- **When the checker and the specification disagree,** fix whichever one misreads the RFC.

The files involved:

| File | Role |
|---|---|
| `lean/Atif/V1/Rules.lean` | The specification of the validator rules |
| `lean/Atif/V1/Interp.lean` | The open questions as parameters; `Interp.all`, `Interp.compatible` |
| `lean/Soundness/V1/Basic.lean` | Case, fairness, correct answers, the judgement; `correct_passes`, `fair_passes` |
| `lean/Soundness/V1/Cases.lean` | Generated: every v1 case as data |
| `lean/Soundness/V1/Theorem.lean` | `all_fair`, `sound` |
| `lean/Atif/V2/Rules.lean` | The v2 specification |
| `lean/Soundness/V2/Basic.lean`, `V2/Cases.lean`, `V2/Theorem.lean` | The same for v2: `Fair2`, generated v2 cases, `all_fair2`, `sound2` |
| `lean/Atif/V1/Spec.lean`, `lean/Atif/V1/Model.lean` | Cross-field rules as `Prop`s over a semantic model, and theorems about the RFC |
| `lean/Atif/V1/Validate.lean` | The oracle's v1 checker |
| `lean/Atif/V2/Check.lean` | The oracle's v2 checker |
| `lean/Atif/Checker.lean` | What both checkers report (violations, warnings, media references) |
| `lean/CheckCases.lean` | `atif-check-cases` |
| `tools/gen_soundness.py` | Writes `Soundness/V1/Cases.lean` and `Soundness/V2/Cases.lean` |
| `spec/v1.8/rules.json`, `spec/v1.8/ambiguities.md` | The rule registry and the open questions |
