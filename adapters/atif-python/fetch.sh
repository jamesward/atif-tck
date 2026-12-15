#!/usr/bin/env bash
# Vendor the reference Python SDK (`atif`, zero dependencies) from harbor-framework/atif at the
# pinned commit, plus its v2 conformance fixtures and spec examples for import as candidate cases.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
sha="$(cat "$here/PIN")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git -C "$work" init -q
git -C "$work" remote add origin https://github.com/harbor-framework/atif
git -C "$work" fetch -q --depth 1 --filter=blob:none origin "$sha"
git -C "$work" sparse-checkout set --no-cone /sdks/python/src/atif/ /conformance/ /spec/v2.0/examples/ >/dev/null
git -C "$work" checkout -q FETCH_HEAD
rm -rf "$here/vendor" && mkdir -p "$here/vendor"
cp -r "$work/sdks/python/src/atif" "$here/vendor/atif"
echo "$sha" > "$here/vendor/PIN"
# Upstream test data is copied for import as *candidate* cases (not trusted as truth).
rm -rf "$here/upstream" && mkdir -p "$here/upstream"
cp -r "$work/conformance" "$here/upstream/conformance"
cp -r "$work/spec/v2.0/examples" "$here/upstream/examples"
echo "vendored atif@$sha"
