#!/usr/bin/env sh
# Runs the Go adapter (needs Go; go.mod pins golang.org/x/exp, which may fetch a newer Go toolchain).
HERE=$(cd "$(dirname "$0")" && pwd)
cd "$HERE" && go build -o "$HERE/.bin/adapter" . && exec "$HERE/.bin/adapter" "$@"
