#!/usr/bin/env python3
"""Import the v2 validation fixtures of harbor-framework/atif's own conformance suite, plus the
spec's two example documents, as *proposed* v2 cases under cases/v2/upstream/.

Sources are vendored by adapters/atif-python/fetch.sh at the commit in adapters/atif-python/PIN.
Each fixture's expectation comes from upstream (its valid/ or invalid/ directory and the `rules`
of its case.json); the TCK does not trust it as truth. Every case carries an adjudication note,
and `atif-check-cases` checks each one is fair to every v2 interpretation it assumes.

Run:  adapters/atif-python/fetch.sh && python3 tools/import_v2_upstream.py
"""

import json
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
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


def kind_of(name):
    return "events" if name.endswith(".atif-e.jsonl") else "trajectories"


def main():
    shutil.rmtree(OUT, ignore_errors=True)
    cases = []

    def add(src, rel, case_id, upstream_path, expect, adjudication):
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
        assumes = ASSUMES.get(case_id)
        if assumes:
            adjudication += " Its verdict depends on " + ", ".join(f"{k}={v}" for k, v in assumes.items()) + "."
        cases.append({
            "id": "v2/upstream/" + case_id,
            "input": rel,
            "status": "proposed",
            "version": "2.0",
            "profiles": ["core", f"v2-{kind_of(rel)}"],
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
                if rules:
                    expect["violations"] = rules
                note = meta.get("description", "").strip()
                note += (" Agrees with SPEC.md and the schemas: " +
                         ("the document is valid." if verdict == "valid"
                          else "it breaks " + ", ".join(rules) + "."))
                add(inp, rel, f"{kind}/{verdict}/{d.name}", f"conformance/v2/{kind}/{verdict}/{d.name}/{inp.name}", expect, note.strip())

    for ex in sorted((UP / "examples").glob("*.jsonl")):
        add(ex, f"examples/{ex.name}", f"examples/{kind_of(ex.name)}/{ex.name.split('.')[0]}", f"spec/v2.0/examples/{ex.name}", {"valid": True},
            "The spec's own example document. Valid.")

    ids = [c["id"] for c in cases]
    assert len(ids) == len(set(ids)), "duplicate case ids"
    manifest = {"suite": "atif-v2.0-upstream", "cases": cases}
    (OUT / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"{len(cases)} cases -> {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
