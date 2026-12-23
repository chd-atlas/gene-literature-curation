#!/usr/bin/env bash
# The nf-test shards CI runs, defined once. Usage:
#   tests/ci-shard.sh <shard>      run that shard's test files under tests/with-test-home.sh
#   tests/ci-shard.sh --list       the shard names, one per line (CI builds its matrix from this)
#   tests/ci-shard.sh --covers     fail unless every *.nf.test file nf-test would run is in exactly one shard
# Needs on PATH for a run: nextflow, nf-test, chd-curator (v0.1.6.11); CHD_ATLAS_ROOT names the atlas checkout.
# A shard fails when nf-test fails, when it reports no `Executed N tests` line, when N is 0, or when N is
# fewer than the `test(` declarations in the shard's files: a shard cannot pass while running nothing.
set -euo pipefail
cd "$(dirname "$0")/.."

shard_files() {
  case "$1" in
    modules-code)  echo modules/local/{batch,checks,compare,merge,report,search,texts,triage_apply,triage_combine,triage_requests}/tests/main.nf.test
                   echo modules/local/{extract,blind_read}/tests/{main,secret}.nf.test ;;
    modules-model) echo modules/local/{base,judge,triage_check,preflight,triage_screen}/tests/{main,secret}.nf.test
                   echo modules/local/{cluster_ask,llama_ask}/tests/main.nf.test
                   echo modules/local/{base,preflight}/tests/launcher.nf.test modules/local/preflight/tests/claude.nf.test modules/local/cluster_ask/tests/real-rsync.nf.test ;;
    subworkflows)  echo subworkflows/local/{read,triage,judge}/tests/main.nf.test
                   echo subworkflows/local/utils_nfcore_gene-literature-curation_pipeline/tests/main.function.nf.test
                   echo modules/local/tests/atlas_env.function.nf.test ;;
    startup)       echo tests/{startup,default,network}.nf.test ;;
    pipeline)      echo tests/pipeline.nf.test subworkflows/local/finish/tests/main.nf.test ;;
    resume)        echo tests/resume.nf.test ;;
    *) echo "ci-shard.sh: unknown shard $1" >&2; return 2 ;;
  esac
}
SHARDS="modules-code modules-model subworkflows startup pipeline resume"

# What nf-test.config does not ignore: every *.nf.test outside the nf-core module and subworkflow folders.
all_files() { find . -name '*.nf.test' -not -path './modules/nf-core/*' -not -path './subworkflows/nf-core/*' \
  -not -path './work/*' -not -path './.nf-test/*' | sed 's|^\./||' | sort; }

case "${1:-}" in
  --list) for s in $SHARDS; do echo "$s"; done; exit 0 ;;
  --covers)
    listed="$(for s in $SHARDS; do shard_files "$s"; done | tr ' ' '\n' | grep . | sort)"
    dupes="$(echo "$listed" | uniq -d)"
    [ -z "$dupes" ] || { echo "ci-shard.sh: in two shards: $dupes" >&2; exit 1; }
    diff <(echo "$listed") <(all_files) >&2 || { echo "ci-shard.sh: the shards and the repository's test files differ (< shard only, > no shard)" >&2; exit 1; }
    echo "ci-shard.sh: $(echo "$listed" | wc -l) test files, each in exactly one of: $SHARDS"
    exit 0 ;;
  "") echo "usage: ci-shard.sh <shard>|--list|--covers" >&2; exit 2 ;;
esac

files="$(shard_files "$1" | tr ' ' '\n' | grep .)"
for f in $files; do [ -f "$f" ] || { echo "ci-shard.sh: $f does not exist" >&2; exit 1; }; done
declared="$(cat $files | grep -cE '^[[:space:]]*test\(' || true)"
echo "ci-shard.sh: shard $1 runs $(echo "$files" | wc -l) files, $declared test declarations:"
echo "$files" | sed 's/^/  /'
# No default site file: a developer's own ~/.config/chd-curator/site.yaml must never decide a test (curator's rule: empty = none).
export CHD_CURATOR_SITE=
log="$(mktemp)"; trap 'rm -f "$log"' EXIT
status=0
NFT_WORKDIR="${NFT_WORKDIR:-$PWD/.nf-test}" tests/with-test-home.sh nf-test test --ci $files 2>&1 | tee "$log" || status=$?
[ "$status" -eq 0 ] || { echo "ci-shard.sh: nf-test exited $status" >&2; exit "$status"; }
executed="$(sed 's/\x1b\[[0-9;]*m//g' "$log" | sed -n 's/.*Executed \([0-9][0-9]*\) tests.*/\1/p' | tail -n 1)"
[ -n "$executed" ] && [ "$executed" -gt 0 ] || { echo "ci-shard.sh: shard $1 executed no tests" >&2; exit 1; }
[ "$executed" -ge "$declared" ] || { echo "ci-shard.sh: shard $1 executed $executed of $declared declared tests" >&2; exit 1; }
echo "ci-shard.sh: shard $1 executed $executed tests (declared $declared)"
