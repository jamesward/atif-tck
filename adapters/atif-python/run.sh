#!/usr/bin/env bash
# The SDK needs Python >= 3.12; since 2.0.0, its validator also needs pydantic (atif[pydantic]).
exec uv run --quiet --no-project --python '>=3.12' --with pydantic==2.14.2 python -I "$(dirname "$0")/adapter.py" "$@"
