#!/usr/bin/env bash
# The offline end-to-end test: the drift check, then run-chain.sh in eight runs (both genes,
# six scenarios), with assertions on what each run left. No Nextflow, no network, no model.
# Usage: test-chain.sh <atlas> [work parent dir]     (chd-curator on PATH; CHD_ATLAS_CLI as run-chain.sh)
# Measured on the workstation: 531 s with the seven runs at 08b917c (509 s with six at 422e107); 537 s with the same seven at
# 11e930d (measured while small edits to other files were in progress, so its error was not measured); 700 s with the eighth run (the
# non-shadow GATA4 hybrid, 164 s) at the commit that added it. The script prints each run's seconds; they are recorded
# nowhere else.
set -euo pipefail
atlas="$(cd "$1" && pwd)"
parent="${2:-$(mktemp -d)}"
here="$(cd "$(dirname "$0")" && pwd)"
spec="$here/spec.yaml"
CURATOR="$(command -v chd-curator)"
PY="$("$here/../../../bin/curator-python" "$CURATOR")" || { echo "test-chain.sh: cannot find the python of chd-curator's launcher" >&2; exit 1; }
tool() { "$PY" "$here/spec_tool.py" "$@"; }
fail() { echo "test-chain.sh: FAIL: $*" >&2; exit 1; }
timed() { local s=$SECONDS; "$@"; echo "   ($((SECONDS - s)) s)"; }

"$here/check-drift.sh"
head="$(git -C "$atlas" rev-parse HEAD)"
mkdir -p "$parent"
git -C "$atlas" status --porcelain --ignored >"$parent/atlas-status.before"

run() {  # run <gene> <scenario>
  echo "-- $1 $2"
  timed "$here/run-chain.sh" "$atlas" "$parent/$1-$2" "$1" "$2" >"$parent/$1-$2.out" 2>&1 \
    || { tail -n 20 "$parent/$1-$2.out" >&2; fail "run-chain.sh $1 $2 did not exit 0"; }
  tail -n 1 "$parent/$1-$2.out"
}

# GATA4: both readers, a differing pair and a blind-only finding, so two judge manifests.
run GATA4 shadow
d="$parent/GATA4-shadow"
tool package "$spec" GATA4 "$d/package/package.json" "$head" triage-screen,triage-check,extract,blind-read,judge "$d/base.json" \
  || fail "GATA4 package.json"
"$PY" - "$d/root/local/literature/runs/GATA4/r1/comparison.json" <<'P' || fail "GATA4 comparison.json"
import json, sys
c = json.load(open(sys.argv[1]))
assert len(c["agreed"]) == 4 and list(c["differs"]) == ["CHDA:LIT:0000118"], c
assert c["only_second"] == ["CHDA:LIT:0802003"] and c["only_first"] == [], c
P
"$PY" - "$d/answers" <<'P' || fail "GATA4 triage"
import json, sys
from pathlib import Path
a = Path(sys.argv[1])
d = json.load(open(a / "decisions-1.json"))
assert d["shadow"] is True and d["awaiting_check"] == [] and d["escalated"] == [], d
included = sorted(k for k, v in d["decisions"].items() if v["decision"] == "included")
assert included == [f"PMID:9200000{n}" for n in range(1, 7)], included
P
[ -f "$d/package/review.html" ] || fail "no review page in the GATA4 package"

# The non-shadow hybrid (the flow the pipeline runs on these sites): no --shadow, so the check answers only the hits the combine
# owes it (9 of GATA4's 18, the count docs/usage.md and tests/data/e2e/README.md state). Asserted: the last decisions file is not shadow, has
# nothing awaiting or escalated and includes PMID:92000001-6; the check got exactly 9 requests and no second round; the package
# has the expected roles and the run's base. It is not compared with the shadow run.
run GATA4 hybrid
d="$parent/GATA4-hybrid"
tool package "$spec" GATA4 "$d/package/package.json" "$head" triage-screen,triage-check,extract,blind-read,judge "$d/base.json" \
  || fail "GATA4 hybrid package.json"
"$PY" - "$d/answers" <<'P' || fail "GATA4 hybrid triage"
import json, sys
from pathlib import Path
a = Path(sys.argv[1])
d = json.load(open(a / "decisions-1.json"))
assert d["shadow"] is False and d["awaiting_check"] == [] and d["escalated"] == [], d
included = sorted(k for k, v in d["decisions"].items() if v["decision"] == "included")
assert included == [f"PMID:9200000{n}" for n in range(1, 7)], included
assert sum(1 for _ in open(a / "check-requests-1.jsonl")) == 9, "the check was not asked exactly the 9 hits the combine owes it"
assert not list(a.glob("check-answers-2.jsonl")) and open(a / "check-requests-2.jsonl").read() == "", "a second check round ran"
P

