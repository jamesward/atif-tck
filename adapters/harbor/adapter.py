"""Conformance adapter for Harbor's reference ATIF validator.

Speaks the adapter protocol (protocol/adapter-protocol.md) over stdin/stdout and calls
`harbor.utils.trajectory_validator.TrajectoryValidator` from the vendored copy pinned in PIN.

Run with:  uv run --no-project --with pydantic==2.14.2 python -I adapters/harbor/adapter.py
"""

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "vendor"))

from harbor.utils.trajectory_validator import TrajectoryValidator  # noqa: E402

PIN = (HERE / "PIN").read_text().strip()

# How Harbor answers each open question (spec/v1.8/ambiguities.md), as observed in its source.
INTERPRETATIONS = {
    "AMB-001": "reject",              # extra="forbid" on every model
    "AMB-002": "reject",              # Step.validate_agent_only_fields
    "AMB-003": "none",                # tool_call_id uniqueness is not checked
    "AMB-004": "aliases-normalized",  # AudioSource.normalize_media_type: strip + lower + alias map
    "AMB-005": "ignore",              # embedded refs are not resolved
    "AMB-006": "n/a",
    "AMB-007": "latest",              # every document is validated against the latest model
    "AMB-008": "reject",              # steps: min_length=1
    "AMB-009": "python-fromisoformat",
    "AMB-010": "accept",
    "AMB-011": "1.0",                 # no version gating, so accepted in every version
    "AMB-012": "harbor-subset",       # ge=0 on total_steps, duration_sec, llm_call_count only
    "AMB-013": "null-is-absent",
    "AMB-015": "contiguous",
    "AMB-016": "last-wins",           # json.load
    "AMB-017": "accept",              # json.load accepts NaN / Infinity
}


def capabilities():
    return {
        "name": "harbor-trajectory-validator",
        "version": PIN,
        "description": "harbor.utils.trajectory_validator.TrajectoryValidator (vendored)",
        "spec_versions": [f"1.{i}" for i in range(9)],
        "roles": ["validator"],
        "ops": ["capabilities", "validate", "shutdown"],
        "profiles": ["core", "multimodal", "audio", "subagents", "filesystem"],
        "reports_rule_ids": False,
        "interpretations": INTERPRETATIONS,
    }


def validate(path, options):
    p = Path(path)
    if p.is_dir():
        p = p / "trajectory.json"
    v = TrajectoryValidator()
    ok = v.validate(p, validate_images=bool(options.get("filesystem", False)))
    return {
        "valid": bool(ok),
        "violations": [{"rule": None, "pointer": None, "message": e} for e in v.get_errors()],
        "warnings": [],
    }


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
        try:
            req = json.loads(line)
            rid = req.get("id")
            resp = {"id": rid, "ok": True, "result": handle(req)}
        except Exception as e:  # adapter errors are reported, never mistaken for "invalid"
            resp = {"id": rid, "ok": False, "error": f"{type(e).__name__}: {e}"}
        sys.stdout.write(json.dumps(resp) + "\n")
        sys.stdout.flush()
        if rid is not None and line and json.loads(line).get("op") == "shutdown":
            break


if __name__ == "__main__":
    main()
