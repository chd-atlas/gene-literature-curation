#!/usr/bin/env bash
# Run a command (nf-test, nextflow) against a scratch Nextflow home, so a test never reads or writes
# the real secrets store. The scratch home defines one dummy secret, ANTHROPIC_API_KEY, whose value is
# not a key; LLM_KEY is deliberately left undefined; TEST_KEY_<ROLE> (five, one per model role, the role
# in upper case with _ for -) lets a test tell the roles' secrets apart. The home carries a marker file
# `.test-home`, which every secret test asserts, so a run against any other home fails. Framework and plugins are linked from the real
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
# No default site file: a developer's own site file must never decide a test (empty means none, as for chd-curator).
export CHD_CURATOR_SITE=
touch "$home/.test-home"
nextflow secrets set ANTHROPIC_API_KEY dummy-not-a-key > /dev/null
for r in TRIAGE_SCREEN TRIAGE_CHECK EXTRACT BLIND_READ JUDGE; do
    nextflow secrets set "TEST_KEY_$r" "dummy-not-a-key-$r" > /dev/null
done
"$@"
