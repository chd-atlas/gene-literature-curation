#!/usr/bin/env bash
# Takes one synthetic gene from search to an integrated package with curator's own commands alone,
# offline: the HTTP cassette answers every request, the fake backend answers every model call, and
# no NCBI key is read. It is a test and comparison tool, not part of the pipeline.
#
# Usage: run-chain.sh <atlas> <work dir> <gene> [scenario]
#   <atlas>     an atlas checkout at the test pin (read only: nothing is written there)
#   <work dir>  a folder that does not exist yet; the scratch root, every answers file and the package go in it
#   <gene>      GATA4 or NKX2-5
#   scenario    shadow (default), hybrid (the shadow site's answers, read as a non-shadow hybrid),
#               escalation (GATA4 only; triage stops at triage-apply), broken (NKX2-5's first extract
#               answer is refused: the script stops there and exits 0 when `ask` exited 1 because
#               batch 01 was refused on all three attempts, by the atlas's Finding in the answer schema since
#               curator v0.1.4, and for no other reason),
#               nothing (NKX2-5 only: every hit is excluded, so `batch` refuses with exit 2 and the line
#               'error: NKX2-5: no paper to read'; the script pins both and stops there),
#               mixed (the one site both genes share: GATA4 runs to the end; NKX2-5's readers get
#               GATA4's answer, so for NKX2-5 the same expected refusal as broken)
#
# RUN_CHAIN_STOP_AFTER=<stage> (a test tool, used by make-state.sh) ends the run with exit 0 after one stage:
# search, decisions (every triage-combine round done, nothing applied), triage (after triage-apply), texts,
# batch, read (both readers answered, nothing merged), merge, compare. The atlas checks at the end are skipped.
#
# Needs on PATH: chd-curator (v0.1.6.10). `CHD_ATLAS_CLI` names the atlas's chd-atlas executable
# (default <atlas>/.venv/bin/chd-atlas). The atlas code runs from <atlas>/src.
# Exit: 0 when every step exited as the scenario requires; otherwise the failing step's exit code
# (or 3 for a failed check of this script's own).
set -euo pipefail
export PYTHONDONTWRITEBYTECODE=1

atlas="$(cd "$1" && pwd)"; work="$2"; gene="$3"; scenario="${4:-shadow}"
here="$(cd "$(dirname "$0")" && pwd)"
spec="$here/spec.yaml"
atlas_cli="${CHD_ATLAS_CLI:-$atlas/.venv/bin/chd-atlas}"
export PYTHONPATH="$atlas/src" CHD_ATLAS_SRC="$atlas/src" CHD_ATLAS_CLI="$atlas_cli"
export CHD_CURATOR_HTTP_CASSETTE="${CHD_CURATOR_HTTP_CASSETTE:-$here/cassette}"
unset NCBI_API_KEY CHD_CURATOR_HTTP_RECORD

case "$scenario" in
  shadow|broken) site_name="$scenario"; flow=shadow ;;
  hybrid) site_name=shadow; flow=hybrid ;;
  escalation) site_name=escalation; flow=hybrid ;;
  mixed) site_name=mixed; flow=shadow ;;
  nothing) site_name=nothing; flow=shadow ;;
  *) echo "run-chain.sh: unknown scenario $scenario" >&2; exit 2 ;;
esac
site="$here/site/$site_name.$gene.yaml"; [ "$scenario" = mixed ] && site="$here/site/mixed.yaml"
[ -f "$site" ] || { echo "run-chain.sh: no site $site (that scenario has none for $gene)" >&2; exit 2; }
[ ! -e "$work" ] || { echo "run-chain.sh: $work exists" >&2; exit 2; }

CURATOR="$(command -v chd-curator)"
PY="$("$here/../../../bin/curator-python" "$CURATOR")" || { echo "run-chain.sh: cannot find the python of chd-curator's launcher" >&2; exit 1; }
tool() { "$PY" "$here/spec_tool.py" "$@"; }

mkdir -p "$work"
log="$work/log.txt"
exec 3>&1
say() { echo "== $*" | tee -a "$log" >&3; }
fail() { echo "run-chain.sh: $*" | tee -a "$log" >&2; exit 3; }
# step <name> <command...>: run, log, stop on a non-zero exit with the command's own code.
step() {
  local name="$1"; shift
  say "$name"
  local rc=0
  "$@" >>"$log" 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then
    tail -n 15 "$log" >&2
    echo "run-chain.sh: step '$name' exited $rc" >&2
    exit "$rc"
  fi
}

# ---- preconditions: the data is bound to the test atlas.
[ "$(tool get "$spec" lit_counter)" = "$(sed -n 's/^  LIT: \([0-9]*\)$/\1/p' "$atlas/curation/.id_registry.yaml")" ] \
  || fail "the atlas's LIT counter is not the spec's $(tool get "$spec" lit_counter): the judge's ids would be wrong"
[ "$(tool query "$spec" "$gene")" = "$("$atlas_cli" literature target "$gene" --root "$atlas" | "$PY" -c 'import json,sys; print(json.load(sys.stdin)["query"])')" ] \
  || fail "the atlas builds another PubMed query for $gene than the spec holds; regenerate the data"
