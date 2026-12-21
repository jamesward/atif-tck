#!/usr/bin/env python3
"""Generate lean/Atif/V2/Schema.lean from the ATIF v2.0 JSON Schemas and atif.proto.

The JSON Schemas and the Protobuf schema are normative projections of the v2.0 spec (SPEC.md,
"Companion Documents and Schema Precedence"). This flattens every object definition into a field
table the Lean checker walks: field types, required fields, dependent requirements, the fewest
fields (minProperties) and array items (minItems), and the int32
or int64 wire range from atif.proto. The few unions (ContentPart, CanonicalAction, TrajectoryEvent,
EventRecord, BlobReference) are tagged here and decided by hand in lean/Atif/V2/Check.lean, so each
fault gets the rule the registry gives it.

    python3 tools/v2/gen_schema.py            # rewrite lean/Atif/V2/Schema.lean
    python3 tools/v2/gen_schema.py --check    # fail if it is out of date
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = ROOT / "spec" / "v2.0" / "schema"
OUT = ROOT / "lean" / "Atif" / "V2" / "Schema.lean"
FILES = ["atif-record.schema.json", "common-defs.schema.json", "canonical-actions.schema.json"]

# Definitions that are value types, not objects: turned into a field type wherever they are used.
PRIMITIVES = {
    "Timestamp": "Ty.timestamp",
    "Sha256Urn": "Ty.sha256",
    "JsonObject": "Ty.jsonObj",
    "Extensions": "Ty.extensions",
    "ModifiedFieldsMap": "Ty.modMap",
}

# Unions, decided in Check.lean.
UNIONS = {
    "ContentPart": "Union.contentPart true false",
    "ContentPartEvent": "Union.contentPart false false",
    "OutputContentPart": "Union.contentPart true true",
    "OutputContentPartEvent": "Union.contentPart false true",
    "CanonicalAction": "Union.canonical",
    "CanonicalActionStrict": "Union.canonical",
    "CanonicalActionPartial": "Union.canonical",
    "TrajectoryEvent": "Union.event",
    "EventRecord": "Union.eventRecord",
    "BlobReference": "Union.blob",
    "MediaSource": "Union.blob",
}


def load() -> dict:
    defs = {}
    for f in FILES:
        for name, d in json.loads((SCHEMA / f).read_text())["$defs"].items():
            assert name not in defs, name
            defs[name] = d
    return defs


def ref_name(ref: str) -> str:
    return ref.rsplit("/", 1)[-1]


def int32_fields() -> set[str]:
    """Field names that atif.proto declares int32 everywhere it declares them."""
    text = (SCHEMA / "atif.proto").read_text()
    kinds: dict[str, set[str]] = {}
    for kind, name in re.findall(r"\b(int32|int64)\s+(\w+)\s*=", text):
        kinds.setdefault(name, set()).add(kind)
    return {n for n, ks in kinds.items() if ks == {"int32"}}


def flatten(defs: dict, name: str) -> dict:
    """The object definition behind `name`: properties, required, dependentRequired."""
    d = defs[name]
    if "$ref" in d and "properties" not in d:
        return flatten(defs, ref_name(d["$ref"]))
    props, required, dep = dict(d.get("properties", {})), list(d.get("required", [])), dict(d.get("dependentRequired", {}))
    for part in d.get("allOf", []):
        if "$ref" in part:
            inner = flatten(defs, ref_name(part["$ref"]))
            props.update(inner["properties"])
            required += inner["required"]
            dep.update(inner["dep"])
        required += part.get("required", [])
    if props:
        assert d.get("additionalProperties", False) is False or name == "JsonObject", name
    return {"properties": props, "required": list(dict.fromkeys(required)), "dep": dep,
            "minProps": d.get("minProperties", 0)}


def lean_str(s: str) -> str:
    return json.dumps(s)


def ty(defs: dict, s: dict, field: str, int32: set[str]) -> str:
    if "$ref" in s:
        n = ref_name(s["$ref"])
        if n in PRIMITIVES:
            return PRIMITIVES[n]
        target = defs[n]
        if "enum" in target:
            return f"Ty.enum [{', '.join(lean_str(v) for v in target['enum'])}]"
        if target.get("type") == "string":
            return f"Ty.str {target.get('minLength', 0)}"
        return f"Ty.ref {lean_str(n)}"
    if "const" in s:
        return f"Ty.const {lean_str(s['const'])}"
    if "enum" in s:
        return f"Ty.enum [{', '.join(lean_str(v) for v in s['enum'])}]"
    t = s.get("type")
    if t == "string":
        return f"Ty.str {s.get('minLength', 0)}"
    if t == "integer":
        lo = s.get("minimum")
        hi = s.get("maximum")
        wide = "false" if field in int32 else "true"
        return f"Ty.int {opt(lo)} {opt(hi)} {wide}"
    if t == "number":
        return f"Ty.num {opt(s.get('minimum'))}"
    if t == "boolean":
        return "Ty.bool"
    if t == "array":
        return f"Ty.arr ({ty(defs, s['items'], field, int32)}) {s.get('minItems', 0)}"
    if t == "object" and s.get("additionalProperties", True) is True and "properties" not in s:
        return "Ty.jsonObj"
    raise ValueError(f"unhandled schema for {field}: {s}")


def opt(v) -> str:
    return "none" if v is None else f"(some {v if v >= 0 else f'({v})'})"


def generate() -> str:
    defs = load()
    int32 = int32_fields()
    objects = []
    for name in sorted(defs):
        if name in PRIMITIVES:
            continue
        d = defs[name]
        if d.get("type") == "string" or "enum" in d:
            continue
        if name in ("ContentPartBase", "OutputContentPartBase", "CanonicalVariantUnion"):
            continue  # folded into their unions
        flat = flatten(defs, name)
        if not flat["properties"]:
            raise ValueError(f"no properties: {name}")
        fields = ",\n      ".join(
            f"({lean_str(f)}, {ty(defs, s, f, int32)})" for f, s in flat["properties"].items()
        )
        req = ", ".join(lean_str(r) for r in flat["required"])
        dep = ", ".join(f"({lean_str(a)}, {lean_str(b)})" for a, bs in flat["dep"].items() for b in bs)
        union = UNIONS.get(name)
        objects.append(
            f"  ({lean_str(name)}, {{\n    fields := [\n      {fields}],\n    required := [{req}],\n"
            f"    depReq := [{dep}]"
            + (f",\n    minProps := {flat['minProps']}" if flat["minProps"] else "")
            + (f",\n    union := some ({union})" if union else "")
            + " })"
        )
    variants = defs["CanonicalActionType"]["enum"]
    body = ",\n".join(objects)
    return f"""import Atif.V2.Types

/-!
# ATIF v2.0 object tables (generated)

Generated by `tools/v2/gen_schema.py` from `spec/v2.0/schema/` (the normative JSON Schemas, and
atif.proto for which integers are int32). Do not edit: change the generator and rerun it.
-/
namespace Atif.V2

/-- Every object definition, by its JSON Schema name. -/
def objects : List (String × ObjSpec) := [
{body}]

/-- `CanonicalActionType`: the variant keys of a `CanonicalAction`, plus `mcp_tool`. -/
def canonicalTypes : List String := [{', '.join(lean_str(v) for v in variants)}]

end Atif.V2
"""


def main() -> int:
    text = generate()
    if "--check" in sys.argv:
        if not OUT.exists() or OUT.read_text() != text:
            print(f"{OUT.relative_to(ROOT)} is out of date: run python3 tools/v2/gen_schema.py", file=sys.stderr)
            return 1
        return 0
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
