#!/usr/bin/env bash
# Print spec_tool.py's `summary` for a gene as one JSON line, with chd-curator's interpreter.
# Usage: spec-json.sh <GENE>      (chd-curator on PATH)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
CURATOR="$(command -v chd-curator)"
set -- $(head -n 1 "$CURATOR" | sed 's/^#!//') "$1"
gene="$2"
case "$1" in */env) PY="$2" ; gene="$3" ;; *) PY="$1" ;; esac
"$PY" "$here/spec_tool.py" summary "$here/spec.yaml" "$gene"
