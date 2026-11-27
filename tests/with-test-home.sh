#!/usr/bin/env bash
# Run a command (nf-test, nextflow) against a scratch Nextflow home, so a test never reads or writes
# the real secrets store. The scratch home defines one dummy secret, ANTHROPIC_API_KEY, whose value is
# not a key; LLM_KEY is deliberately left undefined. Framework and plugins are linked from the real
# home so nothing is downloaded.
#   tests/with-test-home.sh nf-test test tests/startup.nf.test
set -euo pipefail
real="${NXF_HOME_REAL:-$HOME/.nextflow}"
home="$(mktemp -d)"
trap 'rm -rf "$home"' EXIT
for d in framework plugins; do
    [ -e "$real/$d" ] && ln -s "$real/$d" "$home/$d"
done
export NXF_HOME="$home"
nextflow secrets set ANTHROPIC_API_KEY dummy-not-a-key > /dev/null
"$@"
