# BASH_ENV for one test of main.nf.test (through cancel-pause.config): bash reads this file first in every shell of the
# task. It acts only inside a function named `cancel` (CLUSTER_ASK's TERM and INT handler): before that function's first
# command it pauses half a second, then appends to <cluster_dir>/.fake/paused whether the poll's sleep still exists.
# Nextflow's kill TERMs the script and then its children, parent first, so the sleep exits too; when it has also been
# reaped before the handler's own `kill` of it runs, that kill fails. Without the pause that order comes in some runs only
# (measured, TERMed the same way: 1 of 30 runs of the poll loop alone, 0 of 20 replays of the test's task); with it, in
# each of 10 replays of the task, the sleep was gone and, before the fix, no scancel was sent.
set -T
trap 'if [[ "${FUNCNAME[0]:-}" == cancel && -z "${CANCEL_PAUSED:-}" ]]; then CANCEL_PAUSED=1; sleep 0.5; if [ -n "${SLEEPER:-}" ] && [ -e "/proc/$SLEEPER" ]; then echo "sleep present" >> "$FAKE_CLUSTER/.fake/paused"; else echo "sleep gone" >> "$FAKE_CLUSTER/.fake/paused"; fi; fi' DEBUG