# NKX2-5: readers agree on everything, so no judge manifest and no judge.
run NKX2-5 shadow
d="$parent/NKX2-5-shadow"
tool package "$spec" NKX2-5 "$d/package/package.json" "$head" triage-screen,triage-check,extract,blind-read "$d/base.json" \
  || fail "NKX2-5 package.json"
[ ! -e "$d/answers/judge-requests.jsonl" ] || fail "NKX2-5 asked a judge"
"$PY" - "$d/root/local/literature/runs/NKX2-5/r1" <<'P' || fail "NKX2-5 comparison"
import json, sys
from pathlib import Path
run = Path(sys.argv[1])
c = json.load(open(run / "comparison.json"))
assert len(c["agreed"]) == 2 and not c["differs"] and not c["only_first"] and not c["only_second"], c
assert not list((run / "judging").glob("judge-*.md")), "a judge manifest exists"
P

# The escalation variant: an audited trusted-class exclusion is included by the check.
run GATA4 escalation
d="$parent/GATA4-escalation"
[ -f "$d/answers/check-answers-2.jsonl" ] || fail "escalation wrote no follow-up check round"
"$PY" - "$d/answers" <<'P' || fail "escalation decisions"
import json, sys
from pathlib import Path
a = Path(sys.argv[1])
last = sorted(a.glob("decisions-*.json"))[-1]
d = json.load(open(last))
assert d["shadow"] is False and d["escalated"] == ["not_human_genetics"] and d["awaiting_check"] == [], d
# The audit sample (curator's audit_sample, seed r1, measured at curator 3e9c7b9) is in round 1's requests:
# 3 risky + 1 thin + the 5 audited of the 8 trusted exclusions.
want = {"PMID:92000007", "PMID:92000010", "PMID:92000012", "PMID:92000013", "PMID:92000014",
        "PMID:92000015", "PMID:92000016", "PMID:92000017", "PMID:92000018"}
sent = {json.loads(l)["key"] for l in open(a / "check-requests-1.jsonl")}
assert sent == want, sent ^ want
inc = d["decisions"]["PMID:92000010"]
assert inc["decision"] == "included" and inc["tier"] == "check", inc
P

# The broken variant: NKX2-5's first extract answer is one check-batch refuses (the script asserts exit 1).
run NKX2-5 broken
d="$parent/NKX2-5-broken"
[ ! -e "$d/root/local/literature/runs/NKX2-5/r1/merge.json" ] || fail "the broken run reached merge"
[ ! -e "$d/package" ] || fail "the broken run packaged"
[ ! -e "$d/root/local/literature/runs/NKX2-5/r1/extract/batch-01.findings.yaml" ] \
  || fail "the refused answer left its contract file"

# The nothing variant: all five NKX2-5 hits are excluded; texts reads nothing (exit 0) and batch refuses
# (run-chain.sh pins exit 2 and the line). No review page, no package.
run NKX2-5 nothing
d="$parent/NKX2-5-nothing"
"$PY" - "$d/answers" <<'P' || fail "nothing decisions"
import json, sys
d = json.load(open(sys.argv[1] + "/decisions-1.json"))
assert sorted(v["decision"] for v in d["decisions"].values()) == ["excluded"] * 5, d
P
[ ! -e "$d/package" ] || fail "the nothing run packaged"
[ ! -e "$d/root/local/literature/runs/NKX2-5/r1/batches.json" ] || fail "the nothing run planned a batch"

# The mixed site: GATA4 runs the whole chain on the site both genes share; NKX2-5's readers are given
# GATA4's answer and check-batch refuses it (run-chain.sh pins the refusal's text and the summary line).
run GATA4 mixed
tool package "$spec" GATA4 "$parent/GATA4-mixed/package/package.json" "$head" triage-screen,triage-check,extract,blind-read,judge "$parent/GATA4-mixed/base.json" \
  || fail "GATA4 mixed package.json"
run NKX2-5 mixed
d="$parent/NKX2-5-mixed"
[ ! -e "$d/root/local/literature/runs/NKX2-5/r1/merge.json" ] || fail "the mixed NKX2-5 run reached merge"
[ ! -e "$d/package" ] || fail "the mixed NKX2-5 run packaged"

# Nothing run above wrote the atlas (each run also checks its own).
git -C "$atlas" status --porcelain --ignored >"$parent/atlas-status.after"
cmp -s "$parent/atlas-status.before" "$parent/atlas-status.after" || fail "the atlas's git status changed"
echo "test-chain.sh: all passed ($SECONDS s)"
