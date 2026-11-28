process CLUSTER_ASK {
    tag "${meta.gene}"
    label 'process_single'
    label 'cluster_ssh'   // meant for the local executor: the task only talks to the cluster
    maxForks params.max_model_tasks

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
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }
    // Every site-specific value is a param (nextflow_schema.json); refuse, naming it, before anything reaches ssh.
    def needed = ['cluster_host', 'cluster_dir', 'cluster_sbatch_args', 'cluster_curator', 'cluster_llama_server', 'cluster_model_file']
    def missing = needed.find { params[it] == null || params[it].toString().trim().isEmpty() }
    // --export takes a comma-separated list, so a comma in a value would split it.
    def comma = (needed - ['cluster_sbatch_args'] + ['cluster_modules']).find { params[it] != null && params[it].toString().contains(',') }
    def answers = "${prefix}.answers.jsonl"
    def rules = "${atlas}/curator/curator-rules.md"
    def refusal = missing ? "echo 'CLUSTER_ASK: params.${missing} is not set' >&2; exit 2"
                : comma ? "echo 'CLUSTER_ASK: params.${comma} must not contain a comma' >&2; exit 2"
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
    RULES=${sq(rules)}
    SITE=${sq(site_config)}
    DQ='"'
    DOL='\$'
    q() { printf '%q' "\$1"; }
    fail() { echo "CLUSTER_ASK: \$1" >&2; exit "\${2:-1}"; }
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
    FIRST="\$(head -n 1 "\$EXE")"
    case "\$FIRST" in "#!"*python*) PY="\${FIRST#??}"; PY="\${PY%% *}" ;; *) PY=python3 ;; esac
    "\$PY" -m chd_curator.jobs site "\$SITE" triage-screen http://127.0.0.1/v1 cluster-site.yaml || fail "cannot write the one-role site from \$SITE" 2

    ssh_ "mkdir -p -- \$(q "\$FOLDER")" || fail "ssh \$HOST: cannot create \$FOLDER"
    rsync -aL -- root ${sq(requests)} cluster-site.yaml "\$HOST:\$FOLDER/" || fail "rsync to \$HOST:\$FOLDER failed"

    EXPORT="ALL,ASK_SITE=\$FOLDER/cluster-site.yaml,ASK_ROLE=triage-screen"
    EXPORT="\$EXPORT,MODEL_FILE=\$MODEL_FILE,CHD_CURATOR=\$REMOTE_CURATOR"
    EXPORT="\$EXPORT,LLAMA_SERVER=\$LLAMA_SERVER"
    [ -n "\$MODULES" ] && EXPORT="\$EXPORT,CLUSTER_MODULES=\$MODULES"
    ANSWERS=${sq(answers)}
    # The folder is keyed on this task's work-folder hash, which a retry is inferred to change (not measured), so it is
    # normally new; removing an answers file or sidecar left under the same names guards the case where it is not.
    ssh_ "rm -f -- \$(q "\$FOLDER/\$ANSWERS") \$(q "\$FOLDER/\$ANSWERS.local-usage.json")" || fail "ssh \$HOST: cannot clear earlier answers in \$FOLDER"
    # \$SBATCH_ARGS is word-split on the cluster on purpose; every other value is quoted.
    SUBMIT="sbatch --parsable \$SBATCH_ARGS --output=\$(q "\$FOLDER/job.log") --export=\$(q "\$EXPORT")"
    SUBMIT="\$SUBMIT \${DQ}\${DOL}(\$(q "\$REMOTE_CURATOR") job-script cluster-ask.sbatch)\${DQ}"
    SUBMIT="\$SUBMIT --requests \$(q "\$FOLDER/${requests}") --answers \$(q "\$FOLDER/\$ANSWERS")"
    SUBMIT="\$SUBMIT --root \$(q "\$FOLDER/root") --allow-errors${shadow}"
    JOB="\$(ssh_ "\$SUBMIT")" || fail "sbatch on \$HOST failed"
    JOB="\${JOB%%;*}"
    case "\$JOB" in ''|*[!0-9]*) fail "sbatch on \$HOST printed no job id (got: \$JOB)" ;; esac
    echo "CLUSTER_ASK: submitted job \$JOB on \$HOST, folder \$FOLDER" >&2

    # From here the job exists on the cluster: a cancelled task (TERM, INT) or a poll that cannot tell the job's state
    # must not leave it running, so both cancel it first.
    cancel() { ssh_ "scancel \$JOB" > /dev/null 2>&1 || true; echo "CLUSTER_ASK: asked \$HOST to cancel job \$JOB" >&2; }
    abandon() { cancel; fail "\$1"; }
    trap 'cancel; exit 143' TERM
    trap 'cancel; exit 130' INT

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
            ''|PENDING|RUNNING|CONFIGURING|COMPLETING|REQUEUED|RESIZING|SUSPENDED) sleep "\$POLL" ;;
            *) break ;;
        esac
    done
    trap - TERM INT

    rsync -a "\$HOST:\$FOLDER/\$ANSWERS" "\$HOST:\$FOLDER/\$ANSWERS.local-usage.json" "\$HOST:\$FOLDER/job.log" . || true
    if [ "\$STATE" != COMPLETED ]; then
        [ -f job.log ] && { echo "--- last lines of job.log ---" >&2; tail -n 20 job.log >&2; }
        fail "job \$JOB ended in state \$STATE (folder \$HOST:\$FOLDER); answers fetched: \$(printf '%s ' *.answers.jsonl)"
    fi
    [ -s "\$ANSWERS" ] || fail "job \$JOB COMPLETED but \$ANSWERS did not come back from \$HOST:\$FOLDER"
    [ -s "\$ANSWERS.local-usage.json" ] || fail "job \$JOB COMPLETED but \$ANSWERS.local-usage.json did not come back"
    # chd-curator ask writes one answers row per request, an error row included (its documented contract), so a
    # different count means a short or foreign file.
    WANT="\$(grep -c . ${sq(requests)} || true)"
    GOT="\$(grep -c . "\$ANSWERS" || true)"
    [ "\$GOT" -eq "\$WANT" ] || fail "job \$JOB: \$ANSWERS has \$GOT rows for \$WANT requests"
    """
}
