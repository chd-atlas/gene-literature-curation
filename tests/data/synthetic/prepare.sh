#!/usr/bin/env bash
# Builds everything a model-module test needs under <dest>, from the atlas at <atlas>:
#   <dest>/site.yaml, <dest>/replay/, <dest>/requests/   (make_replay.py)
#   <dest>/state                                          (build_state.sh: before any reader)
#   <dest>/judge-state                                    (build_judge_state.sh: merged and compared)
# Usage: prepare.sh <atlas> <dest>   (chd-curator on PATH; nothing is written in the atlas)
set -euo pipefail
atlas="$1"; dest="$2"
here="$(cd "$(dirname "$0")" && pwd)"
CURATOR="$(command -v chd-curator)"
SHEBANG="$(head -n 1 "$CURATOR" | sed 's/^#!//')"
set -- $SHEBANG
case "$1" in */env) PY="$2" ;; *) PY="$1" ;; esac
mkdir -p "$dest"
"$PY" "$here/make_replay.py" "$dest"
"$here/build_state.sh" "$atlas" "$dest/state" >&2
"$here/build_judge_state.sh" "$atlas" "$dest/judge-state" >&2
