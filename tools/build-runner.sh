#!/usr/bin/env bash
# Build the Scala Native runner into bin/atif-conformance.
#   MODE=debug tools/build-runner.sh   (fast link, for development; default: release-fast)
# Kyo 1.0.0-RC7's macros need a JDK 25+ compiler: set JAVA_HOME accordingly.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${MODE:-release-fast}"
args=(package --power runner --native-mode "$mode" -o bin/atif-conformance -f --server=false)
[ -n "${JAVA_HOME:-}" ] && args+=(--java-home "$JAVA_HOME")
mkdir -p bin
exec ${SCALA_CLI:-scala-cli} "${args[@]}"
