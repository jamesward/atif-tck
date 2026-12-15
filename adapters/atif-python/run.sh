#!/usr/bin/env bash
# The SDK needs Python >= 3.12 and nothing else.
exec "${PYTHON:-python3}" -I "$(dirname "$0")/adapter.py" "$@"
