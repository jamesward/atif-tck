#!/usr/bin/env sh
# Runs the zio-evals adapter (needs scala-cli and a JDK 23+, for adapter.scala's --sun-misc-unsafe-memory-access;
# it fetches zio-evals on first use).
# ZIO_EVALS_VERSION picks another version than the one in VERSION, for example a publishLocal build.
# SCALA_CLI_OPTS adds options to `scala-cli run`, for example `--java-home <a JDK 23+>`.
HERE=$(cd "$(dirname "$0")" && pwd)
V=${ZIO_EVALS_VERSION:-$(cat "$HERE/VERSION")}
exec scala-cli run $SCALA_CLI_OPTS --server=false -q --dep "com.jamesward::zio-evals:$V" --java-prop "zio_evals.version=$V" "$HERE/adapter.scala" -- "$@"
