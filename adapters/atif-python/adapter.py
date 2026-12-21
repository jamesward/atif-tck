"""Conformance adapter for the reference ATIF Python SDK (`atif`, ATIF v2.0).

Speaks the adapter protocol (protocol/adapter-protocol.md) over stdin/stdout and calls
`atif.validation.validate` from the vendored copy pinned in PIN (see fetch.sh).

Run with:  adapters/atif-python/run.sh   (Python >= 3.12 and pydantic, the `atif[pydantic]` extra)
"""

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "vendor"))

from atif.findings import Severity  # noqa: E402
from atif.validation import validate as sdk_validate  # noqa: E402

PIN = (HERE / "PIN").read_text().strip()

# How the SDK answers each v2 open question (spec/v2.0/ambiguities.md), as observed in its source.
INTERPRETATIONS = {
    "AMB-101": "reject",       # _validate_scalar_field: explicit null on a typed field
    "AMB-102": "accept",       # _as_exact_int accepts integral floats below 2^53
    "AMB-103": "reject",       # decimal strings are not integers
    "AMB-104": "reject",       # media type prefix checked against the part type
    "AMB-105": "lenient",      # newer minor versions are read leniently
    "AMB-106": "warn",         # duplicate-event-id is a WARNING
    "AMB-107": "step",         # action refs resolve within the step
    "AMB-108": "reject",       # duplicate environment names
    "AMB-109": "rdns-or-uri",
    "AMB-110": "reject",       # a step for an unknown trajectory: step-before-trajectory
}


def capabilities():
    return {
        "name": "atif-python",
        "version": PIN,
        "description": "atif.validation.validate from the reference Python SDK (vendored)",
        "spec_versions": ["2.0"],
        "roles": ["validator"],
        "ops": ["capabilities", "validate", "shutdown"],
        "profiles": ["core", "v2-events", "v2-trajectories"],
        "reports_rule_ids": True,
        "interpretations": INTERPRETATIONS,
    }


def pointer(f):
    if f.line is None:
        return None
    p = f"/{f.line}"
    if f.field_path:
        p += "/" + f.field_path.replace(".", "/").replace("[", "/").replace("]", "")
    return p


def entry(f):
    return {"rule": f.rule_id, "pointer": pointer(f), "message": f.message}


def validate(path, options):
    findings = sdk_validate(Path(path))
    errors = [entry(f) for f in findings if f.severity == Severity.ERROR]
    warnings = [entry(f) for f in findings if f.severity == Severity.WARNING]
    return {"valid": not errors, "violations": errors, "warnings": warnings}


def handle(req):
    op = req.get("op")
    if op == "capabilities":
        return capabilities()
    if op == "validate":
        return validate(req["path"], req.get("options") or {})
    if op == "shutdown":
        return {}
    raise ValueError(f"unsupported op '{op}'")


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        rid = None
        op = None
        try:
            req = json.loads(line)
            rid, op = req.get("id"), req.get("op")
            resp = {"id": rid, "ok": True, "result": handle(req)}
        except Exception as e:  # adapter errors are reported, never mistaken for "invalid"
            resp = {"id": rid, "ok": False, "error": f"{type(e).__name__}: {e}"}
        sys.stdout.write(json.dumps(resp) + "\n")
        sys.stdout.flush()
        if op == "shutdown":
            break


if __name__ == "__main__":
    main()
