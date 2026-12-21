#!/usr/bin/env python3
"""Import harbor-framework/atif's own conformance suite, plus the spec's two example documents,
as *proposed* cases under cases/v2/upstream/:

- the v2 validation fixtures (events/ and trajectories/, valid and invalid);
- the v1 fixtures (v1/valid, v1/invalid), with upstream's v1-* slugs mapped to ATIF-* rule IDs;
- every document of the golden-pair suites (consolidation/, hydration/, migration/, reader/):
  inputs and expected outputs. Upstream checks these by transformation, not validation; the TCK
  checks each document's own validity, which upstream states only through flags such as
  `allow_invalid_input` and through the reader suite's purpose.

Sources are vendored by adapters/atif-python/fetch.sh at the commit in adapters/atif-python/PIN.
Each fixture's expectation comes from upstream (its valid/ or invalid/ directory and the `rules`
of its case.json); the TCK does not trust it as truth. Every case carries an adjudication note,
and `atif-check-cases` checks each one is fair to every v2 interpretation it assumes.

Run:  adapters/atif-python/fetch.sh && python3 tools/v2/import_upstream.py
"""

import json
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
UP = ROOT / "adapters" / "atif-python" / "upstream"
OUT = ROOT / "cases" / "v2" / "upstream"
PIN = (ROOT / "adapters" / "atif-python" / "PIN").read_text().strip()
SOURCE = "harbor-framework/atif"

# Fixtures whose verdict depends on an open question (spec/v2.0/ambiguities.md) that upstream
# answers one way without saying so. Found by atif-check-cases.
ASSUMES = {
    "events/valid/duplicate-event-id-warning": {"AMB-106": "warn"},
    "events/valid/forward-compat-v2.1": {"AMB-105": "lenient"},
    "events/invalid/cross-step-action-ref": {"AMB-107": "step"},
    "events/invalid/explicit-null-typed-field": {"AMB-101": "reject"},
    # v1 fixtures, against the v1 open questions (spec/v1.8/ambiguities.md).
    "v1/valid/audio-media-type-aliases-v1.8": {"AMB-004": "aliases|aliases-normalized"},
    "v1/valid/subagent-ref-session-id-only-v1.6": {"AMB-007": "declared"},
    "v1/invalid/audio-negative-duration": {"AMB-012": "counts-nonneg|harbor-subset"},
    "v1/invalid/audio-source-extra-field": {"AMB-001": "reject"},
    "v1/invalid/broken-v1.7-subagent-ref": {"AMB-005": "reject"},
    "v1/invalid/image-source-extra-field": {"AMB-001": "reject"},
    "v1/invalid/missing-session-id-v1.6": {"AMB-007": "declared"},
    "v1/invalid/tool-call-extra-field": {"AMB-001": "reject"},
}

# Fixtures that break a rule besides the one upstream lists. An implementation may stop at its
# first violation, so each is repaired to break only the listed rule: (old, new, note).
REPAIRS = {
    "trajectories/invalid/content-part-type-mismatch": (
        '"source":{"media_type":"image/png"}',
        '"source":{"media_type":"image/png","uri":"https://example.com/a.png"}',
        "Repaired: upstream's image source has neither digest nor uri, which also breaks "
        "schema-violation (a BlobReference needs one); the TCK copy adds a uri so the document "
        "breaks only the listed rule.",
    ),
}


