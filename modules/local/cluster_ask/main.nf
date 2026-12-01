include { sq } from '../shell_quote'

// a number of seconds as the largest whole unit: "24 h", "50 min", "4 s"
def spanLabel(long n) {
    n % 3600 == 0 ? "${n.intdiv(3600)} h" : n % 60 == 0 ? "${n.intdiv(60)} min" : "${n} s"
}

// params.cluster_max_hours as a number of hours, or null when it is not a positive number: the one reading of it, used by
// the task's `time` and by its own checks.
def clusterMaxHours(p) {
    def v = p.cluster_max_hours
    v != null && v.toString().isNumber() && v.toString().toDouble() > 0 ? v.toString().toDouble() : null
}

process CLUSTER_ASK {
    tag "${meta.gene}"
    label 'cluster_ssh'   // the task only talks to the cluster
    maxForks params.max_model_tasks

    // No `process_single` label: conf/base.config gives that label's `time` (4 h), which would outrank a directive
    // here and kill a task that is still waiting for its job. The task's own limit is the longest it waits for the
    // job (params.cluster_max_hours) plus an hour, so Nextflow does not stop it before the script abandons the job, unless
    // a `process.resourceLimits` time caps that limit lower (conf/test.config caps it at 1 h): the script then waits for
    // the job at most that limit less ten minutes, which it keeps for the copy back and the cancel. It runs on the local
    // executor whatever a site's generic `process.executor` is, because it only talks to the cluster.
    executor 'local'
    cpus 1
    memory 1.GB
    time { "${Math.round(((clusterMaxHours(params) ?: 24) * 3600) + 3600)}s" }

    // No container: the task needs the host's ssh and rsync (and its ssh agent and config), and the
    // site's ssh alias, so it runs outside one, with chd-curator on PATH.

    input:
    tuple val(meta), path(requests)   // one row per hit: {key, gene, inputs: {gene, hit}}
    val atlas                         // the absolute atlas path, never staged: only its curator/curator-rules.md is read
    path site_config
    val answer_cache                  // accepted for the same contract as TRIAGE_SCREEN; the cluster route does not use it

    output:
    tuple val(meta), path("*.answers.jsonl"), emit: answers
    // {cpus, seconds, job_id} as the job's serve-and-ask.sh wrote it: the only source of the report's local core-hours
    tuple val(meta), path("*.answers.jsonl.local-usage.json"), emit: local_usage

    script:
    def prefix = task.ext.prefix ?: "${meta.gene}.triage-screen"
    // Only the screen is ever shadowed: curator exits 2 for --shadow on any other role.
    def shadow = meta.shadow in [true, 'true'] ? ' --shadow' : ''
    // Every site-specific value is a param (nextflow_schema.json); refuse, naming it, before anything reaches ssh.
    def needed = ['cluster_host', 'cluster_dir', 'cluster_sbatch_args', 'cluster_curator', 'cluster_llama_server', 'cluster_model_file']
    def missing = needed.find { x -> params[x] == null || params[x].toString().trim().isEmpty() }
    // --export takes a comma-separated list, so a comma in a value would split it.
    def comma = (needed - ['cluster_sbatch_args'] + ['cluster_modules']).find { x -> params[x] != null && params[x].toString().contains(',') }
    def answers = "${prefix}.answers.jsonl"
    def rules = "${atlas}/curator/curator-rules.md"
    def hours = clusterMaxHours(params)
    def hoursOk = hours != null
    def pollsOk = params.cluster_max_empty_polls != null && params.cluster_max_empty_polls.toString().isInteger() && params.cluster_max_empty_polls.toString().toInteger() > 0
    // The wait ends ten minutes before the task's own time limit (which a process.resourceLimits time may have lowered), so
    // that the copy back and the cancel still happen before Nextflow kills the task.
    def keepSeconds = 600L
    def paramSeconds = hoursOk ? Math.round(hours * 3600) : 0L
    def limitSeconds = task.time.toSeconds()
    def maxSeconds = Math.min(paramSeconds, limitSeconds - keepSeconds)
    def capped = hoursOk && maxSeconds < paramSeconds
    def waitWhy = capped ? "the task's time limit less ten minutes" : 'params.cluster_max_hours'
    def refusal = missing ? "echo 'CLUSTER_ASK: params.${missing} is not set' >&2; exit 2"
                : comma ? "echo 'CLUSTER_ASK: params.${comma} must not contain a comma' >&2; exit 2"
                : !hoursOk ? "echo 'CLUSTER_ASK: params.cluster_max_hours must be a positive number' >&2; exit 2"
                : !pollsOk ? "echo 'CLUSTER_ASK: params.cluster_max_empty_polls must be a positive whole number' >&2; exit 2"
                : maxSeconds <= 0 ? "echo \"CLUSTER_ASK: the task's time limit (${limitSeconds} s) is too short for a cluster job: it keeps ${keepSeconds} s for the copy back and the cancel, and params.cluster_max_hours is ${spanLabel(paramSeconds)}\" >&2; exit 2"
                : ''
    """
    ${refusal}
    set -euo pipefail
    shopt -s nullglob
    HOST=${sq(params.cluster_host)}
    SBATCH_ARGS=${sq(params.cluster_sbatch_args)}
    REMOTE_CURATOR=${sq(params.cluster_curator)}
    POLL=${sq(params.cluster_poll_seconds)}
    MODULES=${sq(params.cluster_modules ?: '')}
    MODEL_FILE=${sq(params.cluster_model_file)}
    LLAMA_SERVER=${sq(params.cluster_llama_server)}
    MAX_EMPTY=${sq(params.cluster_max_empty_polls)}
    MAX_SECONDS=${maxSeconds}
    RULES=${sq(rules)}
    SITE=${sq(site_config)}
    DQ='"'
    DOL='\$'
    q() { printf '%q' "\$1"; }
    # 75: the cluster, ssh or the job failed, which says nothing about the gene (the configuration refusals pass 2: the
    # task's own, and a job's own refusal, after the poll)
    fail() { echo "CLUSTER_ASK: \$1" >&2; exit "\${2:-75}"; }
    ssh_() { ssh -o BatchMode=yes "\$HOST" "\$@"; }

    # One folder per task on the cluster. The task hash is read from this task's own directory.
    HASH="\$(basename "\$(dirname "\$PWD")")\$(basename "\$PWD")"
    FOLDER=${sq(params.cluster_dir)}/${meta.run_id}/${meta.gene}/"\$HASH"

    # What `ask` reads under --root for this role is one file, curator/curator-rules.md (measured: an
    # empty root is refused, a root holding only that file answers with the same rules_digest as the
    # atlas), so that is the whole root shipped: the cluster needs no atlas checkout.
    mkdir -p root/curator
    cp "\$RULES" root/curator/curator-rules.md || fail "cannot read the rules file \$RULES" 2

    # A one-role site (triage-screen only, every field as given) written by curator's own loader.
    EXE="\$(command -v chd-curator)" || fail "chd-curator is not on PATH" 2
    PY="\$(curator-python "\$EXE")" || PY=python3
    "\$PY" -m chd_curator.jobs site "\$SITE" triage-screen http://127.0.0.1/v1 cluster-site.yaml || fail "cannot write the one-role site from \$SITE" 2

    # A job id exists only after the submit; until then there is nothing to cancel. The traps are installed first, so a TERM
    # or INT from here to the end of the copy back is served (they are removed after the cancel of an unfinished job, or
    # when the job COMPLETED, below). A TERM or INT also ends
    # the poll's sleep (below), not only the next sacct.
    JOB=""
    SLEEPER=""
    cancel() {
        # the sleep may be gone already (Nextflow's kill TERMs it too), and under set -e a failing kill would end the trap here
        [ -n "\$SLEEPER" ] && { kill "\$SLEEPER" 2> /dev/null || true; }
        [ -n "\$JOB" ] || return 0
        ssh_ "scancel \$JOB" > /dev/null 2>&1 || true
        echo "CLUSTER_ASK: asked \$HOST to cancel job \$JOB" >&2
    }
    abandon() { cancel; fail "\$1"; }
    trap 'cancel; exit 143' TERM
    trap 'cancel; exit 130' INT

    ssh_ "mkdir -p -- \$(q "\$FOLDER")" || fail "ssh \$HOST: cannot create \$FOLDER"
    # rsync -s (--protect-args; --secluded-args since 3.2.6) hands the remote path over without the cluster's shell reading
    # it, so a space in cluster_dir is one path; quoting it with q(), as the ssh paths are, arrives with a literal backslash
    # on an rsync that already escapes it (3.2.7, measured).
    rsync -s -aL -- root ${sq(requests)} cluster-site.yaml "\$HOST:\$FOLDER/" || fail "rsync to \$HOST:\$FOLDER failed"

    EXPORT="ALL,ASK_SITE=\$FOLDER/cluster-site.yaml,ASK_ROLE=triage-screen"
    EXPORT="\$EXPORT,MODEL_FILE=\$MODEL_FILE,CHD_CURATOR=\$REMOTE_CURATOR"
    EXPORT="\$EXPORT,LLAMA_SERVER=\$LLAMA_SERVER"
    [ -n "\$MODULES" ] && EXPORT="\$EXPORT,CLUSTER_MODULES=\$MODULES"
    ANSWERS=${sq(answers)}
    # The folder is keyed on this task's work-folder hash, which a retry and a -resume both change (measured on 25.10.4), so it
    # is normally new; removing an answers file, sidecar or job.log left under the same names guards the case where it is not
    # (a stale job.log would be fetched back and read as this job's).
    ssh_ "rm -f -- \$(q "\$FOLDER/\$ANSWERS") \$(q "\$FOLDER/\$ANSWERS.local-usage.json") \$(q "\$FOLDER/job.log")" || fail "ssh \$HOST: cannot clear earlier answers in \$FOLDER"
    # \$SBATCH_ARGS is word-split on the cluster on purpose; every other value is quoted.
    SUBMIT="sbatch --parsable \$SBATCH_ARGS --output=\$(q "\$FOLDER/job.log") --export=\$(q "\$EXPORT")"
    SUBMIT="\$SUBMIT \${DQ}\${DOL}(\$(q "\$REMOTE_CURATOR") job-script cluster-ask.sbatch)\${DQ}"
    SUBMIT="\$SUBMIT --requests \$(q "\$FOLDER/${requests}") --answers \$(q "\$FOLDER/\$ANSWERS")"
    SUBMIT="\$SUBMIT --root \$(q "\$FOLDER/root") --allow-errors${shadow}"
    JOB="\$(ssh_ "\$SUBMIT")" || fail "sbatch on \$HOST failed"
    JOB="\${JOB%%;*}"
    case "\$JOB" in ''|*[!0-9]*) fail "sbatch on \$HOST printed no job id (got: \$JOB)" ;; esac
    echo "CLUSTER_ASK: submitted job \$JOB on \$HOST, folder \$FOLDER" >&2
    echo "CLUSTER_ASK: waits at most ${spanLabel(maxSeconds)} for job \$JOB; task time limit ${task.time}" >&2
    # A wait capped by the task's time limit is anchored at the start of the script, as that limit is, so the ssh round trips
    # before the submit count against it; the params.cluster_max_hours wait counts from the submit.
    DEADLINE=${capped ? '$MAX_SECONDS' : '$((SECONDS + MAX_SECONDS))'}

    # Poll until the job reaches a state that is not waiting or running. sacct can fail (ssh down) or answer nothing
    # (the job is not in accounting): each is counted in a row and bounded.
    UNREAD=0
    EMPTY=0
    while true; do
        if STATE="\$(ssh_ "sacct -j \$JOB -n -X -P -o State" | head -n 1)"; then UNREAD=0; else UNREAD=\$((UNREAD + 1)); STATE=""; fi
        STATE="\${STATE%% *}"
        [ "\$UNREAD" -ge 5 ] && abandon "job \$JOB: sacct on \$HOST failed \$UNREAD times in a row"
        if [ -z "\$STATE" ] && [ "\$UNREAD" -eq 0 ]; then EMPTY=\$((EMPTY + 1)); else EMPTY=0; fi
        [ "\$EMPTY" -ge "\$MAX_EMPTY" ] && abandon "job \$JOB: sacct on \$HOST returned no state \$EMPTY times in a row"
        case "\$STATE" in
            ''|PENDING|RUNNING|CONFIGURING|COMPLETING|REQUEUED|RESIZING|SUSPENDED)
                [ "\$SECONDS" -ge "\$DEADLINE" ] && abandon "job \$JOB: not finished after ${waitWhy} (${spanLabel(maxSeconds)})"
                # in the background so a TERM or INT is served at once, not when the sleep returns
                # at most what is left of the wait, so a poll interval longer than that cannot carry the task past its deadline
                LEFT=\$((DEADLINE - SECONDS)); [ "\$LEFT" -ge 1 ] || LEFT=1
                NAP="\$(awk -v p="\$POLL" -v l="\$LEFT" 'BEGIN { print (p + 0 < l) ? p : l }')"
                sleep "\$NAP" &
                SLEEPER=\$!
                wait "\$SLEEPER" || true
                SLEEPER="" ;;
            *) break ;;
        esac
    done

    # The traps stay until the job is settled: a TERM during the copy back must still cancel a job that has not COMPLETED.
    rsync -s -a "\$HOST:\$FOLDER/\$ANSWERS" "\$HOST:\$FOLDER/\$ANSWERS.local-usage.json" "\$HOST:\$FOLDER/job.log" . || true
    if [ "\$STATE" != COMPLETED ]; then
        # a state the poll does not wait on (PREEMPTED, say) may still be a live job
        cancel
        trap - TERM INT
        [ -f job.log ] && { echo "--- last lines of job.log ---" >&2; tail -n 20 job.log >&2; }
        # The job's own scripts (cluster-ask.sbatch, serve-and-ask.sh, chd-curator ask) exit 2 for an argument or a
        # configuration they refuse (serve-and-ask.sh refusing the site's server_args, say), which sacct reports as the
        # job's ExitCode 2:<signal>. That stops the run, as the task's own refusals do; every other end of the job is 75.
        if [ "\$STATE" = FAILED ]; then
            CODE="\$(ssh_ "sacct -j \$JOB -n -X -P -o ExitCode" | head -n 1)" || CODE=""
            CODE="\${CODE%% *}"
            case "\$CODE" in
                2:*) fail "job \$JOB ended in state FAILED with exit code \$CODE: the job refused its configuration (see the last lines of job.log), so the run stops (folder \$HOST:\$FOLDER)" 2 ;;
            esac
        fi
        fail "job \$JOB ended in state \$STATE (folder \$HOST:\$FOLDER); answers fetched: \$(printf '%s ' *.answers.jsonl)"
    fi
    trap - TERM INT
    [ -s "\$ANSWERS" ] || fail "job \$JOB COMPLETED but \$ANSWERS did not come back from \$HOST:\$FOLDER"
    [ -s "\$ANSWERS.local-usage.json" ] || fail "job \$JOB COMPLETED but \$ANSWERS.local-usage.json did not come back"
    # chd-curator ask writes one answers row per request, an error row included (its documented contract), so a
    # different count means a short or foreign file.
    WANT="\$(grep -c . ${sq(requests)} || true)"
    GOT="\$(grep -c . "\$ANSWERS" || true)"
    [ "\$GOT" -eq "\$WANT" ] || fail "job \$JOB: \$ANSWERS has \$GOT rows for \$WANT requests"
    """
}
