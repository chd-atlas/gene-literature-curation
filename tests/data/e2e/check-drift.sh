#!/usr/bin/env bash
# Regenerates the cassette and the sites from spec.yaml into a temporary folder and requires them
# byte-identical to the committed ones (`diff -rq`: a changed, a missing and an extra file all fail).
# Usage: check-drift.sh        (chd-curator on PATH; nothing is written outside a temporary folder)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
CURATOR="$(command -v chd-curator)"
PY="$("$here/../../../bin/curator-python" "$CURATOR")" || { echo "check-drift.sh: cannot find the python of chd-curator's launcher" >&2; exit 1; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
"$PY" "$here/generate.py" "$here/spec.yaml" "$tmp"
for part in cassette site; do
  diff -rq "$here/$part" "$tmp/$part" >"$tmp/diff-$part.txt" || {
    echo "check-drift.sh: $part/ differs from what spec.yaml generates:" >&2
    head -n 20 "$tmp/diff-$part.txt" >&2
    echo "Regenerate with: <chd-curator python> generate.py spec.yaml ." >&2
    exit 1
  }
done
echo "no drift: cassette/ and site/ are exactly what spec.yaml generates"