# v1 fixtures: upstream lists coarse v1-* slugs (v1-invalid-content-part covers six RFC rules);
# the TCK's registry is finer. Each invalid fixture's rule, adjudicated against the RFC.
V1_RULES = {
    "audio-negative-duration": "ATIF-NUM-001",
    "audio-source-extra-field": "ATIF-SCHEMA-001",
    "audio-video-media-type": "ATIF-AUD-001",
    "broken-v1.7-subagent-ref": "ATIF-REF-004",
    "content-part-audio-missing-source": "ATIF-CP-003",
    "content-part-audio-with-image-source": "ATIF-CP-004",
    "content-part-audio-with-text": "ATIF-CP-002",
    "content-part-image-missing-source": "ATIF-CP-003",
    "content-part-image-with-audio-source": "ATIF-CP-004",
    "content-part-image-with-text": "ATIF-CP-002",
    "content-part-text-missing-text": "ATIF-CP-002",
    "content-part-text-with-audio-source": "ATIF-CP-003",
    "content-part-text-with-image-source": "ATIF-CP-003",
    "image-source-extra-field": "ATIF-SCHEMA-001",
    "invalid-audio-media-type": "ATIF-AUD-001",
    "invalid-image-media-type": "ATIF-IMG-001",
    "invalid-schema-version": "ATIF-ROOT-001",
    "llm-call-count-negative": "ATIF-STEP-008",
    "llm-call-count-non-integer": "ATIF-STEP-008",
    "llm-call-count-zero-with-metrics": "ATIF-STEP-009",
    "llm-call-count-zero-with-reasoning": "ATIF-STEP-009",
    "missing-agent": "ATIF-ROOT-003",
    "missing-session-id-v1.6": "ATIF-ROOT-002",
    "non-sequential-step-id": "ATIF-STEP-003",
    "subagent-duplicate-trajectory-id": "ATIF-SUB-003",
    "subagent-missing-trajectory-id": "ATIF-SUB-002",
    "subagent-non-sequential-step-id": "ATIF-STEP-003",
    "subagent-ref-empty": "ATIF-REF-001",
    "subagent-ref-session-id-only": "ATIF-REF-001",
    "tool-call-extra-field": "ATIF-SCHEMA-001",
    "unresolved-source-call-id": "ATIF-OBS-003",
}

# Golden-pair documents that are not valid, keyed by "<suite>/<case>/<input|expected>":
# (rule, assumes, note). Upstream says so for consolidation (allow_invalid_input /
# allow_invalid_output); reader inputs are invalid by purpose (a lenient reader recovers them).
INVALID_DOCS = {
    "consolidation/branch-paired-with-action/input": ("invalid-branch", None,
        "Upstream marks it allow_invalid_input: a branch paired with an action payload (EventBranch)."),
    "consolidation/unknown-after-event-id-fallback/input": ("invalid-branch", None,
        "Upstream marks it allow_invalid_input: after_event_id names no event (Streaming rule 5)."),
    "consolidation/missing-action-name/expected": ("schema-violation", None,
        "Upstream marks it allow_invalid_output: the consolidated Action has no name, which the schema requires."),
    "consolidation/missing-agent-name/expected": ("schema-violation", None,
        "Upstream marks it allow_invalid_output: no agent name was ever supplied, and Trajectory.agent.name is required."),
    "reader/headerless-events/input": ("invalid-meta-header", None,
        "A reader case: line 1 is not a meta record."),
    "reader/repeated-meta/input": ("invalid-meta-header", None,
        "A reader case: a second meta record after line 1."),
    "reader/truncated-final-line/input": ("invalid-json", None,
        "A reader case: the last line is cut off mid-object."),
    "reader/protojson-ints/input": ("schema-violation", {"AMB-103": "reject"},
        "A reader case: int64 fields written as JSON strings, as protojson emits them. Invalid only "
        "if a strict validator rejects string-encoded integers."),
    "reader/unknown-record-and-meta-field/expected": ("unknown-field", None,
        "Upstream marks it allow_unknown_meta_fields: the re-emitted meta keeps future_hint, which "
        "DocumentMeta does not define (the document declares ATIF-v2.0, so no forward-compat leniency applies)."),
}

