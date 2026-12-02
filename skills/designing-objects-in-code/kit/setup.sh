#!/bin/sh
# setup.sh - The kit's Python, once for every project: build123d and friends
# in kit/.venv. Python 3.12, since the newest Pythons often lack build123d's
# OCP wheels. Needs uv (https://docs.astral.sh/uv/); run again to repair.
set -e
KIT=$(cd "$(dirname "$0")" && pwd)
if ! command -v uv >/dev/null; then
    echo "setup.sh needs uv: brew install uv (or see https://docs.astral.sh/uv/)" >&2
    exit 1
fi
uv venv -p 3.12 "$KIT/.venv"
uv pip install -p "$KIT/.venv" -r "$KIT/requirements.txt"
echo "Ready: $KIT/.venv"
