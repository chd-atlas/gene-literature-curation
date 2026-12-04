#!/usr/bin/env bash
# Build the state a pipeline step starts from, for the pipeline's tests: run-chain.sh up to one stage,
# then `export-state` of its scratch root. Usage: make-state.sh <atlas> <work dir> <GENE> <stage> [scenario]
# (the stages RUN_CHAIN_STOP_AFTER names). <work dir> must not exist; it ends up holding `state` (what
# export-state wrote) and `answers/` (the requests, answers and decisions the chain wrote). chd-curator on PATH.
set -euo pipefail
atlas="$1"; work="$2"; gene="$3"; stage="$4"; scenario="${5:-shadow}"
here="$(cd "$(dirname "$0")" && pwd)"
RUN_CHAIN_STOP_AFTER="$stage" "$here/run-chain.sh" "$atlas" "$work" "$gene" "$scenario" >"$work.log" 2>&1 \
  || { tail -n 20 "$work.log" >&2; echo "make-state.sh: run-chain.sh failed" >&2; exit 1; }
CURATOR="$(command -v chd-curator)"
PY="$("$here/../../../bin/curator-python" "$CURATOR")" || { echo "make-state.sh: cannot find the python of chd-curator's launcher" >&2; exit 1; }
run="$("$PY" "$here/spec_tool.py" get "$here/spec.yaml" run)"
chd-curator export-state --root "$work/root" --gene "$gene" --run "$run" --dest "$work/state" >>"$work.log" 2>&1