# Golden-pair documents that are valid only under an answer to an open question.
DOC_ASSUMES = {
    "consolidation/duplicate-event-id/input": ({"AMB-106": "warn"},
        "Repeats an event_id, which upstream treats as a warning (consolidation-duplicate-event-id)."),
    "migration/v1.7-embedded-subagents/input": ({"AMB-006": "parent"},
        "A nested subagent's embedded ref names a trajectory in its parent's subagent_trajectories, "
        "not the root's (AMB-006). Upstream resolves embedded refs anywhere in the document, under "
        "which it is also valid."),
    "migration/v1.8-audio/input": ({"AMB-004": "aliases|aliases-normalized"},
        "Uses an audio media type alias, which upstream accepts (AMB-004)."),
    "migration/tool-call-id-collision/input": ({"AMB-003": "none"},
        "Repeats a tool_call_id within one step (the case's point: migration uniquifies them). The "
        "RFC says tool_call_id is a 'unique identifier' without saying over what (AMB-003); upstream "
        "treats it as unchecked."),
}

# Documents left out, with the reason; the report lists them.
SKIPPED = {
    "consolidation/invalid-event-payload/input":
        "Breaks two rules on purpose (invalid-envelope-id and schema-violation): a fair case breaks one.",
    "reader/unknown-record-and-meta-field/input":
        "Breaks two rules on purpose (invalid-record-type and unknown-field): a fair case breaks one.",
    "migration/naive-timestamp-and-metric-alias/input":
        "Uses date-only and colon-less-offset timestamps, valid under upstream's archival ISO 8601 "
        "profile (AMB-009). The oracle models only the extended profile, so the case could not be "
        "checked as fair.",
}


def kind_of(name):
    return "events" if name.endswith(".atif-e.jsonl") else "trajectories"


def version_of(path):
    """The RFC version a v1 document declares (ATIF-v1.7 -> 1.7); None for an unknown one, which
    runs everywhere (rejecting it is part of the format)."""
    v = json.loads(path.read_text())["schema_version"].removeprefix("ATIF-v")
    return v if v in ("1.0", "1.1", "1.2", "1.3", "1.4", "1.5", "1.6", "1.7", "1.8") else None


