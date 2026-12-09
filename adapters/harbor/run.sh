#!/usr/bin/env bash
exec uv run --quiet --no-project --with pydantic==2.14.2 python -I "$(dirname "$0")/adapter.py" "$@"
