#!/usr/bin/env bash
# The state CHECKS starts from when a finding was edited after it was approved, for the pipeline's tests: run-chain.sh
# to the end (about 15 s), approve the gene's first verified finding with the atlas's own `literature review
# --approve` (never a hand-written digest), edit that finding's summary, then `export-state` of the scratch root.
# Usage: make-void-state.sh <atlas> <work dir> <GENE> [extra]. <work dir> must not exist; it ends up holding `state`.
# `validate` on it reports exactly one error, LIT015 on CHDA:LIT:0000117 (GATA4's first finding). With the word `extra`
# a second, unrelated error is added by a plain edit: the second finding cites a PMID that is not in the file's triage
# (LIT004, with LIT011 and LIT003 beside it). chd-curator on PATH.
set -euo pipefail
atlas="$1"; work="$2"; gene="$3"; extra="${4:-}"
here="$(cd "$(dirname "$0")" && pwd)"
"$here/run-chain.sh" "$atlas" "$work" "$gene" >"$work.log" 2>&1 \
  || { tail -n 20 "$work.log" >&2; echo "make-void-state.sh: run-chain.sh failed" >&2; exit 1; }
export PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$atlas/src" NO_COLOR=1
cli="${CHD_ATLAS_CLI:-$atlas/.venv/bin/chd-atlas}"
root="$work/root"; file="$root/curation/literature/$gene.yaml"
finding=CHDA:LIT:0000117
"$cli" literature review "$gene" --root "$root" --approve "$finding" --by "Test Reviewer" >>"$work.log" 2>&1
grep -q "^    summary: One synthetic family had three " "$file" || { echo "make-void-state.sh: the finding to edit is not there" >&2; exit 1; }
sed -i 's/^    summary: One synthetic family had three /    summary: One synthetic family had four /' "$file"
if [ "$extra" = extra ]; then
  grep -q "^    publication: PMID:92000002$" "$file" || { echo "make-void-state.sh: the finding to break is not there" >&2; exit 1; }
  sed -i '0,/^    publication: PMID:92000002$/s//    publication: PMID:92999999/' "$file"
fi
CURATOR="$(command -v chd-curator)"
PY="$("$here/../../../bin/curator-python" "$CURATOR")" || { echo "make-void-state.sh: cannot find the python of chd-curator's launcher" >&2; exit 1; }
run="$("$PY" "$here/spec_tool.py" get "$here/spec.yaml" run)"
chd-curator export-state --root "$root" --gene "$gene" --run "$run" --dest "$work/state" >>"$work.log" 2>&1