run="$(tool get "$spec" run)"; run_on="$(tool get "$spec" run_on)"; budget="$(tool get "$spec" budget_kb)"
git -C "$atlas" status --porcelain --ignored >"$work/atlas-status.before"

root="$work/root"; a="$work/answers"; mkdir -p "$a"
step "scratch root" chd-curator scratch-root --atlas "$atlas" --dest "$root" --gene "$gene"
step "base" bash -c "chd-curator base --atlas '$atlas' --gene '$gene' > '$work/base.json'"
"$PY" -c 'import json,sys; b=json.load(open(sys.argv[1])); assert b["texts_digested"] is True and b["atlas_commit"], b' "$work/base.json" \
  || fail "base lacks atlas_commit or texts_digested"

# ---- triage
step "search" chd-curator search "$gene" --root "$root" --run-on "$run_on"
step "triage-requests" chd-curator triage-requests "$gene" --root "$root" --out "$a/triage-requests.jsonl"
step "ask triage-screen (shadow)" chd-curator ask --role triage-screen --shadow \
  --requests "$a/triage-requests.jsonl" --answers "$a/screen.jsonl" --site "$site" --root "$root"
stop_after() { [ "${RUN_CHAIN_STOP_AFTER:-}" = "$1" ] && { say "stopped after $1"; exit 0; } || true; }
stop_after search
shadow_flag=(); [ "$flow" = shadow ] && shadow_flag=(--shadow)
checks=(); next="$a/check-requests-1.jsonl"; round=1
step "triage-combine round 0" chd-curator triage-combine --requests "$a/triage-requests.jsonl" \
  --screen "$a/screen.jsonl" --run "$run" --gene "$gene" "${shadow_flag[@]}" \
  --out "$a/decisions-0.json" --out-requests "$next"
while [ "$(wc -l <"$next")" -gt 0 ]; do
  [ "$round" -le 4 ] || fail "triage did not settle in four check rounds"
  step "ask triage-check round $round" chd-curator ask --role triage-check --requests "$next" \
    --answers "$a/check-answers-$round.jsonl" --site "$site" --root "$root"
  checks+=(--check "$a/check-answers-$round.jsonl")
  next="$a/check-requests-$((round + 1)).jsonl"
  step "triage-combine round $round" chd-curator triage-combine --requests "$a/triage-requests.jsonl" \
    --screen "$a/screen.jsonl" "${checks[@]}" --run "$run" --gene "$gene" "${shadow_flag[@]}" \
    --out "$a/decisions-$round.json" --out-requests "$next"
  round=$((round + 1))
done
decisions="$a/decisions-$((round - 1)).json"
stop_after decisions
step "triage-apply" chd-curator triage-apply "$gene" --decisions "$decisions" --root "$root"
stop_after triage
if [ "$scenario" = escalation ]; then
  say "escalation: triage only"
  "$PY" -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["escalated"]==["not_human_genetics"], d["escalated"]' "$decisions" \
    || fail "the escalation scenario did not escalate not_human_genetics"
  git -C "$atlas" status --porcelain --ignored >"$work/atlas-status.after"
  cmp -s "$work/atlas-status.before" "$work/atlas-status.after" || fail "the atlas's git status changed"
  say "DONE escalation"; exit 0
fi

# ---- read
step "texts" chd-curator texts "$gene" --run "$run" --root "$root"
stop_after texts
if [ "$scenario" = nothing ]; then
  # Every hit was excluded: curator refuses to plan a batch (exit 2) and says so on one line of its stdout. The pipeline
  # recognises exactly that line (modules/local/batch), so the script pins it too.
  say "batch (nothing to read)"
  rc=0
  chd-curator batch "$gene" --run "$run" --mode new --budget-kb "$budget" --root "$root" >"$work/batch.out" 2>&1 || rc=$?   # curator prints `error: ...` on stdout
  cat "$work/batch.out" >>"$log"
  [ "$rc" -eq 2 ] || fail "the nothing scenario's batch exited $rc, not 2"
  grep -qxF "error: $gene: no paper to read" "$work/batch.out" || fail "batch's refusal is not the line 'error: $gene: no paper to read'"
  git -C "$atlas" status --porcelain --ignored >"$work/atlas-status.after"
  cmp -s "$work/atlas-status.before" "$work/atlas-status.after" || fail "the atlas's git status changed"
  say "DONE nothing: batch refused with 'no paper to read' (exit 2)"; exit 0
fi
step "batch" chd-curator batch "$gene" --run "$run" --mode new --budget-kb "$budget" --root "$root"
stop_after batch
tool batches "$spec" "$gene" "$root/local/literature/runs/$gene/$run/batches.json" \
  || fail "curator planned other batches than the spec expects"
for role in extract blind-read; do
  step "read-requests $role" chd-curator read-requests "$gene" --run "$run" --role "$role" \
    --out "$a/$role-requests.jsonl" --root "$root"
done
say "ask extract"
rc=0
chd-curator ask --role extract --validate check-batch --run "$run" --requests "$a/extract-requests.jsonl" \
  --answers "$a/extract.jsonl" --site "$site" --root "$root" >>"$log" 2>&1 || rc=$?
