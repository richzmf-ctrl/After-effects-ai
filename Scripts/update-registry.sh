#!/bin/bash
# Writes Documentation/REGISTRY.md from the code. With --check, only reports whether it is up to date.
set -euo pipefail
cd "$(dirname "$0")/.."
new="$(swift run --quiet zmf-analyze registry)"
if [ "${1:-}" = "--check" ]; then
  diff <(echo "$new") Documentation/REGISTRY.md >/dev/null || { echo "::error::Documentation/REGISTRY.md is out of date: run Scripts/update-registry.sh"; exit 1; }
  echo "ok: the registry matches the code"
else
  echo "$new" > Documentation/REGISTRY.md
fi
