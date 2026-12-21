#!/usr/bin/env python3
"""Import third-party ATIF documents as *candidate* cases: files whose validity has not been
adjudicated. Candidates run against every adapter; the runner reports each verdict and whether
the adapters agree. A person then adjudicates each candidate against the RFC and moves it into
a verified manifest with an `expect` and an `adjudication` note.

Sources: Harbor's golden files, example tasks and atif2otel fixtures (vendored by
adapters/harbor/fetch.sh at the commit in adapters/harbor/PIN), plus the RFC's own examples.
"""

import json
import re
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
UP = ROOT / "adapters" / "harbor" / "upstream"
OUT = ROOT / "cases" / "v1" / "candidates"
PIN = (ROOT / "adapters" / "harbor" / "PIN").read_text().strip()
RFC = ROOT / "spec" / "v1.8" / "rfc-0001-trajectory-format.snapshot.md"



KNOWN_VERSION = re.compile(r"ATIF-v(1\.[0-8])")


def declared_version(path):
    """The ATIF version a case's document declares ("1.6"), when it is one the RFC defines.

    Adapters that don't claim that version skip the case. Documents with no, malformed or unknown
    versions get none: every adapter runs them, because rejecting them is part of the format.
    """
    p = path / "trajectory.json" if path.is_dir() else path
    try:
        doc = json.loads(p.read_text())
    except (ValueError, OSError):
        return None
    v = doc.get("schema_version") if isinstance(doc, dict) else None
    m = KNOWN_VERSION.fullmatch(v) if isinstance(v, str) else None
    return m.group(1) if m else None

def is_atif(path):
    try:
        d = json.loads(path.read_text())
    except Exception:
        return False
    return isinstance(d, dict) and str(d.get("schema_version", "")).startswith("ATIF-")


def main():
    for sub in ("harbor-golden", "harbor-examples", "harbor-atif2otel", "rfc"):
        shutil.rmtree(OUT / sub, ignore_errors=True)
    entries = []

    def add(src, group, name, upstream_path, notes=None):
        dst = OUT / group / name
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, dst)
        e = {"id": f"v1/{group}/{name.removesuffix('.json')}", "input": f"{group}/{name}", "status": "candidate",
             "profiles": ["core"], "provenance": {"source": "harbor-framework/harbor", "commit": PIN, "path": upstream_path}}
        if notes:
            e["notes"] = notes
        entries.append(e)

    for f in sorted((UP / "golden").rglob("*.json")):
        if is_atif(f):
            add(f, "harbor-golden", f.name, f"tests/golden/{f.relative_to(UP / 'golden')}")
    for f in sorted((UP / "examples").glob("*.json")):
        if is_atif(f):
            add(f, "harbor-examples", f.name, f"examples/tasks/{f.stem}/…/trajectory.json")
    for f in sorted((UP / "atif2otel").glob("*.json")):
        if is_atif(f):
            add(f, "harbor-atif2otel", f.name, f"packages/harbor-atif2otel/tests/fixtures/{f.name}",
                notes="named *_fail by upstream: the name refers to the agent run's outcome, not necessarily ATIF validity")

    # The RFC's own examples.
    text = RFC.read_text()
    sec4 = text[text.index("## **IV. Example"):text.index("## **V. Real-World")]
    ex4 = re.search(r"```json\n(.*?)```", sec4, re.S).group(1)
    (OUT / "rfc").mkdir(parents=True, exist_ok=True)
    (OUT / "rfc" / "section-iv-example.json").write_text(ex4)
    sec7 = text[text.index("## **VII. Context Management"):text.index("## **References")]
    step7 = json.loads(re.search(r"```json\n(.*?)```", sec7, re.S).group(1))
    # The Section VII example is a single step (step_id 5); wrap it in the smallest trajectory around it.
    wrapped = {
        "schema_version": "ATIF-v1.7",
        "session_id": "rfc-section-vii",
        "agent": {"name": "a", "version": "1"},
        "steps": [{"step_id": i, "source": "user", "message": f"turn {i}"} for i in range(1, 5)] + [step7],
    }
    (OUT / "rfc" / "section-vii-example-wrapped.json").write_text(json.dumps(wrapped, indent=2) + "\n")
    for name, path, notes in [
        ("section-iv-example.json", "rfcs/0001-trajectory-format.md §IV", None),
        ("section-vii-example-wrapped.json", "rfcs/0001-trajectory-format.md §VII",
         "the §VII step, unchanged, after four filler user steps so its step_id 5 is in sequence"),
    ]:
        e = {"id": f"v1/rfc/{name.removesuffix('.json')}", "input": f"rfc/{name}", "status": "candidate",
             "profiles": ["core"], "provenance": {"source": "harbor-framework/harbor", "commit": PIN, "path": path}}
        if notes:
            e["notes"] = notes
        entries.append(e)

    for e in entries:
        version = declared_version(OUT / e["input"])
        if version:
            e["version"] = version

    # Merge first-pass adjudications (status "proposed": awaiting maintainer review).
    adj = json.loads((OUT / "adjudications.json").read_text())["cases"] if (OUT / "adjudications.json").exists() else {}
    for e in entries:
        a = adj.get(e["id"])
        if a:
            e["status"] = "proposed"
            e["expect"] = a["expect"]
            e["adjudication"] = a["adjudication"]
            if "assumes" in a:
                e["assumes"] = a["assumes"]
    (OUT / "manifest.json").write_text(json.dumps({"suite": "candidates", "cases": entries}, indent=2) + "\n")
    print(f"wrote {len(entries)} candidates to {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
