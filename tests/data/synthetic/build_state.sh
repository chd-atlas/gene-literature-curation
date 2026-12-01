#!/usr/bin/env bash
# Builds, at test time, the state a reader starts from: the atlas's own curation with TBX5's
# literature file replaced by the synthetic one, the synthetic Publications added, the LIT
# counter raised to 9001 and the synthetic run r1 without its extract/ and verify/ folders.
# Usage: build_state.sh <atlas> <dest>   (chd-curator on PATH; nothing is written in the atlas)
set -euo pipefail
atlas="$1"; dest="$2"
here="$(cd "$(dirname "$0")" && pwd)"
CURATOR="$(command -v chd-curator)"
PY="$("$here/../../../bin/curator-python" "$CURATOR")" || { echo "build_state.sh: cannot find the python of chd-curator's launcher" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
chd-curator scratch-root --atlas "$atlas" --dest "$tmp/root" --gene TBX5 >&2
root="$tmp/root"
cp "$here/curation/literature/TBX5.yaml" "$root/curation/literature/TBX5.yaml"
"$PY" - "$root" "$here/publications.yaml" <<'PYEOF'
import re, sys
from pathlib import Path

root, synthetic = Path(sys.argv[1]), Path(sys.argv[2]).read_text()
pubs = root / "curation" / "publications.yaml"
records = synthetic.split("publications:\n", 1)[1]
pubs.write_text(pubs.read_text().rstrip("\n") + "\n" + records)
reg = root / "curation" / ".id_registry.yaml"
text = reg.read_text()
counter = int(re.search(r"^  LIT: (\d+)$", text, re.M)[1])
reg.write_text(re.sub(r"^  LIT: \d+$", f"  LIT: {max(counter, 9001)}", text, flags=re.M))
PYEOF
mkdir -p "$root/local/literature/runs/TBX5"
cp -r "$here/local/literature/texts" "$root/local/literature/texts"
cp -r "$here/local/literature/runs/TBX5/r1" "$root/local/literature/runs/TBX5/r1"
rm -rf "$root/local/literature/runs/TBX5/r1/extract" "$root/local/literature/runs/TBX5/r1/verify"
chd-curator export-state --root "$root" --gene TBX5 --run r1 --dest "$dest" >&2