def main():
    shutil.rmtree(OUT, ignore_errors=True)
    cases = []

    def add(src, rel, case_id, upstream_path, expect, adjudication, version="2.0", assumes=None):
        assert expect["valid"] != bool(expect.get("violations")), f"{case_id}: verdict and rules disagree"
        rules = expect.get("violations", [])
        dst = OUT / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        text = src.read_text(encoding="utf-8")
        repair = REPAIRS.get(case_id)
        if repair:
            assert text.count(repair[0]) == 1, f"{case_id}: repair no longer applies"
            text = text.replace(repair[0], repair[1])
            adjudication += " " + repair[2]
        dst.write_text(text, encoding="utf-8")
        assumes = assumes or ASSUMES.get(case_id)
        if assumes:
            adjudication += " Its verdict depends on " + ", ".join(f"{k}={v}" for k, v in assumes.items()) + "."
        cases.append({
            "id": "v2/upstream/" + case_id,
            "input": rel,
            "status": "proposed",
            **({"version": version} if version else {}),
            "profiles": ["core"] if rel.endswith(".json") else ["core", f"v2-{kind_of(rel)}"],
            **({"rules": rules} if rules else {}),
            **({"assumes": assumes} if assumes else {}),
            "provenance": {"source": SOURCE, "commit": PIN, "path": upstream_path},
            "expect": expect,
            "adjudication": adjudication,
        })

    conf = UP / "conformance" / "v2"
    for kind in ("events", "trajectories"):
        for verdict in ("valid", "invalid"):
            base = conf / kind / verdict
            for d in sorted(p for p in base.iterdir() if p.is_dir()):
                meta = json.loads((d / "case.json").read_text())
                (inp,) = [p for p in d.iterdir() if p.name.startswith("input.")]
                rel = f"{kind}/{verdict}/{d.name}{inp.name.removeprefix('input')}"
                rules = meta.get("rules") or []
                expect = {"valid": verdict == "valid"}
                note = meta.get("description", "").strip()
                if rules and verdict == "valid":
                    # Upstream lists the warnings (or, for forward-compat, the rules it relaxes).
                    note += " Upstream lists " + ", ".join(rules) + "."
                elif rules:
                    expect["violations"] = rules
                note += (" Agrees with SPEC.md and the schemas: " +
                         ("the document is valid." if verdict == "valid"
                          else "it breaks " + ", ".join(rules) + "."))
                add(inp, rel, f"{kind}/{verdict}/{d.name}", f"conformance/v2/{kind}/{verdict}/{d.name}/{inp.name}", expect, note.strip())

    for ex in sorted((UP / "examples").glob("*.jsonl")):
        add(ex, f"examples/{ex.name}", f"examples/{kind_of(ex.name)}/{ex.name.split('.')[0]}", f"spec/v2.0/examples/{ex.name}", {"valid": True},
            "The spec's own example document. Valid.")

    # v1 fixtures.
    v1 = UP / "conformance" / "v1"
    for verdict in ("valid", "invalid"):
        for d in sorted(p for p in (v1 / verdict).iterdir() if p.is_dir()):
            meta = json.loads((d / "case.json").read_text()) if (d / "case.json").exists() else {}
            inp = d / "input.json"
            expect = {"valid": verdict == "valid"}
            note = meta.get("description", "").strip()
            if verdict == "invalid":
                rule = V1_RULES[d.name]
                expect["violations"] = [rule]
                note += f" Upstream lists {', '.join(meta.get('rules', []))}; under the RFC it breaks {rule}."
            else:
                note += " Valid under the RFC."
            add(inp, f"v1/{verdict}/{d.name}.json", f"v1/{verdict}/{d.name}", f"conformance/v1/{verdict}/{d.name}/input.json",
                expect, note.strip(), version=version_of(inp))
    assert set(V1_RULES) == {d.name for d in (v1 / "invalid").iterdir() if d.is_dir()}, "V1_RULES is stale"

    # Golden-pair suites: every input and expected document.
    seen = set()
    for suite in ("consolidation", "hydration", "migration", "reader"):
        for d in sorted(p for p in (conf / suite).iterdir() if p.is_dir()):
            meta = json.loads((d / "case.json").read_text()) if (d / "case.json").exists() else {}
            docs = sorted(p for p in d.iterdir() if p.name.startswith(("input.", "expected.")))
            docs += sorted((d / "refs").glob("*.json")) if (d / "refs").is_dir() else []
            for doc in docs:
                role = "refs/" + doc.stem if doc.parent.name == "refs" else doc.name.split(".")[0]
                key = f"{suite}/{d.name}/{role}"
                seen.add(key)
                if key in SKIPPED:
                    continue
                ext = doc.name[doc.name.index("."):] if doc.parent.name != "refs" else ".json"
                rel = f"{suite}/{d.name}/{role}{ext}"
                note = meta.get("description", "").strip()
                assumes = None
                if key in INVALID_DOCS:
                    rule, assumes, why = INVALID_DOCS[key]
                    expect = {"valid": False, "violations": [rule]}
                    note += " " + why + f" It breaks {rule}."
                else:
                    expect = {"valid": True}
                    if key in DOC_ASSUMES:
                        assumes, why = DOC_ASSUMES[key]
                        note += " " + why
                    note += " Valid: a " + ("consolidated, hydrated or migrated document" if role == "expected"
                                            else "pipeline input") + " that breaks no rule."
                version = version_of(doc) if doc.suffix == ".json" else "2.0"
                add(doc, rel, key, f"conformance/v2/{suite}/{d.name}/{doc.relative_to(d)}", expect, note.strip(),
                    version=version, assumes=assumes)
    for table in (INVALID_DOCS, DOC_ASSUMES, SKIPPED):
        stale = set(table) - seen
        assert not stale, f"stale keys: {stale}"

    ids = [c["id"] for c in cases]
    assert len(ids) == len(set(ids)), "duplicate case ids"
    manifest = {"suite": "atif-v2.0-upstream", "cases": cases}
    (OUT / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"{len(cases)} cases -> {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
