#!/usr/bin/env bash
# Print spec_tool.py's `summary` for a gene as one JSON line, with chd-curator's interpreter.
# Usage: spec-json.sh <GENE>      (chd-curator on PATH)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
CURATOR="$(command -v chd-curator)"
PY="$("$here/../../../bin/curator-python" "$CURATOR")" || { echo "spec-json.sh: cannot find the python of chd-curator's launcher" >&2; exit 1; }
gene="$1"
"$PY" "$here/spec_tool.py" summary "$here/spec.yaml" "$gene"
