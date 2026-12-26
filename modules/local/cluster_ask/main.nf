include { sq } from '../shell_quote'

// a number of seconds as the largest whole unit: "24 h", "50 min", "4 s"
def spanLabel(long n) {
    n % 3600 == 0 ? "${n.intdiv(3600)} h" : n % 60 == 0 ? "${n.intdiv(60)} min" : "${n} s"
}

// params.cluster_max_hours as a number of hours, or null when it is not a positive number: the one reading of it, used by
// the task's `time` and by its own checks. It takes the value and never `params` itself: a script that hands `params` to a
// function puts every param in the task's hash, trace_report_suffix (the time the run started) among them, and then no
// -resume reuses the task: each one would submit the job again.
def clusterMaxHours(v) {
    v != null && v.toString().isNumber() && v.toString().toDouble() > 0 ? v.toString().toDouble() : null
}

// a positive number (hours) as an exact decimal, or null: 0.1 h must be 6 minutes, not the 7 that 0.1 * 60 = 6.000000000000001 rounds up to
def positiveHours(v) {
    def t = v == null ? '' : v.toString().trim()
    t.isNumber() && new BigDecimal(t) > 0 ? new BigDecimal(t) : null
}

// whole minutes as sbatch's H:MM:00 (150 -> 2:30:00)
def sbatchTime(long minutes) {
    "${minutes.intdiv(60)}:${String.format('%02d', minutes % 60)}:00"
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
    time { "${Math.round(((clusterMaxHours(params.cluster_max_hours) ?: 24) * 3600) + 3600)}s" }

    // No container: the task needs the host's ssh and rsync (and its ssh agent and config), and the
    // site's ssh alias, so it runs outside one. Under -profile conda its chd-curator is the pinned one, as every other curator
    // module's is (the cluster's copy is compared with it below); ssh and rsync still come from the host's PATH.
    conda "${moduleDir}/../../../assets/curator-environment.yml"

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
    // Every site-specific value is a param (nextflow_schema.json, filled from the site file's cluster: section); refuse,
    // naming it, before anything reaches ssh. cluster_curator defaults (nextflow.config) from cluster_dir, so a missing
    // one means there is no cluster_dir either.
    def needed = ['cluster_host', 'cluster_dir', 'cluster_curator', 'cluster_llama_server', 'cluster_model_file']
    def missing = needed.find { x -> params[x] == null || params[x].toString().trim().isEmpty() }
    // --export takes a comma-separated list, so a comma in a value would split it.
    def comma = (needed + ['cluster_modules']).find { x -> params[x] != null && params[x].toString().contains(',') }
    // The sbatch request: an explicit cluster_sbatch_args is used as given (it is word-split on the cluster on purpose and
    // nothing is added); without it, the site's partition, memory and hours, and the screen entry's cores read below.
    def explicitArgs = params.cluster_sbatch_args != null && !params.cluster_sbatch_args.toString().trim().isEmpty()
    def siteMissing = explicitArgs ? [] : ['cluster_partition', 'cluster_memory', 'cluster_job_hours'].findAll { x -> params[x] == null || params[x].toString().trim().isEmpty() }
    def jobHours = explicitArgs ? null : positiveHours(params.cluster_job_hours)
    def jobTime = jobHours == null ? '' : sbatchTime(jobHours.multiply(60).setScale(0, java.math.RoundingMode.CEILING).longValue())
    // The request built from the site, as the script's lines: each value is one token for the cluster's word splitting, so it is
    // quoted with q(); the cores are the screen entry's own settings.cores (curator resolves a use: role and refuses to guess one).
    def siteArgs = explicitArgs ? '' : """
    CORES="\$("\$PY" -m chd_curator.jobs cores "\$SITE" triage-screen)" || fail "cannot read settings.cores of the triage-screen entry in \$SITE (curator's message is above): set it there, or give params.cluster_sbatch_args" 2
    case "\$CORES" in ''|*[!0-9]*|0) fail "settings.cores of the triage-screen entry in \$SITE is not a whole number of at least 1 (got: \$CORES)" 2 ;; esac
    SBATCH_ARGS="--partition=\$(q ${sq(params.cluster_partition)}) --cpus-per-task=\$CORES --mem=\$(q ${sq(params.cluster_memory)}) --time=${jobTime}"
    """
    def answers = "${prefix}.answers.jsonl"
    def rules = "${atlas}/curator/curator-rules.md"
    def hours = clusterMaxHours(params.cluster_max_hours)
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
                : siteMissing ? "echo 'CLUSTER_ASK: no sbatch request: set params.cluster_sbatch_args, or all of the site file cluster: partition, memory and max_hours (--cluster_partition, --cluster_memory, --cluster_job_hours); not set: ${siteMissing.collect { x -> 'params.' + x }.join(', ')}' >&2; exit 2"
                : !explicitArgs && jobHours == null ? "echo 'CLUSTER_ASK: params.cluster_job_hours must be a positive number of hours (site file cluster.max_hours, or --cluster_job_hours)' >&2; exit 2"
                : !hoursOk ? "echo 'CLUSTER_ASK: params.cluster_max_hours must be a positive number' >&2; exit 2"
                : !pollsOk ? "echo 'CLUSTER_ASK: params.cluster_max_empty_polls must be a positive whole number' >&2; exit 2"
                : maxSeconds <= 0 ? "echo \"CLUSTER_ASK: the task's time limit (${limitSeconds} s) is too short for a cluster job: it keeps ${keepSeconds} s for the copy back and the cancel, and params.cluster_max_hours is ${spanLabel(paramSeconds)}\" >&2; exit 2"
                : jobHours != null && jobHours.multiply(3600) > maxSeconds ? "echo 'CLUSTER_ASK: the job asks for ${jobHours.stripTrailingZeros().toPlainString()} h (site file cluster.max_hours, or --cluster_job_hours), longer than the ${spanLabel(maxSeconds)} this task waits for a job (${capped ? 'the time limit of this task less ten minutes' : 'params.cluster_max_hours'}): ${capped ? "lower cluster.max_hours, or lift the process time limit that caps the wait" : "raise --cluster_max_hours or lower cluster.max_hours"}' >&2; exit 2"
                : ''
    """
    ${refusal}
    set -euo pipefail
    shopt -s nullglob
    HOST=${sq(params.cluster_host)}
    ${explicitArgs ? "SBATCH_ARGS=${sq(params.cluster_sbatch_args)}" : '# SBATCH_ARGS: built below from the site file'}
    CLUSTER_DIR=${sq(params.cluster_dir)}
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
    ssh_() { ssh -o BatchMode=yes -- "\$HOST" "\$@"; }

    # What `ask` reads under --root for this role is one file, curator/curator-rules.md (measured: an
    # empty root is refused, a root holding only that file answers with the same rules_digest as the
    # atlas), so that is the whole root shipped: the cluster needs no atlas checkout.
    mkdir -p root/curator
    cp "\$RULES" root/curator/curator-rules.md || fail "cannot read the rules file \$RULES" 2

    # A one-role site (triage-screen only, every field as given) written by curator's own loader.
    EXE="\$(command -v chd-curator)" || fail "chd-curator is not on PATH" 2
    PY="\$(curator-python "\$EXE")" || PY=python3
    "\$PY" -m chd_curator.jobs site "\$SITE" triage-screen http://127.0.0.1/v1 cluster-site.yaml || fail "cannot write the one-role site from \$SITE" 2
    VERCODE='import importlib.metadata as m; print(m.version("chd-curator"))'
    LOCAL_VERSION="\$("\$PY" -c "\$VERCODE")" || fail "cannot read the version of this task's chd-curator" 2
    ${siteArgs}
    # The cluster's own \$WORK and \$HOME, read in one ssh: a path of the site file that begins with exactly \$WORK/ or ~/ is
    # expanded here, because rsync -s and the quoted ssh paths below let no shell on the cluster read it. Nothing else is
    # expanded, so a path that is not absolute after that (\$WORKDIR/x, \${WORK}/x, ~user/x, a bare name) or still holds a \$
    # (a \$WORK in the middle) is refused: left as written it would name a folder literally called \$WORKDIR in the cluster's home.
    REMOTE_ENV="\$(ssh_ 'echo "WORK=\$WORK"; echo "HOME=\$HOME"')" || fail "ssh \$HOST: cannot read its WORK and HOME"
    RWORK="\$(printf '%s\\n' "\$REMOTE_ENV" | sed -n 's/^WORK=//p' | head -n 1)"
    RHOME="\$(printf '%s\\n' "\$REMOTE_ENV" | sed -n 's/^HOME=//p' | head -n 1)"
    # expand VAR PARAM: VAR's value with a leading \$WORK/ or ~/ replaced by the cluster's; then it must be absolute and hold no \$
    expand() {
        local value="\${!1}" work_prefix='\$WORK/' home_prefix='~/'
        case "\$value" in
            "\$work_prefix"*) [ -n "\$RWORK" ] || fail "\\\$WORK is not set on \$HOST, so params.\$2 (\$value) cannot be expanded there: give an absolute path" 2
                value="\$RWORK/\${value#"\$work_prefix"}" ;;
            "\$home_prefix"*) [ -n "\$RHOME" ] || fail "\\\$HOME is not set on \$HOST, so params.\$2 (\$value) cannot be expanded there: give an absolute path" 2
                value="\$RHOME/\${value#"\$home_prefix"}" ;;
        esac
        case "\$value" in
            /*) ;;
            *) fail "params.\$2 (\$value) is not an absolute path on \$HOST: write it in full, or start it with \\\$WORK/ or ~/ (the cluster's own \\\$WORK and \\\$HOME)" 2 ;;
        esac
        case "\$value" in
            *'\$'*) fail "params.\$2 (\$value) holds a \\\$ that nothing on the cluster expands: only a leading \\\$WORK/ or ~/ is" 2 ;;
        esac
        printf -v "\$1" '%s' "\$value"
    }
    expand CLUSTER_DIR cluster_dir
    expand REMOTE_CURATOR cluster_curator
    expand LLAMA_SERVER cluster_llama_server
    expand MODEL_FILE cluster_model_file

    # One folder per task on the cluster. The task hash is read from this task's own directory.
    HASH="\$(basename "\$(dirname "\$PWD")")\$(basename "\$PWD")"
    FOLDER="\$CLUSTER_DIR"/${meta.run_id}/${meta.gene}/"\$HASH"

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
    # The job runs the cluster's chd-curator, so it must be the version this task checked its inputs with: the python of the
    # venv beside it names the version. A different version, or no venv there, is a configuration to fix (exit 2); ssh itself
    # failing (255) is an outage. Checked before anything is copied or submitted.
    REMOTE_PY="\$(dirname "\$REMOTE_CURATOR")/python"
    # What puts the pinned curator where this task reads it: curator's own install command for that folder, with the pipeline's pin.
    # chd-curator check-setup --fix builds the same venv only when this machine's curator was installed from the pinned tag
    # with git (it names the folder after the commit it records), so the command is printed whole.
    RVENV="\$(dirname "\$(dirname "\$REMOTE_CURATOR")")"
    INSTALL="uv venv --clear --python 3.12 \$(q "\$RVENV") && uv pip install --python \$(q "\$RVENV/bin/python") 'git+https://github.com/chd-atlas/curator@${params.curator_commit}'"
    FIX="Install it there by running this on the cluster: \$INSTALL (chd-curator check-setup --fix runs the same install only when this machine's curator was installed from the pinned tag with git)"
    if REMOTE_VERSION="\$(ssh_ "\$(q "\$REMOTE_PY") -I -c \$(q "\$VERCODE")")"; then :; else
        [ "\$?" -ne 255 ] || fail "ssh \$HOST: cannot read the version of the cluster's chd-curator"
        REMOTE_VERSION=""
    fi
    REMOTE_VERSION="\$(printf '%s\\n' "\$REMOTE_VERSION" | tail -n 1)"
    [ -n "\$REMOTE_VERSION" ] || fail "chd-curator is not installed at \$REMOTE_CURATOR on \$HOST (no python at \$REMOTE_PY answered); this task's is \$LOCAL_VERSION. \$FIX" 2
    [ "\$REMOTE_VERSION" = "\$LOCAL_VERSION" ] || fail "the cluster's chd-curator at \$REMOTE_CURATOR is \$REMOTE_VERSION, but this task's is \$LOCAL_VERSION. \$FIX" 2
    # rsync -s (--protect-args; --secluded-args since 3.2.6) hands the remote path over without the cluster's shell reading
    # it, so a space in cluster_dir is one path; quoting it with q(), as the ssh paths are, arrives with a literal backslash
    # on an rsync that already escapes it (3.2.7, measured).
    rsync -s -aL -- root ${sq(requests)} cluster-site.yaml "\$HOST:\$FOLDER/" || fail "rsync to \$HOST:\$FOLDER failed"

    EXPORT="ALL,ASK_SITE=\$FOLDER/cluster-site.yaml,ASK_ROLE=triage-screen"
    EXPORT="\$EXPORT,MODEL_FILE=\$MODEL_FILE,CHD_CURATOR=\$REMOTE_CURATOR"
    EXPORT="\$EXPORT,LLAMA_SERVER=\$LLAMA_SERVER"
    [ -n "\$MODULES" ] && EXPORT="\$EXPORT,CLUSTER_MODULES=\$MODULES"
    ANSWERS=${sq(answers)}
    # The folder is keyed on this task's work-folder hash, which a retry and a -resume of a failed task both change (measured on
    # 25.10.4), so it is normally new. It is not when the local work folder was deleted and the run resumed, so an answers file,
    # sidecar or job.log left under the same names is removed (a stale job.log would be fetched back and read as this job's).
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
    rsync -s -a -- "\$HOST:\$FOLDER/\$ANSWERS" "\$HOST:\$FOLDER/\$ANSWERS.local-usage.json" "\$HOST:\$FOLDER/job.log" . || true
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