if [ "$gene" = NKX2-5 ] && { [ "$scenario" = broken ] || [ "$scenario" = mixed ]; }; then
  [ "$rc" -eq 1 ] || fail "the $scenario scenario's extract ask exited $rc, not 1"
  # Exit 1 alone is not enough: ask also exits 1 for an OSError. Pin the content refusal itself.
  grep -q "failed 1 (01)" "$log" || fail "the extract ask's summary line does not say 'failed 1 (01)'"
  "$PY" - "$a/extract.jsonl" "$scenario" <<'P' || fail "the extract answers do not hold the check-batch refusal of batch 01"
import json, sys
rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8")]
assert [r["key"] for r in rows] == ["01"], rows
r = rows[0]
assert r["attempts"] == 3 and "parsed" not in r, r
err = r["error"]
assert err.startswith("the answer was refused after 3 attempts"), err
# The refusal's reasons, as measured: the atlas's Finding for the broken answer (since curator v0.1.4 the answer schema
# carries it, so ask refuses it before check-batch reads it), check-batch's batch check for the mixed one.
want = {
    "broken": "count_unit: 'not_a_unit' is not valid",
    "mixed": "CHDA:LIT:0901001: cites PMID:92000001, which is not in batch 01",
}[sys.argv[2]]
assert want in err, err
P
  git -C "$atlas" status --porcelain --ignored >"$work/atlas-status.after"
  cmp -s "$work/atlas-status.before" "$work/atlas-status.after" || fail "the atlas's git status changed"
  say "DONE $scenario: batch 01 was refused three times (ask exit 1)"; exit 0
fi
[ "$rc" -eq 0 ] || { tail -n 15 "$log" >&2; echo "run-chain.sh: step 'ask extract' exited $rc" >&2; exit "$rc"; }
step "ask blind-read" chd-curator ask --role blind-read --validate check-batch --run "$run" \
  --requests "$a/blind-read-requests.jsonl" --answers "$a/blind-read.jsonl" --site "$site" --root "$root"
stop_after read
step "merge" chd-curator merge "$gene" --run "$run" --root "$root"
stop_after merge
step "compare" chd-curator compare "$gene" --run "$run" --root "$root"
stop_after compare

# ---- judge (only for a batch with something to judge)
judging="$root/local/literature/runs/$gene/$run/judging"
want_judges="$(tool judges "$spec" "$gene")"
have_judges="$(cd "$judging" 2>/dev/null && ls judge-*.md 2>/dev/null | sed 's/^judge-\(.*\)\.md$/\1/' | sort | tr '\n' ' ' | sed 's/ $//' || true)"
[ "$want_judges" = "$have_judges" ] || fail "judge manifests: curator wrote [$have_judges], the spec expects [$want_judges]"
judge_args=()
if [ -n "$have_judges" ]; then
  step "read-requests judge" chd-curator read-requests "$gene" --run "$run" --role judge \
    --out "$a/judge-requests.jsonl" --root "$root"
  step "ask judge" chd-curator ask --role judge --validate check-batch --run "$run" \
    --requests "$a/judge-requests.jsonl" --answers "$a/judge.jsonl" --site "$site" --root "$root"
  judge_args=(--answers "judge=$a/judge.jsonl")
else
  say "no judge manifest: the judge is skipped"
fi

# ---- finish
step "assemble" chd-curator assemble "$gene" --run "$run" --root "$root"
step "normalise" chd-curator normalise "$gene" --run "$run" --root "$root"
step "quotes" chd-curator quotes "$gene" --run "$run" --root "$root"
step "validate" "$atlas_cli" validate --root "$root"
step "review-page" chd-curator review-page "$gene" --run "$run" --reviewer "Synthetic Test Reviewer" --root "$root"
check_args=(); for f in "$a"/check-answers-*.jsonl; do check_args+=(--answers "triage-check=$f"); done
step "package" chd-curator package --root "$root" --gene "$gene" --run "$run" --base "$work/base.json" \
  --out "$work/package" --answers "triage-screen=$a/screen.jsonl" "${check_args[@]}" \
  --answers "extract=$a/extract.jsonl" --answers "blind-read=$a/blind-read.jsonl" "${judge_args[@]}"
step "integrate (scratch copy)" bash -c "
  chd-curator scratch-root --atlas '$atlas' --dest '$work/atlas-copy' --gene '$gene' &&
  chd-curator integrate '$work/package' --atlas '$work/atlas-copy'"
# integrate must have written the proposal: the gene's literature file, byte for byte.
cmp -s "$work/package/proposal/curation/literature/$gene.yaml" "$work/atlas-copy/curation/literature/$gene.yaml" \
  || fail "integrate did not write the package's literature file into the scratch copy"
[ -s "$work/atlas-copy/curation/literature/$gene.yaml" ] || fail "the integrated literature file is empty"
git -C "$atlas" status --porcelain --ignored >"$work/atlas-status.after"
cmp -s "$work/atlas-status.before" "$work/atlas-status.after" || fail "the atlas's git status changed"
say "DONE $scenario $gene"
