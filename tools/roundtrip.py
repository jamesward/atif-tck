"""Round-trip check for a data-binding implementation.

For every case expected valid (and every candidate the oracle accepts), have the implementation read
the document and write it back, then:
  - validate what it wrote with the Lean oracle, and
  - list every value that changed or disappeared on the way.

Usage: python3 tools/roundtrip.py ROUNDTRIP_CMD ORACLE_CMD [--interp ...]
  ROUNDTRIP_CMD is run as `sh -c 'ROUNDTRIP_CMD <path>'` and must print the re-serialized document.
  Example: python3 tools/roundtrip.py "adapters/go/run.sh roundtrip" lean/.lake/build/bin/atif-lean
"""

import json
import shlex
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def flatten(v, path=""):
    """Every leaf value by JSON pointer; null leaves are dropped (AMB-013: null is absent)."""
    if isinstance(v, dict):
        for k, x in v.items():
            yield from flatten(x, f"{path}/{k}")
    elif isinstance(v, list):
        for i, x in enumerate(v):
            yield from flatten(x, f"{path}/{i}")
    elif v is not None:
        yield path, v


def oracle_validate(oracle, paths):
    reqs = "".join(json.dumps({"id": i, "op": "validate", "path": str(p)}) + "\n" for i, p in enumerate(paths))
    out = subprocess.run(shlex.split(oracle), input=reqs + '{"id":-1,"op":"shutdown"}\n',
                         capture_output=True, text=True, check=True).stdout
    res = {}
    for line in out.splitlines():
        e = json.loads(line)
        res[e["id"]] = e["result"]
    return [res[i] for i in range(len(paths))]


def main():
    roundtrip, oracle = sys.argv[1], sys.argv[2]
    cases = []
    for m in sorted((ROOT / "cases").rglob("manifest.json")):
        for c in json.loads(m.read_text())["cases"]:
            if (c.get("expect") or {}).get("valid") and not c.get("assumes"):
                p = m.parent / c["input"]
                cases.append((c["id"], p / "trajectory.json" if p.is_dir() else p))
    tmp = Path(tempfile.mkdtemp())
    written, results = [], {}
    for cid, p in cases:
        r = subprocess.run(f"{roundtrip} {shlex.quote(str(p))}", shell=True, capture_output=True, text=True)
        if r.returncode != 0:
            results[cid] = {"read": False, "error": r.stderr.strip()[:200]}
            continue
        out = tmp / (cid.replace("/", "__") + ".json")
        out.write_text(r.stdout)
        written.append((cid, p, out))
    verdicts = oracle_validate(oracle, [o for _, _, o in written])
    for (cid, p, out), v in zip(written, verdicts):
        before = dict(flatten(json.loads(p.read_text())))
        after = dict(flatten(json.loads(out.read_text())))
        results[cid] = {
            "read": True,
            "output_valid": v["valid"],
            "output_violations": [f"{x.get('pointer')}: {x['message']}" for x in v["violations"]],
            "lost": sorted(k for k in before if k not in after),
            "changed": sorted(k for k in before if k in after and after[k] != before[k]),
            "added": sorted(f"{k}={json.dumps(after[k])}" for k in after if k not in before),
        }
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
