#!/usr/bin/env bash
# Vendor Harbor's ATIF models and validator at the pinned commit (only pydantic is needed).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
sha="$(cat "$here/PIN")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git -C "$work" init -q
git -C "$work" remote add origin https://github.com/harbor-framework/harbor
git -C "$work" fetch -q --depth 1 --filter=blob:none origin "$sha"
git -C "$work" sparse-checkout set --no-cone /src/harbor/models/trajectories/ /src/harbor/utils/trajectory_validator.py /tests/golden/ /examples/tasks/ /packages/harbor-atif2otel/tests/fixtures/ >/dev/null
git -C "$work" checkout -q FETCH_HEAD
rm -rf "$here/vendor" && mkdir -p "$here/vendor/harbor/models" "$here/vendor/harbor/utils"
cp -r "$work/src/harbor/models/trajectories" "$here/vendor/harbor/models/"
cp "$work/src/harbor/utils/trajectory_validator.py" "$here/vendor/harbor/utils/"
touch "$here/vendor/harbor/__init__.py" "$here/vendor/harbor/models/__init__.py" "$here/vendor/harbor/utils/__init__.py"
echo "$sha" > "$here/vendor/PIN"
# Upstream test data is copied for import as *candidate* cases (not trusted as truth).
rm -rf "$here/upstream" && mkdir -p "$here/upstream"
cp -r "$work/tests/golden" "$here/upstream/golden"
mkdir -p "$here/upstream/examples" "$here/upstream/atif2otel"
for d in "$work"/examples/tasks/hello-load-atif-trajectory-*; do
  find "$d" -name trajectory.json -exec cp {} "$here/upstream/examples/$(basename "$d").json" \;
done
cp "$work"/packages/harbor-atif2otel/tests/fixtures/*.json "$here/upstream/atif2otel/"
echo "vendored harbor@$sha"
