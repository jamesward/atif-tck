#!/usr/bin/env sh
# Runs the zio-evals adapter (needs scala-cli and a JDK 17+; it fetches zio-evals on first use).
HERE=$(cd "$(dirname "$0")" && pwd)
exec scala-cli $SCALA_CLI_OPTS run --server=false -q "$HERE/adapter.scala"
