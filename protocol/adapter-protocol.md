# Adapter protocol (v0.1)

An implementation joins the suite by providing an **adapter**: a program that reads one JSON request per line on stdin and writes one JSON response per line on stdout, in the same order. Anything on stderr is passed through for debugging. The runner may send a whole batch of requests before reading any responses, so an adapter must not wait for a response to be read before handling the next request.

## Envelope

Request:
```json
{"id": 7, "op": "validate", "path": "/abs/path/to/case.json", "options": {"filesystem": true}}
```

Response:
```json
{"id": 7, "ok": true, "result": { ... }}
{"id": 7, "ok": false, "error": "what went wrong"}
```

`ok: false` means the adapter itself failed (a crash, an unsupported op). It never means "the document is invalid". An invalid document is a *successful* `validate` whose result says `"valid": false`.

## Operations

### `capabilities`
```json
{
  "name": "my-validator", "version": "1.2.3", "description": "…",
  "spec_versions": ["1.0", "…", "1.8", "2.0"],
  "roles": ["validator", "consumer"],
  "ops": ["capabilities", "validate", "sft_filter", "shutdown"],
  "profiles": ["core", "multimodal", "audio", "subagents", "filesystem", "consumer-semantics",
               "v2-events", "v2-trajectories"],
  "reports_rule_ids": true,
  "interpretations": {"AMB-001": "reject", "AMB-003": "step", "AMB-107": "step", "…": "…"}
}
```
- `spec_versions`: the ATIF versions the implementation reads, without the `ATIF-v` prefix. A case whose document declares one of the RFC's versions (`version` in its manifest entry) that is not listed is skipped. Documents with a missing, malformed or unknown `schema_version` run everywhere: rejecting them is part of the format. Every ATIF v2 case is version `2.0`, so an implementation that reads only v1 skips them all, and one that reads only v2 lists just `"2.0"`.
- `profiles`: the case groups the implementation claims. Cases that need a profile the adapter does not claim are skipped. v2 cases need `v2-events` (`.atif-e.jsonl` events documents) or `v2-trajectories` (`.atif.jsonl` trajectories documents), so an implementation that reads one document type claims only that profile.
- `interpretations`: how the implementation answers each open question in `spec/ambiguities.md` (v1, `AMB-0xx`) and `spec/v2.0/ambiguities.md` (v2, `AMB-1xx`). A case whose expected verdict depends on an answer the adapter does not share is reported as *skipped (interpretation)*, not failed. Use `"n/a"` when a question does not apply to you.
- `reports_rule_ids`: when `true`, every violation must carry the rule ID from `spec/rules.json` (v1, such as `ATIF-STEP-003`) or `spec/v2.0/rules.json` (v2: the kebab-case slugs of the upstream conformance suite, such as `non-contiguous-step-id`). The runner then checks that each invalid case is rejected *for the right reason*, not just rejected.

### `validate`
`path` is a v1 JSON file, a directory that contains `trajectory.json` (directory cases bring media files along), or an ATIF v2 NDJSON file: `*.atif.jsonl` (trajectories) or `*.atif-e.jsonl` (events). Choose the document type from line 1's `meta.document_type`, or from the extension. `options.filesystem: true` asks the adapter to check that referenced local media files exist (the `filesystem` profile).

```json
{
  "valid": false,
  "violations": [{"rule": "ATIF-STEP-003", "pointer": "/steps/2/step_id", "message": "…"}],
  "warnings":   [{"rule": "ATIF-MET-W01", "pointer": "/steps/2/metrics/logprobs", "message": "…"}]
}
```
`rule` and `pointer` (RFC 6901 JSON Pointer) may be `null` if the implementation does not produce them. In a v2 document the pointer starts with the record's 1-based line number: `/3/step/content/0` is the first content part of the step on line 3. An adapter may stop at the first violation it finds: an invalid case breaks one rule and expects it (the few upstream cases that break more say so in their adjudication; only the expected rules are checked). Warnings report SHOULD-level and consistency checks; they never affect `valid`.

### `sft_filter` (role `consumer`, profile `consumer-semantics`)
Returns the `step_id`s, in order, that survive SFT filtering of the root trajectory (ATIF-SFT-001, ATIF-SFT-002): `{"step_ids": [1, 2, 5]}`.

### `shutdown`
Respond `{}` and exit. The runner always sends it last.

## Writing an adapter

The adapters in this repository are the reference:
- `adapters/harbor/adapter.py`: about 100 lines of Python wrapping a v1 validator library.
- `adapters/atif-python/adapter.py`: the same for the ATIF v2 reference SDK, with rule IDs and pointers.
- `lean/Atif/Adapter.lean`: the Lean oracle, which implements every op. The runner links it in-process; `lean/Main.lean` (`atif-lean`) serves it over stdin/stdout.

A typical adapter is a loop: parse the line, call your library, print the response, flush stdout.
