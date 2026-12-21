#!/usr/bin/env bash
# Checks a finished atif-tck binary, as it will be shipped: check-binary.sh BINARY VERSION [--packed]
#
# - it reports VERSION;
# - run from another directory with no cases there, it extracts its built-in cases and the oracle linked into it
#   passes every verified case; the same with the repository's cases/;
# - it runs an adapter as a process (atif-lean, which must be built), with the same result;
# - it needs only libraries every system has. ldd can't read a UPX-packed binary: --packed skips this check, which
#   the binary passed before packing.
set -euo pipefail

bin=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
expected="atif-tck $2"
root=$(cd "$(dirname "$0")/../.." && pwd)

actual=$("$bin" --version)
[ "$actual" = "$expected" ] || { echo "expected '$expected', got '$actual'"; exit 1; }
echo "version: $actual"

cd "$(mktemp -d "${RUNNER_TEMP:-/tmp}/check-binary.XXXXXX")"
echo "built-in cases, linked oracle:"
XDG_CACHE_HOME="$PWD/cache" "$bin" | sed -n '1,4p;$p'
[ -f cache/atif-tck/cases-*/v1/generated/manifest.json ] || { echo "built-in cases were not extracted"; exit 1; }
echo "cases/, linked oracle:"
"$bin" --cases "$root/cases" | sed -n '3,4p'
echo "atif-lean as a process:"
"$bin" --cases "$root/cases" --no-oracle --adapter lean="$root/lean/.lake/build/bin/atif-lean" | sed -n '3,4p'

if [ "${3:-}" = --packed ]; then
    echo "shared libraries: not checked (packed)"
else
case "$(uname -s)" in
    Linux)
        libs=$(ldd "$bin" | awk '{print $1}')
        allowed='^(linux-vdso\.so\.1|/lib64/ld-linux-x86-64\.so\.2|lib(c|m|gcc_s|pthread|dl|rt)\.so\.[0-9]+)$'
        ;;
    Darwin)
        libs=$(otool -L "$bin" | tail -n +2 | awk '{print $1}')
        allowed='^(/usr/lib/|/System/Library/)'
        ;;
    *) echo "unsupported OS"; exit 1 ;;
esac
unexpected=$(echo "$libs" | grep -Ev "$allowed" || true)
[ -z "$unexpected" ] || { echo "unexpected shared libraries:"; echo "$unexpected"; exit 1; }
echo "shared libraries:" $libs
fi

echo "size: $(wc -c < "$bin" | tr -d ' ') bytes"
