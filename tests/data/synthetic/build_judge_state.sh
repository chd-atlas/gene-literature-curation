#!/usr/bin/env bash
# Builds, at test time, the state a judge starts from: build_state.sh's state with the two
# readers' passes laid in and the run merged and compared by curator itself (merge fetches
# nothing: every cited paper has a synthetic Publication).
# Usage: build_judge_state.sh <atlas> <dest>   (chd-curator on PATH; nothing is written in the atlas)
set -euo pipefail
atlas="$1"; dest="$2"
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
"$here/build_state.sh" "$atlas" "$tmp/state"
chd-curator scratch-root --atlas "$atlas" --dest "$tmp/root" --gene TBX5 --state "$tmp/state" >&2
run="$tmp/root/local/literature/runs/TBX5/r1"
cp -r "$here/local/literature/runs/TBX5/r1/extract" "$run/extract"
cp -r "$here/local/literature/runs/TBX5/r1/verify" "$run/verify"
export PYTHONPATH="$atlas/src" CHD_ATLAS_SRC="$atlas/src"
atlas_cli="${CHD_ATLAS_CLI:-$atlas/.venv/bin/chd-atlas}"
chd-curator merge TBX5 --run r1 --root "$tmp/root" --atlas-cli "$atlas_cli" >&2
chd-curator compare TBX5 --run r1 --root "$tmp/root" --atlas-cli "$atlas_cli" >&2
chd-curator export-state --root "$tmp/root" --gene TBX5 --run r1 --dest "$dest" >&2
